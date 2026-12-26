begin;

-- A stable client action key makes a retried Speed Tap request return the
-- original server-recorded action instead of recording another tap.
alter table public.game_actions
  add column if not exists client_action_id uuid;

create unique index if not exists game_actions_attempt_client_action_uidx
  on public.game_actions(attempt_id, client_action_id)
  where client_action_id is not null;

create or replace function public.stage05_start_attempt(p_session_id uuid,p_user_id uuid)
returns public.game_attempts
language plpgsql
security definer
set search_path=''
as $$
declare
  v public.game_sessions;
  v_game public.game_catalog;
  v_housemate uuid;
  v_attempt public.game_attempts;
  v_allowed boolean:=true;
  v_duration integer;
begin
  if current_setting('request.jwt.claim.role',true)<>'service_role' then
    raise exception using errcode='42501',message='Service role required';
  end if;

  select * into v from public.game_sessions where id=p_session_id for update;
  if not found then raise exception using errcode='P0002',message='Game session not found'; end if;

  select id into v_housemate
  from public.housemates
  where season_id=v.season_id and user_id=p_user_id and status='active';
  if v_housemate is null then
    raise exception using errcode='42501',message='Only active housemates may play';
  end if;

  -- A retry returns the original attempt, even if the session has since closed.
  select * into v_attempt
  from public.game_attempts
  where session_id=p_session_id and user_id=p_user_id;
  if found then return v_attempt; end if;

  select * into v_game from public.game_catalog where id=v.game_id;
  v_duration:=coalesce(nullif(v_game.public_config->>'duration_seconds','')::integer,240);

  if v.session_type='hoh_tiebreaker' then
    select exists(
      select 1 from jsonb_array_elements_text(coalesce(v.challenge_payload->'tied_users','[]'::jsonb)) x
      where x.value=p_user_id::text
    ) into v_allowed;
  elsif v.session_type='wager_tiebreaker' then
    select exists(
      select 1 from jsonb_array_elements_text(
        coalesce(v.challenge_payload->'top_tied_users','[]'::jsonb) ||
        coalesce(v.challenge_payload->'bottom_tied_users','[]'::jsonb)
      ) x where x.value=p_user_id::text
    ) into v_allowed;
  elsif v.session_type='wager' then
    select exists(
      select 1 from public.wager_entries
      where session_id=p_session_id and user_id=p_user_id and choice='entered'
    ) into v_allowed;
  end if;
  if not v_allowed then
    raise exception using errcode='42501',message='This housemate is not eligible for this game session';
  end if;

  if v.status not in ('open','scoring') or now()<v.opens_at or now()>=v.closes_at then
    raise exception using errcode='22023',message='Game session is outside its server time window';
  end if;

  insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at)
  values(p_session_id,v.season_id,p_user_id,now(),least(now()+make_interval(secs=>v_duration),v.closes_at))
  on conflict(session_id,user_id) do nothing
  returning * into v_attempt;

  if v_attempt.id is null then
    select * into v_attempt from public.game_attempts
    where session_id=p_session_id and user_id=p_user_id;
    if not found then raise exception using errcode='40001',message='Could not create or recover game attempt'; end if;
    return v_attempt;
  end if;

  update public.season_game_pool
  set pool_status='used',
      first_started_at=coalesce(first_started_at,now()),
      last_mode=case when v.session_type like 'hoh%' then 'hoh' else 'wager' end
  where season_id=v.season_id and game_id=v.game_id and pool_status='available';

  update public.game_sessions
  set status='scoring',started_at=coalesce(started_at,now())
  where id=p_session_id;

  return v_attempt;
end
$$;

create or replace function public.stage05_submit_attempt(
  p_attempt_id uuid,p_answers jsonb,p_server_score integer,p_elapsed_ms integer
)
returns public.game_attempts
language plpgsql
security definer
set search_path=''
as $$
declare v public.game_attempts;
begin
  if current_setting('request.jwt.claim.role',true)<>'service_role' then
    raise exception using errcode='42501',message='Service role required';
  end if;
  if jsonb_typeof(p_answers)<>'object' or octet_length(p_answers::text)>16384 then
    raise exception using errcode='22023',message='Invalid or oversized answers';
  end if;

  select * into v from public.game_attempts where id=p_attempt_id for update;
  if not found then raise exception using errcode='P0002',message='Attempt not found'; end if;

  -- Same answer payload returns the stored score. Different answers cannot replace it.
  if v.status='submitted' then
    if v.answer_payload=p_answers then return v; end if;
    raise exception using errcode='23505',message='This attempt has already been submitted';
  end if;
  if v.status='invalid' then return v; end if;
  if v.status<>'started' then
    raise exception using errcode='22023',message='Attempt is not submit-ready';
  end if;

  if now()>v.deadline_at then
    update public.game_attempts set status='invalid',submitted_at=now()
    where id=p_attempt_id returning * into v;
    return v;
  end if;

  update public.game_attempts
  set answer_payload=p_answers,
      server_score=greatest(0,least(coalesce(p_server_score,0),100000)),
      elapsed_ms=greatest(0,least(coalesce(p_elapsed_ms,0),240000)),
      submitted_at=now(),
      status='submitted'
  where id=p_attempt_id returning * into v;
  return v;
end
$$;

drop function if exists public.stage05_record_game_action(uuid,uuid);

create function public.stage05_record_game_action(
  p_attempt_id uuid,p_user_id uuid,p_client_action_id uuid
)
returns public.game_actions
language plpgsql
security definer
set search_path=''
as $$
declare
  a public.game_attempts;
  s public.game_sessions;
  g public.game_catalog;
  v_elapsed integer;
  v_index integer;
  v_latency integer;
  v_action public.game_actions;
begin
  if current_setting('request.jwt.claim.role',true)<>'service_role' then
    raise exception using errcode='42501',message='Service role required';
  end if;
  if p_client_action_id is null then
    raise exception using errcode='22023',message='A client action ID is required for safe retries';
  end if;

  select * into a from public.game_attempts where id=p_attempt_id for update;
  if not found or a.user_id<>p_user_id then
    raise exception using errcode='42501',message='Active game attempt not found';
  end if;

  select * into v_action
  from public.game_actions
  where attempt_id=a.id and client_action_id=p_client_action_id;
  if found then return v_action; end if;

  if a.status<>'started' then
    raise exception using errcode='42501',message='Active game attempt not found';
  end if;
  if now()>a.deadline_at then
    raise exception using errcode='22023',message='Game attempt deadline has passed';
  end if;

  select * into s from public.game_sessions where id=a.session_id;
  select * into g from public.game_catalog where id=s.game_id;
  if g.engine_key<>'speed-tap' then
    raise exception using errcode='22023',message='This game does not accept tap actions';
  end if;

  v_elapsed:=greatest(0,floor(extract(epoch from (clock_timestamp()-a.started_at))*1000)::integer);
  v_index:=floor(v_elapsed/5000.0)::integer+1;
  v_latency:=v_elapsed-((v_index-1)*5000);
  if v_index>6 then
    raise exception using errcode='22023',message='The speed-tap signal sequence has ended';
  end if;

  insert into public.game_actions(attempt_id,session_id,user_id,signal_index,latency_ms,client_action_id)
  values(a.id,a.session_id,a.user_id,v_index,v_latency,p_client_action_id)
  on conflict(attempt_id,client_action_id) where client_action_id is not null
  do nothing returning * into v_action;

  if v_action.id is null then
    select * into v_action from public.game_actions
    where attempt_id=a.id and client_action_id=p_client_action_id;
  end if;
  return v_action;
exception when unique_violation then
  raise exception using errcode='23505',message='Only one tap is allowed per signal';
end
$$;

create or replace function public.stage05_enter_wager(p_session_id uuid,p_choice text)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare v public.game_sessions; v_active boolean; v_existing text;
begin
  if auth.uid() is null or p_choice not in ('entered','skipped') then
    raise exception using errcode='42501',message='Authenticated housemate and valid choice required';
  end if;
  select * into v from public.game_sessions where id=p_session_id and session_type='wager' for update;
  if not found then raise exception using errcode='22023',message='Wager session not found'; end if;

  select choice into v_existing from public.wager_entries
  where session_id=p_session_id and user_id=auth.uid();
  if found then
    if v_existing=p_choice then return; end if;
    raise exception using errcode='23505',message='Wager choice is already recorded';
  end if;

  if v.status not in ('open','scheduled','scoring') or now()>=v.closes_at then
    raise exception using errcode='22023',message='Wager entry is closed';
  end if;
  select exists(
    select 1 from public.housemates
    where season_id=v.season_id and user_id=auth.uid() and status='active'
  ) into v_active;
  if not v_active then raise exception using errcode='42501',message='Active housemates only'; end if;

  insert into public.wager_entries(session_id,user_id,choice)
  values(p_session_id,auth.uid(),p_choice)
  on conflict(session_id,user_id) do nothing;
  if not found then
    select choice into v_existing from public.wager_entries
    where session_id=p_session_id and user_id=auth.uid();
    if v_existing is distinct from p_choice then
      raise exception using errcode='23505',message='Wager choice is already recorded';
    end if;
  end if;
end
$$;

create or replace function public.stage05_submit_task(p_assignment_id uuid,p_submission jsonb)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare v public.weekly_task_assignments;
begin
  select * into v from public.weekly_task_assignments where id=p_assignment_id for update;
  if not found or v.housemate_user_id<>auth.uid() then
    raise exception using errcode='42501',message='Task assignment not found';
  end if;
  if v.submitted_at is not null then
    if v.submission=p_submission then return; end if;
    raise exception using errcode='23505',message='Task has already been submitted';
  end if;
  if v.result<>'pending' then
    raise exception using errcode='23505',message='Task has already been reviewed';
  end if;
  if now()>v.deadline_at then
    raise exception using errcode='22023',message='Task deadline has passed';
  end if;
  if jsonb_typeof(p_submission)<>'object' or octet_length(p_submission::text)>8000 then
    raise exception using errcode='22023',message='Invalid task submission';
  end if;
  update public.weekly_task_assignments
  set submission=p_submission,submitted_at=now()
  where id=p_assignment_id;
end
$$;

create or replace function public.stage05_review_task(
  p_assignment_id uuid,p_result text,p_note text,p_reason text default null
)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare
  v public.weekly_task_assignments;
  v_points integer;
  v_old_award integer;
begin
  if not coalesce(public.is_admin(),false) then
    raise exception using errcode='42501',message='Admin only';
  end if;
  if p_result not in ('completed','missed','rejected') then
    raise exception using errcode='22023',message='Invalid task result';
  end if;
  select * into v from public.weekly_task_assignments where id=p_assignment_id for update;
  if not found then raise exception using errcode='P0002',message='Task assignment not found'; end if;

  if v.result=p_result
     and coalesce(v.result_note,'')=coalesce(p_note,'')
     and coalesce(v.override_reason,'')=coalesce(nullif(btrim(p_reason),''),'') then
    return;
  end if;
  if v.result<>'pending' and nullif(btrim(p_reason),'') is null then
    raise exception using errcode='22023',message='A reason is required to override a reviewed result';
  end if;

  select house_cred_reward into v_points from public.task_catalog where id=v.task_id;
  select coalesce(sum(points),0) into v_old_award
  from public.house_cred_ledger where source_id=v.id;

  if v.result='completed' and p_result<>'completed' and v_old_award>0 then
    insert into public.house_cred_ledger(season_id,housemate_user_id,source_type,source_id,points)
    values(v.season_id,v.housemate_user_id,'task_result_adjustment',v.id,-v_old_award);
  elsif v.result<>'completed' and p_result='completed' and v_points>0 then
    insert into public.house_cred_ledger(season_id,housemate_user_id,source_type,source_id,points)
    values(v.season_id,v.housemate_user_id,'task_result',v.id,v_points);
  end if;

  update public.weekly_task_assignments
  set result=p_result,result_note=p_note,reviewed_by=auth.uid(),
      override_reason=case when v.result='pending' then null else btrim(p_reason) end
  where id=p_assignment_id;

  insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,subject_id,payload)
  values(v.season_id,v.week_number,'stage05_task_result_review','admin_only',auth.uid(),v.housemate_user_id,
    jsonb_build_object('assignment_id',v.id,'previous_result',v.result,'result',p_result,
      'override_reason',p_reason,'note',p_note));
end
$$;

create or replace function public.stage05_choose_wager_perk(
  p_session_id uuid,p_perk_type text,p_perk_value text
)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare v public.wager_results;
begin
  select * into v from public.wager_results
  where session_id=p_session_id and winner_user_id=auth.uid()
  for update;
  if not found then
    raise exception using errcode='42501',message='Only the wager winner may choose a perk';
  end if;
  if p_perk_type not in ('cosmetic','chore_swap','chore_role') or nullif(btrim(p_perk_value),'') is null then
    raise exception using errcode='22023',message='Invalid perk';
  end if;
  if p_perk_type='chore_role' and p_perk_value not in ('cleaner','shopper','waste manager') then
    raise exception using errcode='22023',message='Choose cleaner, shopper or waste manager';
  end if;
  if v.winner_perk_type is not null then
    if v.winner_perk_type=p_perk_type and v.winner_perk_value=btrim(p_perk_value) then return; end if;
    raise exception using errcode='23505',message='A different perk has already been chosen';
  end if;
  update public.wager_results
  set winner_perk_type=p_perk_type,winner_perk_value=btrim(p_perk_value)
  where session_id=p_session_id and winner_user_id=auth.uid() and winner_perk_type is null;
end
$$;

create or replace function public.stage05_resolve_hoh_tie(
  p_session_id uuid,p_winner_user_id uuid,p_reason text
)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare v public.game_sessions; v_tied uuid[];
begin
  if not coalesce(public.is_admin(),false) then
    raise exception using errcode='42501',message='Admin only';
  end if;
  if nullif(btrim(p_reason),'') is null then
    raise exception using errcode='22023',message='A reason is required';
  end if;
  select * into v from public.game_sessions where id=p_session_id for update;
  if not found or v.session_type<>'hoh_tiebreaker' then
    raise exception using errcode='22023',message='Not an HOH tiebreaker';
  end if;
  if v.status='completed' then
    if v.result->>'winner_user_id'=p_winner_user_id::text
       and v.result->>'admin_reason'=btrim(p_reason) then return; end if;
    raise exception using errcode='23505',message='The HOH tiebreaker has already been resolved';
  end if;
  if v.status<>'tiebreaker_pending' or now()<v.closes_at then
    raise exception using errcode='22023',message='The 60-second HOH tiebreaker must end tied before admin resolution';
  end if;
  select array(
    select jsonb_array_elements_text(
      coalesce(v.challenge_payload->'remaining_tied_users',v.challenge_payload->'tied_users','[]'::jsonb)
    )::uuid
  ) into v_tied;
  if not p_winner_user_id=any(coalesce(v_tied,'{}'::uuid[])) then
    raise exception using errcode='22023',message='Winner must be one of the housemates still tied after the tiebreaker';
  end if;

  update public.weekly_state
  set hoh_user_id=p_winner_user_id,
      immunity_winner_user_id=case when public.stage05_is_immunity_week(v.season_id,v.week_number) then p_winner_user_id else null end,
      updated_at=now()
  where season_id=v.season_id and week_number=v.week_number;

  insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,subject_id,payload)
  values(v.season_id,v.week_number,'stage05_hoh_tiebreaker_admin_decision','admin_only',
    auth.uid(),p_winner_user_id,jsonb_build_object('tied_users',v_tied,'reason',btrim(p_reason)));

  update public.game_sessions
  set status='completed',completed_at=now(),
      result=jsonb_build_object('winner_user_id',p_winner_user_id,'tie_resolved_by_admin',true,'admin_reason',btrim(p_reason))
  where id=p_session_id;
  if v.backup_for is not null then
    update public.game_sessions
    set status='completed',completed_at=now(),
        result=jsonb_build_object('winner_user_id',p_winner_user_id,'tie_resolved_by_admin',true,'admin_reason',btrim(p_reason))
    where id=v.backup_for;
  end if;
end
$$;

create or replace function public.stage05_resolve_wager_tie(
  p_session_id uuid,p_winner_user_id uuid,p_loser_user_id uuid,p_reason text
)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare v public.game_sessions; v_top uuid[]; v_bottom uuid[]; v_original uuid; v_winner uuid; v_loser uuid; r public.wager_results;
begin
  if not coalesce(public.is_admin(),false) then
    raise exception using errcode='42501',message='Admin only';
  end if;
  if nullif(btrim(p_reason),'') is null then
    raise exception using errcode='22023',message='A reason is required';
  end if;
  select * into v from public.game_sessions where id=p_session_id for update;
  if not found or v.session_type<>'wager_tiebreaker' then
    raise exception using errcode='22023',message='Not a wager tiebreaker';
  end if;
  v_original:=v.backup_for;
  if v.status='completed' then
    select * into r from public.wager_results where session_id=v_original;
    if found and r.winner_user_id=p_winner_user_id and r.loser_user_id=p_loser_user_id
       and r.decided_reason=btrim(p_reason) then return; end if;
    raise exception using errcode='23505',message='The wager tiebreaker has already been resolved';
  end if;
  if v.status<>'tiebreaker_pending' or now()<v.closes_at then
    raise exception using errcode='22023',message='The 60-second wager tiebreaker must end tied before admin resolution';
  end if;

  select array(
    select jsonb_array_elements_text(
      coalesce(v.challenge_payload->'remaining_top_tied_users',v.challenge_payload->'top_tied_users','[]'::jsonb)
    )::uuid
  ),array(
    select jsonb_array_elements_text(
      coalesce(v.challenge_payload->'remaining_bottom_tied_users',v.challenge_payload->'bottom_tied_users','[]'::jsonb)
    )::uuid
  ) into v_top,v_bottom;

  if cardinality(v_top)>1 then
    if p_winner_user_id is null or not p_winner_user_id=any(v_top) then
      raise exception using errcode='22023',message='Choose the winner only from housemates still tied for top score';
    end if;
    v_winner:=p_winner_user_id;
  else v_winner:=v_top[1]; end if;

  if cardinality(v_bottom)>1 then
    if p_loser_user_id is null or not p_loser_user_id=any(v_bottom) then
      raise exception using errcode='22023',message='Choose the loser only from housemates still tied for bottom score';
    end if;
    v_loser:=p_loser_user_id;
  else v_loser:=v_bottom[1]; end if;

  if v_winner is null or v_loser is null or v_winner=v_loser then
    raise exception using errcode='22023',message='Winner and loser must be different housemates';
  end if;

  insert into public.wager_results(
    session_id,entrants_snapshot,winner_user_id,loser_user_id,outcome,
    loser_extra_chore,decided_by,decided_reason
  )
  values(v_original,coalesce(v.challenge_payload->'entrants_snapshot','[]'::jsonb),
    v_winner,v_loser,'admin_tiebreak',true,auth.uid(),btrim(p_reason))
  on conflict(session_id) do update
  set winner_user_id=excluded.winner_user_id,loser_user_id=excluded.loser_user_id,
      outcome='admin_tiebreak',loser_extra_chore=true,decided_by=auth.uid(),
      decided_reason=btrim(p_reason);

  insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,payload)
  values(v.season_id,v.week_number,'stage05_wager_tiebreaker_admin_decision','admin_only',
    auth.uid(),jsonb_build_object('winner_user_id',v_winner,'loser_user_id',v_loser,'reason',btrim(p_reason)));

  update public.game_sessions set status='completed',completed_at=now() where id=p_session_id;
  update public.game_sessions set status='completed',completed_at=now() where id=v_original;
end
$$;

create or replace function public.stage05_admin_reuse_oldest_game(
  p_season_id uuid,p_week_number smallint,p_slot text,p_game_id uuid
)
returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare v_oldest uuid; v_variant smallint; v_id uuid;
begin
  if not coalesce(public.is_admin(),false) then
    raise exception using errcode='42501',message='Admin only';
  end if;
  if p_slot not in ('hoh','wager') then
    raise exception using errcode='22023',message='Invalid game slot';
  end if;

  select id into v_id
  from public.game_sessions
  where season_id=p_season_id and week_number=p_week_number
    and session_type=p_slot and game_id=p_game_id
    and result->>'admin_reuse'='true'
  order by session_variant desc limit 1;
  if v_id is not null then return v_id; end if;

  select p.game_id into v_oldest
  from public.season_game_pool p
  join public.game_catalog g on g.id=p.game_id
  where p.season_id=p_season_id and p.pool_status='used' and g.enabled
  order by p.first_started_at asc limit 1;
  if v_oldest is null or v_oldest<>p_game_id then
    raise exception using errcode='22023',message='Admin may only explicitly reuse the oldest-used enabled game';
  end if;

  select coalesce(max(session_variant),0)+1 into v_variant
  from public.game_sessions
  where season_id=p_season_id and week_number=p_week_number and session_type=p_slot;

  insert into public.game_sessions(
    season_id,week_number,session_type,game_id,status,opens_at,closes_at,session_variant,result
  )
  values(p_season_id,p_week_number,p_slot,p_game_id,'open',now(),now()+interval '15 minutes',
    v_variant,jsonb_build_object('admin_reuse',true))
  returning id into v_id;

  insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,payload)
  values(p_season_id,p_week_number,'stage05_admin_reused_oldest_game','admin_only',auth.uid(),
    jsonb_build_object('game_id',p_game_id,'session_id',v_id,'warning_acknowledged',true));
  return v_id;
end
$$;

commit;
