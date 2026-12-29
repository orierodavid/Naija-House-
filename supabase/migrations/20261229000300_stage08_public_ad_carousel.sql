-- Publicly display only approved sponsor creatives, without exposing advertiser
-- identities, booking prices, admin notes or private booking metadata.
alter table public.ad_bookings
  add column if not exists creative_asset_url text;

alter table public.ad_bookings
  add constraint ad_bookings_creative_url_https
  check (creative_asset_url is null or creative_asset_url ~ '^https://');

create index if not exists ad_bookings_public_creatives_idx
  on public.ad_bookings(placement_id, status, starts_on, ends_on)
  where status = 'approved' and creative_asset_url is not null;

create or replace function public.get_public_ad_creatives()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'placement_id', p.id,
    'placement_code', p.code,
    'placement_name', p.name,
    'location', p.location,
    'format', p.format,
    'carousel_interval_seconds', p.carousel_interval_seconds,
    'campaign_name', b.campaign_name,
    'creative_asset_url', b.creative_asset_url,
    'starts_on', b.starts_on,
    'ends_on', b.ends_on
  ) order by p.display_order, b.created_at), '[]'::jsonb)
  from public.ad_bookings b
  join public.ad_placements p on p.id = b.placement_id
  where p.active = true
    and b.status = 'approved'
    and b.creative_asset_url is not null
    and (b.starts_on is null or b.starts_on <= current_date)
    and (b.ends_on is null or b.ends_on >= current_date);
$$;

revoke all on function public.get_public_ad_creatives() from public, authenticated;
grant execute on function public.get_public_ad_creatives() to anon, authenticated;

comment on function public.get_public_ad_creatives() is
  'Returns approved active advertising creatives only; excludes advertiser identity, pricing, and private booking metadata.';
