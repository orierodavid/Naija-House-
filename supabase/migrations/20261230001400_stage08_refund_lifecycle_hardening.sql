begin;

alter table public.stage08_vote_refunds drop constraint if exists stage08_vote_refunds_status_check;
alter table public.stage08_vote_refunds add constraint stage08_vote_refunds_status_check
 check(status in ('requested','processing','needs_attention','processed','failed'));

alter table public.stage08_vote_payment_events drop constraint if exists stage08_vote_payment_events_event_type_check;
alter table public.stage08_vote_payment_events add constraint stage08_vote_payment_events_event_type_check
 check(event_type in ('initialized','webhook_verified','failed','refund_requested','refund_pending','refund_processing','refund_needs_attention','refund_processed','refund_failed'));

create or replace function public.stage08_create_vote_refund_request(
 p_payment_id uuid,p_amount_kobo bigint,p_vote_units_to_reverse integer,p_reason text,p_idempotency_key uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare p public.stage08_vote_payments; v_id uuid; v_remaining bigint; v_pending_amount bigint; v_open boolean; v_prior_units integer; v_existing public.stage08_vote_refunds;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_amount_kobo<=0 or nullif(btrim(p_reason),'') is null or p_vote_units_to_reverse<0 or p_idempotency_key is null then raise exception 'Invalid refund request'; end if;
 select * into p from public.stage08_vote_payments where id=p_payment_id for update;
 if not found or p.status not in ('paid','partially_refunded') then raise exception 'Only paid payments can be refunded'; end if;
 select * into v_existing from public.stage08_vote_refunds where payment_id=p.id and idempotency_key=p_idempotency_key;
 if found then
  if v_existing.amount_kobo<>p_amount_kobo or v_existing.vote_units_to_reverse<>p_vote_units_to_reverse or v_existing.reason<>btrim(p_reason) then
   raise exception 'Refund idempotency key was already used with different refund terms';
  end if;
  return v_existing.id;
 end if;
 select exists(select 1 from public.stage08_vote_rounds r where r.id=p.round_id and r.status in ('open','blocked','tiebreaker_pending') and clock_timestamp()<r.closes_at) into v_open;
 select coalesce(sum(amount_kobo),0)::bigint into v_pending_amount from public.stage08_vote_refunds
  where payment_id=p.id and status in ('requested','processing','needs_attention');
 v_remaining:=p.amount_kobo-p.refunded_kobo-v_pending_amount;
 if p_amount_kobo>v_remaining then raise exception 'Refund exceeds remaining refundable amount after pending refunds'; end if;
 if v_open then
  select coalesce(sum(vote_units_to_reverse),0)::integer into v_prior_units from public.stage08_vote_refunds
   where payment_id=p.id and status in ('requested','processing','needs_attention','processed');
  if p_vote_units_to_reverse>p.vote_quantity-v_prior_units then raise exception 'Refund vote units exceed the remaining reversible paid votes'; end if;
 end if;
 insert into public.stage08_vote_refunds(payment_id,amount_kobo,vote_units_to_reverse,reason,requested_by,idempotency_key)
 values(p.id,p_amount_kobo,p_vote_units_to_reverse,btrim(p_reason),auth.uid(),p_idempotency_key) returning id into v_id;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(p.id,'refund_requested','refund-request:'||v_id::text,p_amount_kobo,p_vote_units_to_reverse,
  jsonb_build_object('refund_id',v_id,'reason',btrim(p_reason)));
 return v_id;
end $$;
revoke all on function public.stage08_create_vote_refund_request(uuid,bigint,integer,text,uuid) from public,anon;
grant execute on function public.stage08_create_vote_refund_request(uuid,bigint,integer,text,uuid) to authenticated;

create or replace function public.stage08_update_vote_refund_status(
 p_refund_id uuid,p_provider_status text,p_provider_refund_id text,p_provider_payload jsonb
) returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_refunds; v_status text; v_event text; v_key text;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_vote_refunds where id=p_refund_id for update;
 if not found or r.status='processed' then return; end if;
 v_status:=case p_provider_status when 'pending' then 'processing' when 'processing' then 'processing'
  when 'needs-attention' then 'needs_attention' else null end;
 v_event:=case p_provider_status when 'pending' then 'refund_pending' when 'processing' then 'refund_processing'
  when 'needs-attention' then 'refund_needs_attention' else null end;
 if v_status is null then raise exception 'Unsupported Paystack refund status'; end if;
 v_key:='refund-status:'||r.id::text||':'||p_provider_status||':'||coalesce(p_provider_payload->>'expected_at',p_provider_payload->>'updatedAt',p_provider_payload->>'createdAt','initial');
 update public.stage08_vote_refunds set status=v_status,provider_refund_id=coalesce(provider_refund_id,p_provider_refund_id),
  provider_payload=coalesce(p_provider_payload,'{}'::jsonb) where id=r.id;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 select r.payment_id,v_event,v_key,r.amount_kobo,0,coalesce(p_provider_payload,'{}'::jsonb)
 on conflict(event_key) do nothing;
 if p_provider_status='needs-attention' then
  insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
  select p.season_id,vr.week_number,'paystack_refund_needs_attention','critical',
   jsonb_build_object('refund_id',r.id,'payment_id',r.payment_id,'provider_refund_id',p_provider_refund_id,'action_required','Review Paystack refund and provide bank details through Paystack if required')
  from public.stage08_vote_payments p join public.stage08_vote_rounds vr on vr.id=p.round_id where p.id=r.payment_id;
 end if;
end $$;
revoke all on function public.stage08_update_vote_refund_status(uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.stage08_update_vote_refund_status(uuid,text,text,jsonb) to service_role;

commit;