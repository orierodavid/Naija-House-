-- Keep cook selection authorization inside a private SECURITY DEFINER helper.
create or replace function private.stage06_choose_cook(
  p_season_id uuid,
  p_week smallint,
  p_housemate_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_window public.stage06_cook_selection_windows;
begin
  select * into v_window
  from public.stage06_cook_selection_windows
  where season_id = p_season_id and week_number = p_week
  for update;

  if not found then
    raise exception 'Cook selection window is not available yet.';
  end if;

  if v_window.hoh_user_id <> (select auth.uid()) then
    raise exception 'Only this week''s HOH may choose the cook.' using errcode = '42501';
  end if;

  if v_window.status <> 'pending' then
    return jsonb_build_object('status',v_window.status,'cook_user_id',v_window.cook_user_id);
  end if;

  if clock_timestamp() >= v_window.closes_at then
    return private.stage06_assign_random_cook(p_season_id,p_week);
  end if;

  if not exists (
    select 1 from public.housemates
    where season_id = p_season_id
      and user_id = p_housemate_user_id
      and status = 'active'
  ) then
    raise exception 'Cook must be an active housemate.';
  end if;

  if exists (
    select 1 from public.weekly_house_roles
    where season_id = p_season_id
      and week_number = p_week
      and housemate_user_id = p_housemate_user_id
      and role <> 'cook'
  ) then
    raise exception 'Selected housemate already has another role.';
  end if;

  insert into public.weekly_house_roles
    (season_id, week_number, role, housemate_user_id, assigned_by, assignment_method)
  values
    (p_season_id, p_week, 'cook', p_housemate_user_id, (select auth.uid()), 'hoh');

  update public.stage06_cook_selection_windows
  set status = 'chosen',
      cook_user_id = p_housemate_user_id,
      assigned_at = clock_timestamp()
  where id = v_window.id;

  return jsonb_build_object('status','chosen','cook_user_id',p_housemate_user_id);
end;
$$;

revoke all on function private.stage06_choose_cook(uuid,smallint,uuid) from public, anon;
grant execute on function private.stage06_choose_cook(uuid,smallint,uuid) to authenticated;

create or replace function public.stage06_hoh_choose_cook(
  p_season_id uuid,
  p_week smallint,
  p_housemate_user_id uuid
)
returns jsonb
language sql
security invoker
set search_path = ''
as $$
  select private.stage06_choose_cook(p_season_id,p_week,p_housemate_user_id);
$$;

revoke all on function public.stage06_hoh_choose_cook(uuid,smallint,uuid) from public, anon;
grant execute on function public.stage06_hoh_choose_cook(uuid,smallint,uuid) to authenticated;
