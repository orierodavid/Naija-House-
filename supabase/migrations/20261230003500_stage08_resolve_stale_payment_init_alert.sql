begin;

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
 update public.stage08_admin_alerts set resolved_at=clock_timestamp(),resolved_by=auth.uid()
 where alert_type='vote_payment_initialization_stale' and details->>'payment_id'=p.id::text and resolved_at is null;
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 select p.season_id,r.week_number,'vote_payment_initialization_reset','warning',
  jsonb_build_object('payment_id',p.id,'payment_reference',p.payment_reference,'reason',btrim(p_reason),'admin_user_id',auth.uid())
 from public.stage08_vote_rounds r where r.id=p.round_id;
end $$;
revoke all on function public.stage08_admin_reset_vote_payment_initialization(uuid,text) from public,anon;
grant execute on function public.stage08_admin_reset_vote_payment_initialization(uuid,text) to authenticated;

commit;