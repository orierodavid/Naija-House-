-- Do not guess a cook when fewer than four active housemates remain.
create or replace function private.stage06_assign_random_cook(
  p_season_id uuid,
  p_week smallint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_window public.stage06_cook_selection_windows;
  v_user uuid;
  v_active_count integer;
begin
  select * into v_window
  from public.stage06_cook_selection_windows
  where season_id = p_season_id and week_number = p_week
  for update;

  if not found then
    return jsonb_build_object('status','missing_window');
  end if;

  if v_window.status <> 'pending' then
    return jsonb_build_object('status',v_window.status,'cook_user_id',v_window.cook_user_id);
  end if;

  if clock_timestamp() < v_window.closes_at then
    return jsonb_build_object('status','window_open','closes_at',v_window.closes_at);
  end if;

  select count(*) into v_active_count
  from public.housemates
  where season_id = p_season_id and status = 'active';

  if v_active_count < 4 then
    update public.stage06_cook_selection_windows
    set status = 'failed',
        failure_reason = 'Fewer than four active housemates remain; admin must decide role allocation.'
    where id = v_window.id;

    insert into public.stage05_admin_alerts
      (season_id, week_number, alert_type, message, details)
    values
      (p_season_id, p_week, 'stage06_cook_assignment_admin_required',
       'Fewer than four active housemates remain. Admin must decide cook and remaining role allocation.',
       jsonb_build_object('window_id',v_window.id,'active_housemates',v_active_count));

    return jsonb_build_object('status','admin_decision_required','active_housemates',v_active_count);
  end if;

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

  if v_user is null then
    update public.stage06_cook_selection_windows
    set status = 'failed',
        failure_reason = 'No eligible active housemate was available for random cook assignment.'
    where id = v_window.id;

    insert into public.stage05_admin_alerts
      (season_id, week_number, alert_type, message, details)
    values
      (p_season_id, p_week, 'stage06_cook_assignment_failed',
       'Automatic cook assignment failed; admin action is required.',
       jsonb_build_object('window_id',v_window.id,'reason','no_eligible_active_housemate'));

    return jsonb_build_object('status','failed','reason','no_eligible_active_housemate');
  end if;

  insert into public.weekly_house_roles
    (season_id, week_number, role, housemate_user_id, assigned_by, assignment_method)
  values
    (p_season_id, p_week, 'cook', v_user, null, 'random');

  update public.stage06_cook_selection_windows
  set status = 'randomized',
      cook_user_id = v_user,
      assigned_at = clock_timestamp()
  where id = v_window.id;

  return jsonb_build_object('status','randomized','cook_user_id',v_user);
end;
$$;

revoke all on function private.stage06_assign_random_cook(uuid,smallint) from public, anon, authenticated;
