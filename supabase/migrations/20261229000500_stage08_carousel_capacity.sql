-- Enforce each placement's configured public carousel capacity.
create or replace function public.get_public_ad_creatives()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with eligible as (
    select
      p.id as placement_id,
      p.code as placement_code,
      p.name as placement_name,
      p.location,
      p.format,
      p.carousel_interval_seconds,
      p.carousel_max_items,
      p.display_order,
      b.campaign_name,
      b.creative_asset_url,
      b.starts_on,
      b.ends_on,
      b.created_at,
      row_number() over (
        partition by p.id
        order by b.created_at asc, b.id asc
      ) as placement_rank
    from public.ad_bookings b
    join public.ad_placements p on p.id = b.placement_id
    where p.active = true
      and b.status = 'approved'
      and b.creative_asset_url is not null
      and (b.starts_on is null or b.starts_on <= current_date)
      and (b.ends_on is null or b.ends_on >= current_date)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'placement_id', placement_id,
    'placement_code', placement_code,
    'placement_name', placement_name,
    'location', location,
    'format', format,
    'carousel_interval_seconds', carousel_interval_seconds,
    'campaign_name', campaign_name,
    'creative_asset_url', creative_asset_url,
    'starts_on', starts_on,
    'ends_on', ends_on
  ) order by display_order, created_at), '[]'::jsonb)
  from eligible
  where placement_rank <= case
    when format = 'carousel' then coalesce(carousel_max_items, 0)
    else 1
  end;
$$;

revoke all on function public.get_public_ad_creatives() from public, authenticated;
grant execute on function public.get_public_ad_creatives() to anon, authenticated;
