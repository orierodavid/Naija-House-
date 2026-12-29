begin;

-- Keep live voting disabled in this stage, regardless of admin settings input.
create or replace function public.stage08_update_vote_settings(p_season_id uuid,p_settings jsonb)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if jsonb_typeof(p_settings)<>'object' then raise exception 'Settings must be an object'; end if;
 if coalesce((p_settings->>'live_payments_enabled')::boolean,false) then
  raise exception 'Live Paystack payments are locked until David confirms Nigerian legal clearance';
 end if;
 update public.stage08_vote_settings set
  vote_price_ngn=coalesce((p_settings->>'vote_price_ngn')::numeric,vote_price_ngn),
  free_votes_finale=coalesce((p_settings->>'free_votes_finale')::integer,free_votes_finale),
  account_submissions_per_minute=coalesce((p_settings->>'account_submissions_per_minute')::integer,account_submissions_per_minute),
  ip_review_submissions_per_minute=coalesce((p_settings->>'ip_review_submissions_per_minute')::integer,ip_review_submissions_per_minute),
  multi_account_ip_count=coalesce((p_settings->>'multi_account_ip_count')::integer,multi_account_ip_count),
  multi_account_window_minutes=coalesce((p_settings->>'multi_account_window_minutes')::integer,multi_account_window_minutes),
  multi_account_device_count=coalesce((p_settings->>'multi_account_device_count')::integer,multi_account_device_count),
  new_account_age_hours=coalesce((p_settings->>'new_account_age_hours')::integer,new_account_age_hours),
  new_account_units_threshold=coalesce((p_settings->>'new_account_units_threshold')::integer,new_account_units_threshold),
  spike_multiplier=coalesce((p_settings->>'spike_multiplier')::numeric,spike_multiplier),
  spike_min_submissions=coalesce((p_settings->>'spike_min_submissions')::integer,spike_min_submissions),
  webhook_signature_failures=coalesce((p_settings->>'webhook_signature_failures')::integer,webhook_signature_failures),
  webhook_failure_window_minutes=coalesce((p_settings->>'webhook_failure_window_minutes')::integer,webhook_failure_window_minutes),
  risk_thresholds_approved=coalesce((p_settings->>'risk_thresholds_approved')::boolean,risk_thresholds_approved),
  tiebreaker_game_id=coalesce((p_settings->>'tiebreaker_game_id')::uuid,tiebreaker_game_id),
  live_payments_enabled=false,updated_at=clock_timestamp()
 where season_id=p_season_id;
 if not found then raise exception 'Stage 8 settings not initialized for season'; end if;
end $$;
revoke all on function public.stage08_update_vote_settings(uuid,jsonb) from public,anon;
grant execute on function public.stage08_update_vote_settings(uuid,jsonb) to authenticated;

-- A tie-breaker reuses the Stage 5 timed-game attempts and server scoring.
-- For nominations the highest game scores fill the remaining nominee slots.
-- For eviction the lowest game scores are evicted. For the finale, game scores
-- order the tied finalists. If the decisive score is still tied, only those
-- tied candidates are presented for a reasoned admin choice.
create or replace function public.stage08_finalize_tiebreaker(p_tiebreaker_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare t public.stage08_tiebreakers; s public.game_sessions; v_groups jsonb; v_group uuid[];
 v_selected uuid[]:='{}'; v_remaining uuid[]:='{}'; v_slots integer; v_kind text; v_ctx jsonb; g jsonb;
 v_scores integer[]; v_ranked uuid[]:='{}'; v_idx integer:=0;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into t from public.stage08_tiebreakers where id=p_tiebreaker_id for update;
 if not found or t.status<>'open' then raise exception 'Tiebreaker is not open'; end if;
 select * into s from public.game_sessions where id=t.session_id for update;
 if clock_timestamp()<s.closes_at then raise exception '60-second tiebreaker has not ended'; end if;
 insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at,server_score,status,submitted_at)
 select s.id,s.season_id,x,s.closes_at,s.closes_at,0,'absent',s.closes_at
 from unnest(t.candidate_user_ids) x
 on conflict(session_id,user_id) do nothing;
 select jsonb_agg(to_jsonb(user_ids) order by
   case when t.tie_kind='eviction' then score end asc nulls last,
   case when t.tie_kind<>'eviction' then score end desc nulls last)
 into v_groups
 from (
  select server_score score,array_agg(user_id order by user_id) user_ids
  from public.game_attempts where session_id=s.id and user_id=any(t.candidate_user_ids) and status in ('submitted','absent')
  group by server_score
 ) q;
 update public.game_sessions set status='completed',completed_at=clock_timestamp(),
  result=jsonb_build_object('stage08_tiebreaker_id',t.id,'score_groups',v_groups)
 where id=s.id;
 v_ctx:=t.context||jsonb_build_object('score_groups',coalesce(v_groups,'[]'::jsonb));
 if t.tie_kind in ('nomination','eviction') then
  v_slots:=greatest(1,coalesce((t.context->>'slots')::integer,1));
  if t.tie_kind='eviction' then v_selected:=coalesce(array(select jsonb_array_elements_text(coalesce(t.context->'already_evicted_user_ids','[]'::jsonb))::uuid),'{}'::uuid[]); end if;
  for g in select value from jsonb_array_elements(coalesce(v_groups,'[]'::jsonb)) loop
   v_group:=array(select jsonb_array_elements_text(g)::uuid);
   if cardinality(v_group)<=v_slots then
    v_selected:=v_selected||v_group; v_slots:=v_slots-cardinality(v_group);
    if v_slots=0 then exit; end if;
   else
    v_remaining:=v_group;
    exit;
   end if;
  end loop;
  if cardinality(v_remaining)>0 then
   v_ctx:=v_ctx||jsonb_build_object('selected_user_ids',to_jsonb(v_selected),'slots_remaining',v_slots);
   update public.stage08_tiebreakers set status='admin_decision_required',remaining_tied_user_ids=v_remaining,context=v_ctx where id=t.id;
   insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
   values(t.season_id,t.week_number,'stage08_tiebreaker_still_tied','critical',jsonb_build_object('tiebreaker_id',t.id,'tied_user_ids',v_remaining,'slots_remaining',v_slots));
   return jsonb_build_object('status','admin_decision_required','tied_user_ids',v_remaining,'slots_remaining',v_slots);
  end if;
  update public.stage08_tiebreakers set status='resolved',winner_user_id=v_selected[1],
   remaining_tied_user_ids='{}'::uuid[],context=v_ctx||jsonb_build_object('selected_user_ids',to_jsonb(v_selected)),resolved_at=clock_timestamp()
  where id=t.id;
  if t.tie_kind='nomination' then
   insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,nomination_points)
   select (t.context->>'round_id')::uuid,t.season_id,t.week_number,x,'nomination_tiebreaker',coalesce((t.context->>'cutoff_points')::integer,0)
   from unnest(v_selected) x on conflict(round_id,nominee_user_id) do nothing;
   update public.stage08_nomination_rounds set status='finalized',finalized_at=clock_timestamp() where id=(t.context->>'round_id')::uuid;
  else
   update public.stage08_vote_rounds set tie_resolution=tie_resolution||jsonb_build_object('tiebreaker_id',t.id,'evicted_user_ids',to_jsonb(v_selected))
   where id=(t.context->>'round_id')::uuid;
  end if;
  return jsonb_build_object('status','resolved','selected_user_ids',v_selected);
 else
  -- Finale: rank every member of this original vote-tied group. Unique game-score
  -- groups are ordered automatically; admin chooses only within any remaining tied score group.
  for g in select value from jsonb_array_elements(coalesce(v_groups,'[]'::jsonb)) loop
   v_group:=array(select jsonb_array_elements_text(g)::uuid);
   if cardinality(v_group)=1 then
    v_ranked:=v_ranked||v_group;
   else
    v_remaining:=v_group;
    v_ctx:=v_ctx||jsonb_build_object('ordered_user_ids',to_jsonb(v_ranked),'remaining_score_groups',
      coalesce((select jsonb_agg(value) from jsonb_array_elements(v_groups) with ordinality z(value,ord) where ord>v_idx+1),'[]'::jsonb));
    exit;
   end if;
   v_idx:=v_idx+1;
  end loop;
  if cardinality(v_remaining)>0 then
   update public.stage08_tiebreakers set status='admin_decision_required',remaining_tied_user_ids=v_remaining,context=v_ctx where id=t.id;
   insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
   values(t.season_id,t.week_number,'stage08_finale_tiebreaker_still_tied','critical',jsonb_build_object('tiebreaker_id',t.id,'tied_user_ids',v_remaining));
   return jsonb_build_object('status','admin_decision_required','tied_user_ids',v_remaining);
  end if;
  update public.stage08_tiebreakers set status='resolved',winner_user_id=v_ranked[1],remaining_tied_user_ids='{}'::uuid[],
   context=v_ctx||jsonb_build_object('ordered_user_ids',to_jsonb(v_ranked)),resolved_at=clock_timestamp() where id=t.id;
  return jsonb_build_object('status','resolved','ordered_user_ids',v_ranked);
 end if;
end $$;
revoke all on function public.stage08_finalize_tiebreaker(uuid) from public,anon,authenticated;
grant execute on function public.stage08_finalize_tiebreaker(uuid) to service_role;

create or replace function public.stage08_resolve_tiebreaker_admin(p_tiebreaker_id uuid,p_selected_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare t public.stage08_tiebreakers; v_remaining uuid[]; v_selected uuid[]; v_slots integer; v_ctx jsonb;
 v_group uuid[]; g jsonb; v_ordered uuid[]; v_groups jsonb;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reason is required'; end if;
 select * into t from public.stage08_tiebreakers where id=p_tiebreaker_id for update;
 if not found or t.status<>'admin_decision_required' or not (p_selected_user_id=any(t.remaining_tied_user_ids)) then
  raise exception 'Choose only a housemate still tied after the 60-second game';
 end if;
 v_ctx:=t.context;
 if t.tie_kind in ('nomination','eviction') then
  v_selected:=coalesce(array(select jsonb_array_elements_text(coalesce(v_ctx->'selected_user_ids','[]'::jsonb))::uuid),'{}'::uuid[]);
  v_selected:=v_selected||p_selected_user_id;
  v_remaining:=array(select x from unnest(t.remaining_tied_user_ids) x where x<>p_selected_user_id);
  v_slots:=greatest(0,coalesce((v_ctx->>'slots_remaining')::integer,1)-1);
  if v_slots>0 and cardinality(v_remaining)>0 then
   update public.stage08_tiebreakers set remaining_tied_user_ids=v_remaining,
    context=v_ctx||jsonb_build_object('selected_user_ids',to_jsonb(v_selected),'slots_remaining',v_slots),
    decided_by=auth.uid(),decision_reason=btrim(p_reason) where id=t.id;
  else
   update public.stage08_tiebreakers set status='resolved',winner_user_id=v_selected[1],remaining_tied_user_ids='{}'::uuid[],
    context=v_ctx||jsonb_build_object('selected_user_ids',to_jsonb(v_selected),'slots_remaining',0),
    decided_by=auth.uid(),decision_reason=btrim(p_reason),resolved_at=clock_timestamp() where id=t.id;
   if t.tie_kind='nomination' then
    insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,nomination_points)
    select (t.context->>'round_id')::uuid,t.season_id,t.week_number,x,'nomination_tiebreaker',coalesce((t.context->>'cutoff_points')::integer,0)
    from unnest(v_selected) x on conflict(round_id,nominee_user_id) do nothing;
    update public.stage08_nomination_rounds set status='finalized',finalized_at=clock_timestamp() where id=(t.context->>'round_id')::uuid;
   else
    update public.stage08_vote_rounds set tie_resolution=tie_resolution||jsonb_build_object('tiebreaker_id',t.id,'evicted_user_ids',to_jsonb(v_selected))
    where id=(t.context->>'round_id')::uuid;
   end if;
  end if;
 else
  v_ordered:=coalesce(array(select jsonb_array_elements_text(coalesce(v_ctx->'ordered_user_ids','[]'::jsonb))::uuid),'{}'::uuid[]);
  v_ordered:=v_ordered||p_selected_user_id;
  v_remaining:=array(select x from unnest(t.remaining_tied_user_ids) x where x<>p_selected_user_id);
  v_groups:=coalesce(v_ctx->'remaining_score_groups','[]'::jsonb);
  if cardinality(v_remaining)=0 then
   -- Continue through later score groups: append singletons and stop at the next tie.
   for g in select value from jsonb_array_elements(v_groups) loop
    v_group:=array(select jsonb_array_elements_text(g)::uuid);
    if cardinality(v_group)=1 then v_ordered:=v_ordered||v_group;
    else
     v_remaining:=v_group;
     v_groups:=coalesce((select jsonb_agg(value) from jsonb_array_elements(v_groups) with ordinality z(value,ord) where ord>1),'[]'::jsonb);
     exit;
    end if;
   end loop;
  end if;
  if cardinality(v_remaining)>0 then
   update public.stage08_tiebreakers set remaining_tied_user_ids=v_remaining,
    context=v_ctx||jsonb_build_object('ordered_user_ids',to_jsonb(v_ordered),'remaining_score_groups',v_groups),
    decided_by=auth.uid(),decision_reason=btrim(p_reason) where id=t.id;
  else
   update public.stage08_tiebreakers set status='resolved',winner_user_id=v_ordered[1],remaining_tied_user_ids='{}'::uuid[],
    context=v_ctx||jsonb_build_object('ordered_user_ids',to_jsonb(v_ordered),'remaining_score_groups','[]'::jsonb),
    decided_by=auth.uid(),decision_reason=btrim(p_reason),resolved_at=clock_timestamp() where id=t.id;
  end if;
 end if;
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 values(t.season_id,t.week_number,'stage08_tiebreaker_admin_decision','info',
  jsonb_build_object('tiebreaker_id',t.id,'selected_user_id',p_selected_user_id,'reason',btrim(p_reason),'tie_kind',t.tie_kind));
end $$;
revoke all on function public.stage08_resolve_tiebreaker_admin(uuid,uuid,text) from public,anon;
grant execute on function public.stage08_resolve_tiebreaker_admin(uuid,uuid,text) to authenticated;

-- Eviction result publication is atomic: no result is published while holds or ties remain.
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
 if v_hold>0 then
  update public.stage08_vote_rounds set status='blocked' where id=r.id;
  return jsonb_build_object('status','blocked','reason','Open vote review holds prevent publication','open_holds',v_hold);
 end if;
 v_e:=r.evictions_scheduled;
 select coalesce(jsonb_object_agg(candidate_user_id::text,votes),'{}'::jsonb) into v_tallies from (
  select l.candidate_user_id,sum(l.candidate_vote_delta)::bigint votes
  from public.stage08_vote_ledger l left join public.stage08_vote_review_holds h on h.id=l.hold_id
  where l.round_id=r.id and l.candidate_user_id is not null and l.entry_type in ('cast','refund_reversal')
   and (l.hold_id is null or h.status='released')
  group by l.candidate_user_id
 ) q;
 if v_e>0 then
  with totals as (
   select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
   from unnest(r.nominee_user_ids) u
   left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
   left join public.stage08_vote_review_holds h on h.id=l.hold_id
   where l.id is null or l.hold_id is null or h.status='released'
   group by u
  )
  select votes into v_cutoff from totals order by votes asc,nominee offset v_e-1 limit 1;
  with totals as (
   select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
   from unnest(r.nominee_user_ids) u
   left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
   left join public.stage08_vote_review_holds h on h.id=l.hold_id
   where l.id is null or l.hold_id is null or h.status='released'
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
    select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
    from unnest(r.nominee_user_ids) u left join public.stage08_vote_ledger l
     on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
    left join public.stage08_vote_review_holds h on h.id=l.hold_id
    where l.id is null or l.hold_id is null or h.status='released' group by u
   )
   select array_agg(nominee order by votes asc,nominee) into v_evicted from totals;
   v_evicted:=v_evicted[1:v_e];
  end if;
 end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=r.season_id and week_number=r.week_number;
 if v_hoh is not null and v_hoh=any(coalesce(v_evicted,'{}'::uuid[])) then raise exception 'HOH cannot be evicted'; end if;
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
 update public.stage08_nomination_rounds set ballots_revealed_at=clock_timestamp()
 where season_id=r.season_id and week_number=r.week_number;
 update public.season_weeks set week_phase='completed',completed_at=clock_timestamp() where season_id=r.season_id and week_number=r.week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,payload)
 values(r.season_id,r.week_number,'stage08_eviction_results','viewers',
  jsonb_build_object('evicted_user_ids',coalesce(v_evicted,'{}'::uuid[]),'vote_totals',coalesce(v_tallies,'{}'::jsonb),
   'hoh_user_id',v_hoh,'hoh_rating_target_user_id',v_move.target_user_id,'hoh_rating_delta',v_move.delta,'ratings_published',true));
 return jsonb_build_object('status','published','evicted_user_ids',coalesce(v_evicted,'{}'::uuid[]),'vote_totals',coalesce(v_tallies,'{}'::jsonb));
end $$;
revoke all on function public.stage08_run_eviction_show(uuid) from public,anon,authenticated;
grant execute on function public.stage08_run_eviction_show(uuid) to service_role;

-- Finale ties are resolved by score groups from the same 60-second engine, then
-- by an admin only among the tied group if the game itself remains tied.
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
  if cardinality(v_group)=1 then
   v_ranked:=v_ranked||v_group;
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
 select jsonb_agg(jsonb_build_object('rank',x.ord,'user_id',x.user_id,'votes',(v_votes->>x.user_id::text)::bigint) order by x.ord)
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

commit;