begin;

create or replace function public.stage08_create_vote_refund_request(
 p_payment_id uuid,p_amount_kobo bigint,p_vote_units_to_reverse integer,p_reason text,p_idempotency_key uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare p public.stage08_vote_payments; v_id uuid; v_remaining bigint; v_existing public.stage08_vote_refunds;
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
 v_remaining:=p.amount_kobo-p.refunded_kobo;
 if p_amount_kobo>v_remaining then raise exception 'Refund exceeds remaining paid amount'; end if;
 if p_vote_units_to_reverse>p.vote_quantity then raise exception 'Refund vote units exceed purchased units'; end if;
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
declare p public.stage08_vote_payments; v_refunded_votes integer; v_refunded_kobo bigint;
begin
 select * into p from public.stage08_vote_payments where id=p_payment_id
  and (user_id=auth.uid() or coalesce(auth.jwt()->'app_metadata'->>'role','')='admin');
 if not found then raise exception using errcode='42501',message='Receipt not found'; end if;
 select coalesce(sum(vote_units),0)::integer,coalesce(sum(amount_kobo),0)::bigint
 into v_refunded_votes,v_refunded_kobo from public.stage08_vote_payment_events
 where payment_id=p.id and event_type='refund_processed';
 return jsonb_build_object('payment_reference',p.payment_reference,'amount_ngn',p.amount_kobo/100.0,
  'amount_refunded_ngn',v_refunded_kobo/100.0,'votes_credited',case when p.status in ('paid','partially_refunded','refunded') then p.vote_quantity else 0 end,
  'votes_reversed',v_refunded_votes,'paid_at',p.paid_at,'status',p.status,'currency',p.currency);
end $$;
revoke all on function public.stage08_get_vote_receipt(uuid) from public,anon;
grant execute on function public.stage08_get_vote_receipt(uuid) to authenticated;

commit;