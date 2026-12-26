-- Harden the admin meal-judging transition. The function performs its own
-- explicit role check and owns the row lock/update, so the state transition is
-- atomic even if table-level RLS policies evolve.
create or replace function public.stage06_open_meal_judging(p_session_id uuid)
returns timestamptz
language plpgsql
security definer
set search_path=''
as $$
declare
  v_close timestamptz;
  v_minutes integer;
  v_status text;
begin
  if auth.uid() is null
     or coalesce(auth.jwt()->'app_metadata'->>'role','') <> 'admin' then
    raise exception 'Admin only' using errcode='42501';
  end if;

  select s.meal_judging_minutes, c.status
    into v_minutes, v_status
  from public.cooking_sessions c
  join public.stage06_settings s on s.season_id = c.season_id
  where c.id = p_session_id
  for update of c;

  if not found then
    raise exception 'Session or season settings not found';
  end if;

  if v_status = 'judging' then
    select judging_closes_at into v_close
    from public.cooking_sessions where id = p_session_id;
    if v_close is not null then return v_close; end if;
  end if;

  if v_status <> 'cooked' then
    raise exception 'Meal must be cooked before judging';
  end if;

  if v_minutes is null or v_minutes < 1 then
    raise exception 'Meal judging duration must be at least one minute';
  end if;

  update public.cooking_sessions
  set status = 'judging',
      judging_opens_at = now(),
      judging_closes_at = now() + make_interval(mins => v_minutes),
      updated_at = now()
  where id = p_session_id
    and status = 'cooked'
  returning judging_closes_at into v_close;

  if v_close is null then
    raise exception 'Could not open the meal judging window';
  end if;

  return v_close;
end
$$;

revoke all on function public.stage06_open_meal_judging(uuid) from public, anon;
grant execute on function public.stage06_open_meal_judging(uuid) to authenticated;
