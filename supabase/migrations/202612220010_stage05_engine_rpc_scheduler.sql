begin;

-- Admin seeds a season's game pool only after the season length is known.
create or replace function public.stage05_initialize_game_pool(p_season_id uuid)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_weeks smallint; v_min integer; v_count integer;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 select season_weeks into v_weeks from public.seasons where id=p_season_id for update;
 if not found then raise exception using errcode='P0002',message='Season not found'; end if;
 v_min:=2*v_weeks+2;
 select count(*) into v_count from public.game_catalog where enabled;
 if v_count<v_min then raise exception using errcode='22023',message=format('Season needs at least %s enabled game entries; %s available',v_min,v_count); end if;
 insert into public.season_game_pool(season_id,game_id)
 select p_season_id,id from public.game_catalog where enabled
 on conflict do nothing;
 return (select count(*) from public.season_game_pool where season_id=p_season_id);
end $$;
revoke all on function public.stage05_initialize_game_pool(uuid) from public,anon;
grant execute on function public.stage05_initialize_game_pool(uuid) to authenticated;

create or replace function public.stage05_start_attempt(p_session_id uuid,p_user_id uuid)
returns public.game_attempts language plpgsql security definer set search_path=''
as $$
declare v_session public.game_sessions; v_housemate uuid; v_attempt public.game_attempts;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v_session from public.game_sessions where id=p_session_id for update;
 if not found or v_session.status not in ('open','scoring') then raise exception using errcode='22023',message='Game session is not open'; end if;
 if now()<v_session.opens_at or now()>=v_session.closes_at then raise exception using errcode='22023',message='Game session is outside its server time window'; end if;
 select id into v_housemate from public.housemates where season_id=v_session.season_id and user_id=p_user_id and status='active';
 if v_housemate is null then raise exception using errcode='42501',message='Only active housemates may play'; end if;
 insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at)
 values(p_session_id,v_session.season_id,p_user_id,now(),least(now()+interval '4 minutes',v_session.closes_at))
 on conflict(session_id,user_id) do nothing returning * into v_attempt;
 if v_attempt.id is null then raise exception using errcode='23505',message='Only one attempt is allowed per housemate'; end if;
 update public.season_game_pool set pool_status='used',first_started_at=coalesce(first_started_at,now()),last_mode=case when v_session.session_type like 'hoh%' then 'hoh' else 'wager' end
 where season_id=v_session.season_id and game_id=v_session.game_id and pool_status='available';
 update public.game_sessions set status='scoring',started_at=coalesce(started_at,now()) where id=p_session_id;
 return v_attempt;
end $$;
revoke all on function public.stage05_start_attempt(uuid,uuid) from public,anon,authenticated;
grant execute on function public.stage05_start_attempt(uuid,uuid) to service_role;

create or replace function public.stage05_submit_attempt(p_attempt_id uuid,p_answers jsonb,p_server_score integer,p_elapsed_ms integer)
returns public.game_attempts language plpgsql security definer set search_path=''
as $$
declare v public.game_attempts;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v from public.game_attempts where id=p_attempt_id for update;
 if not found or v.status<>'started' then raise exception using errcode='22023',message='Attempt is not submit-ready'; end if;
 if now()>v.deadline_at then
   update public.game_attempts set status='invalid',submitted_at=now() where id=p_attempt_id returning * into v;
   return v;
 end if;
 if jsonb_typeof(p_answers)<>'object' or octet_length(p_answers::text)>16384 then raise exception using errcode='22023',message='Invalid or oversized answers'; end if;
 update public.game_attempts set answer_payload=p_answers,server_score=greatest(0,least(coalesce(p_server_score,0),100000)),
 elapsed_ms=greatest(0,least(coalesce(p_elapsed_ms,0),240000)),submitted_at=now(),status='submitted'
 where id=p_attempt_id returning * into v;
 return v;
end $$;
revoke all on function public.stage05_submit_attempt(uuid,jsonb,integer,integer) from public,anon,authenticated;
grant execute on function public.stage05_submit_attempt(uuid,jsonb,integer,integer) to service_role;

create or replace function public.stage05_mark_absentees(p_session_id uuid)
returns integer language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_count integer;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or now()<v.closes_at then raise exception using errcode='22023',message='Session has not closed'; end if;
 insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at,server_score,status,submitted_at)
 select v.id,v.season_id,h.user_id,v.closes_at,v.closes_at,0,'absent',v.closes_at
 from public.housemates h where h.season_id=v.season_id and h.status='active'
 on conflict(session_id,user_id) do nothing;
 get diagnostics v_count=row_count;
 return v_count;
end $$;
revoke all on function public.stage05_mark_absentees(uuid) from public,anon,authenticated;
grant execute on function public.stage05_mark_absentees(uuid) to service_role;

create or replace function public.stage05_release_failed_game(p_session_id uuid,p_backup_game_id uuid default null)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_new uuid; v_game uuid; v_start timestamptz; v_end timestamptz;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' and not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin or service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found then raise exception using errcode='P0002',message='Session not found'; end if;
 if exists(select 1 from public.game_attempts where session_id=p_session_id and status='submitted') then
   raise exception using errcode='22023',message='A scored session cannot return its game to the pool'; end if;
 update public.game_sessions set status='failed',completed_at=now() where id=p_session_id;
 update public.season_game_pool set pool_status='available',first_started_at=null,last_mode=null
 where season_id=v.season_id and game_id=v.game_id;
 if p_backup_game_id is null then
   select game_id into v_game from public.season_game_pool where season_id=v.season_id and pool_status='available' order by random() limit 1 for update skip locked;
 else
   select game_id into v_game from public.season_game_pool where season_id=v.season_id and game_id=p_backup_game_id and pool_status='available' for update;
 end if;
 if v_game is null then
   insert into public.house_events(season_id,week_number,event_type,visibility,payload)
   values(v.season_id,v.week_number,'stage05_game_pool_empty','admin_only',jsonb_build_object('failed_session_id',p_session_id,'action_required','admin_choose_oldest_used_reuse'));
   return null;
 end if;
 v_start:=greatest(now(),v.opens_at); v_end:=v.closes_at;
 insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,backup_for)
 values(v.season_id,v.week_number,v.session_type,v_game,'open',v_start,v_end,v.id) returning id into v_new;
 return v_new;
end $$;
revoke all on function public.stage05_release_failed_game(uuid,uuid) from public,anon,authenticated;
grant execute on function public.stage05_release_failed_game(uuid,uuid) to service_role;

create or replace function public.stage05_resolve_hoh_tie(p_session_id uuid,p_winner_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_top integer; v_tied uuid[]; v_season public.seasons;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception using errcode='22023',message='A reason is required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 select max(server_score) into v_top from public.game_attempts where session_id=p_session_id and status in ('submitted','absent');
 select array_agg(user_id) into v_tied from public.game_attempts where session_id=p_session_id and status in ('submitted','absent') and server_score=v_top;
 if not p_winner_user_id=any(coalesce(v_tied,'{}'::uuid[])) then raise exception using errcode='22023',message='Winner must be one of the tied housemates'; end if;
 select * into v_season from public.seasons where id=v.season_id;
 update public.weekly_state set hoh_user_id=p_winner_user_id,
 immunity_winner_user_id=case when v.week_number>v_season.season_weeks-v_season.immunity_weeks then p_winner_user_id else null end,
 updated_at=now() where season_id=v.season_id and week_number=v.week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,subject_id,payload)
 values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_admin_decision','admin_only',auth.uid(),p_winner_user_id,jsonb_build_object('tied_users',v_tied,'reason',btrim(p_reason)));
 update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',p_winner_user_id,'tie_resolved_by_admin',true) where id=p_session_id;
end $$;
revoke all on function public.stage05_resolve_hoh_tie(uuid,uuid,text) from public,anon;
grant execute on function public.stage05_resolve_hoh_tie(uuid,uuid,text) to authenticated;

create or replace function public.stage05_review_task(p_assignment_id uuid,p_result text,p_note text,p_reason text default null)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.weekly_task_assignments; v_points integer;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_result not in ('completed','missed','rejected') then raise exception using errcode='22023',message='Invalid task result'; end if;
 select * into v from public.weekly_task_assignments where id=p_assignment_id for update;
 if not found then raise exception using errcode='P0002',message='Task assignment not found'; end if;
 if v.result<>'pending' and nullif(btrim(p_reason),'') is null then raise exception using errcode='22023',message='A reason is required to override a reviewed result'; end if;
 update public.weekly_task_assignments set result=p_result,result_note=p_note,reviewed_by=auth.uid(),
 override_reason=case when v.result='pending' then null else btrim(p_reason) end where id=p_assignment_id;
 if p_result='completed' then
  select house_cred_reward into v_points from public.task_catalog where id=v.task_id;
  if v_points>0 then
   insert into public.house_cred_ledger(season_id,housemate_user_id,source_type,source_id,points)
   values(v.season_id,v.housemate_user_id,'task_result',v.id,v_points) on conflict(source_type,source_id) do nothing;
  end if;
 end if;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,subject_id,payload)
 values(v.season_id,v.week_number,'stage05_task_result_review','admin_only',auth.uid(),v.housemate_user_id,
 jsonb_build_object('assignment_id',v.id,'result',p_result,'override_reason',p_reason,'note',p_note));
end $$;
revoke all on function public.stage05_review_task(uuid,text,text,text) from public,anon;
grant execute on function public.stage05_review_task(uuid,text,text,text) to authenticated;

-- Scheduler evaluates each season's own WAT schedule; games/tasks have independent slots.
create or replace function public.stage05_scheduler_tick()
returns integer language plpgsql security definer set search_path=''
as $$
declare s record; w record; v_now_wat timestamp; v_monday date; v_slot text; v_time text; v_release timestamptz; v_game uuid; v_id uuid; v_count integer:=0; v_task_day date;
begin
 if current_user not in ('postgres','supabase_admin') and current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Scheduler service context required'; end if;
 for s in select * from public.seasons where phase='live' and not is_paused loop
  for w in select * from public.season_weeks where season_id=s.id and completed_at is null loop
   v_monday:=(w.opened_at at time zone 'Africa/Lagos')::date - (extract(isodow from w.opened_at at time zone 'Africa/Lagos')::integer-1);
   foreach v_slot in array array['hoh','wager','wednesday_task','thursday_task'] loop
    v_time:=coalesce(s.schedule_wat->>(case v_slot when 'hoh' then 'hoh_game' when 'wager' then 'wager' when 'wednesday_task' then 'wednesday_task' else 'thursday_task' end),'17:30');
    if v_time !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then continue; end if;
    v_task_day:=v_monday + case v_slot when 'hoh' then 0 when 'wager' then 1 when 'wednesday_task' then 2 else 3 end;
    v_release:=(v_task_day::text||' '||v_time)::timestamp at time zone 'Africa/Lagos';
    if now()<v_release then continue; end if;
    insert into public.stage05_scheduler_runs(season_id,week_number,slot) values(s.id,w.week_number,v_slot)
    on conflict do nothing;
    if not found then continue; end if;
    if v_slot in ('hoh','wager') then
      select p.game_id into v_game from public.season_game_pool p join public.game_catalog g on g.id=p.game_id
      where p.season_id=s.id and p.pool_status='available' and g.enabled order by random() limit 1 for update of p skip locked;
      if v_game is null then
       insert into public.house_events(season_id,week_number,event_type,visibility,payload)
       values(s.id,w.week_number,'stage05_game_pool_empty','admin_only',jsonb_build_object('slot',v_slot,'action_required','admin_choose_oldest_used_reuse'));
      else
       insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at)
       values(s.id,w.week_number,v_slot,v_game,'open',v_release,v_release+interval '15 minutes')
       on conflict(season_id,week_number,session_type) do nothing;
      end if;
    else
      perform public.stage05_release_tasks_for_day(s.id,w.week_number,v_task_day);
    end if;
    v_count:=v_count+1;
   end loop;
  end loop;
 end loop;
 return v_count;
end $$;
revoke all on function public.stage05_scheduler_tick() from public,anon,authenticated;
grant execute on function public.stage05_scheduler_tick() to service_role;

create or replace function public.stage05_release_tasks_for_day(p_season_id uuid,p_week_number smallint,p_release_day date)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_count integer:=0; h record; t uuid; v_deadline timestamptz; v_time text;
begin
 if current_user not in ('postgres','supabase_admin') and current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Scheduler service context required'; end if;
 select coalesce(schedule_wat->>'thursday_task_deadline','23:59') into v_time from public.seasons where id=p_season_id;
 if extract(isodow from p_release_day)=3 then select coalesce(schedule_wat->>'wednesday_task_deadline','23:59') into v_time from public.seasons where id=p_season_id; end if;
 if v_time !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception using errcode='22023',message='Task deadline must be a valid WAT time'; end if;
 v_deadline:=(p_release_day::text||' '||v_time)::timestamp at time zone 'Africa/Lagos';
 for h in select user_id from public.housemates where season_id=p_season_id and status='active' loop
  select id into t from public.task_catalog where enabled and house_bubble_safe order by random() limit 1;
  if t is null then raise exception using errcode='22023',message='No approved bubble-safe tasks are enabled'; end if;
  insert into public.weekly_task_assignments(season_id,week_number,housemate_user_id,task_id,release_day,assignment,deadline_at)
  values(p_season_id,p_week_number,h.user_id,t,p_release_day,jsonb_build_object('task_id',t),v_deadline)
  on conflict(season_id,week_number,release_day,housemate_user_id) do nothing;
  if found then v_count:=v_count+1; end if;
 end loop;
 return v_count;
end $$;
revoke all on function public.stage05_release_tasks_for_day(uuid,smallint,date) from public,anon,authenticated;
grant execute on function public.stage05_release_tasks_for_day(uuid,smallint,date) to service_role;

-- One minute tick; per-season release timestamps remain editable in schedule_wat.
select cron.schedule('gist-house-stage05-scheduler','* * * * *','select public.stage05_scheduler_tick();');

commit;