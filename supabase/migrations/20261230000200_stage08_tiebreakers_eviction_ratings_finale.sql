begin;

-- Every viewer gets a round-scoped free grant when they verify their phone or a round opens.
create or replace function public.stage08_grant_free_votes(p_round_id uuid,p_user_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; s public.seasons; v_free integer; 
begin
 select * into r from public.stage08_vote_rounds where id=p_round_id;
 if not found then return; end if;
 select * into s from public.seasons where id=r.season_id;
 if r.round_type='finale' then
  select free_votes_finale into v_free from public.stage08_vote_settings where season_id=r.season_id;
 else
  v_free:=s.free_votes_per_eviction*r.evictions_scheduled;
 end if;
 if coalesce(v_free,0)>0 then
  insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_vote_delta,funding_source,metadata)
  values(r.season_id,r.id,p_user_id,'free_grant',v_free,0,'free',jsonb_build_object('grant_type',r.round_type))
  on conflict do nothing;
 end if;
end $$;
revoke all on function public.stage08_grant_free_votes(uuid,uuid) from public,anon,authenticated;
grant execute on function public.stage08_grant_free_votes(uuid,uuid) to service_role;

create or replace function public.stage08_grant_free_on_round()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_user record;
begin
 for v_user in
  select c.user_id from public.stage08_viewer_phone_claims c
  join auth.users u on u.id=c.user_id
  where coalesce(u.raw_app_meta_data->>'role','')='viewer'
 loop
  perform public.stage08_grant_free_votes(new.id,v_user.user_id);
 end loop;
 return new;
end $$;
create trigger stage08_round_free_grant after insert on public.stage08_vote_rounds
for each row execute function public.stage08_grant_free_on_round();

create or replace function public.stage08_grant_free_on_phone()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_round record;
begin
 for v_round in select id from public.stage08_vote_rounds where season_id=(
   select season_id from public.stage08_vote_rounds where id=(
    select id from public.stage08_vote_rounds where season_id=(
     select season_id from public.housemates where user_id=new.user_id limit 1
    ) order by created_at desc limit 1
   )
  ) and status in ('scheduled','open')
 loop
  perform public.stage08_grant_free_votes(v_round.id,new.user_id);
 end loop;
 return new;
end $$;
-- The user may be a viewer with no housemate row; grant across every currently open viewer round.
create or replace function public.stage08_grant_free_on_phone()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_round record;
begin
 for v_round in select id from public.stage08_vote_rounds where status in ('scheduled','open')
 loop
  perform public.stage08_grant_free_votes(v_round.id,new.user_id);
 end loop;
 return new;
end $$;
create trigger stage08_phone_free_grant after insert or update on public.stage08_viewer_phone_claims
for each row execute function public.stage08_grant_free_on_phone();

-- Idempotency is checked before the rate limit, so a retried double-tap returns the first outcome.
create or replace function public.stage08_cast_votes(
 p_round_id uuid,p_idempotency_key uuid,p_allocations jsonb,p_ip_hash text default null,p_device_hash text default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; s public.stage08_vote_settings; v_user uuid:=auth.uid();
 v_units integer:=0; v_balance integer; v_free integer; v_remaining integer; v_take integer;
 v_item jsonb; v_candidate uuid; v_hold uuid; v_reasons text[]:='{}'; v_submission uuid;
 v_created timestamptz; v_ip_count integer; v_multi integer; v_device_multi integer;
 v_spike numeric; v_avg numeric; p record;
begin
 if v_user is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'viewer' then raise exception using errcode='42501',message='Viewer role required'; end if;
 if jsonb_typeof(p_allocations)<>'array' or jsonb_array_length(p_allocations)=0 then raise exception 'At least one vote allocation is required'; end if;
 select * into r from public.stage08_vote_rounds where id=p_round_id for update;
 if not found or r.status<>'open' or clock_timestamp()<r.opens_at or clock_timestamp()>=r.closes_at then raise exception 'Voting is not open'; end if;
 select id into v_submission from public.stage08_vote_submissions where round_id=r.id and user_id=v_user and idempotency_key=p_idempotency_key;
 if v_submission is not null then
  return jsonb_build_object('status','duplicate','submission_id',v_submission,'credited',false);
 end if;
 perform public.stage08_claim_verified_phone(v_user);
 select * into s from public.stage08_vote_settings where season_id=r.season_id;
 if not found then raise exception 'Vote settings missing'; end if;
 select coalesce(sum(vote_delta),0)::integer into v_balance from public.stage08_vote_ledger where round_id=r.id and user_id=v_user;
 select coalesce(sum(vote_delta),0)::integer into v_free from public.stage08_vote_ledger where round_id=r.id and user_id=v_user and funding_source='free';
 for v_item in select value from jsonb_array_elements(p_allocations) loop
  v_candidate:=(v_item->>'nominee_user_id')::uuid;
  v_take:=(v_item->>'votes')::integer;
  if v_take is null or v_take<1 or not (v_candidate=any(r.nominee_user_ids)) then raise exception 'Invalid nominee allocation'; end if;
  v_units:=v_units+v_take;
 end loop;
 if v_units>v_balance then raise exception using errcode='22023',message='Insufficient vote balance'; end if;
 if (select count(*) from jsonb_array_elements(p_allocations))<>(select count(distinct (value->>'nominee_user_id')::uuid) from jsonb_array_elements(p_allocations)) then raise exception 'Duplicate nominee allocations are not allowed'; end if;
 if (select count(*) from public.stage08_vote_rate_events where user_id=v_user and created_at>clock_timestamp()-interval '1 minute')>=s.account_submissions_per_minute then
  raise exception using errcode='42900',message='Vote submission rate limit exceeded';
 end if;
 insert into public.stage08_vote_submissions(round_id,user_id,idempotency_key) values(r.id,v_user,p_idempotency_key)
 on conflict(round_id,user_id,idempotency_key) do nothing returning id into v_submission;
 if v_submission is null then return jsonb_build_object('status','duplicate','credited',false); end if;
 insert into public.stage08_vote_rate_events(round_id,user_id,ip_hash,device_hash,submitted_units)
 values(r.id,v_user,p_ip_hash,p_device_hash,v_units);
 if p_ip_hash is not null then
  select count(*) into v_ip_count from public.stage08_vote_rate_events where ip_hash=p_ip_hash and created_at>clock_timestamp()-interval '1 minute';
  if v_ip_count>s.ip_review_submissions_per_minute then v_reasons:=array_append(v_reasons,'ip_submission_burst'); end if;
  if s.risk_thresholds_approved then
   select count(distinct user_id) into v_multi from public.stage08_vote_rate_events where ip_hash=p_ip_hash and created_at>clock_timestamp()-make_interval(mins=>s.multi_account_window_minutes);
   if v_multi>=s.multi_account_ip_count then v_reasons:=array_append(v_reasons,'multiple_accounts_same_ip'); end if;
  end if;
 end if;
 if p_device_hash is not null and s.risk_thresholds_approved then
  select count(distinct user_id) into v_device_multi from public.stage08_vote_rate_events where device_hash=p_device_hash and created_at>clock_timestamp()-make_interval(mins=>s.multi_account_window_minutes);
  if v_device_multi>=s.multi_account_device_count then v_reasons:=array_append(v_reasons,'multiple_accounts_same_device'); end if;
 end if;
 select created_at into v_created from auth.users where id=v_user;
 if s.risk_thresholds_approved and v_created>clock_timestamp()-make_interval(hours=>s.new_account_age_hours) and v_units>s.new_account_units_threshold then
  v_reasons:=array_append(v_reasons,'new_account_high_vote_units');
 end if;
 if s.risk_thresholds_approved then
  select count(*) into v_ip_count from public.stage08_vote_rate_events where user_id=v_user and created_at>clock_timestamp()-interval '5 minutes';
  select coalesce(avg(cnt),0) into v_avg from (
   select date_trunc('minute',created_at) m,count(*) cnt from public.stage08_vote_rate_events
   where user_id=v_user and created_at>clock_timestamp()-interval '65 minutes' and created_at<=clock_timestamp()-interval '5 minutes'
   group by 1
  ) q;
  v_spike:=case when v_avg=0 then s.spike_min_submissions else v_avg*s.spike_multiplier end;
  if v_ip_count>=s.spike_min_submissions and v_ip_count>=v_spike then v_reasons:=array_append(v_reasons,'abnormal_account_spike'); end if;
 end if;
 if cardinality(v_reasons)>0 then
  insert into public.stage08_vote_review_holds(round_id,user_id,submission_id,reason_codes)
  values(r.id,v_user,v_submission,v_reasons) returning id into v_hold;
 end if;
 for v_item in select value from jsonb_array_elements(p_allocations) loop
  v_candidate:=(v_item->>'nominee_user_id')::uuid; v_remaining:=(v_item->>'votes')::integer;
  v_take:=least(v_remaining,greatest(v_free,0));
  if v_take>0 then
   insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,funding_source,submission_id,hold_id)
   values(r.season_id,r.id,v_user,'cast',-v_take,v_candidate,v_take,'free',v_submission,v_hold);
   v_remaining:=v_remaining-v_take; v_free:=v_free-v_take;
  end if;
  for p in select source_payment_id,sum(vote_delta)::integer available
   from public.stage08_vote_ledger where round_id=r.id and user_id=v_user and funding_source='paid' and source_payment_id is not null
   group by source_payment_id having sum(vote_delta)>0 order by min(created_at)
  loop
   exit when v_remaining=0;
   v_take:=least(v_remaining,p.available);
   if v_take>0 then
    insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,funding_source,source_payment_id,submission_id,hold_id)
    values(r.season_id,r.id,v_user,'cast',-v_take,v_candidate,v_take,'paid',p.source_payment_id,v_submission,v_hold);
    v_remaining:=v_remaining-v_take;
   end if;
  end loop;
  if v_remaining>0 then raise exception 'Vote balance allocation failed'; end if;
 end loop;
 return jsonb_build_object('status',case when v_hold is null then 'accepted' else 'held_for_review' end,'submission_id',v_submission,'hold_id',v_hold);
end $$;
revoke all on function public.stage08_cast_votes(uuid,uuid,jsonb,text,text) from public,anon;
grant execute on function public.stage08_cast_votes(uuid,uuid,jsonb,text,text) to authenticated;

-- A tiebreaker is the same Stage 5 timed game engine, restricted at the database boundary
-- to the candidates in this tie session. A tie after the 60-second game blocks publication.
create or replace function public.stage08_finalize_tiebreaker(p_tiebreaker_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare t public.stage08_tiebreakers; s public.game_sessions; v_top integer; v_bottom integer; v_tied uuid[];
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into t from public.stage08_tiebreakers where id=p_tiebreaker_id for update;
 if not found or t.status<>'open' then raise exception 'Tiebreaker is not open'; end if;
 select * into s from public.game_sessions where id=t.session_id for update;
 if clock_timestamp()<s.closes_at then raise exception '60-second tiebreaker has not ended'; end if;
 insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at,server_score,status,submitted_at)
 select s.id,s.season_id,x,s.closes_at,s.closes_at,0,'absent',s.closes_at
 from unnest(t.candidate_user_ids) x
 on conflict(session_id,user_id) do nothing;
 select max(a.server_score),min(a.server_score) into v_top,v_bottom from public.game_attempts a
 where a.session_id=s.id and a.user_id=any(t.candidate_user_ids) and a.status in ('submitted','absent');
 if t.tie_kind='eviction' then
  select array_agg(user_id order by user_id) into v_tied from public.game_attempts
  where session_id=s.id and user_id=any(t.candidate_user_ids) and status in ('submitted','absent') and server_score=v_bottom;
 else
  select array_agg(user_id order by user_id) into v_tied from public.game_attempts
  where session_id=s.id and user_id=any(t.candidate_user_ids) and status in ('submitted','absent') and server_score=v_top;
 end if;
 update public.game_sessions set status=case when cardinality(v_tied)>1 then 'tiebreaker_pending' else 'completed' end,
  completed_at=clock_timestamp(),result=jsonb_build_object('stage08_tiebreaker_id',t.id,'tied_user_ids',v_tied,'top_score',v_top,'bottom_score',v_bottom)
 where id=s.id;
 if cardinality(v_tied)>1 then
  update public.stage08_tiebreakers set status='admin_decision_required',remaining_tied_user_ids=v_tied where id=t.id;
  insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
  values(t.season_id,t.week_number,'stage08_tiebreaker_still_tied','critical',jsonb_build_object('tiebreaker_id',t.id,'tied_user_ids',v_tied,'admin_action_required',true));
  return jsonb_build_object('status','admin_decision_required','tied_user_ids',v_tied);
 end if;
 update public.stage08_tiebreakers set status='resolved',winner_user_id=v_tied[1],remaining_tied_user_ids='{}'::uuid[],resolved_at=clock_timestamp() where id=t.id;
 if t.tie_kind='nomination' then
  insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,nomination_points)
  values((t.context->>'round_id')::uuid,t.season_id,t.week_number,v_tied[1],'nomination_tiebreaker',coalesce((t.context->>'cutoff_points')::integer,0))
  on conflict(round_id,nominee_user_id) do nothing;
  update public.stage08_nomination_rounds set status='finalized',finalized_at=clock_timestamp() where id=(t.context->>'round_id')::uuid;
 elsif t.tie_kind='eviction' then
  update public.stage08_vote_rounds set tie_resolution=tie_resolution||jsonb_build_object('tiebreaker_id',t.id,'evicted_user_id',v_tied[1]) where id=(t.context->>'round_id')::uuid;
 elsif t.tie_kind='finale' then
  update public.stage08_vote_rounds set tie_resolution=tie_resolution||jsonb_build_object('tiebreaker_id',t.id,'rank_first_user_id',v_tied[1]) where id=(t.context->>'round_id')::uuid;
 end if;
 return jsonb_build_object('status','resolved','winner_user_id',v_tied[1]);
end $$;
revoke all on function public.stage08_finalize_tiebreaker(uuid) from public,anon,authenticated;
grant execute on function public.stage08_finalize_tiebreaker(uuid) to service_role;

create or replace function public.stage08_resolve_tiebreaker_admin(p_tiebreaker_id uuid,p_selected_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare t public.stage08_tiebreakers;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reason is required'; end if;
 select * into t from public.stage08_tiebreakers where id=p_tiebreaker_id for update;
 if not found or t.status<>'admin_decision_required' or not (p_selected_user_id=any(t.remaining_tied_user_ids)) then
  raise exception 'Choose only a housemate still tied after the 60-second game';
 end if;
 update public.stage08_tiebreakers set status='resolved',winner_user_id=p_selected_user_id,
  decided_by=auth.uid(),decision_reason=btrim(p_reason),resolved_at=clock_timestamp() where id=t.id;
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 values(t.season_id,t.week_number,'stage08_tiebreaker_admin_decision','info',
  jsonb_build_object('tiebreaker_id',t.id,'selected_user_id',p_selected_user_id,'reason',btrim(p_reason),'tie_kind',t.tie_kind));
 if t.tie_kind='nomination' then
  insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,nomination_points)
  values((t.context->>'round_id')::uuid,t.season_id,t.week_number,p_selected_user_id,'nomination_tiebreaker',coalesce((t.context->>'cutoff_points')::integer,0))
  on conflict(round_id,nominee_user_id) do nothing;
  update public.stage08_nomination_rounds set status='finalized',finalized_at=clock_timestamp() where id=(t.context->>'round_id')::uuid;
 elsif t.tie_kind='eviction' then
  update public.stage08_vote_rounds set tie_resolution=tie_resolution||jsonb_build_object('tiebreaker_id',t.id,'evicted_user_id',p_selected_user_id) where id=(t.context->>'round_id')::uuid;
 elsif t.tie_kind='finale' then
  update public.stage08_vote_rounds set tie_resolution=tie_resolution||jsonb_build_object('tiebreaker_id',t.id,'rank_first_user_id',p_selected_user_id) where id=(t.context->>'round_id')::uuid;
 end if;
end $$;
revoke all on function public.stage08_resolve_tiebreaker_admin(uuid,uuid,text) from public,anon;
grant execute on function public.stage08_resolve_tiebreaker_admin(uuid,uuid,text) to authenticated;

create or replace function public.stage08_apply_hoh_rating_move(
 p_season_id uuid,p_week_number smallint,p_target_user_id uuid,p_delta smallint
) returns text language plpgsql security definer set search_path=''
as $$
declare v_hoh uuid; v_previous_target uuid;
begin
 if auth.uid() is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'housemate' then raise exception using errcode='42501',message='HOH housemate access required'; end if;
 if p_delta not in (-1,1) then raise exception 'Rating move must be +1 or -1'; end if;
 if public.stage08_is_immunity_week(p_season_id,p_week_number) then raise exception 'HOH rating power is disabled during immunity weeks'; end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=p_season_id and week_number=p_week_number;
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

create or replace function public.stage08_open_vote_round(p_season_id uuid,p_week_number smallint,p_round_type text default 'eviction')
returns uuid language plpgsql security definer set search_path=''
as $$
declare s public.seasons; w public.season_weeks; n public.stage08_nomination_rounds; v_show timestamptz; v_open timestamptz;
 v_nominees uuid[]; v_e integer; v_id uuid; v_free integer;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into s from public.seasons where id=p_season_id;
 select * into w from public.season_weeks where season_id=p_season_id and week_number=p_week_number;
 if not found or w.opened_at is null then raise exception 'Season week not initialized'; end if;
 v_show:=((w.opened_at at time zone 'Africa/Lagos')::date+6+(s.schedule_wat->>'sunday_eviction')::time) at time zone 'Africa/Lagos';
 v_open:=v_show-make_interval(hours=>s.vote_window_hours);
 if p_round_type='finale' then
  select array_agg(user_id order by user_id) into v_nominees from public.housemates where season_id=p_season_id and status='active';
  if cardinality(v_nominees)<>s.finalists then raise exception 'Finale requires exactly % active finalists; found %',s.finalists,cardinality(v_nominees); end if;
  v_e:=0;
 else
  select * into n from public.stage08_nomination_rounds where season_id=p_season_id and week_number=p_week_number;
  if not found or n.status<>'finalized' then raise exception 'Nominations must be finalized before voting opens'; end if;
  select array_agg(nominee_user_id order by nominee_user_id) into v_nominees from public.stage08_nominees where round_id=n.id;
  select evictions_scheduled into v_e from public.stage08_eviction_plan where season_id=p_season_id and week_number=p_week_number;
 end if;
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

create or replace function public.stage08_run_eviction_show(p_round_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; v_e integer; v_tallies jsonb; v_cutoff bigint; v_tied uuid[]; v_evicted uuid[];
 v_hoh uuid; v_move public.stage08_rating_moves; v_hold integer; v_tie uuid; v_ranked uuid[];
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_vote_rounds where id=p_round_id for update;
 if not found or r.round_type<>'eviction' or r.status not in ('open','closed','tiebreaker_pending') then raise exception 'Eviction round is not ready'; end if;
 if clock_timestamp()<r.show_at then raise exception 'Eviction show is not due yet'; end if;
 select count(*) into v_hold from public.stage08_vote_review_holds where round_id=r.id and status='open';
 if v_hold>0 then
  update public.stage08_vote_rounds set status='blocked' where id=r.id;
  return jsonb_build_object('status','blocked','reason','Open vote review holds prevent publication','open_holds',v_hold);
 end if;
 if r.status='tiebreaker_pending' and not exists(select 1 from public.stage08_tiebreakers t where t.season_id=r.season_id and t.week_number=r.week_number and t.tie_kind='eviction' and t.status='resolved' and t.context->>'round_id'=r.id::text) then
  return jsonb_build_object('status','tiebreaker_pending');
 end if;
 v_e:=r.evictions_scheduled;
 select coalesce(jsonb_object_agg(candidate_user_id::text,votes),'{}'::jsonb) into v_tallies from (
  select l.candidate_user_id,sum(l.candidate_vote_delta)::bigint votes
  from public.stage08_vote_ledger l left join public.stage08_vote_review_holds h on h.id=l.hold_id
  where l.round_id=r.id and l.candidate_user_id is not null and l.entry_type in ('cast','refund_reversal')
   and (l.hold_id is null or h.status='released')
  group by l.candidate_user_id
 ) q;
 with totals as (
  select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
  from unnest(r.nominee_user_ids) u
  left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
  left join public.stage08_vote_review_holds h on h.id=l.hold_id
  where l.id is null or l.hold_id is null or h.status='released'
  group by u
 )
 select votes into v_cutoff from totals order by votes asc,nominee offset greatest(v_e-1,0) limit 1;
 if v_e>0 then
  with totals as (
   select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
   from unnest(r.nominee_user_ids) u
   left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
   left join public.stage08_vote_review_holds h on h.id=l.hold_id
   where l.id is null or l.hold_id is null or h.status='released'
   group by u
  )
  select array_agg(nominee order by nominee) into v_tied from totals where votes=v_cutoff;
  if cardinality(v_tied)>1 and not (r.tie_resolution ? 'evicted_user_id') then
   v_tie:=public.stage08_open_tiebreaker(r.season_id,r.week_number,'eviction',v_tied,jsonb_build_object('round_id',r.id,'evictions',v_e,'cutoff_votes',v_cutoff));
   update public.stage08_vote_rounds set status='tiebreaker_pending' where id=r.id;
   return jsonb_build_object('status','tiebreaker_pending','tiebreaker_id',v_tie,'tied_user_ids',v_tied);
  end if;
  if cardinality(v_tied)=1 then
   with totals as (
    select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
    from unnest(r.nominee_user_ids) u left join public.stage08_vote_ledger l
     on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
    left join public.stage08_vote_review_holds h on h.id=l.hold_id
    where l.id is null or l.hold_id is null or h.status='released' group by u
   )
   select array_agg(nominee order by votes asc,nominee) into v_evicted from totals;
   v_evicted:=v_evicted[1:v_e];
  else
   v_evicted:=array[(r.tie_resolution->>'evicted_user_id')::uuid];
   with totals as (
    select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
    from unnest(r.nominee_user_ids) u left join public.stage08_vote_ledger l
     on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
    left join public.stage08_vote_review_holds h on h.id=l.hold_id
    where l.id is null or l.hold_id is null or h.status='released' group by u
   )
   select array_cat(v_evicted,array_agg(nominee order by votes asc,nominee) filter(where nominee<>all(v_evicted)))
   into v_evicted from totals;
   v_evicted:=v_evicted[1:v_e];
  end if;
 end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=r.season_id and week_number=r.week_number;
 if v_hoh is not null and v_hoh=any(coalesce(v_evicted,'{}'::uuid[])) then raise exception 'HOH cannot be evicted'; end if;
 update public.housemates set status='evicted',evicted_week=r.week_number
 where season_id=r.season_id and user_id=any(coalesce(v_evicted,'{}'::uuid[])) and status='active';
 select * into v_move from public.stage08_rating_moves where season_id=r.season_id and week_number=r.week_number;
 insert into public.stage08_rating_snapshots(season_id,week_number,housemate_user_id,rating,hoh_user_id,hoh_target_user_id,hoh_delta,published_at)
 select r.season_id,r.week_number,h.user_id,coalesce(a.rating,50),v_hoh,v_move.target_user_id,v_move.delta,clock_timestamp()
 from public.housemates h left join public.stage08_housemate_ratings a on a.season_id=h.season_id and a.housemate_user_id=h.user_id
 where h.season_id=r.season_id
 on conflict(season_id,week_number,housemate_user_id) do update set rating=excluded.rating,published_at=excluded.published_at,
  hoh_user_id=excluded.hoh_user_id,hoh_target_user_id=excluded.hoh_target_user_id,hoh_delta=excluded.hoh_delta;
 insert into public.stage08_eviction_results(season_id,week_number,vote_round_id,evicted_user_ids,vote_totals,hoh_user_id,hoh_target_user_id,hoh_delta)
 values(r.season_id,r.week_number,r.id,coalesce(v_evicted,'{}'::uuid[]),coalesce(v_tallies,'{}'::jsonb),v_hoh,v_move.target_user_id,v_move.delta)
 on conflict(season_id,week_number) do nothing;
 update public.stage08_vote_rounds set status='published',published_at=clock_timestamp() where id=r.id;
 update public.season_weeks set week_phase='completed',completed_at=clock_timestamp() where season_id=r.season_id and week_number=r.week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,payload)
 values(r.season_id,r.week_number,'stage08_eviction_results','viewers',
  jsonb_build_object('evicted_user_ids',coalesce(v_evicted,'{}'::uuid[]),'vote_totals',coalesce(v_tallies,'{}'::jsonb),
   'hoh_user_id',v_hoh,'hoh_rating_target_user_id',v_move.target_user_id,'hoh_rating_delta',v_move.delta,
   'ratings_published',true));
 return jsonb_build_object('status','published','evicted_user_ids',coalesce(v_evicted,'{}'::uuid[]),'vote_totals',coalesce(v_tallies,'{}'::jsonb));
end $$;
revoke all on function public.stage08_run_eviction_show(uuid) from public,anon,authenticated;
grant execute on function public.stage08_run_eviction_show(uuid) to service_role;

create or replace function public.stage08_publish_no_eviction_show(p_season_id uuid,p_week_number smallint)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_hoh uuid; v_move public.stage08_rating_moves;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if exists(select 1 from public.stage08_eviction_results where season_id=p_season_id and week_number=p_week_number) then return jsonb_build_object('status','already_published'); end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=p_season_id and week_number=p_week_number;
 select * into v_move from public.stage08_rating_moves where season_id=p_season_id and week_number=p_week_number;
 insert into public.stage08_rating_snapshots(season_id,week_number,housemate_user_id,rating,hoh_user_id,hoh_target_user_id,hoh_delta,published_at)
 select p_season_id,p_week_number,h.user_id,coalesce(a.rating,50),v_hoh,v_move.target_user_id,v_move.delta,clock_timestamp()
 from public.housemates h left join public.stage08_housemate_ratings a on a.season_id=h.season_id and a.housemate_user_id=h.user_id
 where h.season_id=p_season_id
 on conflict(season_id,week_number,housemate_user_id) do update set rating=excluded.rating,published_at=excluded.published_at;
 insert into public.stage08_eviction_results(season_id,week_number,evicted_user_ids,vote_totals,hoh_user_id,hoh_target_user_id,hoh_delta)
 values(p_season_id,p_week_number,'{}'::uuid[],'{}'::jsonb,v_hoh,v_move.target_user_id,v_move.delta);
 update public.season_weeks set week_phase='completed',completed_at=clock_timestamp() where season_id=p_season_id and week_number=p_week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,payload)
 values(p_season_id,p_week_number,'stage08_week_one_no_eviction','viewers',
  jsonb_build_object('evicted_user_ids','[]'::jsonb,'hoh_user_id',v_hoh,'hoh_rating_target_user_id',v_move.target_user_id,'hoh_rating_delta',v_move.delta,'ratings_published',true));
 return jsonb_build_object('status','published','evicted_user_ids','[]'::jsonb);
end $$;
revoke all on function public.stage08_publish_no_eviction_show(uuid,smallint) from public,anon,authenticated;
grant execute on function public.stage08_publish_no_eviction_show(uuid,smallint) to service_role;

create or replace function public.stage08_run_finale(p_round_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; v_hold integer; v_tallies jsonb; v_tied uuid[]; v_tie uuid; v_order jsonb; v_winner uuid;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_vote_rounds where id=p_round_id for update;
 if not found or r.round_type<>'finale' or r.status not in ('open','closed','tiebreaker_pending') then raise exception 'Finale vote round is not ready'; end if;
 if clock_timestamp()<r.show_at then raise exception 'Finale is not due yet'; end if;
 select count(*) into v_hold from public.stage08_vote_review_holds where round_id=r.id and status='open';
 if v_hold>0 then update public.stage08_vote_rounds set status='blocked' where id=r.id; return jsonb_build_object('status','blocked','open_holds',v_hold); end if;
 select coalesce(jsonb_object_agg(candidate_user_id::text,votes),'{}'::jsonb) into v_tallies from (
  select l.candidate_user_id,sum(l.candidate_vote_delta)::bigint votes from public.stage08_vote_ledger l
  left join public.stage08_vote_review_holds h on h.id=l.hold_id
  where l.round_id=r.id and l.entry_type in ('cast','refund_reversal') and l.candidate_user_id is not null
   and (l.hold_id is null or h.status='released') group by l.candidate_user_id
 ) q;
 with totals as (
  select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes from unnest(r.nominee_user_ids) u
  left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
  left join public.stage08_vote_review_holds h on h.id=l.hold_id
  where l.id is null or l.hold_id is null or h.status='released' group by u
 )
 select array_agg(nominee order by nominee) into v_tied from totals
 where votes=(select max(votes) from totals) group by votes;
 if cardinality(v_tied)>1 and not (r.tie_resolution ? 'rank_first_user_id') then
  v_tie:=public.stage08_open_tiebreaker(r.season_id,r.week_number,'finale',v_tied,jsonb_build_object('round_id',r.id));
  update public.stage08_vote_rounds set status='tiebreaker_pending' where id=r.id;
  return jsonb_build_object('status','tiebreaker_pending','tiebreaker_id',v_tie,'tied_user_ids',v_tied);
 end if;
 with totals as (
  select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes from unnest(r.nominee_user_ids) u
  left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
  left join public.stage08_vote_review_holds h on h.id=l.hold_id
  where l.id is null or l.hold_id is null or h.status='released' group by u
 )
 select jsonb_agg(jsonb_build_object('rank',row_number() over(order by votes desc,case when nominee=(r.tie_resolution->>'rank_first_user_id')::uuid then 0 else 1 end,nominee),'user_id',nominee,'votes',votes)
  order by votes desc,case when nominee=(r.tie_resolution->>'rank_first_user_id')::uuid then 0 else 1 end,nominee)
 into v_order from totals;
 v_winner:=(v_order->0->>'user_id')::uuid;
 insert into public.stage08_finale_results(season_id,vote_round_id,ranking,winner_user_id)
 values(r.season_id,r.id,v_order,v_winner);
 update public.stage08_vote_rounds set status='published',published_at=clock_timestamp() where id=r.id;
 update public.seasons set phase='closed',updated_at=clock_timestamp() where id=r.season_id;
 insert into public.house_events(season_id,week_number,event_type,visibility,payload)
 values(r.season_id,r.week_number,'stage08_finale_results','viewers',jsonb_build_object('ranking',v_order,'winner_user_id',v_winner));
 return jsonb_build_object('status','published','winner_user_id',v_winner,'ranking',v_order);
end $$;
revoke all on function public.stage08_run_finale(uuid) from public,anon,authenticated;
grant execute on function public.stage08_run_finale(uuid) to service_role;

-- No week can advance until the prior week's show is published and all review/tie holds are closed.
create or replace function public.stage08_guard_week_advance()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.current_week>old.current_week and old.current_week>0 then
  if not exists(select 1 from public.stage08_eviction_results where season_id=old.id and week_number=old.current_week) then
   raise exception using errcode='55000',message='Week cannot advance before the eviction show publishes its results';
  end if;
  if exists(select 1 from public.stage08_vote_review_holds h join public.stage08_vote_rounds r on r.id=h.round_id
    where r.season_id=old.id and r.week_number=old.current_week and h.status='open') then
   raise exception using errcode='55000',message='Week cannot advance while vote review holds remain open';
  end if;
  if exists(select 1 from public.stage08_tiebreakers where season_id=old.id and week_number=old.current_week and status in ('open','admin_decision_required')) then
   raise exception using errcode='55000',message='Week cannot advance while a tiebreaker remains unresolved';
  end if;
 end if;
 return new;
end $$;
create trigger stage08_week_advance_guard before update of current_week on public.seasons
for each row execute function public.stage08_guard_week_advance();

create or replace function public.stage08_process_due()
returns void language plpgsql security definer set search_path=''
as $$
declare s record; w record; v_round uuid; v_nom public.stage08_nomination_rounds; v_vote public.stage08_vote_rounds; v_plan integer; v_open timestamptz; v_close timestamptz; v_show timestamptz;
begin
 for s in select * from public.seasons where phase in ('live','finale') and current_week>0 loop
  select * into w from public.season_weeks where season_id=s.id and week_number=s.current_week;
  if not found or w.opened_at is null then continue; end if;
  select evictions_scheduled into v_plan from public.stage08_eviction_plan where season_id=s.id and week_number=s.current_week;
  v_show:=((w.opened_at at time zone 'Africa/Lagos')::date+6+(s.schedule_wat->>'sunday_eviction')::time) at time zone 'Africa/Lagos';
  if s.current_week=s.season_weeks then
   select id into v_round from public.stage08_vote_rounds where season_id=s.id and week_number=s.current_week and round_type='finale';
   if v_round is null and clock_timestamp()>=v_show-make_interval(hours=>s.vote_window_hours) then
    v_round:=public.stage08_open_vote_round(s.id,s.current_week,'finale');
   end if;
   if v_round is not null then
    update public.stage08_vote_rounds set status='open' where id=v_round and status='scheduled' and clock_timestamp()>=opens_at;
    select * into v_vote from public.stage08_vote_rounds where id=v_round;
    if clock_timestamp()>=v_vote.show_at and v_vote.status<>'published' then perform public.stage08_run_finale(v_round); end if;
   end if;
   continue;
  end if;
  if coalesce(v_plan,0)=0 then
   if clock_timestamp()>=v_show then perform public.stage08_publish_no_eviction_show(s.id,s.current_week); end if;
   continue;
  end if;
  select id into v_round from public.stage08_nomination_rounds where season_id=s.id and week_number=s.current_week;
  if v_round is null then
   v_open:=((w.opened_at at time zone 'Africa/Lagos')::date+4+(s.schedule_wat->>'friday_nominations')::time) at time zone 'Africa/Lagos';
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

-- Stage 8's minute job uses the existing pg_cron extension and does not require an HTTP secret.
do $$
begin
 if exists(select 1 from cron.job where jobname='stage08-nominations-voting-eviction') then
  perform cron.unschedule((select jobid from cron.job where jobname='stage08-nominations-voting-eviction' limit 1));
 end if;
 perform cron.schedule('stage08-nominations-voting-eviction','* * * * *','select public.stage08_process_due();');
end $$;

commit;