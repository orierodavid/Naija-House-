-- Stage 08: sponsor inventory, rotating carousel inventory and bookings.
-- Dimensions and NGN rates intentionally start unset/zero: admins must enter
-- verified display dimensions and commercial rates before selling a placement.

create table if not exists public.ad_placements (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  location text not null,
  description text not null default '',
  format text not null check (format in ('static','carousel')),
  width_px integer,
  height_px integer,
  inventory_quantity integer not null default 1 check (inventory_quantity > 0),
  carousel_max_items integer,
  carousel_interval_seconds integer,
  weekly_price_ngn numeric(14,2) not null default 0 check (weekly_price_ngn >= 0),
  season_price_ngn numeric(14,2) not null default 0 check (season_price_ngn >= 0),
  active boolean not null default false,
  display_order smallint not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint ad_placements_dimensions_pair check (
    (width_px is null and height_px is null) or
    (width_px > 0 and height_px > 0)
  ),
  constraint ad_placements_carousel_config check (
    (format = 'static' and carousel_max_items is null and carousel_interval_seconds is null)
    or
    (format = 'carousel' and carousel_max_items >= 2 and carousel_interval_seconds >= 3)
  )
);

create table if not exists public.ad_bookings (
  id uuid primary key default gen_random_uuid(),
  placement_id uuid not null references public.ad_placements(id) on delete restrict,
  advertiser_user_id uuid not null references auth.users(id) on delete restrict,
  season_id uuid references public.seasons(id) on delete restrict,
  billing_period text not null check (billing_period in ('weekly','full_season')),
  weeks_count smallint not null default 1 check (weeks_count > 0),
  price_per_week_ngn numeric(14,2) not null check (price_per_week_ngn >= 0),
  full_season_price_ngn numeric(14,2) not null check (full_season_price_ngn >= 0),
  total_price_ngn numeric(14,2) not null check (total_price_ngn >= 0),
  campaign_name text not null,
  creative_asset_path text,
  starts_on date,
  ends_on date,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','cancelled','completed')),
  admin_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint ad_bookings_dates_valid check (
    starts_on is null or ends_on is null or ends_on >= starts_on
  ),
  constraint ad_bookings_period_season check (
    (billing_period = 'weekly' and season_id is null)
    or (billing_period = 'full_season' and season_id is not null)
  )
);

create index if not exists ad_bookings_placement_status_idx
  on public.ad_bookings(placement_id, status, starts_on, ends_on);
create index if not exists ad_bookings_advertiser_idx
  on public.ad_bookings(advertiser_user_id, created_at desc);

alter table public.ad_placements enable row level security;
alter table public.ad_bookings enable row level security;

drop policy if exists ad_placements_public_active_read on public.ad_placements;
create policy ad_placements_public_active_read
  on public.ad_placements for select to anon, authenticated
  using (active = true);

drop policy if exists ad_placements_admin_read on public.ad_placements;
create policy ad_placements_admin_read
  on public.ad_placements for select to authenticated
  using (private.stage06_is_admin());

drop policy if exists ad_placements_admin_insert on public.ad_placements;
create policy ad_placements_admin_insert
  on public.ad_placements for insert to authenticated
  with check (private.stage06_is_admin());

drop policy if exists ad_placements_admin_update on public.ad_placements;
create policy ad_placements_admin_update
  on public.ad_placements for update to authenticated
  using (private.stage06_is_admin())
  with check (private.stage06_is_admin());

drop policy if exists ad_placements_admin_delete on public.ad_placements;
create policy ad_placements_admin_delete
  on public.ad_placements for delete to authenticated
  using (private.stage06_is_admin());

drop policy if exists ad_bookings_owner_read on public.ad_bookings;
create policy ad_bookings_owner_read
  on public.ad_bookings for select to authenticated
  using (advertiser_user_id = (select auth.uid()));

drop policy if exists ad_bookings_admin_read on public.ad_bookings;
create policy ad_bookings_admin_read
  on public.ad_bookings for select to authenticated
  using (private.stage06_is_admin());

drop policy if exists ad_bookings_owner_insert on public.ad_bookings;
create policy ad_bookings_owner_insert
  on public.ad_bookings for insert to authenticated
  with check (
    advertiser_user_id = (select auth.uid())
    and status = 'pending'
    and admin_note is null
  );

drop policy if exists ad_bookings_admin_update on public.ad_bookings;
create policy ad_bookings_admin_update
  on public.ad_bookings for update to authenticated
  using (private.stage06_is_admin())
  with check (private.stage06_is_admin());

grant select on public.ad_placements to anon, authenticated;
grant insert, update, delete on public.ad_placements to authenticated;
grant select, insert, update on public.ad_bookings to authenticated;

insert into public.ad_placements
  (code, name, location, description, format, inventory_quantity,
   carousel_max_items, carousel_interval_seconds, display_order, active)
values
  ('tv-wall', 'TV Wall', 'Living Room', 'Main sponsor screen visible in the living room.', 'static', 1, null, null, 1, false),
  ('kitchen-pantry', 'Kitchen & Pantry', 'Kitchen', 'Product placement and rotating featured products.', 'carousel', 1, 5, 6, 2, false),
  ('garden-billboard', 'Garden Billboard', 'Garden', 'Outdoor sponsor billboard with rotating campaigns.', 'carousel', 1, 5, 7, 3, false),
  ('bedroom-screen', 'Bedroom Screen', 'Bedroom', 'Brand placement on the bedroom display.', 'static', 1, null, null, 4, false),
  ('arena-branding', 'Arena Branding', 'Arena', 'Challenge and arena sponsorship branding.', 'static', 1, null, null, 5, false),
  ('eviction-stage', 'Eviction Stage', 'Eviction Stage', 'Official eviction and finale sponsor placement.', 'static', 1, null, null, 6, false),
  ('entrance-branding', 'Entrance', 'House Entrance', 'Brand placement at the house entrance.', 'static', 1, null, null, 7, false),
  ('app-banner-carousel', 'App Banners', 'Viewer App', 'Rotating digital banner inventory across viewer pages.', 'carousel', 1, 6, 5, 8, false)
on conflict (code) do update set
  name = excluded.name,
  location = excluded.location,
  description = excluded.description,
  format = excluded.format,
  carousel_max_items = excluded.carousel_max_items,
  carousel_interval_seconds = excluded.carousel_interval_seconds,
  display_order = excluded.display_order,
  updated_at = now();

comment on table public.ad_placements is
  'Admin-managed advertising inventory. Weekly and full-season prices are stored independently in NGN.';
comment on column public.ad_placements.inventory_quantity is
  'Number of separately sellable placements for this placement category; admins can increase it after confirming the visual layout.';
comment on column public.ad_placements.width_px is
  'Verified creative width in CSS pixels; null until the rendered placement size is measured.';
comment on column public.ad_placements.height_px is
  'Verified creative height in CSS pixels; null until the rendered placement size is measured.';
comment on column public.ad_placements.carousel_max_items is
  'Maximum creatives shown in sequence for a carousel placement.';
comment on column public.ad_placements.carousel_interval_seconds is
  'Seconds each carousel creative remains visible.';
comment on table public.ad_bookings is
  'Advertiser booking requests with a price snapshot for weekly or full-season billing.';
