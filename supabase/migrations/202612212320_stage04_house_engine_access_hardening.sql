begin;
revoke all on public.weekly_state from anon,authenticated;
grant select(id,season_id,week_number,hoh_user_id,immunity_winner_user_id,saved_housemate_user_id,created_at,updated_at) on public.weekly_state to anon,authenticated;
create or replace view public.house_weekly_state_public with (security_invoker=true) as
select id,season_id,week_number,hoh_user_id,immunity_winner_user_id,saved_housemate_user_id,created_at,updated_at from public.weekly_state;
grant select on public.house_weekly_state_public to anon,authenticated;

create or replace function public.admin_get_weekly_state(p_season_id uuid)
returns setof public.weekly_state language plpgsql stable security definer set search_path=''
as $$
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 return query select * from public.weekly_state where season_id=p_season_id order by week_number;
end $$;
revoke all on function public.admin_get_weekly_state(uuid) from public,anon;
grant execute on function public.admin_get_weekly_state(uuid) to authenticated;

create or replace function private.validate_housemate_character_assignment()
returns trigger language plpgsql set search_path=''
as $$
begin
 if not exists(select 1 from public.character_assignments a where a.season_id=new.season_id and a.user_id=new.user_id and a.character_id=new.character_id) then
   raise exception using errcode='23503',message='Housemate character must match the final Stage 2 assignment';
 end if;
 return new;
end $$;
revoke all on function private.validate_housemate_character_assignment() from public;
create trigger housemate_character_assignment_guard before insert or update of season_id,user_id,character_id
on public.housemates for each row execute function private.validate_housemate_character_assignment();

alter table public.weekly_state
 add constraint weekly_state_hoh_member_fk foreign key(season_id,hoh_user_id) references public.housemates(season_id,user_id),
 add constraint weekly_state_immunity_member_fk foreign key(season_id,immunity_winner_user_id) references public.housemates(season_id,user_id),
 add constraint weekly_state_saved_member_fk foreign key(season_id,saved_housemate_user_id) references public.housemates(season_id,user_id);

alter table public.seasons alter column schedule_wat set default
'{"monday_hoh":"17:30","tuesday_wager":"17:30","wednesday":"tasks_cooking_chores","thursday":"tasks_cooking_chores","friday_nominations":"17:30","saturday_voting":"18:30","sunday_eviction":"18:30","timezone":"Africa/Lagos","timed_game_minutes":15}'::jsonb;
commit;