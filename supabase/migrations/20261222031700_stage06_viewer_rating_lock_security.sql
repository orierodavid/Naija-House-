-- Viewer rating submission locks the active meal row to serialize against timed finalization.
-- Keep that lock inside a narrow definer RPC; viewer RLS intentionally grants no meal UPDATE policy.
create or replace function public.stage06_submit_meal_rating(
  p_session_id uuid,
  p_taste smallint,
  p_portions smallint,
  p_budget smallint,
  p_creativity smallint
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_viewer uuid := auth.uid();
  v_close timestamptz;
begin
  if v_viewer is null or not private.stage06_is_viewer() then
    raise exception 'Viewer role required' using errcode = '42501';
  end if;
  if least(p_taste,p_portions,p_budget,p_creativity) < 0
     or greatest(p_taste,p_portions,p_budget,p_creativity) > 10 then
    raise exception 'Scores must be between 0 and 10';
  end if;

  select judging_closes_at into v_close
  from public.cooking_sessions
  where id = p_session_id and status = 'judging'
  for update;

  if not found or v_close is null or clock_timestamp() >= v_close then
    raise exception 'Judging is closed';
  end if;

  insert into public.meal_viewer_ratings
    (session_id,viewer_user_id,taste,portions,budget,creativity)
  values
    (p_session_id,v_viewer,p_taste,p_portions,p_budget,p_creativity)
  on conflict (session_id,viewer_user_id) do update
    set taste = excluded.taste,
        portions = excluded.portions,
        budget = excluded.budget,
        creativity = excluded.creativity,
        updated_at = clock_timestamp();
end;
$$;

revoke all on function public.stage06_submit_meal_rating(uuid,smallint,smallint,smallint,smallint) from public, anon;
grant execute on function public.stage06_submit_meal_rating(uuid,smallint,smallint,smallint,smallint) to authenticated;
