begin;

alter table public.stage08_vote_submissions
 add column if not exists ip_hash text,
 add column if not exists device_hash text,
 add column if not exists submitted_units integer not null default 0;
alter table public.stage08_vote_review_holds add column if not exists review_group_id uuid;
create unique index if not exists stage08_vote_review_hold_submission_uq on public.stage08_vote_review_holds(submission_id);
create index if not exists stage08_vote_submissions_ip_idx on public.stage08_vote_submissions(round_id,ip_hash,created_at) where ip_hash is not null;
create index if not exists stage08_vote_submissions_device_idx on public.stage08_vote_submissions(round_id,device_hash,created_at) where device_hash is not null;
create index if not exists stage08_vote_submissions_user_idx on public.stage08_vote_submissions(round_id,user_id,created_at);
create index if not exists stage08_vote_review_group_idx on public.stage08_vote_review_holds(review_group_id,status) where review_group_id is not null;

create or replace function public.stage08_cast_votes(
 p_round_id uuid,p_idempotency_key uuid,p_allocations jsonb,p_ip_hash text default null,p_device_hash text default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; s public.stage08_vote_settings; v_user uuid:=auth.uid();
 v_units integer:=0; v_balance integer; v_free integer; v_remaining integer; v_take integer;
 v_item jsonb; v_candidate uuid; v_hold uuid; v_reasons text[]:='{}'; v_submission uuid;
 v_created timestamptz; v_ip_count integer; v_multi integer; v_device_multi integer;
 v_spike numeric; v_avg numeric; v_recent_units integer; p record;
 v_group_id uuid; v_hold_submission_ids uuid[]:='{}'; v_related uuid[];
begin
 if v_user is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'viewer' then raise exception using errcode='42501',message='Viewer role required'; end if;
 if jsonb_typeof(p_allocations)<>'array' or jsonb_array_length(p_allocations)=0 then raise exception 'At least one vote allocation is required'; end if;
 select * into r from public.stage08_vote_rounds where id=p_round_id for update;
 if not found or r.status<>'open' or clock_timestamp()<r.opens_at or clock_timestamp()>=r.closes_at then raise exception 'Voting is not open'; end if;
 select id into v_submission from public.stage08_vote_submissions where round_id=r.id and user_id=v_user and idempotency_key=p_idempotency_key;
 if v_submission is not null then return jsonb_build_object('status','duplicate','submission_id',v_submission,'credited',false); end if;
 perform public.stage08_claim_verified_phone(v_user);
 select * into s from public.stage08_vote_settings where season_id=r.season_id;
 if not found then raise exception 'Vote settings missing'; end if;
 select coalesce(sum(vote_delta),0)::integer into v_balance from public.stage08_vote_ledger where round_id=r.id and user_id=v_user;
 select coalesce(sum(vote_delta),0)::integer into v_free from public.stage08_vote_ledger where round_id=r.id and user_id=v_user and funding_source='free';
 for v_item in select value from jsonb_array_elements(p_allocations) loop
  v_candidate:=(v_item->>'nominee_user_id')::uuid; v_take:=(v_item->>'votes')::integer;
  if v_take is null or v_take<1 or not (v_candidate=any(r.nominee_user_ids)) then raise exception 'Invalid nominee allocation'; end if;
  v_units:=v_units+v_take;
 end loop;
 if v_units>v_balance then raise exception using errcode='22023',message='Insufficient vote balance'; end if;
 if (select count(*) from jsonb_array_elements(p_allocations))<>(select count(distinct (value->>'nominee_user_id')::uuid) from jsonb_array_elements(p_allocations)) then raise exception 'Duplicate nominee allocations are not allowed'; end if;
 if (select count(*) from public.stage08_vote_rate_events where user_id=v_user and created_at>clock_timestamp()-interval '1 minute')>=s.account_submissions_per_minute then
  raise exception using errcode='42900',message='Vote submission rate limit exceeded';
 end if;
 insert into public.stage08_vote_submissions(round_id,user_id,idempotency_key,ip_hash,device_hash,submitted_units)
 values(r.id,v_user,p_idempotency_key,p_ip_hash,p_device_hash,v_units)
 on conflict(round_id,user_id,idempotency_key) do nothing returning id into v_submission;
 if v_submission is null then return jsonb_build_object('status','duplicate','credited',false); end if;
 insert into public.stage08_vote_rate_events(round_id,user_id,ip_hash,device_hash,submitted_units)
 values(r.id,v_user,p_ip_hash,p_device_hash,v_units);
 if p_ip_hash is not null then
  select count(*) into v_ip_count from public.stage08_vote_rate_events where ip_hash=p_ip_hash and created_at>clock_timestamp()-interval '1 minute';
  if v_ip_count>s.ip_review_submissions_per_minute then v_reasons:=array_append(v_reasons,'ip_submission_burst'); end if;
  if s.risk_thresholds_approved then
   select count(distinct user_id) into v_multi from public.stage08_vote_submissions
    where round_id=r.id and ip_hash=p_ip_hash and created_at>clock_timestamp()-make_interval(mins=>s.multi_account_window_minutes);
   if v_multi>=s.multi_account_ip_count then v_reasons:=array_append(v_reasons,'multiple_accounts_same_ip'); end if;
  end if;
 end if;
 if p_device_hash is not null and s.risk_thresholds_approved then
  select count(distinct user_id) into v_device_multi from public.stage08_vote_submissions
   where round_id=r.id and device_hash=p_device_hash and created_at>clock_timestamp()-make_interval(mins=>s.multi_account_window_minutes);
  if v_device_multi>=s.multi_account_device_count then v_reasons:=array_append(v_reasons,'multiple_accounts_same_device'); end if;
 end if;
 select created_at into v_created from auth.users where id=v_user;
 if s.risk_thresholds_approved and v_created>clock_timestamp()-make_interval(hours=>s.new_account_age_hours) then
  select coalesce(sum(submitted_units),0)::integer into v_recent_units from public.stage08_vote_submissions
   where round_id=r.id and user_id=v_user and created_at>clock_timestamp()-interval '10 minutes';
  if v_recent_units>s.new_account_units_threshold then v_reasons:=array_append(v_reasons,'new_account_high_vote_units'); end if;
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
  v_group_id:=gen_random_uuid();
  v_hold_submission_ids:=array_append(v_hold_submission_ids,v_submission);
  if 'ip_submission_burst'=any(v_reasons) then
   select coalesce(array_agg(id),'{}'::uuid[]) into v_related from public.stage08_vote_submissions
    where round_id=r.id and ip_hash=p_ip_hash and created_at>clock_timestamp()-interval '1 minute';
   v_hold_submission_ids:=v_hold_submission_ids||v_related;
  end if;
  if 'multiple_accounts_same_ip'=any(v_reasons) then
   select coalesce(array_agg(id),'{}'::uuid[]) into v_related from public.stage08_vote_submissions
    where round_id=r.id and ip_hash=p_ip_hash and created_at>clock_timestamp()-make_interval(mins=>s.multi_account_window_minutes);
   v_hold_submission_ids:=v_hold_submission_ids||v_related;
  end if;
  if 'multiple_accounts_same_device'=any(v_reasons) then
   select coalesce(array_agg(id),'{}'::uuid[]) into v_related from public.stage08_vote_submissions
    where round_id=r.id and device_hash=p_device_hash and created_at>clock_timestamp()-make_interval(mins=>s.multi_account_window_minutes);
   v_hold_submission_ids:=v_hold_submission_ids||v_related;
  end if;
  if 'new_account_high_vote_units'=any(v_reasons) or 'abnormal_account_spike'=any(v_reasons) then
   select coalesce(array_agg(id),'{}'::uuid[]) into v_related from public.stage08_vote_submissions
    where round_id=r.id and user_id=v_user and created_at>clock_timestamp()-interval '10 minutes';
   v_hold_submission_ids:=v_hold_submission_ids||v_related;
  end if;
  insert into public.stage08_vote_review_holds(round_id,user_id,submission_id,reason_codes,review_group_id)
  select r.id,x.user_id,x.id,v_reasons,v_group_id from public.stage08_vote_submissions x
  where x.id=any(v_hold_submission_ids)
  on conflict(submission_id) do nothing;
  select id into v_hold from public.stage08_vote_review_holds where submission_id=v_submission and status='open';
 end if;
 for v_item in select value from jsonb_array_elements(p_allocations) loop
  v_candidate:=(v_item->>'nominee_user_id')::uuid; v_remaining:=(v_item->>'votes')::integer;
  v_take:=least(v_remaining,greatest(v_free,0));
  if v_take>0 then
   insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,funding_source,submission_id,hold_id)
   values(r.season_id,r.id,v_user,'cast',-v_take,v_candidate,v_take,'free',v_submission,v_hold);
   v_remaining:=v_remaining-v_take; v_free:=v_free-v_take;
  end if;
  for p in select source_payment_id,sum(vote_delta)::integer available from public.stage08_vote_ledger
   where round_id=r.id and user_id=v_user and funding_source='paid' and source_payment_id is not null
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
 return jsonb_build_object('status',case when v_hold is null then 'accepted' else 'held_for_review' end,
  'submission_id',v_submission,'hold_id',v_hold,'review_group_id',v_group_id);
end $$;
revoke all on function public.stage08_cast_votes(uuid,uuid,jsonb,text,text) from public,anon;
grant execute on function public.stage08_cast_votes(uuid,uuid,jsonb,text,text) to authenticated;

create or replace function public.stage08_review_vote_hold(p_hold_id uuid,p_action text,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare h public.stage08_vote_review_holds; l record; v_restore integer;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_action not in ('release','void') or nullif(btrim(p_reason),'') is null then raise exception 'Choose release or void and provide a reason'; end if;
 select * into h from public.stage08_vote_review_holds where id=p_hold_id for update;
 if not found or h.status<>'open' then raise exception 'Review hold is not open'; end if;
 if p_action='void' then
  for l in
   select c.*,
    greatest(0,-c.vote_delta+coalesce((select sum(x.candidate_vote_delta) from public.stage08_vote_ledger x
      where x.entry_type='refund_reversal' and x.reverses_ledger_id=c.id),0)) remaining
   from public.stage08_vote_ledger c
   where (c.submission_id=h.submission_id or c.hold_id=h.id) and c.entry_type='cast' for update
  loop
   v_restore:=l.remaining;
   if v_restore>0 then
    insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,
     funding_source,source_payment_id,reverses_ledger_id,metadata)
    values(l.season_id,l.round_id,l.user_id,'refund_reversal',v_restore,l.candidate_user_id,-v_restore,
     l.funding_source,l.source_payment_id,l.id,jsonb_build_object('voided_hold_id',h.id,'reason',btrim(p_reason),'unrefunded_units_restored',v_restore));
   end if;
  end loop;
 end if;
 update public.stage08_vote_review_holds set status=case when p_action='release' then 'released' else 'voided' end,
  reviewed_by=auth.uid(),review_reason=btrim(p_reason),reviewed_at=clock_timestamp() where id=h.id;
end $$;
revoke all on function public.stage08_review_vote_hold(uuid,text,text) from public,anon;
grant execute on function public.stage08_review_vote_hold(uuid,text,text) to authenticated;

create or replace function public.stage08_review_vote_hold_group(p_review_group_id uuid,p_action text,p_reason text)
returns integer language plpgsql security definer set search_path=''
as $$
declare h record; v_count integer:=0;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_action not in ('release','void') or nullif(btrim(p_reason),'') is null then raise exception 'Choose release or void and provide a reason'; end if;
 for h in select id from public.stage08_vote_review_holds where review_group_id=p_review_group_id and status='open' for update
 loop
  perform public.stage08_review_vote_hold(h.id,p_action,p_reason);
  v_count:=v_count+1;
 end loop;
 if v_count=0 then raise exception 'No open holds exist for this review group'; end if;
 return v_count;
end $$;
revoke all on function public.stage08_review_vote_hold_group(uuid,text,text) from public,anon;
grant execute on function public.stage08_review_vote_hold_group(uuid,text,text) to authenticated;

commit;