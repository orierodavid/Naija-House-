begin;

-- Support multiple technical backup attempts while preserving one scheduled primary session.
alter table public.game_sessions add column if not exists session_variant smallint not null default 0 check(session_variant>=0);
alter table public.game_sessions drop constraint if exists game_sessions_season_id_week_number_session_type_key;
create unique index if not exists game_sessions_variant_unique on public.game_sessions(season_id,week_number,session_type,session_variant);

create or replace function public.stage05_mark_absentees(p_session_id uuid)
returns integer language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_count integer;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or now()<v.closes_at then raise exception using errcode='22023',message='Session has not closed'; end if;
 if v.session_type='wager' then
  insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at,server_score,status,submitted_at)
  select v.id,v.season_id,e.user_id,v.closes_at,v.closes_at,0,'absent',v.closes_at
  from public.wager_entries e where e.session_id=v.id and e.choice='entered'
  on conflict(session_id,user_id) do nothing;
 elsif v.session_type='hoh_tiebreaker' then
  insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at,server_score,status,submitted_at)
  select v.id,v.season_id,(x.value)::uuid,v.closes_at,v.closes_at,0,'absent',v.closes_at
  from jsonb_array_elements_text(coalesce(v.challenge_payload->'tied_users','[]'::jsonb)) x(value)
  on conflict(session_id,user_id) do nothing;
 elsif v.session_type='wager_tiebreaker' then
  insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at,server_score,status,submitted_at)
  select v.id,v.season_id,u.user_id,v.closes_at,v.closes_at,0,'absent',v.closes_at
  from (
    select distinct (x.value)::uuid as user_id
    from jsonb_array_elements_text(coalesce(v.challenge_payload->'top_tied_users','[]'::jsonb)||coalesce(v.challenge_payload->'bottom_tied_users','[]'::jsonb)) x(value)
  ) u on conflict(session_id,user_id) do nothing;
 else
  insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at,server_score,status,submitted_at)
  select v.id,v.season_id,h.user_id,v.closes_at,v.closes_at,0,'absent',v.closes_at
  from public.housemates h where h.season_id=v.season_id and h.status='active'
  on conflict(session_id,user_id) do nothing;
 end if;
 get diagnostics v_count=row_count;
 return v_count;
end $$;
revoke all on function public.stage05_mark_absentees(uuid) from public,anon,authenticated;
grant execute on function public.stage05_mark_absentees(uuid) to service_role;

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
 select cardinality(v_tied) into v_count;
 if v_count>1 and v.session_type='hoh' then
   insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,challenge_payload)
   values(v.season_id,v.week_number,'hoh_tiebreaker',v.game_id,'open',now(),now()+interval '60 seconds',jsonb_build_object('tied_users',v_tied))
   on conflict do nothing returning id into v_tie_id;
   if v_tie_id is null then select id into v_tie_id from public.game_sessions where season_id=v.season_id and week_number=v.week_number and session_type='hoh_tiebreaker' order by session_variant desc limit 1; end if;
   update public.game_sessions set status='tiebreaker_pending',completed_at=now(),result=jsonb_build_object('tied_users',v_tied,'tiebreaker_session_id',v_tie_id) where id=p_session_id;
   insert into public.house_events(season_id,week_number,event_type,visibility,payload)
   values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_required','admin_only',jsonb_build_object('tied_users',v_tied,'tiebreaker_session_id',v_tie_id,'alert_admin',true));
   return jsonb_build_object('status','tiebreaker_pending','tied_users',v_tied,'tiebreaker_session_id',v_tie_id);
 end if;
 if v_count>1 then
   insert into public.house_events(season_id,week_number,event_type,visibility,payload)
   values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_still_tied','admin_only',jsonb_build_object('tied_users',v_tied,'alert_admin',true));
   update public.game_sessions set status='tiebreaker_pending',completed_at=now() where id=p_session_id;
   return jsonb_build_object('status','admin_decision_required','tied_users',v_tied);
 end if;
 v_winner:=v_tied[1];
 select * into v_season from public.seasons where id=v.season_id;
 update public.weekly_state set hoh_user_id=v_winner,
 immunity_winner_user_id=case when v.week_number>v_season.season_weeks-v_season.immunity_weeks then v_winner else null end,
 updated_at=now() where season_id=v.season_id and week_number=v.week_number;
 update public.game_sessions set status='completed',completed_at=now(),result=jsonb_build_object('winner_user_id',v_winner,'score',v_top) where id=p_session_id;
 insert into public.house_events(season_id,week_number,event_type,visibility,subject_id,payload)
 values(v.season_id,v.week_number,'stage05_hoh_game_result','admin_only',v_winner,jsonb_build_object('winner_user_id',v_winner,'score',v_top));
 return jsonb_build_object('status','completed','winner_user_id',v_winner,'score',v_top);
end $$;
revoke all on function public.stage05_finalize_hoh(uuid) from public,anon,authenticated;
grant execute on function public.stage05_finalize_hoh(uuid) to service_role;

create or replace function public.stage05_release_failed_game(p_session_id uuid,p_backup_game_id uuid default null)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_new uuid; v_game uuid; v_variant smallint;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' and not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin or service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found then raise exception using errcode='P0002',message='Session not found'; end if;
 if exists(select 1 from public.game_attempts where session_id=p_session_id and status='submitted') then raise exception using errcode='22023',message='A scored session cannot return its game to the pool'; end if;
 update public.game_sessions set status='failed',completed_at=now() where id=p_session_id;
 update public.season_game_pool set pool_status='available',first_started_at=null,last_mode=null where season_id=v.season_id and game_id=v.game_id;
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
 select coalesce(max(session_variant),0)+1 into v_variant from public.game_sessions where season_id=v.season_id and week_number=v.week_number and session_type=v.session_type;
 insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,backup_for,session_variant)
 values(v.season_id,v.week_number,v.session_type,v_game,'open',now(),now()+interval '15 minutes',v.id,v_variant) returning id into v_new;
 return v_new;
end $$;
revoke all on function public.stage05_release_failed_game(uuid,uuid) from public,anon,authenticated;
grant execute on function public.stage05_release_failed_game(uuid,uuid) to service_role;

create or replace function public.stage05_admin_reuse_oldest_game(p_season_id uuid,p_week_number smallint,p_slot text,p_game_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_oldest uuid; v_variant smallint; v_id uuid; v_weeks smallint;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_slot not in ('hoh','wager') then raise exception using errcode='22023',message='Invalid game slot'; end if;
 select game_id into v_oldest from public.season_game_pool where season_id=p_season_id and pool_status='used' order by first_started_at asc limit 1;
 if v_oldest is null or v_oldest<>p_game_id then raise exception using errcode='22023',message='Admin may only explicitly reuse the oldest-used game'; end if;
 select coalesce(max(session_variant),0)+1 into v_variant from public.game_sessions where season_id=p_season_id and week_number=p_week_number and session_type=p_slot;
 insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,session_variant)
 values(p_season_id,p_week_number,p_slot,p_game_id,'open',now(),now()+interval '15 minutes',v_variant) returning id into v_id;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,payload)
 values(p_season_id,p_week_number,'stage05_admin_reused_oldest_game','admin_only',auth.uid(),jsonb_build_object('game_id',p_game_id,'session_id',v_id,'warning_acknowledged',true));
 return v_id;
end $$;
revoke all on function public.stage05_admin_reuse_oldest_game(uuid,smallint,text,uuid) from public,anon;
grant execute on function public.stage05_admin_reuse_oldest_game(uuid,smallint,text,uuid) to authenticated;

-- Scheduler automatically offers a backup when a technical failure is recorded.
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
       values(s.id,w.week_number,v_slot,v_game,'open',v_release,v_release+interval '15 minutes') on conflict do nothing;
      end if;
    else perform public.stage05_release_tasks_for_day(s.id,w.week_number,v_task_day);
    end if;
    v_count:=v_count+1;
   end loop;
  end loop;
 end loop;
 for v_session in select id,session_type from public.game_sessions where status in ('open','scoring') and closes_at<=now() loop
  if v_session.session_type in ('hoh','hoh_tiebreaker') then perform public.stage05_finalize_hoh(v_session.id);
  elsif v_session.session_type in ('wager','wager_tiebreaker') then perform public.stage05_finalize_wager(v_session.id); end if;
 end loop;
 for v_session in select id from public.game_sessions where status='failed' and backup_for is null loop
  perform public.stage05_release_failed_game(v_session.id,null);
 end loop;
 return v_count;
end $$;
revoke all on function public.stage05_scheduler_tick() from public,anon,authenticated;
grant execute on function public.stage05_scheduler_tick() to service_role;

commit;