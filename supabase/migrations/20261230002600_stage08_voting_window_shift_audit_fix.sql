begin;

create or replace function public.stage08_open_vote_round(p_season_id uuid,p_week_number smallint,p_round_type text default 'eviction')
returns uuid language plpgsql security definer set search_path=''
as $$
declare s public.seasons; w public.season_weeks; n public.stage08_nomination_rounds; v_show timestamptz; v_open timestamptz;
 v_nominees uuid[]; v_e integer; v_id uuid; v_monday date; v_finale_at timestamptz; v_now timestamptz; v_scheduled_show timestamptz;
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
 v_scheduled_show:=v_show;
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
    jsonb_build_object('previous_show_at',v_scheduled_show,'new_show_at',v_show,'reason','Nomination tiebreaker or late finalization delayed voting; preserve the full 24-hour window'));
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
