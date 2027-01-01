begin;

alter table public.stage08_vote_payments
 add column if not exists initialization_started_at timestamptz,
 add column if not exists initialization_attempts integer not null default 0 check(initialization_attempts>=0);

create or replace function public.stage08_claim_vote_payment_initialization(p_payment_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare p public.stage08_vote_payments;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into p from public.stage08_vote_payments where id=p_payment_id for update;
 if not found then raise exception 'Vote payment not found'; end if;
 if p.authorization_url is not null then
  return jsonb_build_object('claimed',false,'status',p.status,'authorization_url',p.authorization_url,'payment_reference',p.payment_reference);
 end if;
 if p.status<>'initialized' then
  return jsonb_build_object('claimed',false,'status',p.status,'payment_reference',p.payment_reference);
 end if;
 if p.initialization_started_at is not null then
  if p.initialization_started_at>clock_timestamp()-interval '5 minutes' then
   return jsonb_build_object('claimed',false,'status','initializing','payment_reference',p.payment_reference);
  end if;
  if not exists(select 1 from public.stage08_admin_alerts where alert_type='vote_payment_initialization_stale'
   and details->>'payment_id'=p.id::text and resolved_at is null) then
   insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
   select p.season_id,r.week_number,'vote_payment_initialization_stale','critical',
    jsonb_build_object('payment_id',p.id,'payment_reference',p.payment_reference,'action_required','Check Paystack dashboard before resetting initialization lock')
   from public.stage08_vote_rounds r where r.id=p.round_id;
  end if;
  return jsonb_build_object('claimed',false,'status','stale','payment_reference',p.payment_reference);
 end if;
 update public.stage08_vote_payments set initialization_started_at=clock_timestamp(),
  initialization_attempts=initialization_attempts+1 where id=p.id;
 return jsonb_build_object('claimed',true,'status','claimed','payment_reference',p.payment_reference);
end $$;
revoke all on function public.stage08_claim_vote_payment_initialization(uuid) from public,anon,authenticated;
grant execute on function public.stage08_claim_vote_payment_initialization(uuid) to service_role;

create or replace function public.stage08_release_vote_payment_initialization(p_payment_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 update public.stage08_vote_payments set initialization_started_at=null
 where id=p_payment_id and status='initialized' and authorization_url is null;
end $$;
revoke all on function public.stage08_release_vote_payment_initialization(uuid) from public,anon,authenticated;
grant execute on function public.stage08_release_vote_payment_initialization(uuid) to service_role;

create or replace function public.stage08_admin_reset_vote_payment_initialization(p_payment_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare p public.stage08_vote_payments;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reset reason is required'; end if;
 select * into p from public.stage08_vote_payments where id=p_payment_id for update;
 if not found or p.status<>'initialized' or p.authorization_url is not null or p.initialization_started_at is null
  or p.initialization_started_at>clock_timestamp()-interval '5 minutes' then
  raise exception 'Payment initialization is not eligible for admin reset';
 end if;
 update public.stage08_vote_payments set initialization_started_at=null where id=p.id;
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 select p.season_id,r.week_number,'vote_payment_initialization_reset','warning',
  jsonb_build_object('payment_id',p.id,'payment_reference',p.payment_reference,'reason',btrim(p_reason),'admin_user_id',auth.uid())
 from public.stage08_vote_rounds r where r.id=p.round_id;
end $$;
revoke all on function public.stage08_admin_reset_vote_payment_initialization(uuid,text) from public,anon;
grant execute on function public.stage08_admin_reset_vote_payment_initialization(uuid,text) to authenticated;

create or replace function public.stage08_set_vote_payment_authorization(
 p_payment_id uuid,p_authorization_url text
) returns void language plpgsql security definer set search_path=''
as $$
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if p_authorization_url !~ '^https://checkout\.paystack\.com/' then raise exception 'Invalid Paystack authorization URL'; end if;
 update public.stage08_vote_payments set status='pending',authorization_url=p_authorization_url,initialization_started_at=null
 where id=p_payment_id and status='initialized';
 if not found and not exists(select 1 from public.stage08_vote_payments where id=p_payment_id and authorization_url=p_authorization_url and status='pending') then
  raise exception 'Payment initialization state changed';
 end if;
end $$;
revoke all on function public.stage08_set_vote_payment_authorization(uuid,text) from public,anon,authenticated;
grant execute on function public.stage08_set_vote_payment_authorization(uuid,text) to service_role;

commit;