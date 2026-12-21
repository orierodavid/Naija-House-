begin;
create or replace function private.stage05_validate_game_capacity()
returns trigger language plpgsql set search_path=''
as $$
declare v_required integer; v_enabled integer; v_pool integer; s record;
begin
 v_required:=2*new.season_weeks+2;
 if new.phase='live' then
  select count(*) into v_enabled from public.game_catalog where enabled;
  if v_enabled<v_required then
   raise exception using errcode='23514',message=format('This season requires at least %s enabled game entries; only %s are available.',v_required,v_enabled);
  end if;
  select count(*) into v_pool from public.season_game_pool where season_id=new.id;
  if v_pool<v_required then
   raise exception using errcode='23514',message=format('Initialize the season game pool before going live. Required %s games; pool has %s.',v_required,v_pool);
  end if;
 end if;
 return new;
end $$;
revoke all on function private.stage05_validate_game_capacity() from public,anon,authenticated;
drop trigger if exists stage05_season_game_capacity_guard on public.seasons;
create trigger stage05_season_game_capacity_guard before insert or update of phase,season_weeks on public.seasons
for each row execute function private.stage05_validate_game_capacity();

create or replace function private.stage05_validate_enabled_catalog_capacity()
returns trigger language plpgsql set search_path=''
as $$
declare s record; v_count integer; v_required integer;
begin
 if tg_op='UPDATE' and old.enabled=true and new.enabled=false then
  for s in select id,season_weeks,phase from public.seasons where phase in ('live','finale') loop
   v_required:=2*s.season_weeks+2;
   select count(*) into v_count from public.season_game_pool p join public.game_catalog g on g.id=p.game_id
    where p.season_id=s.id and g.enabled and g.id<>old.id;
   if v_count<v_required then
    raise exception using errcode='23514',message=format('Cannot disable this game: active season %s needs at least %s enabled pool games; %s would remain.',s.id,v_required,v_count);
   end if;
  end loop;
 elsif tg_op='DELETE' and old.enabled then
  for s in select id,season_weeks,phase from public.seasons where phase in ('live','finale') loop
   v_required:=2*s.season_weeks+2;
   select count(*) into v_count from public.season_game_pool p join public.game_catalog g on g.id=p.game_id
    where p.season_id=s.id and g.enabled and g.id<>old.id;
   if v_count<v_required then
    raise exception using errcode='23514',message=format('Cannot delete this game: active season %s needs at least %s enabled pool games; %s would remain.',s.id,v_required,v_count);
   end if;
  end loop;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;
revoke all on function private.stage05_validate_enabled_catalog_capacity() from public,anon,authenticated;
drop trigger if exists stage05_catalog_capacity_guard on public.game_catalog;
create trigger stage05_catalog_capacity_guard before update of enabled or delete on public.game_catalog
for each row execute function private.stage05_validate_enabled_catalog_capacity();
commit;