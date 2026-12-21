begin;
create or replace function public.stage05_start_attempt(p_session_id uuid,p_user_id uuid)
returns public.game_attempts language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_game public.game_catalog; v_housemate uuid; v_attempt public.game_attempts; v_allowed boolean:=true; v_duration integer;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found or v.status not in ('open','scoring') or now()<v.opens_at or now()>=v.closes_at then raise exception using errcode='22023',message='Game session is not open'; end if;
 select id into v_housemate from public.housemates where season_id=v.season_id and user_id=p_user_id and status='active';
 if v_housemate is null then raise exception using errcode='42501',message='Only active housemates may play'; end if;
 select * into v_game from public.game_catalog where id=v.game_id;
 v_duration:=coalesce(nullif(v_game.public_config->>'duration_seconds','')::integer,240);
 if v.session_type='hoh_tiebreaker' then
  select exists(select 1 from jsonb_array_elements_text(coalesce(v.challenge_payload->'tied_users','[]'::jsonb)) x where x.value=p_user_id::text) into v_allowed;
 elsif v.session_type='wager_tiebreaker' then
  select exists(select 1 from jsonb_array_elements_text(coalesce(v.challenge_payload->'top_tied_users','[]'::jsonb)||coalesce(v.challenge_payload->'bottom_tied_users','[]'::jsonb)) x where x.value=p_user_id::text) into v_allowed;
 elsif v.session_type='wager' then
  select exists(select 1 from public.wager_entries where session_id=p_session_id and user_id=p_user_id and choice='entered') into v_allowed;
 end if;
 if not v_allowed then raise exception using errcode='42501',message='This housemate is not eligible for this game session'; end if;
 insert into public.game_attempts(session_id,season_id,user_id,started_at,deadline_at)
 values(p_session_id,v.season_id,p_user_id,now(),least(now()+make_interval(secs=>v_duration),v.closes_at))
 on conflict(session_id,user_id) do nothing returning * into v_attempt;
 if v_attempt.id is null then raise exception using errcode='23505',message='Only one attempt is allowed per housemate'; end if;
 update public.season_game_pool set pool_status='used',first_started_at=coalesce(first_started_at,now()),last_mode=case when v.session_type like 'hoh%' then 'hoh' else 'wager' end
 where season_id=v.season_id and game_id=v.game_id and pool_status='available';
 update public.game_sessions set status='scoring',started_at=coalesce(started_at,now()) where id=p_session_id;
 return v_attempt;
end $$;
commit;