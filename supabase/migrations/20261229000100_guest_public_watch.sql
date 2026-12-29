-- Public, read-only guest broadcast feed. Never returns account IDs, secrets,
-- private housemate data, votes, ratings or participation controls.
create or replace function public.get_public_house_feed()
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with current_season as (
    select s.id, s.name, s.phase, s.current_week, s.season_weeks
    from public.seasons s
    where s.phase in ('live','finale')
    order by s.created_at desc
    limit 1
  ),
  roster as (
    select coalesce(jsonb_agg(jsonb_build_object(
      'name', c.name,
      'title', c.title,
      'status', h.status
    ) order by c.name), '[]'::jsonb) as data
    from public.housemates h
    join current_season s on s.id = h.season_id
    join public.characters c on c.id = h.character_id
  ),
  feed as (
    select coalesce(jsonb_agg(jsonb_build_object(
      'type', e.event_type,
      'week', e.week_number,
      'label', e.actor_label,
      'payload', e.payload,
      'created_at', e.created_at
    ) order by e.created_at desc), '[]'::jsonb) as data
    from (
      select event_type, week_number, actor_label, payload, created_at
      from public.house_events
      where season_id = (select id from current_season)
        and visibility in ('everyone','viewers')
      order by created_at desc
      limit 40
    ) e
  )
  select jsonb_build_object(
    'season', (select jsonb_build_object(
      'name', name, 'phase', phase, 'current_week', current_week,
      'season_weeks', season_weeks
    ) from current_season),
    'housemates', (select data from roster),
    'events', (select data from feed),
    'updated_at', now()
  );
$$;

revoke all on function public.get_public_house_feed() from public, authenticated;
grant execute on function public.get_public_house_feed() to anon, authenticated;


-- New self-registered accounts are viewers by default. app_metadata is
-- server-controlled; the signup form cannot grant itself housemate/admin.
create or replace function public.assign_default_viewer_role()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update auth.users
  set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb)
    || jsonb_build_object('role', 'viewer')
  where id = new.id
    and not (coalesce(raw_app_meta_data, '{}'::jsonb) ? 'role');
  return new;
end;
$$;

revoke all on function public.assign_default_viewer_role() from public, anon, authenticated;

drop trigger if exists on_auth_user_created_default_viewer on auth.users;
create trigger on_auth_user_created_default_viewer
after insert on auth.users
for each row execute function public.assign_default_viewer_role();

-- Existing accounts without a server-assigned role are read-only viewers
-- until an administrator explicitly changes their app_metadata role.
update auth.users
set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb)
  || jsonb_build_object('role', 'viewer')
where not (coalesce(raw_app_meta_data, '{}'::jsonb) ? 'role');


-- Anonymous access is column-scoped and row-scoped. Guests cannot query
-- account IDs, weekly_state, private housemate events or other season data.
create policy seasons_guest_public_read
  on public.seasons for select to anon
  using (phase in ('live','finale'));

create policy housemates_guest_public_read
  on public.housemates for select to anon
  using (exists (
    select 1 from public.seasons s
    where s.id = housemates.season_id and s.phase in ('live','finale')
  ));

create policy house_events_guest_public_read
  on public.house_events for select to anon
  using (
    visibility in ('everyone','viewers')
    and exists (
      select 1 from public.seasons s
      where s.id = house_events.season_id and s.phase in ('live','finale')
    )
  );

revoke select on public.seasons, public.housemates, public.house_events from anon;
grant select (id,name,phase,current_week,season_weeks,created_at)
  on public.seasons to anon;
grant select (season_id,character_id,status)
  on public.housemates to anon;
grant select (season_id,event_type,week_number,actor_label,payload,created_at,visibility)
  on public.house_events to anon;
