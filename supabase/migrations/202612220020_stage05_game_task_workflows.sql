begin;
-- Lock client writes to immutable participation records; authenticated users use narrow RPCs.
drop policy if exists wager_entries_self on public.wager_entries;
drop policy if exists tasks_self_submit on public.weekly_task_assignments;
revoke insert,update,delete on public.wager_entries,public.weekly_task_assignments from authenticated;
grant insert,update,delete on public.game_catalog,public.game_answer_keys,public.season_game_pool,public.task_catalog to authenticated;
grant select on public.wager_results to authenticated;

create or replace function public.stage05_enter_wager(p_session_id uuid,p_choice text)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_active boolean;
begin
 if auth.uid() is null or p_choice not in ('entered','skipped') then raise exception using errcode='42501',message='Authenticated housemate and valid choice required'; end if;
 select * into v from public.game_sessions where id=p_session_id and session_type='wager' for update;
 if not found or v.status not in ('open','scheduled') or now()>=v.closes_at then raise exception using errcode='22023',message='Wager entry is closed'; end if;
 select exists(select 1 from public.housemates where season_id=v.season_id and user_id=auth.uid() and status='active') into v_active;
 if not v_active then raise exception using errcode='42501',message='Active housemates only'; end if;
 if exists(select 1 from public.game_attempts where session_id=p_session_id) then raise exception using errcode='22023',message='Wager entries are locked once play starts'; end if;
 insert into public.wager_entries(session_id,user_id,choice) values(p_session_id,auth.uid(),p_choice)
 on conflict(session_id,user_id) do nothing;
 if not found then raise exception using errcode='23505',message='Wager choice is already recorded'; end if;
end $$;
revoke all on function public.stage05_enter_wager(uuid,text) from public,anon;
grant execute on function public.stage05_enter_wager(uuid,text) to authenticated;

create or replace function public.stage05_submit_task(p_assignment_id uuid,p_submission jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.weekly_task_assignments;
begin
 select * into v from public.weekly_task_assignments where id=p_assignment_id for update;
 if not found or v.housemate_user_id<>auth.uid() then raise exception using errcode='42501',message='Task assignment not found'; end if;
 if v.submitted_at is not null or v.result<>'pending' then raise exception using errcode='23505',message='Task has already been submitted or reviewed'; end if;
 if now()>v.deadline_at then raise exception using errcode='22023',message='Task deadline has passed'; end if;
 if jsonb_typeof(p_submission)<>'object' or octet_length(p_submission::text)>8000 then raise exception using errcode='22023',message='Invalid task submission'; end if;
 update public.weekly_task_assignments set submission=p_submission,submitted_at=now() where id=p_assignment_id;
end $$;
revoke all on function public.stage05_submit_task(uuid,jsonb) from public,anon;
grant execute on function public.stage05_submit_task(uuid,jsonb) to authenticated;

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
   insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at)
   values(v.season_id,v.week_number,'hoh_tiebreaker',v.game_id,'open',now(),now()+interval '60 seconds')
   on conflict(season_id,week_number,session_type) do update set status='open',opens_at=now(),closes_at=now()+interval '60 seconds'
   returning id into v_tie_id;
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

-- Prevent week progression while an HOH tie remains unresolved.
create or replace function public.stage05_block_week_advance_on_tie()
returns trigger language plpgsql set search_path=''
as $$
begin
 if exists(select 1 from public.game_sessions gs where gs.season_id=new.season_id and gs.week_number=new.week_number
   and gs.session_type in ('hoh','hoh_tiebreaker') and gs.status='tiebreaker_pending') then
   raise exception using errcode='23514',message='Cannot advance the week: the HOH tiebreaker must be decided by an admin first.';
 end if;
 return new;
end $$;
drop trigger if exists stage05_week_advance_tie_guard on public.season_advance_requests;
create trigger stage05_week_advance_tie_guard before insert on public.season_advance_requests
for each row execute function public.stage05_block_week_advance_on_tie();

commit;