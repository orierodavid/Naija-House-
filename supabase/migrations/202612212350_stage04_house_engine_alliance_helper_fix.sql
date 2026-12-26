begin;
create or replace function public.create_house_alliance(p_season_id uuid,p_name text,p_member_user_ids uuid[])
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_alliance uuid; v_count integer; v_actor uuid:=auth.uid(); v_user uuid; v_housemate uuid;
begin
 if not coalesce(public.is_admin(),false) and not private.is_housemate_in_season(p_season_id) then raise exception using errcode='42501',message='Active housemate or admin required'; end if;
 if nullif(btrim(p_name),'') is null or cardinality(p_member_user_ids)<2 or cardinality(p_member_user_ids)>4 then raise exception using errcode='22023',message='Alliance needs a name and 2 to 4 members'; end if;
 if (select count(distinct x) from unnest(p_member_user_ids) x)<>cardinality(p_member_user_ids) then raise exception using errcode='22023',message='Duplicate alliance members are not allowed'; end if;
 if not coalesce(public.is_admin(),false) and not (v_actor=any(p_member_user_ids)) then raise exception using errcode='42501',message='Creator must be a member'; end if;
 select count(*) into v_count from public.housemates h where h.season_id=p_season_id and h.status='active' and h.user_id=any(p_member_user_ids);
 if v_count<>cardinality(p_member_user_ids) then raise exception using errcode='22023',message='Every member must be active in this season'; end if;
 if exists(select 1 from public.house_alliance_members m join public.housemates h on h.id=m.housemate_id where h.user_id=any(p_member_user_ids) and m.left_at is null) then raise exception using errcode='23505',message='A member already belongs to an active alliance'; end if;
 insert into public.house_alliances(season_id,name,created_by) values(p_season_id,btrim(p_name),v_actor) returning id into v_alliance;
 for v_user in select unnest(p_member_user_ids) loop
   select id into v_housemate from public.housemates where season_id=p_season_id and user_id=v_user and status='active';
   insert into public.house_alliance_members(alliance_id,housemate_id) values(v_alliance,v_housemate);
   insert into public.house_events(season_id,event_type,visibility,actor_id,subject_id,payload)
   values(p_season_id,'alliance_joined','everyone',v_actor,v_user,jsonb_build_object('alliance_id',v_alliance,'housemate_id',v_housemate));
 end loop;
 insert into public.house_events(season_id,event_type,visibility,actor_id,payload)
 values(p_season_id,'alliance_created','everyone',v_actor,jsonb_build_object('alliance_id',v_alliance,'member_user_ids',p_member_user_ids));
 return v_alliance;
end $$;
revoke all on function public.create_house_alliance(uuid,text,uuid[]) from public,anon;
grant execute on function public.create_house_alliance(uuid,text,uuid[]) to authenticated;
commit;