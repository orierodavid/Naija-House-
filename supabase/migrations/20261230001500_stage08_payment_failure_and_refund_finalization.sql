begin;

create or replace function public.stage08_mark_vote_payment_failed(
 p_reference text,p_event_key text,p_payload jsonb
) returns void language plpgsql security definer set search_path=''
as $$
declare p public.stage08_vote_payments;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into p from public.stage08_vote_payments where payment_reference=p_reference for update;
 if not found or p.status in ('paid','partially_refunded','refunded') then return; end if;
 if p.status='failed' then return; end if;
 update public.stage08_vote_payments set status='failed' where id=p.id;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(p.id,'failed',p_event_key,p.amount_kobo,p.vote_quantity,coalesce(p_payload,'{}'::jsonb))
 on conflict(event_key) do nothing;
end $$;
revoke all on function public.stage08_mark_vote_payment_failed(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.stage08_mark_vote_payment_failed(text,text,jsonb) to service_role;

create or replace function public.stage08_mark_vote_refund_failed(p_refund_id uuid,p_payload jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_refunds;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_vote_refunds where id=p_refund_id for update;
 if not found or r.status='processed' or r.status='failed' then return; end if;
 update public.stage08_vote_refunds set status='failed',provider_payload=coalesce(p_payload,'{}'::jsonb) where id=r.id;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(r.payment_id,'refund_failed','refund-failed:'||r.id::text,r.amount_kobo,0,coalesce(p_payload,'{}'::jsonb))
 on conflict(event_key) do nothing;
end $$;
revoke all on function public.stage08_mark_vote_refund_failed(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.stage08_mark_vote_refund_failed(uuid,jsonb) to service_role;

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
 if r.status='failed' then raise exception 'A failed Paystack refund cannot be finalized'; end if;
 if r.status not in ('requested','processing','needs_attention') then raise exception 'Refund is not pending'; end if;
 select * into p from public.stage08_vote_payments where id=r.payment_id for update;
 select (status in ('open','blocked') and clock_timestamp()<closes_at) into v_open from public.stage08_vote_rounds where id=p.round_id;
 v_left:=r.vote_units_to_reverse;
 if v_open and v_left>0 then
  for c in
   select l.id,l.candidate_user_id,l.hold_id,
    l.candidate_vote_delta-coalesce((select sum(x.candidate_vote_delta) from public.stage08_vote_ledger x
      where x.entry_type='refund_reversal' and x.reverses_ledger_id=l.id),0) remaining
   from public.stage08_vote_ledger l
   where l.entry_type='cast' and l.source_payment_id=p.id and l.candidate_user_id is not null
   order by l.created_at desc for update
  loop
   exit when v_left=0;
   v_reverse:=least(v_left,greatest(c.remaining,0));
   if v_reverse>0 then
    insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,
      funding_source,source_payment_id,reverses_ledger_id,hold_id,metadata)
    values(p.season_id,p.round_id,p.user_id,'refund_reversal',0,c.candidate_user_id,-v_reverse,
      'paid',p.id,c.id,c.hold_id,jsonb_build_object('refund_id',r.id,'reason',r.reason));
    v_left:=v_left-v_reverse;
   end if;
  end loop;
  select coalesce(sum(vote_delta),0)::integer into v_unspent from public.stage08_vote_ledger where source_payment_id=p.id;
  if v_left>0 then
   if v_unspent<v_left then raise exception 'Refund vote reversal exceeds unspent and cast paid votes'; end if;
   insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_vote_delta,
    funding_source,source_payment_id,metadata)
   values(p.season_id,p.round_id,p.user_id,'refund_reversal',-v_left,0,'paid',p.id,
    jsonb_build_object('refund_id',r.id,'reason',r.reason,'unspent_balance_reversal',true));
  end if;
 end if;
 update public.stage08_vote_refunds set status='processed',provider_refund_id=coalesce(p_provider_refund_id,provider_refund_id),
  provider_payload=coalesce(p_provider_payload,'{}'::jsonb),processed_at=clock_timestamp() where id=r.id;
 update public.stage08_vote_payments set refunded_kobo=refunded_kobo+r.amount_kobo,
  status=case when refunded_kobo+r.amount_kobo>=amount_kobo then 'refunded' else 'partially_refunded' end
 where id=p.id;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(p.id,'refund_processed','refund-processed:'||coalesce(p_provider_refund_id,r.id::text),r.amount_kobo,
  case when v_open then r.vote_units_to_reverse else 0 end,
  jsonb_build_object('refund_id',r.id,'provider_refund_id',p_provider_refund_id,'votes_reversed',case when v_open then r.vote_units_to_reverse else 0 end))
 on conflict(event_key) do nothing;
 return jsonb_build_object('status','processed','refund_id',r.id,'votes_reversed',case when v_open then r.vote_units_to_reverse else 0 end);
end $$;
revoke all on function public.stage08_finalize_vote_refund(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.stage08_finalize_vote_refund(uuid,text,jsonb) to service_role;

commit;