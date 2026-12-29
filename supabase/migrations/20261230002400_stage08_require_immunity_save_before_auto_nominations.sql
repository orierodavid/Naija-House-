begin;

create or replace function public.stage08_open_nomination_round(p_season_id uuid,p_week_number smallint)
returns uuid language plpgsql security definer set search_path=''
as $$
declare s public.seasons; w public.season_weeks; v_e integer; v_open timestamptz; v_close timestamptz; v_show timestamptz;
 v_round uuid; v_immunity boolean; v_hoh uuid; v_saved uuid;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into s from public.seasons where id=p_season_id;
 select * into w from public.season_weeks where season_id=p_season_id and week_number=p_week_number;
 select evictions_scheduled into v_e from public.stage08_eviction_plan where season_id=p_season_id and week_number=p_week_number;
 if not found or w.opened_at is null then raise exception 'Season week or eviction plan not initialized'; end if;
 if v_e=0 or p_week_number=s.season_weeks then return null; end if;
 v_immunity:=public.stage08_is_immunity_week(p_season_id,p_week_number);
 if v_immunity then
  select hoh_user_id,saved_housemate_user_id into v_hoh,v_saved from public.weekly_state where season_id=p_season_id and week_number=p_week_number;
  if v_hoh is null or v_saved is null or v_saved=v_hoh or
   not exists(select 1 from public.housemates where season_id=p_season_id and user_id=v_saved and status='active') then
   if not exists(select 1 from public.stage08_admin_alerts where season_id=p_season_id and week_number=p_week_number
    and alert_type='immunity_saved_housemate_missing' and resolved_at is null) then
    insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
    values(p_season_id,p_week_number,'immunity_saved_housemate_missing','critical',
     jsonb_build_object('hoh_user_id',v_hoh,'saved_housemate_user_id',v_saved,'action_required','Confirm HOH save before generating automatic immunity nominees'));
   end if;
   return null;
  end if;
 end if;
 v_open:=((w.opened_at at time zone 'Africa/Lagos')::date+4+(s.schedule_wat->>'friday_nominations')::time) at time zone 'Africa/Lagos';
 v_close:=((w.opened_at at time zone 'Africa/Lagos')::date+5+(s.schedule_wat->>'saturday_voting')::time) at time zone 'Africa/Lagos';
 v_show:=((w.opened_at at time zone 'Africa/Lagos')::date+6+(s.schedule_wat->>'sunday_eviction')::time) at time zone 'Africa/Lagos';
 insert into public.stage08_nomination_rounds(season_id,week_number,round_type,status,opens_at,closes_at,evictions_scheduled,nominee_target)
 values(p_season_id,p_week_number,case when v_immunity then 'immunity' else 'normal' end,
  case when v_immunity then 'finalized' else 'open' end,v_open,v_close,v_e,case when v_immunity then 0 else v_e+2 end)
 on conflict(season_id,week_number) do update set season_id=excluded.season_id
 returning id into v_round;
 if v_immunity then
  insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source)
  select v_round,p_season_id,p_week_number,h.user_id,'immunity_auto'
  from public.housemates h where h.season_id=p_season_id and h.status='active'
   and h.user_id<>v_hoh and h.user_id<>v_saved
  on conflict(round_id,nominee_user_id) do nothing;
  update public.stage08_nomination_rounds set finalized_at=coalesce(finalized_at,clock_timestamp()) where id=v_round;
 end if;
 return v_round;
end $$;
revoke all on function public.stage08_open_nomination_round(uuid,smallint) from public,anon,authenticated;
grant execute on function public.stage08_open_nomination_round(uuid,smallint) to service_role;

commit;