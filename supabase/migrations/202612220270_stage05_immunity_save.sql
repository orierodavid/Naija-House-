begin;

create or replace function public.stage05_save_housemate(
  p_season_id uuid,
  p_week_number smallint,
  p_saved_housemate_user_id uuid
) returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_state public.weekly_state;
  v_saved public.housemates;
begin
  if auth.uid() is null or coalesce(auth.jwt()->'app_metadata'->>'role','') <> 'housemate' then
    raise exception using errcode='42501',message='Housemate role required';
  end if;

  select * into v_state
  from public.weekly_state
  where season_id=p_season_id and week_number=p_week_number
  for update;
  if not found then
    raise exception using errcode='P0002',message='Weekly state not found';
  end if;
  if not public.stage05_is_immunity_week(p_season_id,p_week_number) then
    raise exception using errcode='22023',message='Housemate save is only available in an immunity week';
  end if;
  if v_state.immunity_winner_user_id is distinct from auth.uid()
     or v_state.hoh_user_id is distinct from auth.uid() then
    raise exception using errcode='42501',message='Only this week’s immunity winner may save a housemate';
  end if;
  if v_state.saved_housemate_user_id is not null then
    raise exception using errcode='23505',message='The immunity save has already been used this week';
  end if;
  if p_saved_housemate_user_id is null or p_saved_housemate_user_id=auth.uid() then
    raise exception using errcode='22023',message='Choose another active housemate';
  end if;

  select * into v_saved
  from public.housemates
  where season_id=p_season_id
    and user_id=p_saved_housemate_user_id
    and status='active'
  for share;
  if not found then
    raise exception using errcode='22023',message='The selected housemate is not active in this season';
  end if;

  update public.weekly_state
  set saved_housemate_user_id=p_saved_housemate_user_id,updated_at=now()
  where id=v_state.id;

  insert into public.house_events(
    season_id,week_number,event_type,visibility,actor_id,subject_id,payload
  ) values (
    p_season_id,p_week_number,'stage05_immunity_save','housemates',
    auth.uid(),p_saved_housemate_user_id,
    jsonb_build_object('saved_housemate_user_id',p_saved_housemate_user_id)
  );

  return jsonb_build_object(
    'status','saved',
    'week_number',p_week_number,
    'saved_housemate_user_id',p_saved_housemate_user_id
  );
end
$$;

revoke all on function public.stage05_save_housemate(uuid,smallint,uuid) from public,anon;
grant execute on function public.stage05_save_housemate(uuid,smallint,uuid) to authenticated;

commit;
