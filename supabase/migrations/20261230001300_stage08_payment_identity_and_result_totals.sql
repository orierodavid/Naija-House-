begin;

-- New seasons inherit the same reference price in the Stage 4 season row and Stage 8 settings.
create or replace function public.stage08_seed_new_season()
returns trigger language plpgsql security definer set search_path=''
as $$
declare p integer[]; i integer;
begin
 p:=public.stage08_default_eviction_plan(new.season_weeks,new.housemates_start,new.finalists);
 insert into public.stage08_vote_settings(season_id,vote_price_ngn) values(new.id,new.vote_price) on conflict do nothing;
 for i in 1..new.season_weeks loop
  insert into public.stage08_eviction_plan(season_id,week_number,evictions_scheduled)
  values(new.id,i,p[i]) on conflict do nothing;
 end loop;
 return new;
end $$;

-- Paid checkout requires the same verified-phone claim used by voting.
create or replace function public.stage08_create_vote_payment(
 p_user_id uuid,p_round_id uuid,p_pack_id uuid,p_idempotency_key uuid,p_reference text
) returns public.stage08_vote_payments language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; p public.stage08_vote_packs; s public.stage08_vote_settings; v public.stage08_vote_payments;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if p_reference !~ '^[A-Za-z0-9.=-]{8,80}$' then raise exception 'Invalid payment reference'; end if;
 if not exists(select 1 from public.stage08_viewer_phone_claims where user_id=p_user_id) then raise exception 'Verified phone number required before purchasing votes'; end if;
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

-- An admin may add a nominee while voting is still open (including a review-blocked round),
-- but may not alter the field after voting closes or after the show.
create or replace function public.stage08_admin_add_nominee(p_round_id uuid,p_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_nomination_rounds; v_hoh uuid; v_added integer:=0; v_count integer; v_vote public.stage08_vote_rounds;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reason is required'; end if;
 select * into r from public.stage08_nomination_rounds where id=p_round_id for update;
 if not found or r.status in ('cancelled') then raise exception 'Nomination round not editable'; end if;
 select * into v_vote from public.stage08_vote_rounds where season_id=r.season_id and week_number=r.week_number and round_type='eviction' for update;
 if found and (v_vote.status in ('closed','tiebreaker_pending','published') or clock_timestamp()>=v_vote.closes_at) then
  raise exception 'Cannot add nominees after voting closes';
 end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=r.season_id and week_number=r.week_number;
 if p_user_id=v_hoh then raise exception 'The HOH cannot be nominated or evicted'; end if;
 if not exists(select 1 from public.housemates where season_id=r.season_id and user_id=p_user_id and status='active') then raise exception 'Only active housemates can be added'; end if;
 insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,admin_reason,added_by)
 values(r.id,r.season_id,r.week_number,p_user_id,'admin',btrim(p_reason),auth.uid())
 on conflict(round_id,nominee_user_id) do nothing;
 get diagnostics v_added=row_count;
 if found and v_vote.id is not null and v_vote.status in ('scheduled','open','blocked')
   and clock_timestamp()<v_vote.closes_at and not (p_user_id=any(v_vote.nominee_user_ids) ) then
  update public.stage08_vote_rounds set nominee_user_ids=array_append(nominee_user_ids,p_user_id) where id=v_vote.id;
 end if;
 select count(*) into v_count from public.stage08_nominees where round_id=r.id;
 if r.round_type='normal' and r.status='blocked' and v_count>=r.nominee_target then
  update public.stage08_nomination_rounds set status='finalized',finalized_at=clock_timestamp() where id=r.id;
 end if;
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 values(r.season_id,r.week_number,'admin_nominee_added','info',
  jsonb_build_object('housemate_user_id',p_user_id,'reason',btrim(p_reason),'added_by',auth.uid(),'newly_added',v_added=1,'nominee_count',v_count));
end $$;
revoke all on function public.stage08_admin_add_nominee(uuid,uuid,text) from public,anon;
grant execute on function public.stage08_admin_add_nominee(uuid,uuid,text) to authenticated;

-- Publish every nominee's total, including zero, while excluding voided/held casts.
create or replace function public.stage08_run_eviction_show(p_round_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; v_e integer; v_tallies jsonb; v_cutoff bigint;
 v_tied uuid[]; v_before uuid[]:='{}'; v_evicted uuid[]:='{}'; v_slots integer; v_hold integer;
 v_tie uuid; v_hoh uuid; v_move public.stage08_rating_moves; v_tie_row public.stage08_tiebreakers;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_vote_rounds where id=p_round_id for update;
 if not found or r.round_type<>'eviction' or r.status not in ('open','closed','tiebreaker_pending','blocked') then raise exception 'Eviction round is not ready'; end if;
 if clock_timestamp()<r.show_at then raise exception 'Eviction show is not due yet'; end if;
 select count(*) into v_hold from public.stage08_vote_review_holds where round_id=r.id and status='open';
 if v_hold>0 then update public.stage08_vote_rounds set status='blocked' where id=r.id; return jsonb_build_object('status','blocked','open_holds',v_hold); end if;
 v_e:=r.evictions_scheduled;
 with totals as (
  select u nominee,coalesce(sum(l.candidate_vote_delta) filter(where l.id is null or l.hold_id is null or h.status='released'),0)::bigint votes
  from unnest(r.nominee_user_ids) u
  left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
  left join public.stage08_vote_review_holds h on h.id=l.hold_id
  group by u
 )
 select coalesce(jsonb_object_agg(nominee::text,votes),'{}'::jsonb) into v_tallies from totals;
 if v_e>0 then
  with totals as (
   select u nominee,coalesce(sum(l.candidate_vote_delta) filter(where l.id is null or l.hold_id is null or h.status='released'),0)::bigint votes
   from unnest(r.nominee_user_ids) u
   left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
   left join public.stage08_vote_review_holds h on h.id=l.hold_id
   group by u
  )
  select votes into v_cutoff from totals order by votes asc,nominee offset v_e-1 limit 1;
  with totals as (
   select u nominee,coalesce(sum(l.candidate_vote_delta) filter(where l.id is null or l.hold_id is null or h.status='released'),0)::bigint votes
   from unnest(r.nominee_user_ids) u
   left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
   left join public.stage08_vote_review_holds h on h.id=l.hold_id
   group by u
  )
  select coalesce(array_agg(nominee order by votes asc,nominee) filter(where votes<v_cutoff),'{}'::uuid[]),
   coalesce(array_agg(nominee order by nominee) filter(where votes=v_cutoff),'{}'::uuid[])
  into v_before,v_tied from totals;
  v_slots:=v_e-cardinality(v_before);
  if cardinality(v_tied)>1 then
   select * into v_tie_row from public.stage08_tiebreakers
   where season_id=r.season_id and week_number=r.week_number and tie_kind='eviction'
    and context->>'round_id'=r.id::text order by created_at desc limit 1;
   if not found or v_tie_row.status in ('open','admin_decision_required') then
    v_tie:=public.stage08_open_tiebreaker(r.season_id,r.week_number,'eviction',v_tied,
     jsonb_build_object('round_id',r.id,'slots',v_slots,'already_evicted_user_ids',to_jsonb(v_before)));
    update public.stage08_vote_rounds set status='tiebreaker_pending' where id=r.id;
    return jsonb_build_object('status','tiebreaker_pending','tiebreaker_id',v_tie,'tied_user_ids',v_tied);
   end if;
   if v_tie_row.status<>'resolved' then return jsonb_build_object('status','tiebreaker_pending'); end if;
   select array(select jsonb_array_elements_text(coalesce(tie_resolution->'evicted_user_ids','[]'::jsonb))::uuid)
    into v_evicted from public.stage08_vote_rounds where id=r.id;
   if cardinality(v_evicted)=0 then return jsonb_build_object('status','tiebreaker_pending'); end if;
  else
   with totals as (
    select u nominee,coalesce(sum(l.candidate_vote_delta) filter(where l.id is null or l.hold_id is null or h.status='released'),0)::bigint votes
    from unnest(r.nominee_user_ids) u left join public.stage08_vote_ledger l
     on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
    left join public.stage08_vote_review_holds h on h.id=l.hold_id group by u
   )
   select array_agg(nominee order by votes asc,nominee) into v_evicted from totals;
   v_evicted:=v_evicted[1:v_e];
  end if;
 end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=r.season_id and week_number=r.week_number;
 if v_hoh is null then raise exception 'Cannot publish eviction show without the confirmed HOH'; end if;
 if v_hoh=any(coalesce(v_evicted,'{}'::uuid[])) then raise exception 'HOH cannot be evicted'; end if;
 update public.housemates set status='evicted',evicted_week=r.week_number
 where season_id=r.season_id and user_id=any(coalesce(v_evicted,'{}'::uuid[])) and status='active';
 select * into v_move from public.stage08_rating_moves where season_id=r.season_id and week_number=r.week_number;
 insert into public.stage08_rating_snapshots(season_id,week_number,housemate_user_id,rating,hoh_user_id,hoh_target_user_id,hoh_delta,published_at)
 select r.season_id,r.week_number,h.user_id,coalesce(a.rating,50),v_hoh,v_move.target_user_id,v_move.delta,clock_timestamp()
 from public.housemates h left join public.stage08_housemate_ratings a on a.season_id=h.season_id and a.housemate_user_id=h.user_id
 where h.season_id=r.season_id
 on conflict(season_id,week_number,housemate_user_id) do update set rating=excluded.rating,published_at=excluded.published_at,
  hoh_user_id=excluded.hoh_user_id,hoh_target_user_id=excluded.hoh_target_user_id,hoh_delta=excluded.hoh_delta;
 insert into public.stage08_eviction_results(season_id,week_number,vote_round_id,evicted_user_ids,vote_totals,hoh_user_id,hoh_target_user_id,hoh_delta)
 values(r.season_id,r.week_number,r.id,coalesce(v_evicted,'{}'::uuid[]),coalesce(v_tallies,'{}'::jsonb),v_hoh,v_move.target_user_id,v_move.delta)
 on conflict(season_id,week_number) do nothing;
 update public.stage08_vote_rounds set status='published',published_at=clock_timestamp() where id=r.id;
 update public.stage08_nomination_rounds set ballots_revealed_at=clock_timestamp() where season_id=r.season_id and week_number=r.week_number;
 update public.season_weeks set week_phase='completed',completed_at=clock_timestamp() where season_id=r.season_id and week_number=r.week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,payload)
 values(r.season_id,r.week_number,'stage08_eviction_results','viewers',
  jsonb_build_object('evicted_user_ids',coalesce(v_evicted,'{}'::uuid[]),'vote_totals',coalesce(v_tallies,'{}'::jsonb),
   'hoh_user_id',v_hoh,'hoh_rating_target_user_id',v_move.target_user_id,'hoh_rating_delta',v_move.delta,'ratings_published',true));
 return jsonb_build_object('status','published','evicted_user_ids',coalesce(v_evicted,'{}'::uuid[]),'vote_totals',coalesce(v_tallies,'{}'::jsonb));
end $$;
revoke all on function public.stage08_run_eviction_show(uuid) from public,anon,authenticated;
grant execute on function public.stage08_run_eviction_show(uuid) to service_role;

commit;