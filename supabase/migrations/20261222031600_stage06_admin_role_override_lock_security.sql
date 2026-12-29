-- The admin override uses SELECT ... FOR UPDATE on the cook window.
-- Run it as a narrowly scoped definer so invoker UPDATE privileges are not needed.
create or replace function public.stage06_assign_role(
  p_season_id uuid,
  p_week smallint,
  p_role text,
  p_housemate_user_id uuid,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_window_status text;
begin
  if auth.uid() is null or not private.stage06_is_admin() then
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

revoke all on function public.stage06_assign_role(uuid,smallint,text,uuid,text) from public, anon;
grant execute on function public.stage06_assign_role(uuid,smallint,text,uuid,text) to authenticated;
