begin;

create or replace function public.stage08_apply_hoh_rating_move(
 p_season_id uuid,p_week_number smallint,p_target_user_id uuid,p_delta smallint
) returns text language plpgsql security definer set search_path=''
as $$
declare v_hoh uuid; v_previous_target uuid; v_current_week smallint;
begin
 if auth.uid() is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'housemate' then raise exception using errcode='42501',message='HOH housemate access required'; end if;
 if p_delta not in (-1,1) then raise exception 'Rating move must be +1 or -1'; end if;
 select current_week into v_current_week from public.seasons where id=p_season_id;
 if not found or v_current_week<>p_week_number then raise exception 'HOH rating power expired when the next week began'; end if;
 if public.stage08_is_immunity_week(p_season_id,p_week_number) then raise exception 'HOH rating power is disabled during immunity weeks'; end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=p_season_id and week_number=p_week_number for update;
 if v_hoh is null or v_hoh<>auth.uid() then raise exception using errcode='42501',message='Only this week’s HOH may use the rating move'; end if;
 if p_target_user_id=auth.uid() then raise exception 'HOH cannot target themselves'; end if;
 if not exists(select 1 from public.housemates where season_id=p_season_id and user_id=p_target_user_id and status='active') then raise exception 'Target must be an active housemate'; end if;
 select target_user_id into v_previous_target from public.stage08_rating_moves
 where season_id=p_season_id and week_number=p_week_number-1;
 if v_previous_target=p_target_user_id then raise exception 'The same housemate cannot be targeted two weeks running'; end if;
 insert into public.stage08_rating_moves(season_id,week_number,hoh_user_id,target_user_id,delta)
 values(p_season_id,p_week_number,auth.uid(),p_target_user_id,p_delta);
 update public.stage08_housemate_ratings set rating=greatest(0,least(100,rating+p_delta)),updated_at=clock_timestamp()
 where season_id=p_season_id and housemate_user_id=p_target_user_id;
 return 'recorded';
end $$;
revoke all on function public.stage08_apply_hoh_rating_move(uuid,smallint,uuid,smallint) from public,anon;
grant execute on function public.stage08_apply_hoh_rating_move(uuid,smallint,uuid,smallint) to authenticated;

commit;