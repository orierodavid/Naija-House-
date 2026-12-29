begin;

create or replace function public.stage08_validate_tiebreaker_game_setting()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.tiebreaker_game_id is not null and (
  not exists(select 1 from public.game_catalog g where g.id=new.tiebreaker_game_id and g.enabled)
  or exists(select 1 from public.season_game_pool p where p.season_id=new.season_id and p.game_id=new.tiebreaker_game_id)
 ) then
  raise exception 'Tiebreaker game must be enabled and reserved outside the season-wide HOH/wager pool';
 end if;
 return new;
end $$;
drop trigger if exists stage08_tiebreaker_game_setting_guard on public.stage08_vote_settings;
create trigger stage08_tiebreaker_game_setting_guard before insert or update of tiebreaker_game_id on public.stage08_vote_settings
for each row execute function public.stage08_validate_tiebreaker_game_setting();

create or replace function public.stage08_open_tiebreaker(
 p_season_id uuid,p_week_number smallint,p_tie_kind text,p_candidate_user_ids uuid[],p_context jsonb
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_session_type text; v_game uuid; v_session uuid; v_tie uuid; v_variant smallint;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if cardinality(p_candidate_user_ids)<2 or p_tie_kind not in ('nomination','eviction','finale') then raise exception 'Invalid tiebreaker candidates or kind'; end if;
 v_session_type:=case p_tie_kind when 'nomination' then 'nomination_tiebreaker' when 'eviction' then 'vote_tiebreaker' else 'finale_tiebreaker' end;
 select t.id into v_tie from public.stage08_tiebreakers t where t.season_id=p_season_id and t.week_number=p_week_number and t.tie_kind=p_tie_kind and t.status in ('open','admin_decision_required');
 if v_tie is not null then return v_tie; end if;
 select tiebreaker_game_id into v_game from public.stage08_vote_settings where season_id=p_season_id;
 if v_game is not null and (
  not exists(select 1 from public.game_catalog g where g.id=v_game and g.enabled)
  or exists(select 1 from public.season_game_pool p where p.season_id=p_season_id and p.game_id=v_game)
 ) then v_game:=null; end if;
 if v_game is null then
  select g.id into v_game from public.game_catalog g
  where g.enabled and not exists(select 1 from public.season_game_pool p where p.season_id=p_season_id and p.game_id=g.id)
  order by g.slug limit 1;
 end if;
 if v_game is null then raise exception 'No enabled dedicated Stage 5 tiebreaker game exists outside the season HOH/wager pool'; end if;
 select coalesce(max(session_variant),-1)+1 into v_variant from public.game_sessions
 where season_id=p_season_id and week_number=p_week_number and session_type=v_session_type;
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

commit;