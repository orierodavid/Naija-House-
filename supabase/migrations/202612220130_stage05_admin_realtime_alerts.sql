begin;
create table public.stage05_admin_alerts (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint,
 event_id uuid references public.house_events(id) on delete set null,
 alert_type text not null,
 message text not null,
 details jsonb not null default '{}'::jsonb check(jsonb_typeof(details)='object'),
 created_at timestamptz not null default now(),
 acknowledged_at timestamptz,
 acknowledged_by uuid references auth.users(id),
 check((acknowledged_at is null and acknowledged_by is null) or (acknowledged_at is not null and acknowledged_by is not null))
);
alter table public.stage05_admin_alerts enable row level security;
create policy stage05_admin_alerts_read on public.stage05_admin_alerts for select to authenticated using(public.is_admin());
create policy stage05_admin_alerts_ack on public.stage05_admin_alerts for update to authenticated using(public.is_admin()) with check(public.is_admin());
grant select,update on public.stage05_admin_alerts to authenticated;
grant select,insert,update,delete on public.stage05_admin_alerts to service_role;

create or replace function private.stage05_create_admin_alert_from_event()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.visibility='admin_only' and (
   (new.event_type like 'stage05_%' and new.payload->>'alert_admin'='true')
   or new.event_type='stage05_game_pool_empty'
 ) then
  insert into public.stage05_admin_alerts(season_id,week_number,event_id,alert_type,message,details)
  values(new.season_id,new.week_number,new.id,new.event_type,
   case new.event_type
    when 'stage05_hoh_tiebreaker_required' then 'HOH game tied. A 60-second tiebreaker has started.'
    when 'stage05_hoh_tiebreaker_still_tied' then 'HOH tiebreaker ended tied. Admin decision required.'
    when 'stage05_wager_tiebreaker_required' then 'Wager game tied. A 60-second tiebreaker has started.'
    when 'stage05_wager_tiebreaker_still_tied' then 'Wager tiebreaker ended tied. Admin decision required.'
    else 'The season game pool is empty. Choose whether to reuse the oldest-used game.'
   end,new.payload);
 end if;
 return new;
end $$;
revoke all on function private.stage05_create_admin_alert_from_event() from public,anon,authenticated;
drop trigger if exists stage05_admin_alert_from_event on public.house_events;
create trigger stage05_admin_alert_from_event after insert on public.house_events
for each row execute function private.stage05_create_admin_alert_from_event();

do $$
begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime')
 and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='stage05_admin_alerts') then
  alter publication supabase_realtime add table public.stage05_admin_alerts;
 end if;
end $$;
commit;