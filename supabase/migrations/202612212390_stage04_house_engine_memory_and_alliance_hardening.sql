begin;
create or replace function public.save_housemate_weekly_memory(
 p_season_id uuid,p_week_number smallint,p_housemate_id uuid,p_summary text,p_source_event_ids uuid[] default '{}'
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user_id uuid; v_memory_id uuid; v_bad_count integer;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then
   raise exception using errcode='42501',message='AI host service role required';
 end if;
 select user_id into v_user_id from public.housemates where id=p_housemate_id and season_id=p_season_id;
 if v_user_id is null then raise exception using errcode='22023',message='Housemate does not belong to this season'; end if;
 if nullif(btrim(p_summary),'') is null or char_length(p_summary)>2000 or p_summary ~* '(rating|popularity score)' then
   raise exception using errcode='22023',message='Memory summary must be 1 to 2000 characters and must not contain rating information';
 end if;
 select count(*) into v_bad_count
 from unnest(coalesce(p_source_event_ids,'{}'::uuid[])) as src(event_id)
 left join public.house_events e on e.id=src.event_id
 where e.id is null
    or e.season_id<>p_season_id
    or e.week_number is distinct from p_week_number
    or e.event_type='hoh_rating_move'
    or e.payload::text ~* '"(rating|popularity_score|rating_delta)"[[:space:]]*:'
    or not (e.visibility in ('everyone','housemates')
      or (e.event_type='diary_room_entry' and (e.actor_id=v_user_id or e.subject_id=v_user_id)));
 if v_bad_count>0 then raise exception using errcode='22023',message='Memory source contains an event the housemate could not see'; end if;
 insert into public.housemate_weekly_memories(season_id,week_number,housemate_id,summary,source_event_ids)
 values(p_season_id,p_week_number,p_housemate_id,btrim(p_summary),coalesce(p_source_event_ids,'{}'::uuid[]))
 on conflict(season_id,week_number,housemate_id)
 do update set summary=excluded.summary,source_event_ids=excluded.source_event_ids,generated_at=now()
 returning id into v_memory_id;
 return v_memory_id;
end $$;
revoke all on function public.save_housemate_weekly_memory(uuid,smallint,uuid,text,uuid[]) from public,anon,authenticated;
grant execute on function public.save_housemate_weekly_memory(uuid,smallint,uuid,text,uuid[]) to service_role;

create or replace function public.admin_update_house_alliance(p_alliance_id uuid,p_name text,p_is_active boolean)
returns public.house_alliances language plpgsql security definer set search_path=''
as $$
declare v public.house_alliances; v_count integer;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_is_active then
   select count(*) into v_count from public.house_alliance_members where alliance_id=p_alliance_id and left_at is null;
   if v_count<2 then raise exception using errcode='22023',message='An active alliance must have at least two members'; end if;
 end if;
 update public.house_alliances set name=coalesce(nullif(btrim(p_name),''),name),is_active=p_is_active
 where id=p_alliance_id returning * into v;
 if not found then raise exception using errcode='P0002',message='Alliance not found'; end if;
 if not p_is_active then update public.house_alliance_members set left_at=now() where alliance_id=p_alliance_id and left_at is null; end if;
 return v;
end $$;
revoke all on function public.admin_update_house_alliance(uuid,text,boolean) from public,anon;
grant execute on function public.admin_update_house_alliance(uuid,text,boolean) to authenticated;
commit;