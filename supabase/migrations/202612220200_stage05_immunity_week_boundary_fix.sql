begin;
create or replace function public.stage05_is_immunity_week(p_season_id uuid,p_week_number smallint)
returns boolean language sql stable security invoker set search_path=''
as $$
 select p_week_number >= s.season_weeks-s.immunity_weeks and p_week_number < s.season_weeks
 from public.seasons s where s.id=p_season_id
$$;
revoke all on function public.stage05_is_immunity_week(uuid,smallint) from public,anon,authenticated;
grant execute on function public.stage05_is_immunity_week(uuid,smallint) to authenticated,service_role;

create or replace function private.stage05_validate_immunity_week()
returns trigger language plpgsql set search_path=''
as $$
declare v_immunity_weeks smallint; v_season_weeks smallint;
begin
 select immunity_weeks,season_weeks into v_immunity_weeks,v_season_weeks from public.seasons where id=new.season_id;
 if new.immunity_winner_user_id is not null then
  if v_immunity_weeks<=0 or new.week_number < v_season_weeks-v_immunity_weeks or new.week_number>=v_season_weeks then
   raise exception using errcode='23514',message='Immunity winner can only be set in the configured weeks immediately before the finale';
  end if;
 end if;
 return new;
end $$;

create or replace function public.stage05_finalize_hoh(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_top integer; v_tied uuid[]; v_count integer; v_tie_id uuid; v_winner uuid;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.session_type not in ('hoh','hoh_tiebreaker') or now()<v.closes_at then raise exception using errcode='22023',message='HOH game is not ready to finalize'; end if;
 perform public.stage05_mark_absentees(p_session_id);
 select max(server_score) into v_top from public.game_attempts where session_id=p_session_id and status in ('submitted','absent');
 select array_agg(user_id order by user_id) into v_tied from public.game_attempts where session_id=p_session_id and status in ('submitted','absent') and server_score=v_top;
 v_count:=cardinality(v_tied);
 if v_count>1 and v.session_type='hoh' then
  insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,backup_for,challenge_payload,session_variant)
  values(v.season_id,v.week_number,'hoh_tiebreaker',v.game_id,'open',now(),now()+interval '60 seconds',v.id,jsonb_build_object('tied_users',v_tied),0)
  on conflict do nothing returning id into v_tie_id;
  if v_tie_id is null then select id into v_tie_id from public.game_sessions where season_id=v.season_id and week_number=v.week_number and session_type='hoh_tiebreaker' order by session_variant desc limit 1; end if;
  update public.game_sessions set status='tiebreaker_pending',completed_at=now(),result=jsonb_build_object('tied_users',v_tied,'tiebreaker_session_id',v_tie_id) where id=p_session_id;
  insert into public.house_events(season_id,week_number,event_type,visibility,payload)
  values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_required','admin_only',jsonb_build_object('tied_users',v_tied,'tiebreaker_session_id',v_tie_id,'alert_admin',true));
  return jsonb_build_object('status','tiebreaker_pending','tied_users',v_tied,'tiebreaker_session_id',v_tie_id);
 end if;
 if v_count>1 then
  update public.game_sessions set status='tiebreaker_pending',completed_at=now(),challenge_payload=challenge_payload||jsonb_build_object('remaining_tied_users',v_tied) where id=p_session_id;
  insert into public.house_events(season_id,week_number,event_type,visibility,payload)
  values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_still_tied','admin_only',jsonb_build_object('tied_users',v_tied,'alert_admin',true));
  return jsonb_build_object('status','admin_decision_required','tied_users',v_tied);
 end if;
 v_winner:=v_tied[1];
 update public.weekly_state set hoh_user_id=v_winner,
 immunity_winner_user_id=case when public.stage05_is_immunity_week(v.season_id,v.week_number) then v_winner else null end,
 updated_at=now() where season_id=v.season_id and week_number=v.week_number;
 update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',v_winner,'score',v_top) where id=p_session_id;
 if v.backup_for is not null then update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',v_winner,'tiebreaker_session_id',p_session_id) where id=v.backup_for; end if;
 insert into public.house_events(season_id,week_number,event_type,visibility,subject_id,payload)
 values(v.season_id,v.week_number,'stage05_hoh_game_result','admin_only',v_winner,jsonb_build_object('winner_user_id',v_winner,'score',v_top));
 return jsonb_build_object('status','completed','winner_user_id',v_winner,'score',v_top);
end $$;

create or replace function public.stage05_resolve_hoh_tie(p_session_id uuid,p_winner_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_tied uuid[]; 
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception using errcode='22023',message='A reason is required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.session_type<>'hoh_tiebreaker' or v.status<>'tiebreaker_pending' or now()<v.closes_at then raise exception using errcode='22023',message='The 60-second HOH tiebreaker must end tied before admin resolution'; end if;
 select array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'remaining_tied_users',v.challenge_payload->'tied_users','[]'::jsonb))::uuid) into v_tied;
 if not p_winner_user_id=any(coalesce(v_tied,'{}'::uuid[])) then raise exception using errcode='22023',message='Winner must be one of the housemates still tied after the tiebreaker'; end if;
 update public.weekly_state set hoh_user_id=p_winner_user_id,
 immunity_winner_user_id=case when public.stage05_is_immunity_week(v.season_id,v.week_number) then p_winner_user_id else null end,
 updated_at=now() where season_id=v.season_id and week_number=v.week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,subject_id,payload)
 values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_admin_decision','admin_only',auth.uid(),p_winner_user_id,jsonb_build_object('tied_users',v_tied,'reason',btrim(p_reason)));
 update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',p_winner_user_id,'tie_resolved_by_admin',true) where id=p_session_id;
 if v.backup_for is not null then update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',p_winner_user_id,'tie_resolved_by_admin',true) where id=v.backup_for; end if;
end $$;
commit;