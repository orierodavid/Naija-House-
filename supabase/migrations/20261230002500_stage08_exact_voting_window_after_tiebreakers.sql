begin;

-- Reserve the final minute before voting for the 60-second nomination tiebreaker.
create or replace function public.stage08_open_nomination_round(p_season_id uuid,p_week_number smallint)
returns uuid language plpgsql security definer set search_path=''
as $$
declare s public.seasons; w public.season_weeks; v_e integer; v_open timestamptz; v_close timestamptz;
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
 v_close:=(((w.opened_at at time zone 'Africa/Lagos')::date+5+(s.schedule_wat->>'saturday_voting')::time) at time zone 'Africa/Lagos')-interval '60 seconds';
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

create or replace function public.stage08_open_vote_round(p_season_id uuid,p_week_number smallint,p_round_type text default 'eviction')
returns uuid language plpgsql security definer set search_path=''
as $$
declare s public.seasons; w public.season_weeks; n public.stage08_nomination_rounds; v_show timestamptz; v_open timestamptz;
 v_nominees uuid[]; v_e integer; v_id uuid; v_monday date; v_finale_at timestamptz; v_now timestamptz;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select id into v_id from public.stage08_vote_rounds where season_id=p_season_id and week_number=p_week_number and round_type=p_round_type;
 if v_id is not null then return v_id; end if;
 select * into s from public.seasons where id=p_season_id;
 select * into w from public.season_weeks where season_id=p_season_id and week_number=p_week_number;
 if not found or w.opened_at is null then raise exception 'Season week not initialized'; end if;
 v_monday:=public.stage08_week_monday(w.opened_at);
 if p_round_type='finale' then
  select finale_show_at into v_finale_at from public.stage08_vote_settings where season_id=p_season_id;
  if v_finale_at is null then raise exception 'Admin must configure the live finale timestamp before opening finale voting'; end if;
  v_show:=v_finale_at;
  select array_agg(user_id order by user_id) into v_nominees from public.housemates where season_id=p_season_id and status='active';
  if cardinality(v_nominees)<>s.finalists then raise exception 'Finale requires exactly % active finalists; found %',s.finalists,cardinality(v_nominees); end if;
  v_e:=0;
 else
  v_show:=((v_monday+6)+(s.schedule_wat->>'sunday_eviction')::time) at time zone 'Africa/Lagos';
  select * into n from public.stage08_nomination_rounds where season_id=p_season_id and week_number=p_week_number;
  if not found or n.status<>'finalized' then raise exception 'Nominations must be finalized before voting opens'; end if;
  select array_agg(nominee_user_id order by nominee_user_id) into v_nominees from public.stage08_nominees where round_id=n.id;
  select evictions_scheduled into v_e from public.stage08_eviction_plan where season_id=p_season_id and week_number=p_week_number;
 end if;
 v_open:=v_show-interval '24 hours';
 v_now:=clock_timestamp();
 if v_now>v_open then
  v_open:=v_now;
  v_show:=v_now+interval '24 hours';
  if p_round_type='finale' then
   update public.stage08_vote_settings set finale_show_at=v_show,updated_at=clock_timestamp() where season_id=p_season_id;
   insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
   values(p_season_id,p_week_number,'finale_show_shifted_for_full_voting_window','warning',
    jsonb_build_object('previous_show_at',v_finale_at,'new_show_at',v_show,'reason','Voting opened later than scheduled; preserve the full 24-hour window'));
  else
   insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
   values(p_season_id,p_week_number,'eviction_show_shifted_for_full_voting_window','warning',
    jsonb_build_object('previous_show_at',v_show-interval '24 hours','new_show_at',v_show,'reason','Nomination tiebreaker or late finalization delayed voting; preserve the full 24-hour window'));
  end if;
 end if;
 if cardinality(v_nominees)<v_e+2 and p_round_type<>'finale' then raise exception 'Nominee list is smaller than scheduled eviction count plus two'; end if;
 insert into public.stage08_vote_rounds(season_id,week_number,round_type,status,nominee_user_ids,evictions_scheduled,opens_at,closes_at,show_at)
 values(p_season_id,p_week_number,p_round_type,case when v_now>=v_open then 'open' else 'scheduled' end,
  v_nominees,v_e,v_open,v_show,v_show)
 returning id into v_id;
 return v_id;
end $$;
revoke all on function public.stage08_open_vote_round(uuid,smallint,text) from public,anon,authenticated;
grant execute on function public.stage08_open_vote_round(uuid,smallint,text) to service_role;

commit;