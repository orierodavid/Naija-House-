begin;

-- ₦50 is the configured reference price per vote, not a claim about a universal Paystack
-- minimum transaction. Channel-specific minimums are handled by the checkout channel list.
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
 if p.price_ngn<p.vote_quantity*s.vote_price_ngn then raise exception 'Pack price is below the configured reference price per vote'; end if;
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

commit;