begin;

create or replace function public.stage08_admin_add_nominee(p_round_id uuid,p_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_nomination_rounds; v_hoh uuid; v_added integer:=0; v_count integer; v_vote public.stage08_vote_rounds;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reason is required'; end if;
 select * into r from public.stage08_nomination_rounds where id=p_round_id for update;
 if not found or r.status='cancelled' then raise exception 'Nomination round not editable'; end if;
 if exists(select 1 from public.stage08_eviction_results where season_id=r.season_id and week_number=r.week_number) then
  raise exception 'Eviction results have already been published for this week';
 end if;
 select * into v_vote from public.stage08_vote_rounds where season_id=r.season_id and week_number=r.week_number and round_type='eviction' for update;
 if found and (v_vote.status in ('closed','tiebreaker_pending','published') or clock_timestamp()>=v_vote.closes_at) then
  raise exception 'Cannot add nominees after voting closes';
 end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=r.season_id and week_number=r.week_number;
 if p_user_id=v_hoh then raise exception 'The HOH cannot be nominated or evicted'; end if;
 if not exists(select 1 from public.housemates where season_id=r.season_id and user_id=p_user_id and status='active') then
  raise exception 'Only active housemates can be added';
 end if;
 insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,admin_reason,added_by)
 values(r.id,r.season_id,r.week_number,p_user_id,'admin',btrim(p_reason),auth.uid())
 on conflict(round_id,nominee_user_id) do nothing;
 get diagnostics v_added=row_count;
 if found and v_vote.id is not null and v_vote.status in ('scheduled','open','blocked')
   and clock_timestamp()<v_vote.closes_at and not (p_user_id=any(v_vote.nominee_user_ids)) then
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

commit;