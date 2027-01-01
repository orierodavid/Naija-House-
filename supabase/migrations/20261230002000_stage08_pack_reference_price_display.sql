begin;

-- The single-vote reference price is informational for pack comparison, not a pack-price floor.
-- A pack can be discounted; its total checkout amount must still meet Paystack's NGN 50 minimum.
create or replace function public.stage08_upsert_vote_pack(
 p_season_id uuid,p_pack_code text,p_label text,p_vote_quantity integer,p_price_ngn numeric,p_active boolean default false,p_test_only boolean default true
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if not exists(select 1 from public.stage08_vote_settings where season_id=p_season_id) then raise exception 'Vote settings are not initialized'; end if;
 if p_vote_quantity<1 or p_price_ngn<50 or nullif(btrim(p_pack_code),'') is null or nullif(btrim(p_label),'') is null then
  raise exception 'Pack must have a positive vote quantity and a total price of at least NGN 50';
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
declare r public.stage08_vote_rounds; p public.stage08_vote_packs; v public.stage08_vote_payments;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if p_reference !~ '^[A-Za-z0-9.=-]{8,80}$' then raise exception 'Invalid payment reference'; end if;
 if not exists(select 1 from public.stage08_viewer_phone_claims where user_id=p_user_id) then raise exception 'Verified phone number required before purchasing votes'; end if;
 select * into r from public.stage08_vote_rounds where id=p_round_id for update;
 if not found or r.status<>'open' or clock_timestamp()<r.opens_at or clock_timestamp()>=r.closes_at then raise exception 'Voting is not open'; end if;
 select * into p from public.stage08_vote_packs where id=p_pack_id and season_id=r.season_id and active=true and test_only=true;
 if not found then raise exception 'Test vote pack is unavailable'; end if;
 if p.price_ngn<50 then raise exception 'Checkout total is below Paystack NGN 50 minimum'; end if;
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

create or replace view public.stage08_vote_pack_admin_view with (security_invoker=true) as
select p.id,p.season_id,p.pack_code,p.label,p.vote_quantity,p.price_ngn,
 round(p.price_ngn/p.vote_quantity,2) as price_per_vote_ngn,
 s.vote_price_ngn as reference_price_per_vote_ngn,p.active,p.test_only,p.created_at,p.updated_at
from public.stage08_vote_packs p join public.stage08_vote_settings s on s.season_id=p.season_id;
grant select on public.stage08_vote_pack_admin_view to authenticated;

commit;