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
  select game_id into v_game from public.season_game_pool where season_id=v.season_id and pool_status='available' and game_id<>v.game_id
  order by random() limit 1 for update skip locked;
 else
  if p_backup_game_id=v.game_id then raise exception using errcode='22023',message='Backup must be a different game from the failed game'; end if;
  select game_id into v_game from public.season_game_pool where season_id=v.season_id and game_id=p_backup_game_id and pool_status='available' for update;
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
commit;