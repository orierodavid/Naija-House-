begin;
create or replace function public.stage05_release_failed_game(p_session_id uuid,p_backup_game_id uuid default null)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_new uuid; v_game uuid; v_variant smallint;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' and not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin or service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found then raise exception using errcode='P0002',message='Session not found'; end if;
 select id into v_new from public.game_sessions where backup_for=p_session_id order by session_variant desc limit 1;
 if v_new is not null then return v_new; end if;
 if v.result->>'backup_checked'='true' then return null; end if;
 if exists(select 1 from public.game_attempts where session_id=p_session_id and status='submitted') then raise exception using errcode='22023',message='A scored session cannot return its game to the pool'; end if;
 update public.game_sessions set status='failed',completed_at=coalesce(completed_at,now()) where id=p_session_id;
 update public.season_game_pool set pool_status='available',first_started_at=null,last_mode=null where season_id=v.season_id and game_id=v.game_id;
 if p_backup_game_id is null then
  select game_id into v_game from public.season_game_pool where season_id=v.season_id and pool_status='available' order by random() limit 1 for update skip locked;
 else
  select game_id into v_game from public.season_game_pool where season_id=v.season_id and game_id=p_backup_game_id and pool_status='available' for update;
 end if;
 if v_game is null then
  update public.game_sessions set result=result||jsonb_build_object('backup_checked',true) where id=p_session_id;
  insert into public.house_events(season_id,week_number,event_type,visibility,payload)
  values(v.season_id,v.week_number,'stage05_game_pool_empty','admin_only',jsonb_build_object('failed_session_id',p_session_id,'action_required','admin_choose_oldest_used_reuse'));
  return null;
 end if;
 select coalesce(max(session_variant),0)+1 into v_variant from public.game_sessions where season_id=v.season_id and week_number=v.week_number and session_type=v.session_type;
 insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,backup_for,session_variant)
 values(v.season_id,v.week_number,v.session_type,v_game,'open',now(),now()+interval '15 minutes',v.id,v_variant) returning id into v_new;
 update public.game_sessions set result=result||jsonb_build_object('backup_checked',true,'backup_session_id',v_new) where id=p_session_id;
 return v_new;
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
 select array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'tied_users','[]'::jsonb))::uuid) into v_tied;
 if not p_winner_user_id=any(coalesce(v_tied,'{}'::uuid[])) then raise exception using errcode='22023',message='Winner must be one of the originally tied housemates'; end if;
 select * into v_season from public.seasons where id=v.season_id;
 update public.weekly_state set hoh_user_id=p_winner_user_id,
 immunity_winner_user_id=case when v.week_number>v_season.season_weeks-v_season.immunity_weeks then p_winner_user_id else null end,
 updated_at=now() where season_id=v.season_id and week_number=v.week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,subject_id,payload)
 values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_admin_decision','admin_only',auth.uid(),p_winner_user_id,jsonb_build_object('tied_users',v_tied,'reason',btrim(p_reason)));
 update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',p_winner_user_id,'tie_resolved_by_admin',true) where id=p_session_id;
 if v.backup_for is not null then update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',p_winner_user_id,'tie_resolved_by_admin',true) where id=v.backup_for; end if;
end $$;

create or replace function public.stage05_resolve_wager_tie(p_session_id uuid,p_winner_user_id uuid,p_loser_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_top uuid[]; v_bottom uuid[]; v_original uuid;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_winner_user_id=p_loser_user_id or nullif(btrim(p_reason),'') is null then raise exception using errcode='22023',message='Choose different tied housemates and provide a reason'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.session_type<>'wager_tiebreaker' or v.status<>'tiebreaker_pending' or now()<v.closes_at then raise exception using errcode='22023',message='The 60-second wager tiebreaker must end tied before admin resolution'; end if;
 select array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'top_tied_users','[]'::jsonb))::uuid),
 array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'bottom_tied_users','[]'::jsonb))::uuid) into v_top,v_bottom;
 if not p_winner_user_id=any(coalesce(v_top,'{}'::uuid[])) or not p_loser_user_id=any(coalesce(v_bottom,'{}'::uuid[])) then raise exception using errcode='22023',message='Winner and loser must be chosen from their respective tied housemates'; end if;
 v_original:=v.backup_for;
 insert into public.wager_results(session_id,entrants_snapshot,winner_user_id,loser_user_id,outcome,loser_extra_chore,decided_by,decided_reason)
 values(v_original,coalesce(v.challenge_payload->'entrants_snapshot','[]'::jsonb),p_winner_user_id,p_loser_user_id,'admin_tiebreak',true,auth.uid(),btrim(p_reason))
 on conflict(session_id) do update set winner_user_id=excluded.winner_user_id,loser_user_id=excluded.loser_user_id,outcome='admin_tiebreak',loser_extra_chore=true,decided_by=auth.uid(),decided_reason=btrim(p_reason);
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,payload)
 values(v.season_id,v.week_number,'stage05_wager_tiebreaker_admin_decision','admin_only',auth.uid(),jsonb_build_object('winner_user_id',p_winner_user_id,'loser_user_id',p_loser_user_id,'reason',btrim(p_reason)));
 update public.game_sessions set status='completed',completed_at=now() where id=p_session_id;
 update public.game_sessions set status='completed',completed_at=now() where id=v_original;
end $$;

-- Use the exact WAT schedule keys already established in Stage 4.
create or replace function public.stage05_scheduler_tick()
returns integer language plpgsql security definer set search_path=''
as $$
declare s record; w record; v_slot text; v_time text; v_release timestamptz; v_game uuid; v_count integer:=0; v_task_day date; v_monday date; v_session record;
begin
 if current_user not in ('postgres','supabase_admin') and current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Scheduler service context required'; end if;
 for s in select * from public.seasons where phase='live' and not is_paused loop
  for w in select * from public.season_weeks where season_id=s.id and completed_at is null loop
   v_monday:=(w.opened_at at time zone 'Africa/Lagos')::date-(extract(isodow from w.opened_at at time zone 'Africa/Lagos')::integer-1);
   foreach v_slot in array array['hoh','wager','wednesday_task','thursday_task'] loop
    v_time:=case v_slot
      when 'hoh' then coalesce(s.schedule_wat->>'monday_hoh','17:30')
      when 'wager' then coalesce(s.schedule_wat->>'tuesday_wager','17:30')
      when 'wednesday_task' then coalesce(s.schedule_wat->>'wednesday_task_release','17:30')
      else coalesce(s.schedule_wat->>'thursday_task_release','17:30') end;
    if v_time !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then continue; end if;
    v_task_day:=v_monday+case v_slot when 'hoh' then 0 when 'wager' then 1 when 'wednesday_task' then 2 else 3 end;
    v_release:=(v_task_day::text||' '||v_time)::timestamp at time zone 'Africa/Lagos';
    if now()<v_release then continue; end if;
    insert into public.stage05_scheduler_runs(season_id,week_number,slot) values(s.id,w.week_number,v_slot) on conflict do nothing;
    if not found then continue; end if;
    if v_slot in ('hoh','wager') then
      select p.game_id into v_game from public.season_game_pool p join public.game_catalog g on g.id=p.game_id
      where p.season_id=s.id and p.pool_status='available' and g.enabled order by random() limit 1 for update of p skip locked;
      if v_game is null then
       insert into public.house_events(season_id,week_number,event_type,visibility,payload)
       values(s.id,w.week_number,'stage05_game_pool_empty','admin_only',jsonb_build_object('slot',v_slot,'action_required','admin_choose_oldest_used_reuse'));
      else
       insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at)
       values(s.id,w.week_number,v_slot,v_game,'open',v_release,v_release+interval '15 minutes') on conflict do nothing;
      end if;
    else perform public.stage05_release_tasks_for_day(s.id,w.week_number,v_task_day);
    end if;
    v_count:=v_count+1;
  end loop;
 end loop;
 end loop;
 for v_session in select id,session_type from public.game_sessions where status in ('open','scoring') and closes_at<=now() loop
  if v_session.session_type like 'hoh%' then perform public.stage05_finalize_hoh(v_session.id);
  elsif v_session.session_type like 'wager%' then perform public.stage05_finalize_wager(v_session.id); end if;
 end loop;
 for v_session in select id from public.game_sessions where status='failed' and backup_for is null loop
  perform public.stage05_release_failed_game(v_session.id,null);
 end loop;
 return v_count;
end $$;
revoke all on function public.stage05_scheduler_tick() from public,anon,authenticated;
grant execute on function public.stage05_scheduler_tick() to service_role;

commit;