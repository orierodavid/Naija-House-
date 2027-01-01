begin;

alter table public.stage08_tiebreakers drop constraint if exists stage08_tiebreakers_remaining_tied_user_ids_check;
alter table public.stage08_tiebreakers add constraint stage08_tiebreakers_remaining_tied_user_ids_check
 check((status in ('open','admin_decision_required') and cardinality(remaining_tied_user_ids)>=1)
    or status in ('resolved','cancelled'));

grant select on public.stage08_vote_settings,public.stage08_eviction_plan to authenticated;
create policy stage08_admin_settings_select on public.stage08_vote_settings for select to authenticated using(public.is_admin());
create policy stage08_admin_plan_select on public.stage08_eviction_plan for select to authenticated using(public.is_admin());

-- Correct row-count typing and preserve the append-only audit when the admin adds an existing nominee.
create or replace function public.stage08_admin_add_nominee(p_round_id uuid,p_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_nomination_rounds; v_hoh uuid; v_added integer:=0;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reason is required'; end if;
 select * into r from public.stage08_nomination_rounds where id=p_round_id for update;
 if not found or r.status in ('published','cancelled') then raise exception 'Nomination round not editable'; end if;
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
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 values(r.season_id,r.week_number,'admin_nominee_added','info',
  jsonb_build_object('housemate_user_id',p_user_id,'reason',btrim(p_reason),'added_by',auth.uid(),'newly_added',v_added=1));
end $$;
revoke all on function public.stage08_admin_add_nominee(uuid,uuid,text) from public,anon;
grant execute on function public.stage08_admin_add_nominee(uuid,uuid,text) to authenticated;

-- Tie game must not consume a still-available Stage 5 game-pool entry.
create or replace function public.stage08_open_tiebreaker(
 p_season_id uuid,p_week_number smallint,p_tie_kind text,p_candidate_user_ids uuid[],p_context jsonb
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_session_type text; v_game uuid; v_session uuid; v_tie uuid; v_variant smallint; v_configured uuid;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if cardinality(p_candidate_user_ids)<2 or p_tie_kind not in ('nomination','eviction','finale') then raise exception 'Invalid tiebreaker candidates or kind'; end if;
 v_session_type:=case p_tie_kind when 'nomination' then 'nomination_tiebreaker' when 'eviction' then 'vote_tiebreaker' else 'finale_tiebreaker' end;
 select t.id into v_tie from public.stage08_tiebreakers t where t.season_id=p_season_id and t.week_number=p_week_number and t.tie_kind=p_tie_kind and t.status in ('open','admin_decision_required');
 if v_tie is not null then return v_tie; end if;
 select tiebreaker_game_id into v_configured from public.stage08_vote_settings where season_id=p_season_id;
 if v_configured is not null and (exists(select 1 from public.season_game_pool where season_id=p_season_id and game_id=v_configured and pool_status='used')
   or not exists(select 1 from public.season_game_pool where season_id=p_season_id and game_id=v_configured)) then v_game:=v_configured; end if;
 if v_game is null then
  select game_id into v_game from public.season_game_pool where season_id=p_season_id and pool_status='used'
   order by first_started_at desc limit 1;
 end if;
 if v_game is null then
  select id into v_game from public.game_catalog g where enabled
   and not exists(select 1 from public.season_game_pool p where p.season_id=p_season_id and p.game_id=g.id)
   order by slug limit 1;
 end if;
 if v_game is null then raise exception 'No Stage 5 game is available for a tiebreaker without consuming the active season pool'; end if;
 select coalesce(max(session_variant),-1)+1 into v_variant from public.game_sessions where season_id=p_season_id and week_number=p_week_number and session_type=v_session_type;
 insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,challenge_payload,session_variant)
 values(p_season_id,p_week_number,v_session_type,v_game,'open',clock_timestamp(),clock_timestamp()+interval '60 seconds',
  jsonb_build_object('tied_users',to_jsonb(p_candidate_user_ids),'stage08',true),v_variant)
 returning id into v_session;
 insert into public.stage08_tiebreakers(season_id,week_number,tie_kind,session_id,candidate_user_ids,remaining_tied_user_ids,context)
 values(p_season_id,p_week_number,p_tie_kind,v_session,p_candidate_user_ids,p_candidate_user_ids,coalesce(p_context,'{}'::jsonb))
 returning id into v_tie;
 update public.game_sessions set challenge_payload=challenge_payload||jsonb_build_object('stage08_tiebreaker_id',v_tie) where id=v_session;
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 values(p_season_id,p_week_number,'stage08_tiebreaker_opened','warning',jsonb_build_object('tiebreaker_id',v_tie,'kind',p_tie_kind,'candidate_user_ids',p_candidate_user_ids));
 return v_tie;
end $$;
revoke all on function public.stage08_open_tiebreaker(uuid,smallint,text,uuid[],jsonb) from public,anon,authenticated;
grant execute on function public.stage08_open_tiebreaker(uuid,smallint,text,uuid[],jsonb) to service_role;

-- Add a reasoned, append-only audit event for every admin decision, and continue ranking
-- later finale score groups after an earlier tied group has been ordered.
create or replace function public.stage08_resolve_tiebreaker_admin(p_tiebreaker_id uuid,p_selected_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare t public.stage08_tiebreakers; v_remaining uuid[]; v_selected uuid[]; v_slots integer; v_ctx jsonb;
 v_group uuid[]; g jsonb; v_ordered uuid[]; v_groups jsonb; v_i integer:=0; v_done boolean:=false;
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
   for g in select value from jsonb_array_elements(v_groups) loop
    v_i:=v_i+1;
    v_group:=array(select jsonb_array_elements_text(g)::uuid);
    if cardinality(v_group)=1 then v_ordered:=v_ordered||v_group;
    else
     v_remaining:=v_group;
     v_groups:=coalesce((select jsonb_agg(value) from jsonb_array_elements(v_groups) with ordinality z(value,ord) where ord>v_i),'[]'::jsonb);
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

create or replace function public.stage08_mark_vote_refund_failed(p_refund_id uuid,p_payload jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_refunds;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_vote_refunds where id=p_refund_id for update;
 if not found or r.status<>'requested' then return; end if;
 update public.stage08_vote_refunds set status='failed',provider_payload=coalesce(p_payload,'{}'::jsonb) where id=r.id;
 insert into public.stage08_vote_payment_events(payment_id,event_type,event_key,amount_kobo,vote_units,payload)
 values(r.payment_id,'refund_failed','refund-failed:'||r.id::text,r.amount_kobo,r.vote_units_to_reverse,coalesce(p_payload,'{}'::jsonb))
 on conflict(event_key) do nothing;
end $$;
revoke all on function public.stage08_mark_vote_refund_failed(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.stage08_mark_vote_refund_failed(uuid,jsonb) to service_role;

commit;