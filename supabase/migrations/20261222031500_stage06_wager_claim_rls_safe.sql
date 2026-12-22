-- Wager results are private to admins in Stage 5. Use a narrowly scoped definer RPC
-- so the authenticated winner can claim the Stage 6 role without exposing wager results.
create or replace function public.stage06_wager_claim_role(
  p_season_id uuid,
  p_week smallint,
  p_role text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_winner uuid;
begin
  if v_user is null or coalesce(auth.jwt()->'app_metadata'->>'role','') <> 'housemate' then
    raise exception 'Signed-in housemate role required.' using errcode = '42501';
  end if;
  if p_role not in ('cleaner','shopper','waste_manager') then
    raise exception 'Wager winner cannot claim cook.';
  end if;
  if not exists (
    select 1 from public.housemates
    where season_id = p_season_id and user_id = v_user and status = 'active'
  ) then
    raise exception 'Only an active housemate may claim a wager role.' using errcode = '42501';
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

  if v_winner is null or v_winner <> v_user then
    raise exception 'Only the completed wager winner may claim a role.' using errcode = '42501';
  end if;

  if exists (
    select 1 from public.weekly_house_roles
    where season_id = p_season_id
      and week_number = p_week
      and housemate_user_id = v_user
  ) then
    raise exception 'You already hold a role this week.';
  end if;

  insert into public.weekly_house_roles
    (season_id, week_number, role, housemate_user_id, assignment_method)
  values
    (p_season_id, p_week, p_role, v_user, 'wager');
end;
$$;

revoke all on function public.stage06_wager_claim_role(uuid,smallint,text) from public, anon;
grant execute on function public.stage06_wager_claim_role(uuid,smallint,text) to authenticated;
