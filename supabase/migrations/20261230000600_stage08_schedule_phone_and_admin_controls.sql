begin;

alter table public.stage08_vote_settings add column if not exists finale_show_at timestamptz;

create or replace function public.stage08_week_monday(p_opened_at timestamptz)
returns date language sql immutable set search_path=''
as $$
 select (p_opened_at at time zone 'Africa/Lagos')::date
   - (extract(isodow from p_opened_at at time zone 'Africa/Lagos')::integer-1)
$$;

create or replace function public.stage08_update_vote_settings(p_season_id uuid,p_settings jsonb)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if jsonb_typeof(p_settings)<>'object' then raise exception 'Settings must be an object'; end if;
 if coalesce((p_settings->>'live_payments_enabled')::boolean,false) then
  raise exception 'Live Paystack payments are locked until David confirms Nigerian legal clearance';
 end if;
 update public.stage08_vote_settings set
  vote_price_ngn=coalesce((p_settings->>'vote_price_ngn')::numeric,vote_price_ngn),
  free_votes_finale=coalesce((p_settings->>'free_votes_finale')::integer,free_votes_finale),
  account_submissions_per_minute=coalesce((p_settings->>'account_submissions_per_minute')::integer,account_submissions_per_minute),
  ip_review_submissions_per_minute=coalesce((p_settings->>'ip_review_submissions_per_minute')::integer,ip_review_submissions_per_minute),
  multi_account_ip_count=coalesce((p_settings->>'multi_account_ip_count')::integer,multi_account_ip_count),
  multi_account_window_minutes=coalesce((p_settings->>'multi_account_window_minutes')::integer,multi_account_window_minutes),
  multi_account_device_count=coalesce((p_settings->>'multi_account_device_count')::integer,multi_account_device_count),
  new_account_age_hours=coalesce((p_settings->>'new_account_age_hours')::integer,new_account_age_hours),
  new_account_units_threshold=coalesce((p_settings->>'new_account_units_threshold')::integer,new_account_units_threshold),
  spike_multiplier=coalesce((p_settings->>'spike_multiplier')::numeric,spike_multiplier),
  spike_min_submissions=coalesce((p_settings->>'spike_min_submissions')::integer,spike_min_submissions),
  webhook_signature_failures=coalesce((p_settings->>'webhook_signature_failures')::integer,webhook_signature_failures),
  webhook_failure_window_minutes=coalesce((p_settings->>'webhook_failure_window_minutes')::integer,webhook_failure_window_minutes),
  risk_thresholds_approved=coalesce((p_settings->>'risk_thresholds_approved')::boolean,risk_thresholds_approved),
  tiebreaker_game_id=coalesce((p_settings->>'tiebreaker_game_id')::uuid,tiebreaker_game_id),
  finale_show_at=coalesce((p_settings->>'finale_show_at')::timestamptz,finale_show_at),
  live_payments_enabled=false,updated_at=clock_timestamp()
 where season_id=p_season_id;
 if not found then raise exception 'Stage 8 settings not initialized for season'; end if;
end $$;
revoke all on function public.stage08_update_vote_settings(uuid,jsonb) from public,anon;
grant execute on function public.stage08_update_vote_settings(uuid,jsonb) to authenticated;

create or replace function public.stage08_open_nomination_round(p_season_id uuid,p_week_number smallint)
returns uuid language plpgsql security definer set search_path=''
as $$
declare s public.seasons; w public.season_weeks; v_e integer; v_monday date; v_open timestamptz; v_close timestamptz; v_round uuid; v_immunity boolean; v_hoh uuid; v_saved uuid;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into s from public.seasons where id=p_season_id;
 select * into w from public.season_weeks where season_id=p_season_id and week_number=p_week_number;
 select evictions_scheduled into v_e from public.stage08_eviction_plan where season_id=p_season_id and week_number=p_week_number;
 if not found or w.opened_at is null then raise exception 'Season week or eviction plan not initialized'; end if;
 if v_e=0 or p_week_number=s.season_weeks then return null; end if;
 v_monday:=public.stage08_week_monday(w.opened_at);
 v_immunity:=public.stage08_is_immunity_week(p_season_id,p_week_number);
 v_open:=((v_monday+4)+(s.schedule_wat->>'friday_nominations')::time) at time zone 'Africa/Lagos';
 v_close:=((v_monday+5)+(s.schedule_wat->>'saturday_voting')::time) at time zone 'Africa/Lagos';
 insert into public.stage08_nomination_rounds(season_id,week_number,round_type,status,opens_at,closes_at,evictions_scheduled,nominee_target)
 values(p_season_id,p_week_number,case when v_immunity then 'immunity' else 'normal' end,
  case when v_immunity then 'finalized' else 'open' end,v_open,v_close,v_e,case when v_immunity then 0 else v_e+2 end)
 on conflict(season_id,week_number) do update set season_id=excluded.season_id
 returning id into v_round;
 if v_immunity then
  select hoh_user_id,saved_housemate_user_id into v_hoh,v_saved from public.weekly_state where season_id=p_season_id and week_number=p_week_number;
  if v_hoh is null then raise exception 'Immunity week cannot open without the HOH'; end if;
  insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source)
  select v_round,p_season_id,p_week_number,h.user_id,'immunity_auto'
  from public.housemates h where h.season_id=p_season_id and h.status='active' and h.user_id<>v_hoh
   and (v_saved is null or h.user_id<>v_saved)
  on conflict(round_id,nominee_user_id) do nothing;
  update public.stage08_nomination_rounds set finalized_at=clock_timestamp() where id=v_round;
 end if;
 return v_round;
end $$;
revoke all on function public.stage08_open_nomination_round(uuid,smallint) from public,anon,authenticated;
grant execute on function public.stage08_open_nomination_round(uuid,smallint) to service_role;

create or replace function public.stage08_open_vote_round(p_season_id uuid,p_week_number smallint,p_round_type text default 'eviction')
returns uuid language plpgsql security definer set search_path=''
as $$
declare s public.seasons; w public.season_weeks; n public.stage08_nomination_rounds; v_show timestamptz; v_open timestamptz;
 v_nominees uuid[]; v_e integer; v_id uuid; v_monday date; v_finale_at timestamptz;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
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
 if cardinality(v_nominees)<v_e+2 and p_round_type<>'finale' then raise exception 'Nominee list is smaller than scheduled eviction count plus two'; end if;
 insert into public.stage08_vote_rounds(season_id,week_number,round_type,status,nominee_user_ids,evictions_scheduled,opens_at,closes_at,show_at)
 values(p_season_id,p_week_number,p_round_type,case when clock_timestamp()>=v_open then 'open' else 'scheduled' end,
  v_nominees,v_e,v_open,v_show,v_show)
 on conflict(season_id,week_number,round_type) do update set nominee_user_ids=excluded.nominee_user_ids
 returning id into v_id;
 return v_id;
end $$;
revoke all on function public.stage08_open_vote_round(uuid,smallint,text) from public,anon,authenticated;
grant execute on function public.stage08_open_vote_round(uuid,smallint,text) to service_role;

create or replace function public.stage08_process_due()
returns void language plpgsql security definer set search_path=''
as $$
declare s record; w record; v_round uuid; v_nom public.stage08_nomination_rounds; v_vote public.stage08_vote_rounds;
 v_tie record; v_plan integer; v_open timestamptz; v_show timestamptz; v_monday date; v_finale_at timestamptz;
begin
 perform set_config('request.jwt.claim.role','service_role',true);
 for v_tie in
  select t.id from public.stage08_tiebreakers t join public.game_sessions g on g.id=t.session_id
  where t.status='open' and clock_timestamp()>=g.closes_at
 loop
  perform public.stage08_finalize_tiebreaker(v_tie.id);
 end loop;
 for s in select * from public.seasons where phase in ('live','finale') and current_week>0 and not is_paused loop
  select * into w from public.season_weeks where season_id=s.id and week_number=s.current_week;
  if not found or w.opened_at is null then continue; end if;
  v_monday:=public.stage08_week_monday(w.opened_at);
  select evictions_scheduled into v_plan from public.stage08_eviction_plan where season_id=s.id and week_number=s.current_week;
  if s.current_week=s.season_weeks then
   select finale_show_at into v_finale_at from public.stage08_vote_settings where season_id=s.id;
   if v_finale_at is null then
    if not exists(select 1 from public.stage08_admin_alerts where season_id=s.id and alert_type='finale_timestamp_missing' and resolved_at is null) then
     insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
     values(s.id,s.current_week,'finale_timestamp_missing','critical',jsonb_build_object('action_required','Configure finale_show_at in Stage 8 vote settings'));
    end if;
    continue;
   end if;
   select id into v_round from public.stage08_vote_rounds where season_id=s.id and week_number=s.current_week and round_type='finale';
   if v_round is null and clock_timestamp()>=v_finale_at-interval '24 hours' then v_round:=public.stage08_open_vote_round(s.id,s.current_week,'finale'); end if;
   if v_round is not null then
    update public.stage08_vote_rounds set status='open' where id=v_round and status='scheduled' and clock_timestamp()>=opens_at;
    select * into v_vote from public.stage08_vote_rounds where id=v_round;
    if clock_timestamp()>=v_vote.show_at and v_vote.status<>'published' then perform public.stage08_run_finale(v_round); end if;
   end if;
   continue;
  end if;
  v_show:=((v_monday+6)+(s.schedule_wat->>'sunday_eviction')::time) at time zone 'Africa/Lagos';
  if coalesce(v_plan,0)=0 then
   if clock_timestamp()>=v_show then perform public.stage08_publish_no_eviction_show(s.id,s.current_week); end if;
   continue;
  end if;
  select id into v_round from public.stage08_nomination_rounds where season_id=s.id and week_number=s.current_week;
  if v_round is null then
   v_open:=((v_monday+4)+(s.schedule_wat->>'friday_nominations')::time) at time zone 'Africa/Lagos';
   if clock_timestamp()>=v_open then v_round:=public.stage08_open_nomination_round(s.id,s.current_week); end if;
  end if;
  if v_round is not null then
   select * into v_nom from public.stage08_nomination_rounds where id=v_round;
   if v_nom.round_type='normal' and v_nom.status='open' and clock_timestamp()>=v_nom.closes_at then perform public.stage08_finalize_nominations(v_round); end if;
   select id into v_round from public.stage08_vote_rounds where season_id=s.id and week_number=s.current_week and round_type='eviction';
   if v_round is null and exists(select 1 from public.stage08_nomination_rounds where season_id=s.id and week_number=s.current_week and status='finalized') then
    v_round:=public.stage08_open_vote_round(s.id,s.current_week,'eviction');
   end if;
   if v_round is not null then
    update public.stage08_vote_rounds set status='open' where id=v_round and status='scheduled' and clock_timestamp()>=opens_at;
    select * into v_vote from public.stage08_vote_rounds where id=v_round;
    if clock_timestamp()>=v_vote.show_at and v_vote.status<>'published' then perform public.stage08_run_eviction_show(v_round); end if;
   end if;
  end if;
 end loop;
end $$;
revoke all on function public.stage08_process_due() from public,anon,authenticated;
grant execute on function public.stage08_process_due() to service_role;

-- The HOH power expires when the next week starts and cannot be used after show publication.
create or replace function public.stage08_apply_hoh_rating_move(
 p_season_id uuid,p_week_number smallint,p_target_user_id uuid,p_delta smallint
) returns text language plpgsql security definer set search_path=''
as $$
declare v_hoh uuid; v_previous_target uuid; v_current_week smallint;
begin
 if auth.uid() is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'housemate' then raise exception using errcode='42501',message='HOH housemate access required'; end if;
 if p_delta not in (-1,1) then raise exception 'Rating move must be +1 or -1'; end if;
 if public.stage08_is_immunity_week(p_season_id,p_week_number) then raise exception 'HOH rating power is disabled during immunity weeks'; end if;
 select current_week into v_current_week from public.seasons where id=p_season_id and phase='live';
 if v_current_week is null or v_current_week<>p_week_number then raise exception 'HOH rating power expires when the next week starts'; end if;
 if exists(select 1 from public.stage08_eviction_results where season_id=p_season_id and week_number=p_week_number) then raise exception 'Rating move is closed after the eviction show'; end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=p_season_id and week_number=p_week_number;
 if v_hoh is null or v_hoh<>auth.uid() then raise exception using errcode='42501',message='Only this week’s HOH may use the rating move'; end if;
 if p_target_user_id=auth.uid() then raise exception 'HOH cannot target themselves'; end if;
 if not exists(select 1 from public.housemates where season_id=p_season_id and user_id=p_target_user_id and status='active') then raise exception 'Target must be an active housemate'; end if;
 select target_user_id into v_previous_target from public.stage08_rating_moves where season_id=p_season_id and week_number=p_week_number-1;
 if v_previous_target=p_target_user_id then raise exception 'The same housemate cannot be targeted two weeks running'; end if;
 insert into public.stage08_rating_moves(season_id,week_number,hoh_user_id,target_user_id,delta)
 values(p_season_id,p_week_number,auth.uid(),p_target_user_id,p_delta);
 update public.stage08_housemate_ratings set rating=greatest(0,least(100,rating+p_delta)),updated_at=clock_timestamp()
 where season_id=p_season_id and housemate_user_id=p_target_user_id;
 return 'recorded';
end $$;
revoke all on function public.stage08_apply_hoh_rating_move(uuid,smallint,uuid,smallint) from public,anon;
grant execute on function public.stage08_apply_hoh_rating_move(uuid,smallint,uuid,smallint) to authenticated;

-- An account can claim only the phone currently verified by Supabase Auth.
create or replace function public.stage08_sync_verified_phone_claim()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.phone is null or new.phone_confirmed_at is null then
  delete from public.stage08_viewer_phone_claims where user_id=new.id;
 else
  insert into public.stage08_viewer_phone_claims(user_id,phone_e164,verified_at)
  values(new.id,new.phone,new.phone_confirmed_at)
  on conflict(user_id) do update set phone_e164=excluded.phone_e164,verified_at=excluded.verified_at;
 end if;
 return new;
exception when unique_violation then
 raise exception using errcode='23505',message='Verified phone number is already claimed by another voting account';
end $$;
create trigger stage08_sync_auth_phone after insert or update of phone,phone_confirmed_at on auth.users
for each row execute function public.stage08_sync_verified_phone_claim();

create or replace function public.stage08_get_vote_balance(p_round_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_free integer; v_paid integer; v_total integer;
begin
 if v_user is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'viewer' then raise exception using errcode='42501',message='Viewer role required'; end if;
 select coalesce(sum(vote_delta) filter(where funding_source='free'),0)::integer,
  coalesce(sum(vote_delta) filter(where funding_source='paid'),0)::integer,
  coalesce(sum(vote_delta),0)::integer into v_free,v_paid,v_total
 from public.stage08_vote_ledger where round_id=p_round_id and user_id=v_user;
 return jsonb_build_object('free_votes',greatest(v_free,0),'paid_votes',greatest(v_paid,0),'available_votes',greatest(v_total,0));
end $$;
revoke all on function public.stage08_get_vote_balance(uuid) from public,anon;
grant execute on function public.stage08_get_vote_balance(uuid) to authenticated;

-- Require every intervening week to have a published show before a multi-week advance.
create or replace function public.stage08_guard_week_advance()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.current_week>old.current_week and old.current_week>0 then
  if exists(select 1 from generate_series(old.current_week,new.current_week-1) w
    where not exists(select 1 from public.stage08_eviction_results r where r.season_id=old.id and r.week_number=w)) then
   raise exception using errcode='55000',message='Every previous week must publish its eviction/show result before advancing';
  end if;
  if exists(select 1 from public.stage08_vote_review_holds h join public.stage08_vote_rounds r on r.id=h.round_id
    where r.season_id=old.id and r.week_number between old.current_week and new.current_week-1 and h.status='open') then
   raise exception using errcode='55000',message='Week cannot advance while vote review holds remain open';
  end if;
  if exists(select 1 from public.stage08_tiebreakers where season_id=old.id and week_number between old.current_week and new.current_week-1 and status in ('open','admin_decision_required')) then
   raise exception using errcode='55000',message='Week cannot advance while a tiebreaker remains unresolved';
  end if;
 end if;
 return new;
end $$;

commit;