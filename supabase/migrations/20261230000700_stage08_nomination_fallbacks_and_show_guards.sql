begin;

create or replace function public.stage08_finalize_nominations(p_round_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_nomination_rounds; v_cutoff integer; v_above integer; v_slots integer;
 v_tied uuid[]; v_tie uuid; v_candidate_count integer; v_nominee_count integer;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_nomination_rounds where id=p_round_id for update;
 if not found or r.round_type<>'normal' or r.status not in ('open','blocked','tiebreaker_pending') or clock_timestamp()<r.closes_at then
  raise exception 'Nominations are not ready to finalize';
 end if;
 if r.status='tiebreaker_pending' then return jsonb_build_object('status','tiebreaker_pending','tiebreaker_id',r.tiebreaker_id); end if;
 with points as (
  select nominee,sum(score)::integer points from (
   select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
   union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
  ) x group by nominee
 )
 select count(*) into v_candidate_count from points;
 if v_candidate_count<r.nominee_target then
  with points as (
   select nominee,sum(score)::integer points from (
    select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
    union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
   ) x group by nominee
  )
  insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,nomination_points)
  select r.id,r.season_id,r.week_number,nominee,'ballot',points from points
  on conflict(round_id,nominee_user_id) do nothing;
  select count(*) into v_nominee_count from public.stage08_nominees where round_id=r.id;
  if v_nominee_count>=r.nominee_target then
   update public.stage08_nomination_rounds set status='finalized',finalized_at=clock_timestamp() where id=r.id;
   return jsonb_build_object('status','finalized','nominee_count',v_nominee_count,'reason','Admin additions supplemented an incomplete ballot field');
  end if;
  update public.stage08_nomination_rounds set status='blocked' where id=r.id;
  insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
  values(r.season_id,r.week_number,'insufficient_nomination_candidates','critical',
   jsonb_build_object('round_id',r.id,'ballot_candidate_count',v_candidate_count,'nominee_count',v_nominee_count,'target',r.nominee_target));
  return jsonb_build_object('status','blocked','reason','Insufficient distinct candidates; admin must add nominees with reasons');
 end if;
 with points as (
  select nominee,sum(score)::integer points from (
   select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
   union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
  ) x group by nominee
 )
 select points into v_cutoff from points order by points desc,nominee offset r.nominee_target-1 limit 1;
 with points as (
  select nominee,sum(score)::integer points from (
   select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
   union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
  ) x group by nominee
 )
 select count(*) filter(where points>v_cutoff),array_agg(nominee order by nominee) filter(where points=v_cutoff)
 into v_above,v_tied from points;
 v_slots:=r.nominee_target-v_above;
 with points as (
  select nominee,sum(score)::integer points from (
   select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
   union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
  ) x group by nominee
 )
 insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,nomination_points)
 select r.id,r.season_id,r.week_number,nominee,'ballot',points from points where points>v_cutoff
 on conflict(round_id,nominee_user_id) do nothing;
 if cardinality(v_tied)>v_slots then
  v_tie:=public.stage08_open_tiebreaker(r.season_id,r.week_number,'nomination',v_tied,
   jsonb_build_object('round_id',r.id,'slots',v_slots,'cutoff_points',v_cutoff));
  update public.stage08_nomination_rounds set status='tiebreaker_pending',tiebreaker_id=v_tie where id=r.id;
  return jsonb_build_object('status','tiebreaker_pending','tiebreaker_id',v_tie,'tied_user_ids',v_tied);
 end if;
 with points as (
  select nominee,sum(score)::integer points from (
   select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
   union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
  ) x group by nominee
 )
 insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,nomination_points)
 select r.id,r.season_id,r.week_number,nominee,'ballot',points from points where points=v_cutoff
 order by nominee limit v_slots
 on conflict(round_id,nominee_user_id) do nothing;
 update public.stage08_nomination_rounds set status='finalized',finalized_at=clock_timestamp() where id=r.id;
 return jsonb_build_object('status','finalized','nominee_count',(select count(*) from public.stage08_nominees where round_id=r.id));
end $$;
revoke all on function public.stage08_finalize_nominations(uuid) from public,anon,authenticated;
grant execute on function public.stage08_finalize_nominations(uuid) to service_role;

create or replace function public.stage08_admin_add_nominee(p_round_id uuid,p_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_nomination_rounds; v_hoh uuid; v_added integer:=0; v_count integer;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reason is required'; end if;
 select * into r from public.stage08_nomination_rounds where id=p_round_id for update;
 if not found or r.status in ('published','cancelled') then raise exception 'Nomination round not editable'; end if;
 if exists(select 1 from public.stage08_vote_rounds where season_id=r.season_id and week_number=r.week_number and round_type='eviction' and status='published') then
  raise exception 'Cannot add nominees after the eviction result is published';
 end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=r.season_id and week_number=r.week_number;
 if p_user_id=v_hoh then raise exception 'The HOH cannot be nominated or evicted'; end if;
 if not exists(select 1 from public.housemates where season_id=r.season_id and user_id=p_user_id and status='active') then raise exception 'Only active housemates can be added'; end if;
 insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,admin_reason,added_by)
 values(r.id,r.season_id,r.week_number,p_user_id,'admin',btrim(p_reason),auth.uid())
 on conflict(round_id,nominee_user_id) do nothing;
 get diagnostics v_added=row_count;
 update public.stage08_vote_rounds set nominee_user_ids=array_append(nominee_user_ids,p_user_id)
 where season_id=r.season_id and week_number=r.week_number and round_type='eviction'
  and status in ('scheduled','open') and not (p_user_id=any(nominee_user_ids));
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

-- No viewer or housemate can see a raw rating or rating move before the show.
-- The admin can audit the live value; viewers only see published snapshots.
create policy stage08_viewer_rating_snapshot_after_show on public.stage08_rating_snapshots for select to authenticated
 using(published_at is not null and coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');

-- Ensure the current show cannot publish without a confirmed HOH.
create or replace function public.stage08_publish_no_eviction_show(p_season_id uuid,p_week_number smallint)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_hoh uuid; v_move public.stage08_rating_moves;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if exists(select 1 from public.stage08_eviction_results where season_id=p_season_id and week_number=p_week_number) then return jsonb_build_object('status','already_published'); end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=p_season_id and week_number=p_week_number;
 if v_hoh is null then raise exception 'Cannot publish weekly show without the confirmed HOH'; end if;
 select * into v_move from public.stage08_rating_moves where season_id=p_season_id and week_number=p_week_number;
 insert into public.stage08_rating_snapshots(season_id,week_number,housemate_user_id,rating,hoh_user_id,hoh_target_user_id,hoh_delta,published_at)
 select p_season_id,p_week_number,h.user_id,coalesce(a.rating,50),v_hoh,v_move.target_user_id,v_move.delta,clock_timestamp()
 from public.housemates h left join public.stage08_housemate_ratings a on a.season_id=h.season_id and a.housemate_user_id=h.user_id
 where h.season_id=p_season_id
 on conflict(season_id,week_number,housemate_user_id) do update set rating=excluded.rating,published_at=excluded.published_at;
 insert into public.stage08_eviction_results(season_id,week_number,evicted_user_ids,vote_totals,hoh_user_id,hoh_target_user_id,hoh_delta)
 values(p_season_id,p_week_number,'{}'::uuid[],'{}'::jsonb,v_hoh,v_move.target_user_id,v_move.delta);
 update public.season_weeks set week_phase='completed',completed_at=clock_timestamp() where season_id=p_season_id and week_number=p_week_number;
 insert into public.house_events(season_id,week_number,event_type,visibility,payload)
 values(p_season_id,p_week_number,'stage08_week_one_no_eviction','viewers',
  jsonb_build_object('evicted_user_ids','[]'::jsonb,'hoh_user_id',v_hoh,'hoh_rating_target_user_id',v_move.target_user_id,'hoh_rating_delta',v_move.delta,'ratings_published',true));
 return jsonb_build_object('status','published','evicted_user_ids','[]'::jsonb);
end $$;
revoke all on function public.stage08_publish_no_eviction_show(uuid,smallint) from public,anon,authenticated;
grant execute on function public.stage08_publish_no_eviction_show(uuid,smallint) to service_role;

-- Zero-vote nominees still count as tied; any tie must go through the 60-second engine.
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
 select coalesce(jsonb_object_agg(candidate_user_id::text,votes),'{}'::jsonb) into v_tallies from (
  select l.candidate_user_id,sum(l.candidate_vote_delta)::bigint votes from public.stage08_vote_ledger l
  left join public.stage08_vote_review_holds h on h.id=l.hold_id
  where l.round_id=r.id and l.candidate_user_id is not null and l.entry_type in ('cast','refund_reversal')
   and (l.hold_id is null or h.status='released') group by l.candidate_user_id
 ) q;
 if v_e>0 then
  with totals as (
   select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
   from unnest(r.nominee_user_ids) u
   left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
   left join public.stage08_vote_review_holds h on h.id=l.hold_id
   where l.id is null or l.hold_id is null or h.status='released' group by u
  )
  select votes into v_cutoff from totals order by votes asc,nominee offset v_e-1 limit 1;
  with totals as (
   select u nominee,coalesce(sum(l.candidate_vote_delta),0)::bigint votes
   from unnest(r.nominee_user_ids) u
   left join public.stage08_vote_ledger l on l.round_id=r.id and l.candidate_user_id=u and l.entry_type in ('cast','refund_reversal')
   left join public.stage08_vote_review_holds h on h.id=l.hold_id
   where l.id is null or l.hold_id is null or h.status='released' group by u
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