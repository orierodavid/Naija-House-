-- Stage 6: five-minute HOH cook selection with server-side random fallback.
begin;

create table public.stage06_cook_selection_windows (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons(id) on delete cascade,
  week_number smallint not null,
  hoh_user_id uuid not null references auth.users(id),
  opened_at timestamptz not null default clock_timestamp(),
  closes_at timestamptz not null,
  status text not null default 'pending'
    check (status in ('pending','chosen','randomized','failed')),
  cook_user_id uuid references auth.users(id),
  assigned_at timestamptz,
  failure_reason text,
  created_at timestamptz not null default now(),
  unique (season_id, week_number),
  foreign key (season_id, week_number)
    references public.season_weeks(season_id, week_number) on delete cascade,
  check (closes_at > opened_at),
  check (
    (status = 'pending' and cook_user_id is null and assigned_at is null)
    or (status in ('chosen','randomized') and cook_user_id is not null and assigned_at is not null)
    or status = 'failed'
  )
);

alter table public.stage06_cook_selection_windows enable row level security;

create policy stage06_cook_window_read
on public.stage06_cook_selection_windows
for select to authenticated
using (
  private.stage06_is_admin()
  or hoh_user_id = (select auth.uid())
);

grant select on public.stage06_cook_selection_windows to authenticated;
revoke insert, update, delete on public.stage06_cook_selection_windows from anon, authenticated;

create or replace function private.stage06_open_cook_selection_window()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.hoh_user_id is not null
     and (tg_op = 'INSERT' or old.hoh_user_id is distinct from new.hoh_user_id) then
    insert into public.stage06_cook_selection_windows
      (season_id, week_number, hoh_user_id, opened_at, closes_at)
    values
      (new.season_id, new.week_number, new.hoh_user_id,
       clock_timestamp(), clock_timestamp() + interval '5 minutes')
    on conflict (season_id, week_number) do nothing;
  end if;
  return new;
end;
$$;

revoke all on function private.stage06_open_cook_selection_window() from public, anon, authenticated;

create trigger stage06_open_cook_selection_after_hoh
after insert or update of hoh_user_id on public.weekly_state
for each row
execute function private.stage06_open_cook_selection_window();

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
        failure_reason = 'No active housemate was available for random cook assignment.'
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

create or replace function private.stage06_process_expired_cook_selections()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_window record;
  v_count integer := 0;
begin
  for v_window in
    select season_id, week_number
    from public.stage06_cook_selection_windows
    where status = 'pending' and closes_at <= clock_timestamp()
    order by closes_at
    for update skip locked
  loop
    perform private.stage06_assign_random_cook(v_window.season_id, v_window.week_number);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

revoke all on function private.stage06_process_expired_cook_selections() from public, anon, authenticated;

drop function if exists public.stage06_hoh_choose_cook(uuid,smallint,uuid);

create function public.stage06_hoh_choose_cook(
  p_season_id uuid,
  p_week smallint,
  p_housemate_user_id uuid
)
returns jsonb
language plpgsql
security invoker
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

grant execute on function public.stage06_hoh_choose_cook(uuid,smallint,uuid) to authenticated;

select cron.schedule(
  'stage06-cook-selection-timeout',
  '15 seconds',
  'select private.stage06_process_expired_cook_selections();'
);

commit;
