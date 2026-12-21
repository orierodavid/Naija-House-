begin;
create or replace function public.stage05_release_failed_game(p_session_id uuid,p_backup_game_id uuid default null)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_new uuid; v_game uuid; v_variant smallint;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' and not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin or service role required'; end if;
 select * into v from public.game_sessions where id=p_session_id for update;
 if not found then raise exception using errcode='P0002',message='Session not found'; end if;
 select id into v_new from public.game_sessions where backup_for=p_session_id order by session_variant desc limit 1;
 if v_new is not null then return v_new; end if;
 if v.result->>'backup_checked'='true' then return null; end if;
 if exists(select 1 from public.game_attempts where session_id=p_session_id and status='submitted') then raise exception using errcode='22023',message='A scored session cannot return its game to the pool'; end if;
 update public.game_sessions set status='failed',completed_at=coalesce(completed_at,now()) where id=p_session_id;
 update public.season_game_pool set pool_status='available',first_started_at=null,last_mode=null where season_id=v.season_id and game_id=v.game_id;
 if p_backup_game_id is null then
  select p.game_id into v_game from public.season_game_pool p join public.game_catalog g on g.id=p.game_id
  where p.season_id=v.season_id and p.pool_status='available' and g.enabled and p.game_id<>v.game_id
  order by random() limit 1 for update of p skip locked;
 else
  if p_backup_game_id=v.game_id then raise exception using errcode='22023',message='Backup must be a different game from the failed game'; end if;
  select p.game_id into v_game from public.season_game_pool p join public.game_catalog g on g.id=p.game_id
  where p.season_id=v.season_id and p.game_id=p_backup_game_id and p.pool_status='available' and g.enabled for update of p;
 end if;
 if v_game is null then
  update public.game_sessions set result=result||jsonb_build_object('backup_checked',true) where id=p_session_id;
  insert into public.house_events(season_id,week_number,event_type,visibility,payload)
  values(v.season_id,v.week_number,'stage05_game_pool_empty','admin_only',jsonb_build_object('failed_session_id',p_session_id,'action_required','admin_choose_oldest_used_reuse'));
  return null;
 end if;
 select coalesce(max(session_variant),0)+1 into v_variant from public.game_sessions where season_id=v.season_id and week_number=v.week_number and session_type=v.session_type;
 insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,backup_for,session_variant)
 values(v.season_id,v.week_number,v.session_type,v_game,'open',now(),now()+interval '15 minutes',v.id,v_variant) returning id into v_new;
 update public.game_sessions set result=result||jsonb_build_object('backup_checked',true,'backup_session_id',v_new) where id=p_session_id;
 return v_new;
end $$;

create or replace function public.stage05_admin_reuse_oldest_game(p_season_id uuid,p_week_number smallint,p_slot text,p_game_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_oldest uuid; v_variant smallint; v_id uuid;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_slot not in ('hoh','wager') then raise exception using errcode='22023',message='Invalid game slot'; end if;
 select p.game_id into v_oldest from public.season_game_pool p join public.game_catalog g on g.id=p.game_id
 where p.season_id=p_season_id and p.pool_status='used' and g.enabled order by p.first_started_at asc limit 1;
 if v_oldest is null or v_oldest<>p_game_id then raise exception using errcode='22023',message='Admin may only explicitly reuse the oldest-used enabled game'; end if;
 select coalesce(max(session_variant),0)+1 into v_variant from public.game_sessions where season_id=p_season_id and week_number=p_week_number and session_type=p_slot;
 insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,session_variant)
 values(p_season_id,p_week_number,p_slot,p_game_id,'open',now(),now()+interval '15 minutes',v_variant) returning id into v_id;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,payload)
 values(p_season_id,p_week_number,'stage05_admin_reused_oldest_game','admin_only',auth.uid(),jsonb_build_object('game_id',p_game_id,'session_id',v_id,'warning_acknowledged',true));
 return v_id;
end $$;
commit;