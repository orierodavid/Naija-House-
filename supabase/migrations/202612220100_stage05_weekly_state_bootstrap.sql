begin;
create or replace function private.stage05_create_weekly_state()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 insert into public.weekly_state(season_id,week_number)
 values(new.season_id,new.week_number)
 on conflict(season_id,week_number) do nothing;
 return new;
end $$;
revoke all on function private.stage05_create_weekly_state() from public,anon,authenticated;
drop trigger if exists stage05_create_weekly_state_after_week on public.season_weeks;
create trigger stage05_create_weekly_state_after_week after insert on public.season_weeks
for each row execute function private.stage05_create_weekly_state();
insert into public.weekly_state(season_id,week_number)
select season_id,week_number from public.season_weeks
on conflict(season_id,week_number) do nothing;
commit;