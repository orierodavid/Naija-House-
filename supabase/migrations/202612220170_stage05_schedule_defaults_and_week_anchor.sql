begin;
alter table public.seasons alter column schedule_wat set default
'{"timezone":"Africa/Lagos","monday_hoh":"17:30","tuesday_wager":"17:30","wednesday":"tasks_cooking_chores","thursday":"tasks_cooking_chores","wednesday_task_release":"17:30","thursday_task_release":"17:30","wednesday_task_deadline":"23:59","thursday_task_deadline":"23:59","friday_nominations":"17:30","saturday_voting":"18:30","sunday_eviction":"18:30","timed_game_minutes":15}'::jsonb;

update public.game_catalog
set public_config=public_config||jsonb_build_object('duration_seconds',
 case when category='reaction' then 30
      when category in ('maths','observation','trivia','price','route','prioritisation') then 240
      else 180 end);

create or replace function public.stage05_release_tasks_for_day(p_season_id uuid,p_week_number smallint,p_release_day date)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_count integer:=0; h record; t uuid; v_deadline timestamptz; v_time text; v_exists boolean;
begin
 if current_user not in ('postgres','supabase_admin') and current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Scheduler service context required'; end if;
 if extract(isodow from p_release_day) not in (3,4) then raise exception using errcode='22023',message='Weekly individual tasks can only be released on Wednesday or Thursday.'; end if;
 if not exists(select 1 from public.season_weeks where season_id=p_season_id and week_number=p_week_number) then raise exception using errcode='22023',message='Season week not found'; end if;
 select coalesce(schedule_wat->>'thursday_task_deadline','23:59') into v_time from public.seasons where id=p_season_id;
 if extract(isodow from p_release_day)=3 then
  select coalesce(schedule_wat->>'wednesday_task_deadline','23:59') into v_time from public.seasons where id=p_season_id;
 end if;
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

create or replace function public.stage05_scheduler_tick()
returns integer language plpgsql security definer set search_path=''
as $$
declare s record; w record; v_slot text; v_time text; v_release timestamptz; v_game uuid; v_count integer:=0; v_task_day date; v_monday date; v_session record; v_local_date date; v_isodow integer;
begin
 if current_user not in ('postgres','supabase_admin') and current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Scheduler service context required'; end if;
 for s in select * from public.seasons where phase='live' and not is_paused loop
  for w in select * from public.season_weeks where season_id=s.id and completed_at is null loop
   v_local_date:=(w.opened_at at time zone 'Africa/Lagos')::date;
   v_isodow:=extract(isodow from v_local_date)::integer;
   v_monday:=v_local_date-(v_isodow-1)+case when v_isodow=7 then 7 else 0 end;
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
commit;