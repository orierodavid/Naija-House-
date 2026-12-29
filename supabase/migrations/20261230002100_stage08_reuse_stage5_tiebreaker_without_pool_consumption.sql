begin;

-- Extend Stage 5's existing attempt RPC for Stage 8 tiebreaker sessions without changing Stage 5 files.
-- A tie game is not a regular HOH/wager pool draw and must not consume a season pool entry.
create or replace function public.stage05_start_attempt(p_session_id uuid,p_user_id uuid)
returns public.game_attempts language plpgsql security definer set search_path=''
as $$
declare v_session public.game_sessions; v_housemate uuid; v_attempt public.game_attempts;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v_session from public.game_sessions where id=p_session_id for update;
 if not found or v_session.status not in ('open','scoring') then raise exception using errcode='22023',message='Game session is not open'; end if;
 if now()<v_session.opens_at or now()>=v_session.closes_at then raise exception using errcode='22023',message='Game session is outside its server time window'; end if;
 select id into v_housemate from public.housemates where season_id=v_session.season_id and user_id=p_user_id and status='active';
 if v_housemate is null then raise exception using errcode='42501',message='Only active housemates may play'; end if;
 insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at)
 values(p_session_id,v_session.season_id,p_user_id,now(),least(now()+interval '4 minutes',v_session.closes_at))
 on conflict(session_id,user_id) do nothing returning * into v_attempt;
 if v_attempt.id is null then raise exception using errcode='23505',message='Only one attempt is allowed per housemate'; end if;
 if v_session.session_type not in ('nomination_tiebreaker','vote_tiebreaker','finale_tiebreaker') then
  update public.season_game_pool set pool_status='used',first_started_at=coalesce(first_started_at,now()),
   last_mode=case when v_session.session_type like 'hoh%' then 'hoh' else 'wager' end
  where season_id=v_session.season_id and game_id=v_session.game_id and pool_status='available';
 end if;
 update public.game_sessions set status='scoring',started_at=coalesce(started_at,now()) where id=p_session_id;
 return v_attempt;
end $$;
revoke all on function public.stage05_start_attempt(uuid,uuid) from public,anon,authenticated;
grant execute on function public.stage05_start_attempt(uuid,uuid) to service_role;

-- The admin-selected game need only be enabled. It may also appear in the regular pool,
-- because Stage 5's start RPC now deliberately skips pool consumption for Stage 8 ties.
create or replace function public.stage08_validate_tiebreaker_game_setting()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.tiebreaker_game_id is not null and not exists(
  select 1 from public.game_catalog g where g.id=new.tiebreaker_game_id and g.enabled
 ) then
  raise exception 'Tiebreaker game must reference an enabled Stage 5 game';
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
 if v_game is not null and not exists(select 1 from public.game_catalog g where g.id=v_game and g.enabled) then v_game:=null; end if;
 if v_game is null then select g.id into v_game from public.game_catalog g where g.enabled order by g.slug limit 1; end if;
 if v_game is null then raise exception 'No enabled Stage 5 game is available for tiebreakers'; end if;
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