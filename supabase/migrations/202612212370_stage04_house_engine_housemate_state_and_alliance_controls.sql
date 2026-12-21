begin;

-- Housemates can read the complete house state, including nominees.
-- The viewer-facing view remains restricted to non-sensitive columns.
create or replace function public.housemate_get_weekly_state(p_season_id uuid)
returns setof public.weekly_state language plpgsql stable security definer set search_path=''
as $$
begin
 if not coalesce(public.is_admin(),false) and not private.is_housemate_in_season(p_season_id) then
   raise exception using errcode='42501',message='Housemate or admin access required';
 end if;
 return query select * from public.weekly_state where season_id=p_season_id order by week_number;
end $$;
revoke all on function public.housemate_get_weekly_state(uuid) from public,anon;
grant execute on function public.housemate_get_weekly_state(uuid) to authenticated;

-- Alliance writes must go through audited RPCs so membership changes cannot bypass
-- the 2–4 member cap, one-active-alliance rule or event log.
revoke insert,update,delete on public.house_alliances from authenticated;
revoke insert,update,delete on public.house_alliance_members from authenticated;

create or replace function public.create_house_alliance(p_season_id uuid,p_name text,p_member_user_ids uuid[])
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_alliance uuid; v_count integer; v_actor uuid:=auth.uid(); v_user uuid; v_housemate uuid; r public.house_adjustment_rules;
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
 select * into r from public.house_adjustment_rules where event_type='alliance_joined' and enabled;
 if found then
   update public.housemate_mood m set mood_score=greatest(0,least(100,m.mood_score+r.mood_delta)),updated_at=now()
   from public.house_alliance_members am where am.alliance_id=v_alliance and am.housemate_id=m.housemate_id and am.left_at is null;
   update public.housemate_relationships rel set score=greatest(-100,least(100,rel.score+r.actor_relationship_delta)),updated_at=now()
   where rel.season_id=p_season_id
   and rel.from_housemate_id in (select housemate_id from public.house_alliance_members where alliance_id=v_alliance and left_at is null)
   and rel.to_housemate_id in (select housemate_id from public.house_alliance_members where alliance_id=v_alliance and left_at is null);
 end if;
 insert into public.house_events(season_id,event_type,visibility,actor_id,payload)
 values(p_season_id,'alliance_created','everyone',v_actor,jsonb_build_object('alliance_id',v_alliance,'member_user_ids',p_member_user_ids));
 return v_alliance;
end $$;
revoke all on function public.create_house_alliance(uuid,text,uuid[]) from public,anon;
grant execute on function public.create_house_alliance(uuid,text,uuid[]) to authenticated;

create or replace function public.set_alliance_membership(p_alliance_id uuid,p_housemate_id uuid,p_action text,p_override boolean default false)
returns void language plpgsql security definer set search_path=''
as $$
declare a public.house_alliances; v_actor uuid:=auth.uid(); v_target_user uuid; v_count integer; v_event_type text; r public.house_adjustment_rules; v_old_alliance uuid;
begin
 select * into a from public.house_alliances where id=p_alliance_id for update;
 if not found then raise exception using errcode='P0002',message='Alliance not found'; end if;
 select user_id into v_target_user from public.housemates where id=p_housemate_id and season_id=a.season_id and status='active';
 if v_target_user is null then raise exception using errcode='22023',message='Housemate is not active in this season'; end if;
 if not coalesce(public.is_admin(),false) and v_target_user<>v_actor then raise exception using errcode='42501',message='Housemate can only manage own membership'; end if;
 if p_action='join' then
   if not a.is_active then raise exception using errcode='55000',message='Alliance is inactive'; end if;
   select count(*) into v_count from public.house_alliance_members where alliance_id=p_alliance_id and left_at is null;
   if v_count>=4 then raise exception using errcode='22023',message='Alliance maximum is four members'; end if;
   if exists(select 1 from public.house_alliance_members where housemate_id=p_housemate_id and left_at is null) then
     if not (coalesce(public.is_admin(),false) and p_override) then raise exception using errcode='23505',message='Housemate already belongs to an active alliance'; end if;
     select alliance_id into v_old_alliance from public.house_alliance_members where housemate_id=p_housemate_id and left_at is null limit 1;
     update public.house_alliance_members set left_at=now() where housemate_id=p_housemate_id and left_at is null;
     select count(*) into v_count from public.house_alliance_members where alliance_id=v_old_alliance and left_at is null;
     if v_count<2 then
       update public.house_alliance_members set left_at=now() where alliance_id=v_old_alliance and left_at is null;
       update public.house_alliances set is_active=false where id=v_old_alliance;
     end if;
   end if;
   insert into public.house_alliance_members(alliance_id,housemate_id) values(p_alliance_id,p_housemate_id);
   v_event_type:='alliance_joined';
 else
   if p_action not in ('leave','betray') then raise exception using errcode='22023',message='Action must be join, leave or betray'; end if;
   v_event_type:=case when p_action='betray' then 'alliance_betrayal' else 'alliance_left' end;
 end if;
 select * into r from public.house_adjustment_rules where event_type=v_event_type and enabled;
 if found then
   update public.housemate_mood set mood_score=greatest(0,least(100,mood_score+r.mood_delta)),updated_at=now() where housemate_id=p_housemate_id;
   update public.housemate_relationships rel set score=greatest(-100,least(100,rel.score+r.actor_relationship_delta)),updated_at=now()
   where rel.from_housemate_id=p_housemate_id and rel.to_housemate_id in
    (select m.housemate_id from public.house_alliance_members m where m.alliance_id=p_alliance_id and m.housemate_id<>p_housemate_id);
   update public.housemate_relationships rel set score=greatest(-100,least(100,rel.score+r.target_relationship_delta)),updated_at=now()
   where rel.to_housemate_id=p_housemate_id and rel.from_housemate_id in
    (select m.housemate_id from public.house_alliance_members m where m.alliance_id=p_alliance_id and m.housemate_id<>p_housemate_id);
 end if;
 if p_action in ('leave','betray') then
   update public.house_alliance_members set left_at=now() where alliance_id=p_alliance_id and housemate_id=p_housemate_id and left_at is null;
   if not found then raise exception using errcode='P0002',message='Active membership not found'; end if;
   select count(*) into v_count from public.house_alliance_members where alliance_id=p_alliance_id and left_at is null;
   if v_count<2 then
     update public.house_alliance_members set left_at=now() where alliance_id=p_alliance_id and left_at is null;
     update public.house_alliances set is_active=false where id=p_alliance_id;
   end if;
 end if;
 insert into public.house_events(season_id,event_type,visibility,actor_id,subject_id,payload)
 values(a.season_id,v_event_type,'everyone',v_actor,v_target_user,jsonb_build_object('alliance_id',p_alliance_id,'housemate_id',p_housemate_id));
end $$;
revoke all on function public.set_alliance_membership(uuid,uuid,text,boolean) from public,anon;
grant execute on function public.set_alliance_membership(uuid,uuid,text,boolean) to authenticated;

create or replace function public.admin_update_house_alliance(p_alliance_id uuid,p_name text,p_is_active boolean)
returns public.house_alliances language plpgsql security definer set search_path=''
as $$
declare v public.house_alliances;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 update public.house_alliances set name=coalesce(nullif(btrim(p_name),''),name),is_active=p_is_active
 where id=p_alliance_id returning * into v;
 if not found then raise exception using errcode='P0002',message='Alliance not found'; end if;
 if not p_is_active then update public.house_alliance_members set left_at=now() where alliance_id=p_alliance_id and left_at is null; end if;
 return v;
end $$;
revoke all on function public.admin_update_house_alliance(uuid,text,boolean) from public,anon;
grant execute on function public.admin_update_house_alliance(uuid,text,boolean) to authenticated;

commit;