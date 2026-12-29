-- Stage 08 hardening: authoritative quotes and serialized inventory approval.
-- Advertiser-supplied prices are never trusted. Inventory is reserved only
-- when an admin approves a request, under a lock on its placement row.

create or replace function private.stage08_guard_ad_booking()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_placement public.ad_placements%rowtype;
  v_season_phase text;
  v_duration_days integer;
  v_overlapping_approved integer;
begin
  if tg_op = 'INSERT' then
    if auth.uid() is null or new.advertiser_user_id <> (select auth.uid()) then
      raise exception 'Booking must be submitted by the signed-in advertiser';
    end if;
    if new.status <> 'pending' or new.admin_note is not null then
      raise exception 'New advertiser bookings must be pending';
    end if;

    select * into v_placement
    from public.ad_placements
    where id = new.placement_id
    for update;

    if not found or not v_placement.active
      or v_placement.width_px is null or v_placement.height_px is null then
      raise exception 'This advertising placement is not configured for booking';
    end if;

    if new.billing_period = 'weekly' then
      if new.starts_on is null or new.ends_on is null or new.ends_on < new.starts_on then
        raise exception 'Weekly bookings require a valid start and end date';
      end if;
      if v_placement.weekly_price_ngn <= 0 then
        raise exception 'Weekly pricing is not configured for this placement';
      end if;
      v_duration_days := (new.ends_on - new.starts_on) + 1;
      new.weeks_count := greatest(1, ceil(v_duration_days::numeric / 7)::smallint);
      new.price_per_week_ngn := v_placement.weekly_price_ngn;
      new.full_season_price_ngn := v_placement.season_price_ngn;
      new.total_price_ngn := v_placement.weekly_price_ngn * new.weeks_count;
      new.season_id := null;
    elsif new.billing_period = 'full_season' then
      if new.season_id is null then
        raise exception 'Full-season bookings require a season';
      end if;
      if v_placement.season_price_ngn <= 0 then
        raise exception 'Full-season pricing is not configured for this placement';
      end if;
      select phase into v_season_phase
      from public.seasons
      where id = new.season_id;
      if v_season_phase is distinct from 'live' and v_season_phase is distinct from 'finale' then
        raise exception 'The selected season is not open for advertising';
      end if;
      new.weeks_count := 1;
      new.price_per_week_ngn := v_placement.weekly_price_ngn;
      new.full_season_price_ngn := v_placement.season_price_ngn;
      new.total_price_ngn := v_placement.season_price_ngn;
      new.starts_on := null;
      new.ends_on := null;
    else
      raise exception 'Unsupported advertising billing period';
    end if;

    return new;
  end if;

  -- Booking terms and the quote are immutable after submission.
  if new.placement_id is distinct from old.placement_id
    or new.advertiser_user_id is distinct from old.advertiser_user_id
    or new.season_id is distinct from old.season_id
    or new.billing_period is distinct from old.billing_period
    or new.weeks_count is distinct from old.weeks_count
    or new.price_per_week_ngn is distinct from old.price_per_week_ngn
    or new.full_season_price_ngn is distinct from old.full_season_price_ngn
    or new.total_price_ngn is distinct from old.total_price_ngn
    or new.campaign_name is distinct from old.campaign_name
    or new.creative_asset_url is distinct from old.creative_asset_url
    or new.starts_on is distinct from old.starts_on
    or new.ends_on is distinct from old.ends_on then
    raise exception 'Submitted booking terms and price quote cannot be edited';
  end if;

  if new.status = 'approved' and old.status is distinct from 'approved' then
    -- Serializes approvals for this placement so concurrent admins cannot
    -- oversell the configured number of slots.
    select * into v_placement
    from public.ad_placements
    where id = new.placement_id
    for update;

    if not found or not v_placement.active then
      raise exception 'This advertising placement is not active';
    end if;

    if new.billing_period = 'weekly' then
      select count(*) into v_overlapping_approved
      from public.ad_bookings b
      where b.id <> new.id
        and b.placement_id = new.placement_id
        and b.status = 'approved'
        and b.billing_period = 'weekly'
        and daterange(b.starts_on, b.ends_on, '[]') && daterange(new.starts_on, new.ends_on, '[]');
    else
      select count(*) into v_overlapping_approved
      from public.ad_bookings b
      where b.id <> new.id
        and b.placement_id = new.placement_id
        and b.status = 'approved'
        and b.billing_period = 'full_season'
        and b.season_id = new.season_id;
    end if;

    if v_overlapping_approved >= v_placement.inventory_quantity then
      raise exception 'No advertising inventory remains for the selected period';
    end if;
  end if;

  return new;
end;
$function$;

drop trigger if exists stage08_guard_ad_booking on public.ad_bookings;
create trigger stage08_guard_ad_booking
before insert or update on public.ad_bookings
for each row execute function private.stage08_guard_ad_booking();

revoke all on function private.stage08_guard_ad_booking() from public, anon, authenticated;

comment on function private.stage08_guard_ad_booking() is
  'Server-authoritative NGN quote calculation and serialized inventory approval guard for Stage 8 ad bookings.';
