begin;

-- Compare the Thursday deadline and Friday nominations as full instants, not clock strings.
create or replace function public.admin_update_stage05_schedule(p_season_id uuid,p_schedule jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare v_old jsonb; v_friday time; v_thursday time; v_wed time;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 select schedule_wat into v_old from public.seasons where id=p_season_id for update;
 if not found then raise exception using errcode='P0002',message='Season not found'; end if;
 v_friday:=coalesce(p_schedule->>'friday_nominations',v_old->>'friday_nominations','17:30')::time;
 v_thursday:=coalesce(p_schedule->>'thursday_task_deadline',v_old->>'thursday_task_deadline','23:59')::time;
 v_wed:=coalesce(p_schedule->>'wednesday_task_deadline',v_old->>'wednesday_task_deadline','23:59')::time;
 if v_thursday is null or v_friday is null or v_wed is null then raise exception using errcode='22023',message='Task deadline and nominations times must be valid WAT times'; end if;
 if (date '2000-01-06'+v_thursday) >= (date '2000-01-07'+v_friday) then
   raise exception using errcode='22023',message='Thursday task deadline must be earlier than Friday nominations. Choose an earlier Thursday deadline or a later Friday nominations time.';
 end if;
 update public.seasons set schedule_wat=v_old||p_schedule||jsonb_build_object('timezone','Africa/Lagos') where id=p_season_id;
end $$;

create or replace function public.stage05_finalize_wager(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_snapshot jsonb; v_n integer; v_top integer; v_bottom integer; v_top_ids uuid[]; v_bottom_ids uuid[]; v_tie_id uuid; v_winner uuid; v_loser uuid;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.session_type not in ('wager','wager_tiebreaker') or now()<v.closes_at then raise exception using errcode='22023',message='Wager is not ready to finalize'; end if;
 perform public.stage05_mark_absentees(p_session_id);
 select coalesce(jsonb_agg(jsonb_build_object('user_id',e.user_id,'choice',e.choice) order by e.selected_at),'[]'::jsonb),
 count(*) filter(where e.choice='entered') into v_snapshot,v_n
 from public.wager_entries e where e.session_id=case when v.session_type='wager_tiebreaker' then (v.backup_for) else p_session_id end;
 if v.session_type='wager_tiebreaker' then
   -- The original wager's entrants snapshot is retained in challenge_payload.
   v_snapshot:=coalesce(v.challenge_payload->'entrants_snapshot','[]'::jsonb);
 end if;
 if v_n<2 and v.session_type='wager' then
   insert into public.wager_results(session_id,entrants_snapshot,outcome) values(p_session_id,v_snapshot,'no_contest')
   on conflict(session_id) do nothing;
   update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('outcome','no_contest') where id=p_session_id;
   return jsonb_build_object('status','no_contest','entrants',v_snapshot);
 end if;
 select max(server_score),min(server_score) into v_top,v_bottom from public.game_attempts where session_id=p_session_id and status in ('submitted','absent');
 select array_agg(user_id) into v_top_ids from public.game_attempts where session_id=p_session_id and status in ('submitted','absent') and server_score=v_top;
 select array_agg(user_id) into v_bottom_ids from public.game_attempts where session_id=p_session_id and status in ('submitted','absent') and server_score=v_bottom;
 if (cardinality(v_top_ids)>1 or cardinality(v_bottom_ids)>1) and v.session_type='wager' then
   insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,backup_for,challenge_payload)
   values(v.season_id,v.week_number,'wager_tiebreaker',v.game_id,'open',now(),now()+interval '60 seconds',p_session_id,
     jsonb_build_object('entrants_snapshot',v_snapshot,'top_tied_users',v_top_ids,'bottom_tied_users',v_bottom_ids))
   on conflict(season_id,week_number,session_type) do update set status='open',opens_at=now(),closes_at=now()+interval '60 seconds',challenge_payload=excluded.challenge_payload
   returning id into v_tie_id;
   update public.game_sessions set status='tiebreaker_pending',completed_at=now(),result=jsonb_build_object('tiebreaker_session_id',v_tie_id,'top_tied_users',v_top_ids,'bottom_tied_users',v_bottom_ids) where id=p_session_id;
   insert into public.house_events(season_id,week_number,event_type,visibility,payload)
   values(v.season_id,v.week_number,'stage05_wager_tiebreaker_required','admin_only',jsonb_build_object('tiebreaker_session_id',v_tie_id,'top_tied_users',v_top_ids,'bottom_tied_users',v_bottom_ids,'alert_admin',true));
   return jsonb_build_object('status','tiebreaker_pending','tiebreaker_session_id',v_tie_id);
 end if;
 if v.session_type='wager_tiebreaker' then
   -- In a 60-second tiebreaker, scores determine highest and lowest; unresolved ties require admin choice.
   if cardinality(v_top_ids)>1 or cardinality(v_bottom_ids)>1 then
     insert into public.house_events(season_id,week_number,event_type,visibility,payload)
     values(v.season_id,v.week_number,'stage05_wager_tiebreaker_still_tied','admin_only',jsonb_build_object('top_tied_users',v_top_ids,'bottom_tied_users',v_bottom_ids,'alert_admin',true));
     update public.game_sessions set status='tiebreaker_pending',completed_at=now() where id=p_session_id;
     return jsonb_build_object('status','admin_decision_required','top_tied_users',v_top_ids,'bottom_tied_users',v_bottom_ids);
   end if;
   v_snapshot:=coalesce(v.challenge_payload->'entrants_snapshot','[]'::jsonb);
   v_winner:=v_top_ids[1]; v_loser:=v_bottom_ids[1];
   insert into public.wager_results(session_id,entrants_snapshot,winner_user_id,loser_user_id,outcome,loser_extra_chore)
   values(v.backup_for,v_snapshot,v_winner,v_loser,'decided',true)
   on conflict(session_id) do update set winner_user_id=excluded.winner_user_id,loser_user_id=excluded.loser_user_id,outcome='decided',loser_extra_chore=true;
   update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',v_winner,'loser_user_id',v_loser) where id=p_session_id;
   return jsonb_build_object('status','completed','winner_user_id',v_winner,'loser_user_id',v_loser);
 end if;
 v_winner:=v_top_ids[1]; v_loser:=v_bottom_ids[1];
 insert into public.wager_results(session_id,entrants_snapshot,winner_user_id,loser_user_id,outcome,loser_extra_chore)
 values(p_session_id,v_snapshot,v_winner,v_loser,'decided',true)
 on conflict(session_id) do nothing;
 update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',v_winner,'loser_user_id',v_loser) where id=p_session_id;
 return jsonb_build_object('status','completed','winner_user_id',v_winner,'loser_user_id',v_loser,'entrants',v_snapshot);
end $$;
revoke all on function public.stage05_finalize_wager(uuid) from public,anon,authenticated;
grant execute on function public.stage05_finalize_wager(uuid) to service_role;

create or replace function public.stage05_resolve_wager_tie(p_session_id uuid,p_winner_user_id uuid,p_loser_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_top integer; v_bottom integer; v_top_ids uuid[]; v_bottom_ids uuid[]; v_snapshot jsonb; v_original uuid;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_winner_user_id=p_loser_user_id or nullif(btrim(p_reason),'') is null then raise exception using errcode='22023',message='Choose different tied housemates and provide a reason'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if v.session_type<>'wager_tiebreaker' then raise exception using errcode='22023',message='Not a wager tiebreaker'; end if;
 select max(server_score),min(server_score) into v_top,v_bottom from public.game_attempts where session_id=p_session_id and status in ('submitted','absent');
 select array_agg(user_id) into v_top_ids from public.game_attempts where session_id=p_session_id and status in ('submitted','absent') and server_score=v_top;
 select array_agg(user_id) into v_bottom_ids from public.game_attempts where session_id=p_session_id and status in ('submitted','absent') and server_score=v_bottom;
 if not (p_winner_user_id=any(coalesce(v_top_ids,'{}'::uuid[])) or p_winner_user_id=any(coalesce(v.challenge_payload->'top_tied_users','[]'::jsonb)::text::uuid[])) then
   if not p_winner_user_id=any(coalesce(v_top_ids,'{}'::uuid[])) then raise exception using errcode='22023',message='Winner must be among tied top scorers'; end if;
 end if;
 if not p_loser_user_id=any(coalesce(v_bottom_ids,'{}'::uuid[])) then raise exception using errcode='22023',message='Loser must be among tied bottom scorers'; end if;
 v_original:=v.backup_for;
 v_snapshot:=coalesce(v.challenge_payload->'entrants_snapshot','[]'::jsonb);
 insert into public.wager_results(session_id,entrants_snapshot,winner_user_id,loser_user_id,outcome,loser_extra_chore,decided_by,decided_reason)
 values(v_original,v_snapshot,p_winner_user_id,p_loser_user_id,'admin_tiebreak',true,auth.uid(),btrim(p_reason))
 on conflict(session_id) do update set winner_user_id=excluded.winner_user_id,loser_user_id=excluded.loser_user_id,outcome='admin_tiebreak',loser_extra_chore=true,decided_by=auth.uid(),decided_reason=btrim(p_reason);
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,payload)
 values(v.season_id,v.week_number,'stage05_wager_tiebreaker_admin_decision','admin_only',auth.uid(),jsonb_build_object('winner_user_id',p_winner_user_id,'loser_user_id',p_loser_user_id,'reason',btrim(p_reason)));
 update public.game_sessions set status='completed',completed_at=now() where id=p_session_id;
end $$;
revoke all on function public.stage05_resolve_wager_tie(uuid,uuid,uuid,text) from public,anon;
grant execute on function public.stage05_resolve_wager_tie(uuid,uuid,uuid,text) to authenticated;

create or replace function public.stage05_choose_wager_perk(p_session_id uuid,p_perk_type text,p_perk_value text)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if not exists(select 1 from public.wager_results where session_id=p_session_id and winner_user_id=auth.uid()) then raise exception using errcode='42501',message='Only the wager winner may choose a perk'; end if;
 if p_perk_type not in ('cosmetic','chore_swap','chore_role') or nullif(btrim(p_perk_value),'') is null then raise exception using errcode='22023',message='Invalid perk'; end if;
 if p_perk_type='chore_role' and p_perk_value not in ('cleaner','shopper','waste manager') then raise exception using errcode='22023',message='Choose cleaner, shopper or waste manager'; end if;
 update public.wager_results set winner_perk_type=p_perk_type,winner_perk_value=btrim(p_perk_value) where session_id=p_session_id and winner_user_id=auth.uid() and winner_perk_type is null;
 if not found then raise exception using errcode='23505',message='Perk already chosen or result unavailable'; end if;
end $$;
revoke all on function public.stage05_choose_wager_perk(uuid,text,text) from public,anon;
grant execute on function public.stage05_choose_wager_perk(uuid,text,text) to authenticated;

-- Finalize expired games independently of task releases.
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
    v_time:=coalesce(s.schedule_wat->>(case v_slot when 'hoh' then 'hoh_game' when 'wager' then 'wager' when 'wednesday_task' then 'wednesday_task' else 'thursday_task' end),'17:30');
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
       insert into public.house_events(season_id,week_number,event_type,visibility,payload) values(s.id,w.week_number,'stage05_game_pool_empty','admin_only',jsonb_build_object('slot',v_slot,'action_required','admin_choose_oldest_used_reuse'));
      else
       insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at)
       values(s.id,w.week_number,v_slot,v_game,'open',v_release,v_release+interval '15 minutes') on conflict(season_id,week_number,session_type) do nothing;
      end if;
    else
      perform public.stage05_release_tasks_for_day(s.id,w.week_number,v_task_day);
    end if;
    v_count:=v_count+1;
   end loop;
  end loop;
 end loop;
 for v_session in select id,session_type from public.game_sessions where status in ('open','scoring') and closes_at<=now() loop
  if v_session.session_type in ('hoh','hoh_tiebreaker') then perform public.stage05_finalize_hoh(v_session.id);
  elsif v_session.session_type in ('wager','wager_tiebreaker') then perform public.stage05_finalize_wager(v_session.id); end if;
 end loop;
 return v_count;
end $$;
revoke all on function public.stage05_scheduler_tick() from public,anon,authenticated;
grant execute on function public.stage05_scheduler_tick() to service_role;

commit;