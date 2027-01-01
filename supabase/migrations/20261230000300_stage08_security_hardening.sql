begin;

-- The eviction plan is derived from the season configuration before weekly rows are opened.
alter table public.stage08_eviction_plan drop constraint if exists stage08_eviction_plan_season_id_week_number_fkey;

-- No raw phone numbers are exposed through admin table reads; uniqueness is enforced by the private claim table.
drop policy if exists stage08_admin_phone_claims on public.stage08_viewer_phone_claims;
revoke all on public.stage08_viewer_phone_claims from anon,authenticated;

-- Ballot secrecy lasts until the eviction show, including from administrators using the normal client.
alter table public.stage08_nomination_rounds add column if not exists ballots_revealed_at timestamptz;
drop policy if exists stage08_admin_ballots_read on public.stage08_nomination_ballots;
create policy stage08_admin_ballots_read on public.stage08_nomination_ballots for select to authenticated
 using(exists(select 1 from public.stage08_nomination_rounds r where r.id=round_id and r.ballots_revealed_at is not null));

-- Viewers may see only active vote packs; pack writes remain RPC-only.
create policy stage08_viewer_active_packs on public.stage08_vote_packs for select to authenticated
 using(active=true and coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');

-- Explicitly remove accidental default table grants on private operational data.
revoke all on public.stage08_vote_submissions,public.stage08_vote_rate_events,public.stage08_webhook_security_events,
 public.stage08_vote_payment_events,public.stage08_admin_alerts,public.stage08_tiebreakers,
 public.stage08_nomination_rounds,public.stage08_nomination_ballots,public.stage08_vote_review_holds,
 public.stage08_vote_ledger,public.stage08_vote_payments,public.stage08_vote_refunds,
 public.stage08_housemate_ratings,public.stage08_rating_moves,public.stage08_rating_snapshots,
 public.stage08_prize_audits from anon,authenticated;
grant select on public.stage08_vote_submissions,public.stage08_vote_rate_events,public.stage08_webhook_security_events,
 public.stage08_vote_payment_events,public.stage08_admin_alerts,public.stage08_tiebreakers,
 public.stage08_nomination_rounds,public.stage08_nomination_ballots,public.stage08_vote_review_holds,
 public.stage08_vote_ledger,public.stage08_vote_payments,public.stage08_vote_refunds,
 public.stage08_housemate_ratings,public.stage08_rating_moves,public.stage08_prize_audits to authenticated;

-- Re-establish the intended admin/owner read policies after the privilege lockdown.
create policy stage08_admin_submissions on public.stage08_vote_submissions for select to authenticated using(public.is_admin());
create policy stage08_admin_rate_events_read on public.stage08_vote_rate_events for select to authenticated using(public.is_admin());
create policy stage08_admin_webhook_events_read on public.stage08_webhook_security_events for select to authenticated using(public.is_admin());
create policy stage08_admin_vote_ledger_read on public.stage08_vote_ledger for select to authenticated using(public.is_admin());
create policy stage08_vote_ledger_owner_read on public.stage08_vote_ledger for select to authenticated using(user_id=auth.uid());
create policy stage08_admin_payment_events_read on public.stage08_vote_payment_events for select to authenticated using(public.is_admin());
create policy stage08_admin_refunds_read on public.stage08_vote_refunds for select to authenticated using(public.is_admin());
create policy stage08_refund_owner_read_v2 on public.stage08_vote_refunds for select to authenticated
 using(exists(select 1 from public.stage08_vote_payments p where p.id=payment_id and p.user_id=auth.uid()));
create policy stage08_admin_holds_read_v2 on public.stage08_vote_review_holds for select to authenticated using(public.is_admin());
create policy stage08_admin_ties_read_v2 on public.stage08_tiebreakers for select to authenticated using(public.is_admin());
create policy stage08_admin_alerts_read_v2 on public.stage08_admin_alerts for select to authenticated using(public.is_admin());
create policy stage08_admin_ratings_read_v2 on public.stage08_housemate_ratings for select to authenticated using(public.is_admin());
create policy stage08_admin_rating_moves_read_v2 on public.stage08_rating_moves for select to authenticated using(public.is_admin());
create policy stage08_admin_prize_audits_read_v2 on public.stage08_prize_audits for select to authenticated using(public.is_admin());
grant select on public.stage08_vote_packs to authenticated;

-- Ensure settings, eviction plans and starting ratings exist for both existing and future seasons.
insert into public.stage08_vote_settings(season_id)
select id from public.seasons on conflict(season_id) do nothing;

insert into public.stage08_eviction_plan(season_id,week_number,evictions_scheduled)
select s.id,g.week_number,(public.stage08_default_eviction_plan(s.season_weeks,s.housemates_start,s.finalists))[g.week_number]::smallint
from public.seasons s cross join lateral generate_series(1,s.season_weeks) g(week_number)
on conflict(season_id,week_number) do nothing;

insert into public.stage08_housemate_ratings(season_id,housemate_user_id,rating)
select season_id,user_id,50 from public.housemates
on conflict(season_id,housemate_user_id) do nothing;

create or replace function public.stage08_seed_new_season()
returns trigger language plpgsql security definer set search_path=''
as $$
declare p integer[]; i integer;
begin
 p:=public.stage08_default_eviction_plan(new.season_weeks,new.housemates_start,new.finalists);
 insert into public.stage08_vote_settings(season_id) values(new.id) on conflict do nothing;
 for i in 1..new.season_weeks loop
  insert into public.stage08_eviction_plan(season_id,week_number,evictions_scheduled)
  values(new.id,i,p[i]) on conflict do nothing;
 end loop;
 return new;
end $$;
create trigger stage08_seed_season_after_insert after insert on public.seasons
for each row execute function public.stage08_seed_new_season();

-- Pack prices must not undercut the configured reference price per vote.
create or replace function public.stage08_upsert_vote_pack(
 p_season_id uuid,p_pack_code text,p_label text,p_vote_quantity integer,p_price_ngn numeric,p_active boolean default false,p_test_only boolean default true
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; v_price numeric;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 select vote_price_ngn into v_price from public.stage08_vote_settings where season_id=p_season_id;
 if v_price is null then raise exception 'Vote settings are not initialized'; end if;
 if p_vote_quantity<1 or p_price_ngn<p_vote_quantity*v_price or nullif(btrim(p_pack_code),'') is null or nullif(btrim(p_label),'') is null then
  raise exception 'Pack price must be at least the configured reference price per vote';
 end if;
 if p_test_only is distinct from true then raise exception 'Stage 8 vote packs are test-only until legal approval and a separate live-release authorization'; end if;
 insert into public.stage08_vote_packs(season_id,pack_code,label,vote_quantity,price_ngn,active,test_only)
 values(p_season_id,btrim(p_pack_code),btrim(p_label),p_vote_quantity,p_price_ngn,p_active,true)
 on conflict(season_id,pack_code) do update set label=excluded.label,vote_quantity=excluded.vote_quantity,
  price_ngn=excluded.price_ngn,active=excluded.active,test_only=true,updated_at=clock_timestamp()
 returning id into v_id;
 return v_id;
end $$;
revoke all on function public.stage08_upsert_vote_pack(uuid,text,text,integer,numeric,boolean,boolean) from public,anon;
grant execute on function public.stage08_upsert_vote_pack(uuid,text,text,integer,numeric,boolean,boolean) to authenticated;

create or replace function public.stage08_create_vote_payment(
 p_user_id uuid,p_round_id uuid,p_pack_id uuid,p_idempotency_key uuid,p_reference text
) returns public.stage08_vote_payments language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; p public.stage08_vote_packs; s public.stage08_vote_settings; v public.stage08_vote_payments;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if p_reference !~ '^[A-Za-z0-9.=-]{8,80}$' then raise exception 'Invalid payment reference'; end if;
 select * into r from public.stage08_vote_rounds where id=p_round_id for update;
 if not found or r.status<>'open' or clock_timestamp()<r.opens_at or clock_timestamp()>=r.closes_at then raise exception 'Voting is not open'; end if;
 select * into p from public.stage08_vote_packs where id=p_pack_id and season_id=r.season_id and active=true and test_only=true;
 if not found then raise exception 'Test vote pack is unavailable'; end if;
 select * into s from public.stage08_vote_settings where season_id=r.season_id;
 if not found then raise exception 'Vote settings not initialized'; end if;
 if p.price_ngn*100<5000 or p.price_ngn<p.vote_quantity*s.vote_price_ngn then raise exception 'Pack price is below the Paystack minimum or configured per-vote reference price'; end if;
 insert into public.stage08_vote_payments(season_id,round_id,user_id,pack_id,payment_reference,idempotency_key,amount_kobo,vote_quantity)
 values(r.season_id,r.id,p_user_id,p.id,p_reference,p_idempotency_key,(p.price_ngn*100)::bigint,p.vote_quantity)
 on conflict(user_id,idempotency_key) do nothing returning * into v;
 if v.id is null then
  select * into v from public.stage08_vote_payments where user_id=p_user_id and idempotency_key=p_idempotency_key;
  if v.round_id<>p_round_id or v.pack_id<>p_pack_id then raise exception 'Idempotency key was already used for a different checkout'; end if;
  return v;
 end if;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(v.id,'initialized','initialized:'||v.id::text,v.amount_kobo,v.vote_quantity,jsonb_build_object('pack_id',p.id,'reference',p_reference));
 return v;
end $$;
revoke all on function public.stage08_create_vote_payment(uuid,uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.stage08_create_vote_payment(uuid,uuid,uuid,uuid,text) to service_role;

-- Refund initiation is idempotent; only a processed Paystack refund reaches the ledger.
alter table public.stage08_vote_refunds add column if not exists idempotency_key uuid;
create unique index if not exists stage08_vote_refund_idempotency on public.stage08_vote_refunds(payment_id,idempotency_key) where idempotency_key is not null;

create or replace function public.stage08_create_vote_refund_request(
 p_payment_id uuid,p_amount_kobo bigint,p_vote_units_to_reverse integer,p_reason text,p_idempotency_key uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare p public.stage08_vote_payments; v_id uuid; v_remaining bigint;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_amount_kobo<=0 or nullif(btrim(p_reason),'') is null or p_vote_units_to_reverse<0 or p_idempotency_key is null then raise exception 'Invalid refund request'; end if;
 select * into p from public.stage08_vote_payments where id=p_payment_id for update;
 if not found or p.status not in ('paid','partially_refunded') then raise exception 'Only paid payments can be refunded'; end if;
 select id into v_id from public.stage08_vote_refunds where payment_id=p.id and idempotency_key=p_idempotency_key;
 if v_id is not null then return v_id; end if;
 v_remaining:=p.amount_kobo-p.refunded_kobo;
 if p_amount_kobo>v_remaining then raise exception 'Refund exceeds remaining paid amount'; end if;
 insert into public.stage08_vote_refunds(payment_id,amount_kobo,vote_units_to_reverse,reason,requested_by,idempotency_key)
 values(p.id,p_amount_kobo,p_vote_units_to_reverse,btrim(p_reason),auth.uid(),p_idempotency_key) returning id into v_id;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(p.id,'refund_requested','refund-request:'||v_id::text,p_amount_kobo,p_vote_units_to_reverse,
  jsonb_build_object('refund_id',v_id,'reason',btrim(p_reason)));
 return v_id;
end $$;
revoke all on function public.stage08_create_vote_refund_request(uuid,bigint,integer,text,uuid) from public,anon;
grant execute on function public.stage08_create_vote_refund_request(uuid,bigint,integer,text,uuid) to authenticated;

create or replace function public.stage08_get_vote_receipt(p_payment_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare p public.stage08_vote_payments;
begin
 select * into p from public.stage08_vote_payments where id=p_payment_id and (user_id=auth.uid() or coalesce(auth.jwt()->'app_metadata'->>'role','')='admin');
 if not found then raise exception using errcode='42501',message='Receipt not found'; end if;
 return jsonb_build_object('payment_reference',p.payment_reference,'amount_ngn',p.amount_kobo/100.0,
  'votes_credited',case when p.status in ('paid','partially_refunded','refunded') then p.vote_quantity else 0 end,
  'paid_at',p.paid_at,'status',p.status,'currency',p.currency);
end $$;
revoke all on function public.stage08_get_vote_receipt(uuid) from public,anon;
grant execute on function public.stage08_get_vote_receipt(uuid) to authenticated;

create or replace function public.stage08_mark_vote_payment_failed(p_reference text,p_event_key text,p_payload jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare p public.stage08_vote_payments;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into p from public.stage08_vote_payments where payment_reference=p_reference for update;
 if not found or p.status='paid' then return; end if;
 update public.stage08_vote_payments set status='failed' where id=p.id and status in ('initialized','pending');
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,payload)
 values(p.id,'failed',p_event_key,coalesce(p_payload,'{}'::jsonb)) on conflict(event_key) do nothing;
end $$;
revoke all on function public.stage08_mark_vote_payment_failed(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.stage08_mark_vote_payment_failed(text,text,jsonb) to service_role;

-- Repeated invalid webhook signatures are global security alerts, not dependent on untrusted payload references.
create or replace function public.stage08_record_webhook_security_event(
 p_event_type text,p_source_hash text,p_reference text
) returns void language plpgsql security definer set search_path=''
as $$
declare v_count integer; s record;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if p_event_type not in ('signature_failed','verification_failed','reference_unknown','amount_mismatch') then raise exception 'Invalid security event'; end if;
 insert into public.stage08_webhook_security_events(event_type,source_hash,payment_reference) values(p_event_type,p_source_hash,p_reference);
 if p_event_type='signature_failed' then
  for s in select season_id,webhook_signature_failures,webhook_failure_window_minutes from public.stage08_vote_settings loop
   select count(*) into v_count from public.stage08_webhook_security_events
    where event_type='signature_failed' and source_hash=p_source_hash
     and created_at>clock_timestamp()-make_interval(mins=>s.webhook_failure_window_minutes);
   if v_count>=s.webhook_signature_failures then
    insert into public.stage08_admin_alerts(season_id,alert_type,severity,details)
    values(s.season_id,'repeated_paystack_signature_failures','critical',jsonb_build_object('source_hash',p_source_hash,'count',v_count));
   end if;
  end loop;
 end if;
end $$;
revoke all on function public.stage08_record_webhook_security_event(text,text,text) from public,anon,authenticated;
grant execute on function public.stage08_record_webhook_security_event(text,text,text) to service_role;

-- If a refund is issued while voting is open, only the matching paid cast units are reversed.
-- Held casts retain the same hold id, so they cannot subtract from already-counted votes.
create or replace function public.stage08_finalize_vote_refund(
 p_refund_id uuid,p_provider_refund_id text,p_provider_payload jsonb
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_refunds; p public.stage08_vote_payments; v_open boolean; v_left integer; c record; v_reverse integer; v_unspent integer;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_vote_refunds where id=p_refund_id for update;
 if not found then raise exception 'Refund request not found'; end if;
 if r.status='processed' then return jsonb_build_object('status','already_processed','refund_id',r.id); end if;
 if r.status<>'requested' then raise exception 'Refund is not pending'; end if;
 select * into p from public.stage08_vote_payments where id=r.payment_id for update;
 select (status in ('open','blocked','tiebreaker_pending') and clock_timestamp()<closes_at) into v_open from public.stage08_vote_rounds where id=p.round_id;
 v_left:=r.vote_units_to_reverse;
 if v_open and v_left>0 then
  for c in
   select l.id,l.candidate_user_id,l.candidate_vote_delta-
    coalesce((select sum(x.candidate_vote_delta) from public.stage08_vote_ledger x where x.entry_type='refund_reversal' and x.reverses_ledger_id=l.id),0) remaining,l.hold_id
   from public.stage08_vote_ledger l
   where l.entry_type='cast' and l.source_payment_id=p.id and l.candidate_user_id is not null
   order by l.created_at desc for update
  loop
   exit when v_left=0;
   v_reverse:=least(v_left,greatest(c.remaining,0));
   if v_reverse>0 then
    insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,funding_source,source_payment_id,reverses_ledger_id,hold_id,metadata)
    values(p.season_id,p.round_id,p.user_id,'refund_reversal',0,c.candidate_user_id,-v_reverse,'paid',p.id,c.id,c.hold_id,
      jsonb_build_object('refund_id',r.id,'reason',r.reason));
    v_left:=v_left-v_reverse;
   end if;
  end loop;
  select coalesce(sum(vote_delta),0)::integer into v_unspent from public.stage08_vote_ledger where source_payment_id=p.id;
  if v_left>0 then
   if v_unspent<v_left then raise exception 'Refund vote reversal exceeds unspent and cast paid votes'; end if;
   insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_vote_delta,funding_source,source_payment_id,metadata)
   values(p.season_id,p.round_id,p.user_id,'refund_reversal',-v_left,0,'paid',p.id,jsonb_build_object('refund_id',r.id,'reason',r.reason,'unspent_balance_reversal',true));
  end if;
 end if;
 update public.stage08_vote_refunds set status='processed',provider_refund_id=p_provider_refund_id,
  provider_payload=coalesce(p_provider_payload,'{}'::jsonb),processed_at=clock_timestamp() where id=r.id;
 update public.stage08_vote_payments set refunded_kobo=refunded_kobo+r.amount_kobo,
  status=case when refunded_kobo+r.amount_kobo>=amount_kobo then 'refunded' else 'partially_refunded' end
 where id=p.id;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(p.id,'refund_processed','refund-processed:'||coalesce(p_provider_refund_id,r.id::text),r.amount_kobo,
  case when v_open then r.vote_units_to_reverse else 0 end,
  jsonb_build_object('refund_id',r.id,'provider_refund_id',p_provider_refund_id,'votes_reversed',case when v_open then r.vote_units_to_reverse else 0 end));
 return jsonb_build_object('status','processed','refund_id',r.id,'votes_reversed',case when v_open then r.vote_units_to_reverse else 0 end);
end $$;
revoke all on function public.stage08_finalize_vote_refund(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.stage08_finalize_vote_refund(uuid,text,jsonb) to service_role;

-- Additive nominee overrides also appear in a voting round that has already opened.
create or replace function public.stage08_admin_add_nominee(p_round_id uuid,p_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_nomination_rounds; v_hoh uuid; v_added boolean:=false;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reason is required'; end if;
 select * into r from public.stage08_nomination_rounds where id=p_round_id for update;
 if not found or r.status in ('published','cancelled') then raise exception 'Nomination round not editable'; end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=r.season_id and week_number=r.week_number;
 if p_user_id=v_hoh then raise exception 'The HOH cannot be nominated or evicted'; end if;
 if not exists(select 1 from public.housemates where season_id=r.season_id and user_id=p_user_id and status='active') then raise exception 'Only active housemates can be added'; end if;
 insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,admin_reason,added_by)
 values(r.id,r.season_id,r.week_number,p_user_id,'admin',btrim(p_reason),auth.uid())
 on conflict(round_id,nominee_user_id) do nothing;
 get diagnostics v_added=row_count;
 update public.stage08_vote_rounds set nominee_user_ids=array_append(nominee_user_ids,p_user_id)
 where season_id=r.season_id and week_number=r.week_number and round_type='eviction'
  and status in ('scheduled','open') and not (p_user_id=any(nominee_user_ids));
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 values(r.season_id,r.week_number,'admin_nominee_added','info',jsonb_build_object('housemate_user_id',p_user_id,'reason',btrim(p_reason),'added_by',auth.uid(),'newly_added',v_added=1));
end $$;
revoke all on function public.stage08_admin_add_nominee(uuid,uuid,text) from public,anon;
grant execute on function public.stage08_admin_add_nominee(uuid,uuid,text) to authenticated;

-- Only the scheduler and service role may call the processing loop. It establishes the
-- trusted service-role claim for its nested private RPCs, then finalizes due 60-second games.
create or replace function public.stage08_process_due()
returns void language plpgsql security definer set search_path=''
as $$
declare s record; w record; v_round uuid; v_nom public.stage08_nomination_rounds; v_vote public.stage08_vote_rounds;
 v_tie record; v_plan integer; v_open timestamptz; v_show timestamptz;
begin
 perform set_config('request.jwt.claim.role','service_role',true);
 for v_tie in
  select t.id from public.stage08_tiebreakers t join public.game_sessions g on g.id=t.session_id
  where t.status='open' and clock_timestamp()>=g.closes_at
 loop
  perform public.stage08_finalize_tiebreaker(v_tie.id);
 end loop;
 for s in select * from public.seasons where phase in ('live','finale') and current_week>0 loop
  select * into w from public.season_weeks where season_id=s.id and week_number=s.current_week;
  if not found or w.opened_at is null then continue; end if;
  select evictions_scheduled into v_plan from public.stage08_eviction_plan where season_id=s.id and week_number=s.current_week;
  v_show:=((w.opened_at at time zone 'Africa/Lagos')::date+6+(s.schedule_wat->>'sunday_eviction')::time) at time zone 'Africa/Lagos';
  if s.current_week=s.season_weeks then
   select id into v_round from public.stage08_vote_rounds where season_id=s.id and week_number=s.current_week and round_type='finale';
   if v_round is null and clock_timestamp()>=v_show-make_interval(hours=>s.vote_window_hours) then v_round:=public.stage08_open_vote_round(s.id,s.current_week,'finale'); end if;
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

-- Open-hold blocks are recoverable after an admin releases/voids the hold.
alter table public.stage08_vote_rounds drop constraint if exists stage08_vote_rounds_status_check;
alter table public.stage08_vote_rounds add constraint stage08_vote_rounds_status_check
 check(status in ('scheduled','open','closed','tiebreaker_pending','published','blocked'));

commit;