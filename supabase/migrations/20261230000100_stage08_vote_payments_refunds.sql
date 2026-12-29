begin;

alter table public.stage08_vote_ledger
 add column if not exists reverses_ledger_id uuid references public.stage08_vote_ledger(id) on delete restrict;

create table public.stage08_vote_refunds (
 id uuid primary key default gen_random_uuid(),
 payment_id uuid not null references public.stage08_vote_payments(id) on delete restrict,
 provider_refund_id text unique,
 amount_kobo bigint not null check(amount_kobo>0),
 vote_units_to_reverse integer not null default 0 check(vote_units_to_reverse>=0),
 reason text not null check(length(btrim(reason))>=5),
 status text not null default 'requested' check(status in ('requested','processed','failed')),
 requested_by uuid not null references auth.users(id),
 provider_payload jsonb not null default '{}'::jsonb,
 created_at timestamptz not null default now(),
 processed_at timestamptz
);
alter table public.stage08_vote_refunds enable row level security;
revoke all on public.stage08_vote_refunds from anon,authenticated;
create policy stage08_refunds_admin_read on public.stage08_vote_refunds for select to authenticated using(public.is_admin());
create policy stage08_refunds_owner_read on public.stage08_vote_refunds for select to authenticated
 using(exists(select 1 from public.stage08_vote_payments p where p.id=payment_id and p.user_id=auth.uid()));
grant select on public.stage08_vote_refunds to authenticated;

create or replace function public.stage08_reject_payment_event_mutation()
returns trigger language plpgsql set search_path=''
as $$ begin raise exception using errcode='55000',message='Stage 8 payment events are append-only'; end $$;
create trigger stage08_payment_events_append_only before update or delete on public.stage08_vote_payment_events
for each row execute function public.stage08_reject_payment_event_mutation();
create trigger stage08_prize_audits_append_only before update or delete on public.stage08_prize_audits
for each row execute function public.stage08_reject_payment_event_mutation();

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
 select * into p from public.stage08_vote_packs where id=p_pack_id and season_id=r.season_id and active=true;
 if not found then raise exception 'Vote pack is unavailable'; end if;
 select * into s from public.stage08_vote_settings where season_id=r.season_id;
 if not found then raise exception 'Vote settings not initialized'; end if;
 if p.price_ngn*100<5000 then raise exception 'Paystack minimum NGN transaction is ₦50'; end if;
 select * into v from public.stage08_vote_payments where user_id=p_user_id and idempotency_key=p_idempotency_key;
 if found then return v; end if;
 insert into public.stage08_vote_payments(season_id,round_id,user_id,pack_id,payment_reference,idempotency_key,amount_kobo,vote_quantity)
 values(r.season_id,r.id,p_user_id,p.id,p_reference,p_idempotency_key,(p.price_ngn*100)::bigint,p.vote_quantity)
 returning * into v;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(v.id,'initialized','initialized:'||v.id::text,v.amount_kobo,v.vote_quantity,jsonb_build_object('pack_id',p.id,'reference',p_reference));
 return v;
end $$;
revoke all on function public.stage08_create_vote_payment(uuid,uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.stage08_create_vote_payment(uuid,uuid,uuid,uuid,text) to service_role;

create or replace function public.stage08_set_vote_payment_authorization(
 p_payment_id uuid,p_authorization_url text
) returns void language plpgsql security definer set search_path=''
as $$
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 update public.stage08_vote_payments set status='pending',authorization_url=p_authorization_url
 where id=p_payment_id and status='initialized';
 if not found and not exists(select 1 from public.stage08_vote_payments where id=p_payment_id and authorization_url=p_authorization_url and status='pending') then
  raise exception 'Payment initialization state changed';
 end if;
end $$;
revoke all on function public.stage08_set_vote_payment_authorization(uuid,text) from public,anon,authenticated;
grant execute on function public.stage08_set_vote_payment_authorization(uuid,text) to service_role;

create or replace function public.stage08_credit_vote_payment(
 p_reference text,p_transaction_id text,p_amount_kobo bigint,p_currency text,p_provider_event_key text,p_payload jsonb
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare p public.stage08_vote_payments;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into p from public.stage08_vote_payments where payment_reference=p_reference for update;
 if not found then
  insert into public.stage08_webhook_security_events(event_type,payment_reference) values('reference_unknown',p_reference);
  raise exception 'Unknown payment reference';
 end if;
 if p.amount_kobo<>p_amount_kobo or p.currency<>p_currency or p_currency<>'NGN' then
  insert into public.stage08_webhook_security_events(event_type,payment_reference) values('amount_mismatch',p_reference);
  raise exception 'Verified payment amount or currency does not match order';
 end if;
 if p.status='paid' then return jsonb_build_object('status','already_credited','payment_id',p.id); end if;
 if p.status not in ('initialized','pending') then raise exception 'Payment cannot be credited from its current state'; end if;
 update public.stage08_vote_payments set status='paid',paid_at=coalesce(paid_at,clock_timestamp()),paystack_transaction_id=p_transaction_id
 where id=p.id;
 insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_vote_delta,funding_source,source_payment_id,metadata)
 values(p.season_id,p.round_id,p.user_id,'purchase_credit',p.vote_quantity,0,'paid',p.id,jsonb_build_object('payment_reference',p.payment_reference));
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(p.id,'webhook_verified',p_provider_event_key,p.amount_kobo,p.vote_quantity,coalesce(p_payload,'{}'::jsonb))
 on conflict(event_key) do nothing;
 return jsonb_build_object('status','credited','payment_id',p.id,'votes_credited',p.vote_quantity);
end $$;
revoke all on function public.stage08_credit_vote_payment(text,text,bigint,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.stage08_credit_vote_payment(text,text,bigint,text,text,jsonb) to service_role;

create or replace function public.stage08_create_vote_refund_request(
 p_payment_id uuid,p_amount_kobo bigint,p_vote_units_to_reverse integer,p_reason text
) returns uuid language plpgsql security definer set search_path=''
as $$
declare p public.stage08_vote_payments; v_id uuid; v_remaining bigint;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_amount_kobo<=0 or nullif(btrim(p_reason),'') is null or p_vote_units_to_reverse<0 then raise exception 'Invalid refund request'; end if;
 select * into p from public.stage08_vote_payments where id=p_payment_id for update;
 if not found or p.status not in ('paid','partially_refunded') then raise exception 'Only paid payments can be refunded'; end if;
 v_remaining:=p.amount_kobo-p.refunded_kobo;
 if p_amount_kobo>v_remaining then raise exception 'Refund exceeds remaining paid amount'; end if;
 if p_vote_units_to_reverse>p.vote_quantity then raise exception 'Refund vote units exceed purchased units'; end if;
 insert into public.stage08_vote_refunds(payment_id,amount_kobo,vote_units_to_reverse,reason,requested_by)
 values(p.id,p_amount_kobo,p_vote_units_to_reverse,btrim(p_reason),auth.uid()) returning id into v_id;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(p.id,'refund_requested','refund-request:'||v_id::text,p_amount_kobo,p_vote_units_to_reverse,
 jsonb_build_object('refund_id',v_id,'reason',btrim(p_reason)));
 return v_id;
end $$;
revoke all on function public.stage08_create_vote_refund_request(uuid,bigint,integer,text) from public,anon;
grant execute on function public.stage08_create_vote_refund_request(uuid,bigint,integer,text) to authenticated;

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
 select (status='open' and clock_timestamp()<closes_at) into v_open from public.stage08_vote_rounds where id=p.round_id;
 v_left:=r.vote_units_to_reverse;
 if v_open and v_left>0 then
  for c in
   select l.id,l.candidate_user_id,l.candidate_vote_delta-
    coalesce((select sum(x.candidate_vote_delta) from public.stage08_vote_ledger x where x.entry_type='refund_reversal' and x.reverses_ledger_id=l.id),0) remaining
   from public.stage08_vote_ledger l
   where l.entry_type='cast' and l.source_payment_id=p.id and l.candidate_user_id is not null
   order by l.created_at desc for update
  loop
   exit when v_left=0;
   v_reverse:=least(v_left,greatest(c.remaining,0));
   if v_reverse>0 then
    insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,funding_source,source_payment_id,reverses_ledger_id,metadata)
    values(p.season_id,p.round_id,p.user_id,'refund_reversal',0,c.candidate_user_id,-v_reverse,'paid',p.id,c.id,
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

create or replace function public.stage08_record_webhook_security_event(
 p_event_type text,p_source_hash text,p_reference text
) returns void language plpgsql security definer set search_path=''
as $$
declare v_count integer; v_settings public.stage08_vote_settings; v_payment public.stage08_vote_payments;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if p_event_type not in ('signature_failed','verification_failed','reference_unknown','amount_mismatch') then raise exception 'Invalid security event'; end if;
 insert into public.stage08_webhook_security_events(event_type,source_hash,payment_reference) values(p_event_type,p_source_hash,p_reference);
 if p_event_type='signature_failed' then
  select * into v_payment from public.stage08_vote_payments where payment_reference=p_reference;
  if found then select * into v_settings from public.stage08_vote_settings where season_id=v_payment.season_id;
   select count(*) into v_count from public.stage08_webhook_security_events
    where event_type='signature_failed' and source_hash=p_source_hash
     and created_at>clock_timestamp()-make_interval(mins=>v_settings.webhook_failure_window_minutes);
   if v_count>=v_settings.webhook_signature_failures then
    insert into public.stage08_admin_alerts(season_id,alert_type,severity,details)
    values(v_payment.season_id,'repeated_paystack_signature_failures','critical',jsonb_build_object('source_hash',p_source_hash,'count',v_count,'payment_reference',p_reference));
   end if;
  end if;
 end if;
end $$;
revoke all on function public.stage08_record_webhook_security_event(text,text,text) from public,anon,authenticated;
grant execute on function public.stage08_record_webhook_security_event(text,text,text) to service_role;

create or replace function public.stage08_calculate_season_prize(p_season_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare s public.seasons; v_gross bigint; v_refunded bigint; v_net bigint; v_prize bigint; v_audit uuid;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 select * into s from public.seasons where id=p_season_id;
 if not found then raise exception 'Season not found'; end if;
 select coalesce(sum(amount_kobo),0),coalesce(sum(refunded_kobo),0)
 into v_gross,v_refunded from public.stage08_vote_payments
 where season_id=p_season_id and status in ('paid','partially_refunded','refunded');
 v_net:=greatest(0,v_gross-v_refunded);
 v_prize:=floor(v_net*s.prize_percent/100.0)::bigint;
 insert into public.stage08_prize_audits(season_id,gross_paid_kobo,refunded_kobo,net_paid_kobo,prize_percent,prize_amount_kobo,calculation,calculated_by)
 values(p_season_id,v_gross,v_refunded,v_net,s.prize_percent,v_prize,
  jsonb_build_object('formula','(gross_paid_kobo - refunded_kobo) * prize_percent / 100','gross_paid_kobo',v_gross,
   'refunded_kobo',v_refunded,'net_paid_kobo',v_net,'prize_percent',s.prize_percent,'prize_amount_kobo',v_prize),auth.uid())
 returning id into v_audit;
 return jsonb_build_object('audit_id',v_audit,'gross_paid_kobo',v_gross,'refunded_kobo',v_refunded,
  'net_paid_kobo',v_net,'prize_percent',s.prize_percent,'prize_amount_kobo',v_prize);
end $$;
revoke all on function public.stage08_calculate_season_prize(uuid) from public,anon;
grant execute on function public.stage08_calculate_season_prize(uuid) to authenticated;

commit;