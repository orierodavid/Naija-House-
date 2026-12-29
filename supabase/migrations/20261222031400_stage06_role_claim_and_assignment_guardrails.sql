-- Stage 6 follow-up: align wager claims with Stage 5 result states and serialize role assignment.
-- Stage 5 wager_results.outcome is constrained to no_contest, decided, or admin_tiebreak.
drop policy if exists weekly_roles_wager_insert on public.weekly_house_roles;
create policy weekly_roles_wager_insert
on public.weekly_house_roles
for insert to authenticated
with check (
  role in ('cleaner','shopper','waste_manager')
  and assignment_method = 'wager'
  and housemate_user_id = (
    select wr.winner_user_id
    from public.wager_results wr
    join public.game_sessions gs on gs.id = wr.session_id
    where gs.season_id = weekly_house_roles.season_id
      and gs.week_number = weekly_house_roles.week_number
      and gs.session_type = 'wager'
      and gs.status = 'completed'
      and wr.outcome in ('decided','admin_tiebreak')
      and wr.winner_user_id is not null
    limit 1
  )
);

create or replace function public.stage06_wager_claim_role(
  p_season_id uuid,
  p_week smallint,
  p_role text
)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_winner uuid;
begin
  if p_role not in ('cleaner','shopper','waste_manager') then
    raise exception 'Wager winner cannot claim cook.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_season_id::text || ':' || p_week::text, 0));

  select wr.winner_user_id into v_winner
  from public.wager_results wr
  join public.game_sessions gs on gs.id = wr.session_id
  where gs.season_id = p_season_id
    and gs.week_number = p_week
    and gs.session_type = 'wager'
    and gs.status = 'completed'
    and wr.outcome in ('decided','admin_tiebreak')
    and wr.winner_user_id is not null
  for update of wr;

  if v_winner is null or v_winner <> (select auth.uid()) then
    raise exception 'Only the completed wager winner may claim a role.'
      using errcode = '42501';
  end if;

  if exists (
    select 1 from public.weekly_house_roles
    where season_id = p_season_id
      and week_number = p_week
      and housemate_user_id = v_winner
  ) then
    raise exception 'You already hold a role this week.';
  end if;

  insert into public.weekly_house_roles
    (season_id, week_number, role, housemate_user_id, assignment_method)
  values
    (p_season_id, p_week, p_role, v_winner, 'wager');
end;
$$;

create or replace function public.stage06_assign_role(
  p_season_id uuid,
  p_week smallint,
  p_role text,
  p_housemate_user_id uuid,
  p_reason text default null
)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_window_status text;
begin
  if not private.stage06_is_admin() then
    raise exception 'Admin only' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null then
    raise exception 'Admin override requires a reason.';
  end if;
  if p_role not in ('cook','cleaner','shopper','waste_manager') then
    raise exception 'Invalid role.';
  end if;
  if not exists (
    select 1 from public.housemates
    where season_id = p_season_id
      and user_id = p_housemate_user_id
      and status = 'active'
  ) then
    raise exception 'Assignee must be active.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_season_id::text || ':' || p_week::text, 0));

  if exists (
    select 1 from public.weekly_house_roles
    where season_id = p_season_id
      and week_number = p_week
      and housemate_user_id = p_housemate_user_id
      and role <> p_role
  ) then
    raise exception 'A housemate cannot hold two roles in one week.';
  end if;

  if p_role = 'cook' then
    select status into v_window_status
    from public.stage06_cook_selection_windows
    where season_id = p_season_id and week_number = p_week
    for update;

    if v_window_status in ('pending','chosen','randomized') then
      raise exception 'Cook assignment is controlled by the HOH selection window and cannot be overridden.';
    end if;
  end if;

  insert into public.weekly_house_roles
    (season_id, week_number, role, housemate_user_id, assigned_by, assignment_method, reason)
  values
    (p_season_id, p_week, p_role, p_housemate_user_id, auth.uid(), 'admin', btrim(p_reason))
  on conflict (season_id, week_number, role) do update
    set housemate_user_id = excluded.housemate_user_id,
        assigned_by = excluded.assigned_by,
        assignment_method = 'admin',
        reason = excluded.reason;

  if p_role = 'cook' and v_window_status = 'failed' then
    update public.stage06_cook_selection_windows
    set status = 'chosen',
        cook_user_id = p_housemate_user_id,
        assigned_at = clock_timestamp(),
        failure_reason = null
    where season_id = p_season_id and week_number = p_week;
  end if;
end;
$$;

create or replace function public.stage06_randomize_remaining_roles(
  p_season_id uuid,
  p_week smallint
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_active integer;
  v_assigned integer;
  v_user uuid;
  v_role text;
begin
  if not private.stage06_is_admin() then
    raise exception 'Admin only' using errcode = '42501';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_season_id::text || ':' || p_week::text, 0));

  if exists (
    select 1 from public.stage06_cook_selection_windows
    where season_id = p_season_id and week_number = p_week and status = 'pending'
  ) then
    raise exception 'Wait for the HOH cook-selection window to resolve before assigning remaining roles.';
  end if;

  if not exists (
    select 1 from public.weekly_house_roles
    where season_id = p_season_id and week_number = p_week and role = 'cook'
  ) then
    raise exception 'Assign the cook before randomizing the remaining roles.';
  end if;

  select count(*) into v_active
  from public.housemates
  where season_id = p_season_id and status = 'active';

  if v_active < 4 then
    select count(*) into v_assigned
    from public.weekly_house_roles
    where season_id = p_season_id and week_number = p_week;
    return jsonb_build_object(
      'assigned', v_assigned,
      'complete', false,
      'warning', 'Fewer than four active housemates. Admin decision required.'
    );
  end if;

  foreach v_role in array array['cleaner','shopper','waste_manager'] loop
    if not exists (
      select 1 from public.weekly_house_roles
      where season_id = p_season_id and week_number = p_week and role = v_role
    ) then
      select h.user_id into v_user
      from public.housemates h
      where h.season_id = p_season_id
        and h.status = 'active'
        and not exists (
          select 1 from public.weekly_house_roles r
          where r.season_id = p_season_id
            and r.week_number = p_week
            and r.housemate_user_id = h.user_id
        )
      order by random()
      limit 1
      for update of h skip locked;

      if v_user is not null then
        insert into public.weekly_house_roles
          (season_id, week_number, role, housemate_user_id, assignment_method)
        values (p_season_id, p_week, v_role, v_user, 'random');
      end if;
    end if;
  end loop;

  select count(*) into v_assigned
  from public.weekly_house_roles
  where season_id = p_season_id and week_number = p_week;

  return jsonb_build_object(
    'assigned', v_assigned,
    'complete', v_assigned = 4,
    'warning', null
  );
end;
$$;

-- These RPCs are authenticated application endpoints; remove default PUBLIC/anon execution.
revoke all on function public.stage06_assign_role(uuid,smallint,text,uuid,text) from public, anon;
revoke all on function public.stage06_complete_chore(uuid) from public, anon;
revoke all on function public.stage06_create_cooking_session(uuid,smallint,text,integer,jsonb) from public, anon;
revoke all on function public.stage06_excuse_chore(uuid,text) from public, anon;
revoke all on function public.stage06_finalize_meal_judging(uuid) from public, anon;
revoke all on function public.stage06_generate_daily_chores(uuid,smallint,date) from public, anon;
revoke all on function public.stage06_hoh_choose_cook(uuid,smallint,uuid) from public, anon;
revoke all on function public.stage06_open_meal_judging(uuid) from public, anon;
revoke all on function public.stage06_randomize_remaining_roles(uuid,smallint) from public, anon;
revoke all on function public.stage06_record_chore_skip(uuid) from public, anon;
revoke all on function public.stage06_set_weekly_budget(uuid,smallint,numeric) from public, anon;
revoke all on function public.stage06_submit_meal_rating(uuid,smallint,smallint,smallint,smallint) from public, anon;
revoke all on function public.stage06_wager_claim_role(uuid,smallint,text) from public, anon;

grant execute on function public.stage06_assign_role(uuid,smallint,text,uuid,text) to authenticated;
grant execute on function public.stage06_complete_chore(uuid) to authenticated;
grant execute on function public.stage06_create_cooking_session(uuid,smallint,text,integer,jsonb) to authenticated;
grant execute on function public.stage06_excuse_chore(uuid,text) to authenticated;
grant execute on function public.stage06_finalize_meal_judging(uuid) to authenticated;
grant execute on function public.stage06_generate_daily_chores(uuid,smallint,date) to authenticated;
grant execute on function public.stage06_hoh_choose_cook(uuid,smallint,uuid) to authenticated;
grant execute on function public.stage06_open_meal_judging(uuid) to authenticated;
grant execute on function public.stage06_randomize_remaining_roles(uuid,smallint) to authenticated;
grant execute on function public.stage06_record_chore_skip(uuid) to authenticated;
grant execute on function public.stage06_set_weekly_budget(uuid,smallint,numeric) to authenticated;
grant execute on function public.stage06_submit_meal_rating(uuid,smallint,smallint,smallint,smallint) to authenticated;
grant execute on function public.stage06_wager_claim_role(uuid,smallint,text) to authenticated;
