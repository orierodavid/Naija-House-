begin;

-- When a held cast is voided, restore only the portion not already reversed by a refund.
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
   from public.stage08_vote_ledger c where c.hold_id=h.id and c.entry_type='cast' for update
  loop
   v_restore:=l.remaining;
   if v_restore>0 then
    insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_vote_delta,
     funding_source,source_payment_id,reverses_ledger_id,metadata)
    values(l.season_id,l.round_id,l.user_id,'refund_reversal',v_restore,0,l.funding_source,l.source_payment_id,l.id,
     jsonb_build_object('voided_hold_id',h.id,'reason',btrim(p_reason),'unrefunded_units_restored',v_restore));
   end if;
  end loop;
 end if;
 update public.stage08_vote_review_holds set status=case when p_action='release' then 'released' else 'voided' end,
  reviewed_by=auth.uid(),review_reason=btrim(p_reason),reviewed_at=clock_timestamp() where id=h.id;
end $$;
revoke all on function public.stage08_review_vote_hold(uuid,text,text) from public,anon;
grant execute on function public.stage08_review_vote_hold(uuid,text,text) to authenticated;

-- A verified phone claim is unique across all accounts, but only viewer accounts receive free grants.
create or replace function public.stage08_grant_free_on_phone()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_round record;
begin
 if exists(select 1 from auth.users u where u.id=new.user_id and coalesce(u.raw_app_meta_data->>'role','')='viewer') then
  for v_round in select id from public.stage08_vote_rounds where status in ('scheduled','open')
  loop
   perform public.stage08_grant_free_votes(v_round.id,new.user_id);
  end loop;
 end if;
 return new;
end $$;
drop trigger if exists stage08_phone_free_grant on public.stage08_viewer_phone_claims;
create trigger stage08_phone_free_grant after insert or update on public.stage08_viewer_phone_claims
for each row execute function public.stage08_grant_free_on_phone();

-- Zero-vote finalists are represented as zero in the published ranking, never NULL.
create or replace function public.stage08_run_finale(p_round_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; v_hold integer; v_group uuid[]; v_tie uuid; v_tie_row public.stage08_tiebreakers;
 v_ranked uuid[]:='{}'; v_order jsonb; v_winner uuid; v_votes jsonb;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_vote_rounds where id=p_round_id for update;
 if not found or r.round_type<>'finale' or r.status not in ('open','closed','tiebreaker_pending','blocked') then raise exception 'Finale vote round is not ready'; end if;
 if clock_timestamp()<r.show_at then raise exception 'Finale is not due yet'; end if;
 select count(*) into v_hold from public.stage08_vote_review_holds where round_id=r.id and status='open';
 if v_hold>0 then update public.stage08_vote_rounds set status='blocked' where id=r.id; return jsonb_build_object('status','blocked','open_holds',v_hold); end if;
 with totals as (
  select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
  from unnest(r.nominee_user_ids) u
  left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
  left join public.stage08_vote_review_holds h on h.id=l.hold_id
  where l.id is null or l.hold_id is null or h.status='released' group by u
 )
 select coalesce(jsonb_object_agg(nominee::text,votes),'{}'::jsonb) into v_votes from totals;
 for v_group in
  select array_agg(nominee order by nominee) from (
   select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
   from unnest(r.nominee_user_ids) u left join public.stage08_vote_ledger l
    on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
   left join public.stage08_vote_review_holds h on h.id=l.hold_id
   where l.id is null or l.hold_id is null or h.status='released' group by u
  ) q group by votes order by votes desc
 loop
  if cardinality(v_group)=1 then v_ranked:=v_ranked||v_group;
  else
   select * into v_tie_row from public.stage08_tiebreakers t
    where t.season_id=r.season_id and t.week_number=r.week_number and t.tie_kind='finale'
     and t.context->>'round_id'=r.id::text and t.candidate_user_ids=v_group
    order by t.created_at desc limit 1;
   if not found or v_tie_row.status in ('open','admin_decision_required') then
    v_tie:=public.stage08_open_tiebreaker(r.season_id,r.week_number,'finale',v_group,jsonb_build_object('round_id',r.id,'candidate_ids',to_jsonb(v_group)));
    update public.stage08_vote_rounds set status='tiebreaker_pending' where id=r.id;
    return jsonb_build_object('status','tiebreaker_pending','tiebreaker_id',v_tie,'tied_user_ids',v_group);
   end if;
   if v_tie_row.status<>'resolved' then return jsonb_build_object('status','tiebreaker_pending'); end if;
   v_ranked:=v_ranked||array(select jsonb_array_elements_text(coalesce(v_tie_row.context->'ordered_user_ids','[]'::jsonb))::uuid);
  end if;
 end loop;
 select jsonb_agg(jsonb_build_object('rank',x.ord,'user_id',x.user_id,'votes',coalesce((v_votes->>x.user_id::text)::bigint,0)) order by x.ord)
 into v_order from unnest(v_ranked) with ordinality x(user_id,ord);
 v_winner:=v_ranked[1];
 insert into public.stage08_finale_results(season_id,vote_round_id,ranking,winner_user_id)
 values(r.season_id,r.id,v_order,v_winner);
 update public.stage08_vote_rounds set status='published',published_at=clock_timestamp() where id=r.id;
 update public.seasons set phase='closed',updated_at=clock_timestamp() where id=r.season_id;
 update public.season_weeks set week_phase='completed',completed_at=clock_timestamp() where season_id=r.season_id and week_number=r.week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,payload)
 values(r.season_id,r.week_number,'stage08_finale_results','viewers',jsonb_build_object('ranking',v_order,'winner_user_id',v_winner));
 return jsonb_build_object('status','published','winner_user_id',v_winner,'ranking',v_order);
end $$;
revoke all on function public.stage08_run_finale(uuid) from public,anon,authenticated;
grant execute on function public.stage08_run_finale(uuid) to service_role;

-- Do not create repeated alert spam for the same signature-failure burst.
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
   if v_count>=s.webhook_signature_failures and not exists(
    select 1 from public.stage08_admin_alerts a where a.season_id=s.season_id
     and a.alert_type='repeated_paystack_signature_failures'
     and a.details->>'source_hash'=p_source_hash
     and a.created_at>clock_timestamp()-make_interval(mins=>s.webhook_failure_window_minutes)
   ) then
    insert into public.stage08_admin_alerts(season_id,alert_type,severity,details)
    values(s.season_id,'repeated_paystack_signature_failures','critical',jsonb_build_object('source_hash',p_source_hash,'count',v_count));
   end if;
  end loop;
 end if;
end $$;
revoke all on function public.stage08_record_webhook_security_event(text,text,text) from public,anon,authenticated;
grant execute on function public.stage08_record_webhook_security_event(text,text,text) to service_role;

commit;