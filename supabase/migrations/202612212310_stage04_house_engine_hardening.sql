-- Stage 4 hardening: alliance creation, beneficiary relationship deltas and idempotent retry lookup.
begin;

create or replace function public.create_house_alliance(p_season_id uuid,p_name text,p_member_user_ids uuid[])
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_alliance uuid; v_count integer; v_actor uuid:=auth.uid(); v_user uuid; v_housemate uuid;
begin
 if not coalesce(public.is_admin(),false) and not public.is_housemate_in_season(p_season_id) then
   raise exception using errcode='42501',message='Active housemate or admin required';
 end if;
 if nullif(btrim(p_name),'') is null or cardinality(p_member_user_ids)<2 or cardinality(p_member_user_ids)>4 then
   raise exception using errcode='22023',message='Alliance needs a name and 2 to 4 members';
 end if;
 if (select count(distinct x) from unnest(p_member_user_ids) x)<>cardinality(p_member_user_ids) then
   raise exception using errcode='22023',message='Duplicate alliance members are not allowed';
 end if;
 if not coalesce(public.is_admin(),false) and not (v_actor=any(p_member_user_ids)) then
   raise exception using errcode='42501',message='Creator must be a member of the alliance';
 end if;
 select count(*) into v_count from public.housemates h
 where h.season_id=p_season_id and h.status='active' and h.user_id=any(p_member_user_ids);
 if v_count<>cardinality(p_member_user_ids) then
   raise exception using errcode='22023',message='Every alliance member must be an active housemate in this season';
 end if;
 if exists(select 1 from public.house_alliance_members m join public.housemates h on h.id=m.housemate_id
 where h.user_id=any(p_member_user_ids) and m.left_at is null) then
   raise exception using errcode='23505',message='A member already belongs to an active alliance';
 end if;
 insert into public.house_alliances(season_id,name,created_by) values(p_season_id,btrim(p_name),v_actor) returning id into v_alliance;
 for v_user in select unnest(p_member_user_ids) loop
   select id into v_housemate from public.housemates where season_id=p_season_id and user_id=v_user and status='active';
   insert into public.house_alliance_members(alliance_id,housemate_id) values(v_alliance,v_housemate);
 end loop;
 insert into public.house_events(season_id,event_type,visibility,actor_id,payload)
 values(p_season_id,'alliance_created','everyone',v_actor,jsonb_build_object('alliance_id',v_alliance,'member_user_ids',p_member_user_ids));
 return v_alliance;
end $$;
revoke all on function public.create_house_alliance(uuid,text,uuid[]) from public,anon;
grant execute on function public.create_house_alliance(uuid,text,uuid[]) to authenticated;

create or replace function public.set_alliance_membership(p_alliance_id uuid,p_housemate_id uuid,p_action text,p_override boolean default false)
returns void language plpgsql security definer set search_path=''
as $$
declare a public.house_alliances; v_actor uuid:=auth.uid(); v_target_user uuid; v_count integer;
begin
 select * into a from public.house_alliances where id=p_alliance_id for update;
 if not found then raise exception using errcode='P0002',message='Alliance not found'; end if;
 select user_id into v_target_user from public.housemates where id=p_housemate_id and season_id=a.season_id and status='active';
 if v_target_user is null then raise exception using errcode='22023',message='Housemate is not active in this season'; end if;
 if not coalesce(public.is_admin(),false) and v_target_user<>v_actor then
   raise exception using errcode='42501',message='Housemate can only manage their own membership';
 end if;
 if p_action='join' then
   select count(*) into v_count from public.house_alliance_members where alliance_id=p_alliance_id and left_at is null;
   if v_count>=4 then raise exception using errcode='22023',message='Alliance maximum is four members'; end if;
   if exists(select 1 from public.house_alliance_members where housemate_id=p_housemate_id and left_at is null) then
     if not (coalesce(public.is_admin(),false) and p_override) then
       raise exception using errcode='23505',message='Housemate already belongs to an active alliance';
     end if;
     update public.house_alliance_members set left_at=now() where housemate_id=p_housemate_id and left_at is null;
   end if;
   insert into public.house_alliance_members(alliance_id,housemate_id) values(p_alliance_id,p_housemate_id);
 elsif p_action in ('leave','betray') then
   update public.house_alliance_members set left_at=now() where alliance_id=p_alliance_id and housemate_id=p_housemate_id and left_at is null;
   if not found then raise exception using errcode='P0002',message='Active membership not found'; end if;
   select count(*) into v_count from public.house_alliance_members where alliance_id=p_alliance_id and left_at is null;
   if v_count<2 then update public.house_alliances set is_active=false where id=p_alliance_id; end if;
 else raise exception using errcode='22023',message='Action must be join, leave or betray'; end if;
 insert into public.house_events(season_id,event_type,visibility,actor_id,subject_id,payload)
 values(a.season_id,case when p_action='betray' then 'alliance_betrayal' else 'alliance_'||p_action end,'everyone',v_actor,v_target_user,
 jsonb_build_object('alliance_id',p_alliance_id,'housemate_id',p_housemate_id));
end $$;
revoke all on function public.set_alliance_membership(uuid,uuid,text,boolean) from public,anon;
grant execute on function public.set_alliance_membership(uuid,uuid,text,boolean) to authenticated;

create or replace function public.record_house_event(
 p_season_id uuid,p_week_number smallint,p_event_type text,p_visibility public.house_event_visibility,
 p_actor_id uuid,p_actor_label text,p_subject_id uuid,p_payload jsonb
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; r public.house_adjustment_rules; v_actor_housemate uuid; v_subject_housemate uuid; v_beneficiary_user uuid; v_beneficiary_housemate uuid;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then
   raise exception using errcode='42501',message='Service role required';
 end if;
 if p_visibility is null or p_event_type is null or jsonb_typeof(coalesce(p_payload,'{}'::jsonb))<>'object' then
   raise exception using errcode='22023',message='Invalid event';
 end if;
 if p_event_type in ('diary_room_entry','nomination','hoh_rating_move') and p_visibility<>'admin_only' then
   raise exception using errcode='22023',message='This event must begin admin-only';
 end if;
 if p_event_type='private_chat' and p_visibility<>'viewers' then
   raise exception using errcode='22023',message='Private chat events must be viewer-visible';
 end if;
 if p_event_type='housemates_only_message' and p_visibility not in ('housemates','admin_only') then
   raise exception using errcode='22023',message='Housemates-only messages cannot be shown to viewers';
 end if;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,actor_label,subject_id,payload)
 values(p_season_id,p_week_number,p_event_type,p_visibility,p_actor_id,p_actor_label,p_subject_id,coalesce(p_payload,'{}'::jsonb))
 returning id into v_id;
 select * into r from public.house_adjustment_rules where event_type=p_event_type and enabled;
 if not found then return v_id; end if;
 select id into v_actor_housemate from public.housemates where season_id=p_season_id and user_id=p_actor_id and status='active';
 select id into v_subject_housemate from public.housemates where season_id=p_season_id and user_id=p_subject_id and status='active';
 if v_actor_housemate is not null then
   update public.housemate_mood set mood_score=greatest(0,least(100,mood_score+r.mood_delta)),updated_at=now() where housemate_id=v_actor_housemate;
 end if;
 if v_subject_housemate is not null and v_subject_housemate is distinct from v_actor_housemate then
   update public.housemate_mood set mood_score=greatest(0,least(100,mood_score+r.beneficiary_mood_delta)),updated_at=now() where housemate_id=v_subject_housemate;
 end if;
 if v_actor_housemate is not null and v_subject_housemate is not null and v_actor_housemate<>v_subject_housemate then
   update public.housemate_relationships set score=greatest(-100,least(100,score+r.actor_relationship_delta)),updated_at=now()
   where from_housemate_id=v_actor_housemate and to_housemate_id=v_subject_housemate;
   update public.housemate_relationships set score=greatest(-100,least(100,score+r.target_relationship_delta)),updated_at=now()
   where from_housemate_id=v_subject_housemate and to_housemate_id=v_actor_housemate;
 end if;
 for v_beneficiary_user in select value::text::uuid from jsonb_array_elements_text(coalesce(p_payload->'beneficiary_user_ids','[]'::jsonb)) loop
   select id into v_beneficiary_housemate from public.housemates where season_id=p_season_id and user_id=v_beneficiary_user and status='active';
   if v_beneficiary_housemate is not null then
     update public.housemate_mood set mood_score=greatest(0,least(100,mood_score+r.beneficiary_mood_delta)),updated_at=now()
     where housemate_id=v_beneficiary_housemate;
     if v_actor_housemate is not null and v_actor_housemate<>v_beneficiary_housemate then
       update public.housemate_relationships set score=greatest(-100,least(100,score+r.beneficiary_relationship_delta)),updated_at=now()
       where from_housemate_id=v_actor_housemate and to_housemate_id=v_beneficiary_housemate;
       update public.housemate_relationships set score=greatest(-100,least(100,score+r.beneficiary_relationship_delta)),updated_at=now()
       where from_housemate_id=v_beneficiary_housemate and to_housemate_id=v_actor_housemate;
     end if;
   end if;
 end loop;
 return v_id;
end $$;
revoke all on function public.record_house_event(uuid,smallint,text,public.house_event_visibility,uuid,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.record_house_event(uuid,smallint,text,public.house_event_visibility,uuid,text,uuid,jsonb) to service_role;

create or replace function public.advance_season_week(
 p_season_id uuid,p_idempotency_key uuid,p_force boolean default false,p_force_reason text default null,p_actor_label text default null
) returns public.season_weeks language plpgsql security definer set search_path=''
as $$
declare s public.seasons; prev public.season_weeks; nxt public.season_weeks; v_target smallint; v_actor text; v_is_service boolean;
begin
 v_is_service:=current_setting('request.jwt.claim.role',true)='service_role';
 if not v_is_service and not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin or scheduler required'; end if;
 if p_idempotency_key is null then raise exception using errcode='22023',message='Idempotency key is required'; end if;
 select * into s from public.seasons where id=p_season_id for update;
 if not found then raise exception using errcode='P0002',message='Season not found'; end if;
 select sw.* into nxt from public.season_advance_requests ar join public.season_weeks sw
 on sw.season_id=ar.season_id and sw.week_number=ar.resulting_week
 where ar.season_id=p_season_id and ar.idempotency_key=p_idempotency_key;
 if found then return nxt; end if;
 if s.is_paused then raise exception using errcode='55000',message='Season is paused'; end if;
 if s.phase not in ('live','finale') then raise exception using errcode='55000',message='Season is not live'; end if;
 v_target:=s.current_week+1;
 if v_target>s.season_weeks then raise exception using errcode='22023',message='Season has no remaining weeks'; end if;
 if s.current_week>0 then
   select * into prev from public.season_weeks where season_id=p_season_id and week_number=s.current_week for update;
   if prev.id is not null and exists(select 1 from unnest(prev.required_events) req where not (req=any(prev.completed_events))) then
     if not p_force or nullif(btrim(p_force_reason),'') is null then
       raise exception using errcode='55000',message='Previous week required events are incomplete; force requires a reason';
     end if;
   end if;
 end if;
 if v_target=s.season_weeks and (select count(*) from public.housemates where season_id=p_season_id and status='active')<>s.finalists then
   raise exception using errcode='55000',message='Cannot enter finale until active housemates equal configured finalists';
 end if;
 insert into public.season_weeks(season_id,week_number,week_phase,opened_at)
 values(p_season_id,v_target,case when v_target=s.season_weeks then 'finale' else 'live' end,now())
 on conflict(season_id,week_number) do update set week_phase=excluded.week_phase returning * into nxt;
 update public.seasons set current_week=v_target,phase=case when v_target=s.season_weeks then 'finale'::public.season_phase else 'live'::public.season_phase end,updated_at=now()
 where id=p_season_id;
 v_actor:=coalesce(p_actor_label,case when v_is_service then 'scheduler' else 'admin' end);
 insert into public.season_advance_requests(season_id,idempotency_key,resulting_week,actor_label,forced,force_reason)
 values(p_season_id,p_idempotency_key,v_target,v_actor,p_force,p_force_reason);
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_label,payload)
 values(p_season_id,v_target,'season_week_advanced','admin_only',v_actor,jsonb_build_object('forced',p_force,'reason',p_force_reason,'phase',case when v_target=s.season_weeks then 'finale' else 'live' end));
 return nxt;
end $$;
revoke all on function public.advance_season_week(uuid,uuid,boolean,text,text) from public,anon;
grant execute on function public.advance_season_week(uuid,uuid,boolean,text,text) to authenticated,service_role;

commit;
