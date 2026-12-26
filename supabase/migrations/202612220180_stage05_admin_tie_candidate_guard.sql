begin;
create or replace function public.stage05_finalize_hoh(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_season public.seasons; v_top integer; v_tied uuid[]; v_count integer; v_tie_id uuid; v_winner uuid;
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
  update public.game_sessions set status='tiebreaker_pending',completed_at=now(),
   challenge_payload=challenge_payload||jsonb_build_object('remaining_tied_users',v_tied) where id=p_session_id;
  insert into public.house_events(season_id,week_number,event_type,visibility,payload)
  values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_still_tied','admin_only',jsonb_build_object('tied_users',v_tied,'alert_admin',true));
  return jsonb_build_object('status','admin_decision_required','tied_users',v_tied);
 end if;
 v_winner:=v_tied[1];
 select * into v_season from public.seasons where id=v.season_id;
 update public.weekly_state set hoh_user_id=v_winner,
 immunity_winner_user_id=case when v.week_number>v_season.season_weeks-v_season.immunity_weeks then v_winner else null end,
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
declare v public.game_sessions; v_tied uuid[]; v_season public.seasons;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception using errcode='22023',message='A reason is required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.session_type<>'hoh_tiebreaker' or v.status<>'tiebreaker_pending' or now()<v.closes_at then raise exception using errcode='22023',message='The 60-second HOH tiebreaker must end tied before admin resolution'; end if;
 select array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'remaining_tied_users',v.challenge_payload->'tied_users','[]'::jsonb))::uuid) into v_tied;
 if not p_winner_user_id=any(coalesce(v_tied,'{}'::uuid[])) then raise exception using errcode='22023',message='Winner must be one of the housemates still tied after the tiebreaker'; end if;
 select * into v_season from public.seasons where id=v.season_id;
 update public.weekly_state set hoh_user_id=p_winner_user_id,
 immunity_winner_user_id=case when v.week_number>v_season.season_weeks-v_season.immunity_weeks then p_winner_user_id else null end,
 updated_at=now() where season_id=v.season_id and week_number=v.week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,subject_id,payload)
 values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_admin_decision','admin_only',auth.uid(),p_winner_user_id,jsonb_build_object('tied_users',v_tied,'reason',btrim(p_reason)));
 update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',p_winner_user_id,'tie_resolved_by_admin',true) where id=p_session_id;
 if v.backup_for is not null then update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',p_winner_user_id,'tie_resolved_by_admin',true) where id=v.backup_for; end if;
end $$;

create or replace function public.stage05_finalize_wager(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_snapshot jsonb; v_n integer; v_top integer; v_bottom integer;
 v_top_ids uuid[]; v_bottom_ids uuid[]; v_tie_id uuid; v_winner uuid; v_loser uuid;
 v_original_top uuid[]; v_original_bottom uuid[]; v_original uuid; v_variant smallint;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.session_type not in ('wager','wager_tiebreaker') or now()<v.closes_at then raise exception using errcode='22023',message='Wager is not ready to finalize'; end if;
 perform public.stage05_mark_absentees(p_session_id);
 if v.session_type='wager' then
  select coalesce(jsonb_agg(jsonb_build_object('user_id',e.user_id,'choice',e.choice) order by e.selected_at),'[]'::jsonb),
   count(*) filter(where e.choice='entered') into v_snapshot,v_n from public.wager_entries e where e.session_id=p_session_id;
  if v_n<2 then
   insert into public.wager_results(session_id,entrants_snapshot,outcome) values(p_session_id,v_snapshot,'no_contest') on conflict(session_id) do nothing;
   update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('outcome','no_contest') where id=p_session_id;
   return jsonb_build_object('status','no_contest','entrants',v_snapshot);
  end if;
  select max(server_score),min(server_score) into v_top,v_bottom from public.game_attempts where session_id=p_session_id and status in ('submitted','absent');
  select array_agg(user_id) into v_top_ids from public.game_attempts where session_id=p_session_id and status in ('submitted','absent') and server_score=v_top;
  select array_agg(user_id) into v_bottom_ids from public.game_attempts where session_id=p_session_id and status in ('submitted','absent') and server_score=v_bottom;
  if cardinality(v_top_ids)>1 or cardinality(v_bottom_ids)>1 then
   select coalesce(max(session_variant),0)+1 into v_variant from public.game_sessions where season_id=v.season_id and week_number=v.week_number and session_type='wager_tiebreaker';
   insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,backup_for,challenge_payload,session_variant)
   values(v.season_id,v.week_number,'wager_tiebreaker',v.game_id,'open',now(),now()+interval '60 seconds',p_session_id,
    jsonb_build_object('entrants_snapshot',v_snapshot,'top_tied_users',v_top_ids,'bottom_tied_users',v_bottom_ids),v_variant) returning id into v_tie_id;
   update public.game_sessions set status='tiebreaker_pending',completed_at=now(),result=jsonb_build_object('tiebreaker_session_id',v_tie_id) where id=p_session_id;
   insert into public.house_events(season_id,week_number,event_type,visibility,payload)
   values(v.season_id,v.week_number,'stage05_wager_tiebreaker_required','admin_only',jsonb_build_object('tiebreaker_session_id',v_tie_id,'top_tied_users',v_top_ids,'bottom_tied_users',v_bottom_ids,'alert_admin',true));
   return jsonb_build_object('status','tiebreaker_pending','tiebreaker_session_id',v_tie_id);
  end if;
  v_winner:=v_top_ids[1]; v_loser:=v_bottom_ids[1];
  insert into public.wager_results(session_id,entrants_snapshot,winner_user_id,loser_user_id,outcome,loser_extra_chore)
  values(p_session_id,v_snapshot,v_winner,v_loser,'decided',true) on conflict(session_id) do nothing;
  update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',v_winner,'loser_user_id',v_loser) where id=p_session_id;
  return jsonb_build_object('status','completed','winner_user_id',v_winner,'loser_user_id',v_loser,'entrants',v_snapshot);
 end if;
 v_original:=v.backup_for; v_snapshot:=coalesce(v.challenge_payload->'entrants_snapshot','[]'::jsonb);
 select array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'top_tied_users','[]'::jsonb))::uuid),
  array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'bottom_tied_users','[]'::jsonb))::uuid) into v_original_top,v_original_bottom;
 v_winner:=v_original_top[1]; v_loser:=v_original_bottom[1];
 if cardinality(v_original_top)>1 then
  select max(server_score) into v_top from public.game_attempts where session_id=p_session_id and user_id=any(v_original_top) and status in ('submitted','absent');
  select array_agg(user_id) into v_top_ids from public.game_attempts where session_id=p_session_id and user_id=any(v_original_top) and status in ('submitted','absent') and server_score=v_top;
  if cardinality(v_top_ids)>1 then v_winner:=null; else v_winner:=v_top_ids[1]; end if;
 end if;
 if cardinality(v_original_bottom)>1 then
  select min(server_score) into v_bottom from public.game_attempts where session_id=p_session_id and user_id=any(v_original_bottom) and status in ('submitted','absent');
  select array_agg(user_id) into v_bottom_ids from public.game_attempts where session_id=p_session_id and user_id=any(v_original_bottom) and status in ('submitted','absent') and server_score=v_bottom;
  if cardinality(v_bottom_ids)>1 then v_loser:=null; else v_loser:=v_bottom_ids[1]; end if;
 end if;
 if v_winner is null or v_loser is null then
  update public.game_sessions set status='tiebreaker_pending',completed_at=now(),
   challenge_payload=challenge_payload||jsonb_build_object(
    'remaining_top_tied_users',case when v_winner is null then to_jsonb(v_top_ids) else to_jsonb(array[v_winner]) end,
    'remaining_bottom_tied_users',case when v_loser is null then to_jsonb(v_bottom_ids) else to_jsonb(array[v_loser]) end,
    'resolved_winner_user_id',v_winner,'resolved_loser_user_id',v_loser)
  where id=p_session_id;
  insert into public.house_events(season_id,week_number,event_type,visibility,payload)
  values(v.season_id,v.week_number,'stage05_wager_tiebreaker_still_tied','admin_only',jsonb_build_object('top_tied_users',v_top_ids,'bottom_tied_users',v_bottom_ids,'alert_admin',true));
  return jsonb_build_object('status','admin_decision_required','top_tied_users',v_top_ids,'bottom_tied_users',v_bottom_ids);
 end if;
 insert into public.wager_results(session_id,entrants_snapshot,winner_user_id,loser_user_id,outcome,loser_extra_chore)
 values(v_original,v_snapshot,v_winner,v_loser,'decided',true)
 on conflict(session_id) do update set winner_user_id=excluded.winner_user_id,loser_user_id=excluded.loser_user_id,outcome='decided',loser_extra_chore=true;
 update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',v_winner,'loser_user_id',v_loser) where id=p_session_id;
 update public.game_sessions set status='completed',completed_at=now() where id=v_original;
 return jsonb_build_object('status','completed','winner_user_id',v_winner,'loser_user_id',v_loser);
end $$;

create or replace function public.stage05_resolve_wager_tie(p_session_id uuid,p_winner_user_id uuid,p_loser_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_top uuid[]; v_bottom uuid[]; v_original uuid; v_winner uuid; v_loser uuid;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception using errcode='22023',message='A reason is required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.session_type<>'wager_tiebreaker' or v.status<>'tiebreaker_pending' or now()<v.closes_at then raise exception using errcode='22023',message='The 60-second wager tiebreaker must end tied before admin resolution'; end if;
 select array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'remaining_top_tied_users',v.challenge_payload->'top_tied_users','[]'::jsonb))::uuid),
  array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'remaining_bottom_tied_users',v.challenge_payload->'bottom_tied_users','[]'::jsonb))::uuid) into v_top,v_bottom;
 if cardinality(v_top)>1 then
  if p_winner_user_id is null or not p_winner_user_id=any(v_top) then raise exception using errcode='22023',message='Choose the winner only from housemates still tied for top score'; end if;
  v_winner:=p_winner_user_id;
 else v_winner:=v_top[1]; end if;
 if cardinality(v_bottom)>1 then
  if p_loser_user_id is null or not p_loser_user_id=any(v_bottom) then raise exception using errcode='22023',message='Choose the loser only from housemates still tied for bottom score'; end if;
  v_loser:=p_loser_user_id;
 else v_loser:=v_bottom[1]; end if;
 if v_winner is null or v_loser is null or v_winner=v_loser then raise exception using errcode='22023',message='Winner and loser must be different housemates'; end if;
 v_original:=v.backup_for;
 insert into public.wager_results(session_id,entrants_snapshot,winner_user_id,loser_user_id,outcome,loser_extra_chore,decided_by,decided_reason)
 values(v_original,coalesce(v.challenge_payload->'entrants_snapshot','[]'::jsonb),v_winner,v_loser,'admin_tiebreak',true,auth.uid(),btrim(p_reason))
 on conflict(session_id) do update set winner_user_id=excluded.winner_user_id,loser_user_id=excluded.loser_user_id,outcome='admin_tiebreak',loser_extra_chore=true,decided_by=auth.uid(),decided_reason=btrim(p_reason);
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,payload)
 values(v.season_id,v.week_number,'stage05_wager_tiebreaker_admin_decision','admin_only',auth.uid(),jsonb_build_object('winner_user_id',v_winner,'loser_user_id',v_loser,'reason',btrim(p_reason)));
 update public.game_sessions set status='completed',completed_at=now() where id=p_session_id;
 update public.game_sessions set status='completed',completed_at=now() where id=v_original;
end $$;
commit;