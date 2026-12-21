begin;

-- The tiebreaker only admits the originally tied housemates.
create or replace function public.stage05_start_attempt(p_session_id uuid,p_user_id uuid)
returns public.game_attempts language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_housemate uuid; v_attempt public.game_attempts; v_allowed boolean:=true;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.status not in ('open','scoring') then raise exception using errcode='22023',message='Game session is not open'; end if;
 if now()<v.opens_at or now()>=v.closes_at then raise exception using errcode='22023',message='Game session is outside its server time window'; end if;
 select id into v_housemate from public.housemates where season_id=v.season_id and user_id=p_user_id and status='active';
 if v_housemate is null then raise exception using errcode='42501',message='Only active housemates may play'; end if;
 if v.session_type='hoh_tiebreaker' then
   select exists(select 1 from jsonb_array_elements_text(coalesce(v.challenge_payload->'tied_users','[]'::jsonb)) x where x.value=p_user_id::text) into v_allowed;
 elsif v.session_type='wager_tiebreaker' then
   select exists(
    select 1 from jsonb_array_elements_text(coalesce(v.challenge_payload->'top_tied_users','[]'::jsonb)||coalesce(v.challenge_payload->'bottom_tied_users','[]'::jsonb)) x
    where x.value=p_user_id::text
   ) into v_allowed;
 elsif v.session_type='wager' then
   select exists(select 1 from public.wager_entries where session_id=p_session_id and user_id=p_user_id and choice='entered') into v_allowed;
 end if;
 if not v_allowed then raise exception using errcode='42501',message='This housemate is not eligible for this game session'; end if;
 insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at)
 values(p_session_id,v.season_id,p_user_id,now(),least(now()+interval '4 minutes',v.closes_at))
 on conflict(session_id,user_id) do nothing returning * into v_attempt;
 if v_attempt.id is null then raise exception using errcode='23505',message='Only one attempt is allowed per housemate'; end if;
 update public.season_game_pool set pool_status='used',first_started_at=coalesce(first_started_at,now()),last_mode=case when v.session_type like 'hoh%' then 'hoh' else 'wager' end
 where season_id=v.season_id and game_id=v.game_id and pool_status='available';
 update public.game_sessions set status='scoring',started_at=coalesce(started_at,now()) where id=p_session_id;
 return v_attempt;
end $$;

-- Permit append-only House Cred reversals when an admin changes a previously awarded result.
alter table public.house_cred_ledger drop constraint if exists house_cred_ledger_points_check;
alter table public.house_cred_ledger add constraint house_cred_ledger_points_nonzero check(points<>0);
alter table public.house_cred_ledger drop constraint if exists house_cred_ledger_source_type_check;
alter table public.house_cred_ledger add constraint house_cred_ledger_source_type_check check(source_type in ('task_result','task_result_adjustment'));
alter table public.house_cred_ledger drop constraint if exists house_cred_ledger_source_type_source_id_key;

create or replace function public.stage05_review_task(p_assignment_id uuid,p_result text,p_note text,p_reason text default null)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.weekly_task_assignments; v_points integer; v_old_award integer;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_result not in ('completed','missed','rejected') then raise exception using errcode='22023',message='Invalid task result'; end if;
 select * into v from public.weekly_task_assignments where id=p_assignment_id for update;
 if not found then raise exception using errcode='P0002',message='Task assignment not found'; end if;
 if v.result<>'pending' and nullif(btrim(p_reason),'') is null then raise exception using errcode='22023',message='A reason is required to override a reviewed result'; end if;
 select house_cred_reward into v_points from public.task_catalog where id=v.task_id;
 select coalesce(sum(points),0) into v_old_award from public.house_cred_ledger where source_id=v.id;
 if v.result='completed' and p_result<>'completed' and v_old_award>0 then
   insert into public.house_cred_ledger(season_id,housemate_user_id,source_type,source_id,points)
   values(v.season_id,v.housemate_user_id,'task_result_adjustment',v.id,-v_old_award);
 elsif v.result<>'completed' and p_result='completed' and v_points>0 then
   insert into public.house_cred_ledger(season_id,housemate_user_id,source_type,source_id,points)
   values(v.season_id,v.housemate_user_id,'task_result',v.id,v_points);
 end if;
 update public.weekly_task_assignments set result=p_result,result_note=p_note,reviewed_by=auth.uid(),
 override_reason=case when v.result='pending' then null else btrim(p_reason) end where id=p_assignment_id;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,subject_id,payload)
 values(v.season_id,v.week_number,'stage05_task_result_review','admin_only',auth.uid(),v.housemate_user_id,
 jsonb_build_object('assignment_id',v.id,'previous_result',v.result,'result',p_result,'override_reason',p_reason,'note',p_note));
end $$;

create or replace function public.stage05_resolve_wager_tie(p_session_id uuid,p_winner_user_id uuid,p_loser_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_snapshot jsonb; v_original uuid; v_top_ids uuid[]; v_bottom_ids uuid[];
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_winner_user_id=p_loser_user_id or nullif(btrim(p_reason),'') is null then raise exception using errcode='22023',message='Choose different tied housemates and provide a reason'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.session_type<>'wager_tiebreaker' then raise exception using errcode='22023',message='Not a wager tiebreaker'; end if;
 select array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'top_tied_users','[]'::jsonb))::uuid),
        array(select jsonb_array_elements_text(coalesce(v.challenge_payload->'bottom_tied_users','[]'::jsonb))::uuid)
 into v_top_ids,v_bottom_ids;
 if not p_winner_user_id=any(coalesce(v_top_ids,'{}'::uuid[])) then raise exception using errcode='22023',message='Winner must be one of the tied top scorers'; end if;
 if not p_loser_user_id=any(coalesce(v_bottom_ids,'{}'::uuid[])) then raise exception using errcode='22023',message='Loser must be one of the tied bottom scorers'; end if;
 v_original:=v.backup_for; v_snapshot:=coalesce(v.challenge_payload->'entrants_snapshot','[]'::jsonb);
 insert into public.wager_results(session_id,entrants_snapshot,winner_user_id,loser_user_id,outcome,loser_extra_chore,decided_by,decided_reason)
 values(v_original,v_snapshot,p_winner_user_id,p_loser_user_id,'admin_tiebreak',true,auth.uid(),btrim(p_reason))
 on conflict(session_id) do update set winner_user_id=excluded.winner_user_id,loser_user_id=excluded.loser_user_id,outcome='admin_tiebreak',loser_extra_chore=true,decided_by=auth.uid(),decided_reason=btrim(p_reason);
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,payload)
 values(v.season_id,v.week_number,'stage05_wager_tiebreaker_admin_decision','admin_only',auth.uid(),jsonb_build_object('winner_user_id',p_winner_user_id,'loser_user_id',p_loser_user_id,'reason',btrim(p_reason)));
 update public.game_sessions set status='completed',completed_at=now() where id=p_session_id;
end $$;

-- Bubble-safe content cannot be published with explicit outside-contact instructions.
create or replace function private.stage05_validate_task_content()
returns trigger language plpgsql set search_path=''
as $$
begin
 if not new.house_bubble_safe then raise exception using errcode='23514',message='Stage 5 tasks must respect the house bubble'; end if;
 if (coalesce(new.title,'')||' '||coalesce(new.instructions,'')) ~* '(contact|call|message|dm|meet|visit).{0,50}(outside|family|friend|person outside|social media)' then
   raise exception using errcode='23514',message='Task instructions cannot ask housemates to contact or meet people outside the house';
 end if;
 return new;
end $$;
drop trigger if exists stage05_task_bubble_guard on public.task_catalog;
create trigger stage05_task_bubble_guard before insert or update of title,instructions,house_bubble_safe on public.task_catalog
for each row execute function private.stage05_validate_task_content();
revoke all on function private.stage05_validate_task_content() from public,anon,authenticated;

-- Correct the seeded water task wording so it does not invite external contact.
update public.task_catalog set instructions='Check the shared water area and report its level to the housemates.' where slug='water-check';

commit;