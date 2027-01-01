begin;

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
 select count(*) into v_hold from public.stage08_vote_review_holds h join public.stage08_vote_rounds vr on vr.id=h.round_id where vr.season_id=r.season_id and h.status='open';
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
 select count(*) into v_hold from public.stage08_vote_review_holds h join public.stage08_vote_rounds vr on vr.id=h.round_id where vr.season_id=r.season_id and h.status='open';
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

commit;
