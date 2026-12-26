-- Gist House Stage 4: House Engine. Depends on Stage 2 and Stage 3.
begin;

create type public.season_phase as enum ('setup','signups','live','finale','closed');
create type public.housemate_status as enum ('active','evicted','removed');
create type public.house_event_visibility as enum ('admin_only','housemates','viewers','everyone');
create type public.relationship_label as enum ('rival','neutral','friend');

create table public.seasons (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phase public.season_phase not null default 'setup',
  is_paused boolean not null default false,
  season_weeks smallint not null default 8 check (season_weeks >= 4),
  housemates_start smallint not null default 15 check (housemates_start >= 2),
  finalists smallint not null default 5 check (finalists >= 2 and finalists < housemates_start),
  immunity_weeks smallint not null default 2 check (immunity_weeks >= 0),
  free_votes_per_eviction smallint not null default 5 check (free_votes_per_eviction >= 0),
  vote_window_hours smallint not null default 24 check (vote_window_hours > 0),
  vote_price numeric(12,2) not null default 0 check (vote_price >= 0),
  prize_percent numeric(5,2) not null default 5 check (prize_percent between 5 and 100),
  schedule_wat jsonb not null default '{"monday_hoh":"17:30","tuesday_wager":"17:30","friday_nominations":"17:30","saturday_voting":"18:30","sunday_eviction":"18:30","timezone":"Africa/Lagos","timed_game_minutes":15}'::jsonb,
  current_week smallint not null default 0 check (current_week >= 0),
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (current_week <= season_weeks)
);

create table public.season_weeks (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons(id) on delete cascade,
  week_number smallint not null check (week_number > 0),
  week_phase text not null default 'scheduled' check (week_phase in ('scheduled','live','finale','completed')),
  required_events text[] not null default '{}',
  completed_events text[] not null default '{}',
  opened_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  unique(season_id,week_number)
);

create table public.housemates (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete restrict,
  character_id uuid not null references public.characters(id) on delete restrict,
  status public.housemate_status not null default 'active',
  joined_week smallint not null default 1 check (joined_week > 0),
  evicted_week smallint,
  created_at timestamptz not null default now(),
  unique(season_id,user_id),
  unique(season_id,id),
  foreign key (season_id,user_id) references public.character_assignments(season_id,user_id) on delete restrict,
  check ((status='active' and evicted_week is null) or (status<>'active' and evicted_week is not null))
);
create index housemates_active_idx on public.housemates(season_id,status) where status='active';

create table public.weekly_state (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons(id) on delete cascade,
  week_number smallint not null,
  hoh_user_id uuid references auth.users(id),
  immunity_winner_user_id uuid references auth.users(id),
  saved_housemate_user_id uuid references auth.users(id),
  nominees uuid[] not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(season_id,week_number),
  foreign key (season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade
);

create table public.house_events (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons(id) on delete cascade,
  week_number smallint,
  event_type text not null,
  visibility public.house_event_visibility not null,
  actor_id uuid references auth.users(id),
  actor_label text,
  subject_id uuid references auth.users(id),
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint house_events_payload_object check (jsonb_typeof(payload)='object'),
  foreign key (season_id,week_number) references public.season_weeks(season_id,week_number)
);
create index house_events_season_week_idx on public.house_events(season_id,week_number,created_at);

create table public.housemate_mood (
  housemate_id uuid primary key references public.housemates(id) on delete cascade,
  mood_score smallint not null default 50 check (mood_score between 0 and 100),
  updated_at timestamptz not null default now()
);

create table public.housemate_relationships (
  season_id uuid not null references public.seasons(id) on delete cascade,
  from_housemate_id uuid not null references public.housemates(id) on delete cascade,
  to_housemate_id uuid not null references public.housemates(id) on delete cascade,
  score smallint not null default 0 check (score between -100 and 100),
  updated_at timestamptz not null default now(),
  primary key(from_housemate_id,to_housemate_id),
  check(from_housemate_id <> to_housemate_id)
);
create index housemate_relationships_season_idx on public.housemate_relationships(season_id);

create table public.house_adjustment_rules (
  id uuid primary key default gen_random_uuid(),
  event_type text not null,
  mood_delta smallint not null default 0 check (mood_delta between -10 and 10),
  actor_relationship_delta smallint not null default 0 check (actor_relationship_delta between -10 and 10),
  target_relationship_delta smallint not null default 0 check (target_relationship_delta between -10 and 10),
  beneficiary_mood_delta smallint not null default 0 check (beneficiary_mood_delta between -10 and 10),
  beneficiary_relationship_delta smallint not null default 0 check (beneficiary_relationship_delta between -10 and 10),
  enabled boolean not null default true,
  notes text not null default '',
  updated_at timestamptz not null default now(),
  unique(event_type)
);

create table public.house_alliances (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons(id) on delete cascade,
  name text not null,
  created_by uuid not null references auth.users(id),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.house_alliance_members (
  alliance_id uuid not null references public.house_alliances(id) on delete cascade,
  housemate_id uuid not null references public.housemates(id) on delete cascade,
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  primary key(alliance_id,housemate_id)
);
create unique index one_active_alliance_per_housemate
  on public.house_alliance_members(housemate_id) where left_at is null;

create table public.housemate_weekly_memories (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons(id) on delete cascade,
  week_number smallint not null,
  housemate_id uuid not null references public.housemates(id) on delete cascade,
  summary text not null check (char_length(summary) between 1 and 2000),
  source_event_ids uuid[] not null default '{}',
  generated_at timestamptz not null default now(),
  unique(season_id,week_number,housemate_id),
  foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade
);

-- Caller-provided key makes a retried week-advance request idempotent.
create table public.season_advance_requests (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons(id) on delete cascade,
  idempotency_key uuid not null,
  resulting_week smallint not null,
  actor_label text not null,
  forced boolean not null default false,
  force_reason text,
  created_at timestamptz not null default now(),
  unique(season_id,idempotency_key)
);

-- Initial, editable values approved for the first release.
insert into public.house_adjustment_rules(event_type,mood_delta,actor_relationship_delta,target_relationship_delta,beneficiary_mood_delta,beneficiary_relationship_delta,notes) values
('game_win',3,0,0,0,0,'Winning a game'),
('game_loss',-1,0,0,0,0,'Losing a game'),
('chore_complete',2,0,0,0,1,'A completed chore; beneficiaries are explicitly supplied'),
('chore_missed',-2,-1,0,0,0,'A missed assigned chore; affected housemates are explicitly supplied'),
('help_given',2,2,2,0,0,'Mutual positive effect between helper and recipient'),
('help_received',2,2,2,0,0,'Mutual positive effect between helper and recipient'),
('public_support',1,2,1,0,0,'Publicly supporting another housemate'),
('nomination_made',-1,-3,-1,0,0,'Nominations are not affected by these scores'),
('nominated',-3,-1,0,0,0,'The nominated housemate records the emotional effect'),
('recorded_conflict',-2,-3,-3,0,0,'Recorded conflict between participants'),
('cooking_contribution',2,1,0,0,1,'Meaningful cooking contribution and explicitly listed beneficiaries'),
('alliance_joined',1,1,1,0,0,'Alliance join'),
('alliance_left',-1,-1,0,0,0,'Alliance exit'),
('alliance_betrayal',-3,-4,-2,0,0,'Alliance betrayal');

-- Every new table has RLS. No client grants to private score or AI-memory tables.
do $$
declare t text;
begin
  foreach t in array array['seasons','season_weeks','housemates','weekly_state','house_events','housemate_mood','housemate_relationships','house_adjustment_rules','house_alliances','house_alliance_members','housemate_weekly_memories','season_advance_requests'] loop
    execute format('alter table public.%I enable row level security',t);
  end loop;
end $$;

create or replace function public.is_housemate_in_season(p_season_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.housemates h where h.season_id=p_season_id and h.user_id=auth.uid() and h.status='active');
$$;
revoke all on function public.is_housemate_in_season(uuid) from public;
grant execute on function public.is_housemate_in_season(uuid) to authenticated;

create or replace function public.is_alliance_member(p_alliance_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.house_alliance_members m join public.housemates h on h.id=m.housemate_id
 where m.alliance_id=p_alliance_id and m.left_at is null and h.user_id=auth.uid());
$$;
revoke all on function public.is_alliance_member(uuid) from public;
grant execute on function public.is_alliance_member(uuid) to authenticated;

-- Seasons and weeks: admins manage; housemates see their season; viewers see public season calendar.
create policy seasons_admin_all on public.seasons for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy seasons_housemate_read on public.seasons for select to authenticated using(public.is_housemate_in_season(id));
create policy seasons_viewer_read on public.seasons for select to authenticated using(coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');
create policy season_weeks_admin_all on public.season_weeks for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy season_weeks_housemate_read on public.season_weeks for select to authenticated using(public.is_housemate_in_season(season_id));
create policy season_weeks_viewer_read on public.season_weeks for select to authenticated using(coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');

create policy housemates_admin_all on public.housemates for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy housemates_roster_read on public.housemates for select to authenticated
using(public.is_housemate_in_season(season_id) or coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');
create policy weekly_state_admin_all on public.weekly_state for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy weekly_state_housemate_read on public.weekly_state for select to authenticated using(public.is_housemate_in_season(season_id));
create policy weekly_state_viewer_read on public.weekly_state for select to authenticated using(coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');

create policy house_events_admin_all on public.house_events for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy house_events_audience_read on public.house_events for select to authenticated using(
 (visibility='everyone')
 or (visibility='viewers' and coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer')
 or (visibility='housemates' and public.is_housemate_in_season(season_id))
);
-- Scores, adjustment rules, memories and advance receipts are admin-only to clients.
create policy mood_admin_read on public.housemate_mood for select to authenticated using(public.is_admin());
create policy mood_admin_write on public.housemate_mood for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy relationships_admin_read on public.housemate_relationships for select to authenticated using(public.is_admin());
create policy relationships_admin_write on public.housemate_relationships for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy adjustment_admin_all on public.house_adjustment_rules for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy memories_admin_read on public.housemate_weekly_memories for select to authenticated using(public.is_admin());
create policy memories_admin_write on public.housemate_weekly_memories for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy advance_admin_read on public.season_advance_requests for select to authenticated using(public.is_admin());

create policy alliances_admin_all on public.house_alliances for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy alliances_member_read on public.house_alliances for select to authenticated using(public.is_alliance_member(id));
create policy alliances_viewer_read on public.house_alliances for select to authenticated using(coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');
create policy alliance_members_admin_all on public.house_alliance_members for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy alliance_members_self_read on public.house_alliance_members for select to authenticated using(public.is_alliance_member(alliance_id));
create policy alliance_members_viewer_read on public.house_alliance_members for select to authenticated using(coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');

-- Explicit Data API grants; RLS is the row-level gate.
grant select on public.seasons,public.season_weeks,public.housemates,public.weekly_state,public.house_events,public.house_alliances,public.house_alliance_members to authenticated;
grant select on public.seasons,public.season_weeks,public.housemates,public.weekly_state,public.house_events,public.house_alliances,public.house_alliance_members to anon;
grant insert,update,delete on public.seasons,public.season_weeks,public.housemates,public.weekly_state,public.house_alliances,public.house_alliance_members to authenticated;
grant select,insert,update,delete on public.house_events to authenticated;
grant select,insert,update,delete on public.house_adjustment_rules,public.housemate_mood,public.housemate_relationships,public.housemate_weekly_memories to authenticated;
grant select on public.season_advance_requests to authenticated;
revoke all on public.housemate_mood,public.housemate_relationships,public.housemate_weekly_memories,public.season_advance_requests from anon,authenticated;
grant select,insert,update,delete on public.house_adjustment_rules,public.housemate_mood,public.housemate_relationships,public.housemate_weekly_memories to authenticated;
grant select on public.season_advance_requests to authenticated;

-- Append-only event log: only inserts are permitted; no client can edit/delete/truncate.
create or replace function private.reject_house_event_mutation()
returns trigger language plpgsql set search_path=''
as $$ begin raise exception using errcode='55000',message='house_events is append-only'; end $$;
revoke all on function private.reject_house_event_mutation() from public;
create trigger house_events_append_only before update or delete on public.house_events
for each row execute function private.reject_house_event_mutation();
revoke update,delete,truncate on public.house_events from anon,authenticated,service_role;
grant insert,select on public.house_events to service_role;

-- Initialize mood and directional relationship pairs when a housemate is enrolled.
create or replace function public.initialize_housemate_social_state()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 insert into public.housemate_mood(housemate_id) values(new.id) on conflict do nothing;
 insert into public.housemate_relationships(season_id,from_housemate_id,to_housemate_id)
 select new.season_id,new.id,h.id from public.housemates h where h.season_id=new.season_id and h.id<>new.id
 on conflict do nothing;
 insert into public.housemate_relationships(season_id,from_housemate_id,to_housemate_id)
 select new.season_id,h.id,new.id from public.housemates h where h.season_id=new.season_id and h.id<>new.id
 on conflict do nothing;
 return new;
end $$;
create trigger housemate_social_state_init after insert on public.housemates
for each row execute function public.initialize_housemate_social_state();

-- Store events and apply only social scores. These scores are never referenced by gameplay outcome code.
create or replace function public.record_house_event(
 p_season_id uuid,p_week_number smallint,p_event_type text,p_visibility public.house_event_visibility,
 p_actor_id uuid,p_actor_label text,p_subject_id uuid,p_payload jsonb
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; r public.house_adjustment_rules; v_actor_housemate uuid; v_subject_housemate uuid; v_beneficiary uuid;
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
 for v_beneficiary in select (value::text)::uuid from jsonb_array_elements_text(coalesce(p_payload->'beneficiary_user_ids','[]'::jsonb)) loop
   update public.housemate_mood m set mood_score=greatest(0,least(100,m.mood_score+r.beneficiary_mood_delta)),updated_at=now()
   from public.housemates h where m.housemate_id=h.id and h.season_id=p_season_id and h.user_id=v_beneficiary;
 end loop;
 return v_id;
end $$;
revoke all on function public.record_house_event(uuid,smallint,text,public.house_event_visibility,uuid,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.record_house_event(uuid,smallint,text,public.house_event_visibility,uuid,text,uuid,jsonb) to service_role;

-- Admin or service-role advances through the same function. A stable idempotency key
-- is required so retries return the already-created result rather than advancing twice.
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
 select * into nxt from public.season_advance_requests ar join public.season_weeks sw
 on sw.season_id=ar.season_id and sw.week_number=ar.resulting_week
 where ar.season_id=p_season_id and ar.idempotency_key=p_idempotency_key;
 if found then return nxt; end if;
 if s.is_paused then raise exception using errcode='55000',message='Season is paused'; end if;
 if s.phase not in ('live','finale') then raise exception using errcode='55000',message='Season is not live'; end if;
 if s.current_week=0 then v_target:=1; else v_target:=s.current_week+1; end if;
 if v_target>s.season_weeks then raise exception using errcode='22023',message='Season has no remaining weeks'; end if;
 if s.current_week>0 then
   select * into prev from public.season_weeks where season_id=p_season_id and week_number=s.current_week for update;
   if prev.id is not null and exists(select 1 from unnest(prev.required_events) req where not (req=any(prev.completed_events))) then
     if not p_force or nullif(btrim(p_force_reason),'') is null then
       raise exception using errcode='55000',message='Previous week required events are incomplete; force requires a reason';
     end if;
   end if;
 end if;
 if v_target=s.season_weeks then
   if (select count(*) from public.housemates where season_id=p_season_id and status='active')<>s.finalists then
     raise exception using errcode='55000',message='Cannot enter finale until active housemates equal configured finalists';
   end if;
 end if;
 insert into public.season_weeks(season_id,week_number,week_phase,opened_at)
 values(p_season_id,v_target,case when v_target=s.season_weeks then 'finale' else 'live' end,now())
 on conflict(season_id,week_number) do update set week_phase=excluded.week_phase
 returning * into nxt;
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

create or replace function public.transition_season_phase(p_season_id uuid,p_next_phase public.season_phase)
returns public.seasons language plpgsql security definer set search_path=''
as $$
declare s public.seasons;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 select * into s from public.seasons where id=p_season_id for update;
 if not found then raise exception using errcode='P0002',message='Season not found'; end if;
 if array_position(enum_range(null::public.season_phase),p_next_phase)<=array_position(enum_range(null::public.season_phase),s.phase) then
   raise exception using errcode='22023',message='Season phases only move forward';
 end if;
 if not ((s.phase='setup' and p_next_phase='signups') or (s.phase='signups' and p_next_phase='live') or (s.phase='finale' and p_next_phase='closed')) then
   raise exception using errcode='22023',message='Invalid phase transition';
 end if;
 if p_next_phase='live' and (select count(*) from public.housemates where season_id=p_season_id and status='active')<>s.housemates_start then
   raise exception using errcode='55000',message='Active housemates must equal configured starting count';
 end if;
 update public.seasons set phase=p_next_phase,updated_at=now() where id=p_season_id returning * into s;
 return s;
end $$;
revoke all on function public.transition_season_phase(uuid,public.season_phase) from public,anon;
grant execute on function public.transition_season_phase(uuid,public.season_phase) to authenticated;

-- Alliance membership: DB enforces one active alliance; creator/admin controls membership.
create or replace function public.set_alliance_membership(p_alliance_id uuid,p_housemate_id uuid,p_action text,p_override boolean default false)
returns void language plpgsql security definer set search_path=''
as $$
declare a public.house_alliances; n integer; v_actor uuid;
begin
 select * into a from public.house_alliances where id=p_alliance_id for update;
 if not found then raise exception using errcode='P0002',message='Alliance not found'; end if;
 v_actor:=auth.uid();
 if not coalesce(public.is_admin(),false) and not exists(
  select 1 from public.housemates h where h.id=p_housemate_id and h.user_id=v_actor and h.season_id=a.season_id
 ) then raise exception using errcode='42501',message='Housemate can only manage their own membership'; end if;
 if p_action='join' then
   if not coalesce(public.is_admin(),false) and (select count(*) from public.house_alliance_members where alliance_id=p_alliance_id and left_at is null)>=4 then
     raise exception using errcode='22023',message='Alliance maximum is four members';
   end if;
   if exists(select 1 from public.house_alliance_members where housemate_id=p_housemate_id and left_at is null) then
     if not p_override then raise exception using errcode='23505',message='Housemate already belongs to an active alliance'; end if;
     update public.house_alliance_members set left_at=now() where housemate_id=p_housemate_id and left_at is null;
   end if;
   insert into public.house_alliance_members(alliance_id,housemate_id) values(p_alliance_id,p_housemate_id);
 elsif p_action in ('leave','betray') then
   update public.house_alliance_members set left_at=now() where alliance_id=p_alliance_id and housemate_id=p_housemate_id and left_at is null;
   if not found then raise exception using errcode='P0002',message='Active membership not found'; end if;
 else raise exception using errcode='22023',message='Action must be join, leave or betray'; end if;
 insert into public.house_events(season_id,event_type,visibility,actor_id,subject_id,payload)
 values(a.season_id,case when p_action='betray' then 'alliance_betrayal' else 'alliance_'||p_action end,'everyone',v_actor,
 (select user_id from public.housemates where id=p_housemate_id),jsonb_build_object('alliance_id',p_alliance_id,'housemate_id',p_housemate_id));
end $$;
revoke all on function public.set_alliance_membership(uuid,uuid,text,boolean) from public,anon;
grant execute on function public.set_alliance_membership(uuid,uuid,text,boolean) to authenticated;

commit;
