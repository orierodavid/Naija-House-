begin;
create or replace function private.stage05_validate_immunity_week()
returns trigger language plpgsql set search_path=''
as $$
declare v_is_immunity boolean;
begin
 v_is_immunity:=public.stage05_is_immunity_week(new.season_id,new.week_number);
 if v_is_immunity then
  if new.hoh_user_id is not null and new.immunity_winner_user_id is distinct from new.hoh_user_id then
   raise exception using errcode='23514',message='In an immunity week, immunity_winner_user_id must equal hoh_user_id.';
  end if;
 elsif new.immunity_winner_user_id is not null then
  raise exception using errcode='23514',message='Immunity winner can only be set in the configured weeks immediately before the finale.';
 end if;
 return new;
end $$;
commit;