begin;

create table public.chat_threads (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons(id) on delete cascade,
  thread_type text not null check (thread_type in ('main_house','viewer','private')),
  title text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check (thread_type <> 'private' or created_by is not null)
);
create unique index chat_threads_main_house_unique on public.chat_threads(season_id) where thread_type='main_house';
create unique index chat_threads_viewer_unique on public.chat_threads(season_id) where thread_type='viewer';
create index chat_threads_season_idx on public.chat_threads(season_id,created_at);

create table public.chat_thread_members (
  thread_id uuid not null references public.chat_threads(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key(thread_id,user_id)
);
create index chat_thread_members_user_idx on public.chat_thread_members(user_id,thread_id);

create table public.chat_messages (
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.chat_threads(id) on delete cascade,
  sender_user_id uuid references auth.users(id),
  message_kind text not null default 'user' check (message_kind in ('user','system')),
  body text not null check (char_length(trim(body)) between 1 and 1000),
  system_event_type text,
  source_event_id uuid references public.house_events(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (
    (message_kind='user' and sender_user_id is not null and system_event_type is null and source_event_id is null)
    or
    (message_kind='system' and sender_user_id is null and system_event_type is not null and source_event_id is not null)
  )
);
create index chat_messages_thread_created_idx on public.chat_messages(thread_id,created_at desc);
create unique index chat_messages_source_destination_unique on public.chat_messages(source_event_id,thread_id) where source_event_id is not null;

alter table public.chat_threads enable row level security;
alter table public.chat_thread_members enable row level security;
alter table public.chat_messages enable row level security;

create policy "chat threads audience read" on public.chat_threads
for select to authenticated
using (
  (thread_type='main_house' and coalesce(auth.jwt()->'app_metadata'->>'role','')='housemate')
  or (thread_type='viewer' and coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer')
  or (thread_type='private' and exists (
    select 1 from public.chat_thread_members m
    where m.thread_id=chat_threads.id and m.user_id=auth.uid()
  ))
);

create policy "chat thread members read self" on public.chat_thread_members
for select to authenticated
using (user_id=auth.uid());

create policy "chat messages audience read" on public.chat_messages
for select to authenticated
using (
  exists (
    select 1 from public.chat_threads t
    where t.id=chat_messages.thread_id
      and (
        (t.thread_type='main_house' and coalesce(auth.jwt()->'app_metadata'->>'role','')='housemate')
        or (t.thread_type='viewer' and coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer')
        or (t.thread_type='private' and exists (
          select 1 from public.chat_thread_members m
          where m.thread_id=t.id and m.user_id=auth.uid()
        ))
      )
  )
);

create policy "chat messages author insert" on public.chat_messages
for insert to authenticated
with check (
  message_kind='user'
  and sender_user_id=auth.uid()
  and system_event_type is null
  and source_event_id is null
  and exists (
    select 1 from public.chat_threads t
    where t.id=chat_messages.thread_id
      and (
        (t.thread_type='main_house' and coalesce(auth.jwt()->'app_metadata'->>'role','')='housemate')
        or (t.thread_type='viewer' and coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer')
        or (t.thread_type='private' and exists (
          select 1 from public.chat_thread_members m
          where m.thread_id=t.id and m.user_id=auth.uid()
        ))
      )
  )
);

revoke all on public.chat_threads,public.chat_thread_members,public.chat_messages from anon,authenticated;
grant select on public.chat_threads,public.chat_thread_members,public.chat_messages to authenticated;
grant insert on public.chat_messages to authenticated;

create or replace function public.stage07_create_private_chat_thread(
  p_season_id uuid,
  p_participant_user_ids uuid[],
  p_title text default null
) returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
  v_thread_id uuid;
  v_count integer;
begin
  if auth.uid() is null or coalesce(auth.jwt()->'app_metadata'->>'role','') <> 'housemate' then
    raise exception 'Housemate role required' using errcode='42501';
  end if;
  if p_participant_user_ids is null or cardinality(p_participant_user_ids) not between 2 and 3 then
    raise exception 'Private chats require two or three participants';
  end if;
  select count(distinct x) into v_count from unnest(p_participant_user_ids) x;
  if v_count <> cardinality(p_participant_user_ids) or not (auth.uid()=any(p_participant_user_ids)) then
    raise exception 'Participants must be unique and include the creator';
  end if;
  if exists (
    select 1 from unnest(p_participant_user_ids) x
    where not exists (
      select 1 from public.housemates h
      where h.season_id=p_season_id and h.user_id=x and h.status='active'
    )
  ) then
    raise exception 'Every participant must be an active housemate in this season';
  end if;
  insert into public.chat_threads(season_id,thread_type,title,created_by)
  values(p_season_id,'private',nullif(trim(p_title),''),auth.uid())
  returning id into v_thread_id;
  insert into public.chat_thread_members(thread_id,user_id)
  select v_thread_id,x from unnest(p_participant_user_ids) x;
  return v_thread_id;
end
$$;
revoke all on function public.stage07_create_private_chat_thread(uuid,uuid[],text) from public,anon;
grant execute on function public.stage07_create_private_chat_thread(uuid,uuid[],text) to authenticated;

create or replace function private.stage07_publish_house_event()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
  v_main uuid;
  v_viewer uuid;
  v_body text;
begin
  if new.visibility <> 'everyone'
     or new.event_type not in ('meal_judging_completed','chore_skipped','chore_excused') then
    return new;
  end if;

  insert into public.chat_threads(season_id,thread_type)
  values(new.season_id,'main_house')
  on conflict (season_id) where thread_type='main_house' do nothing;
  insert into public.chat_threads(season_id,thread_type)
  values(new.season_id,'viewer')
  on conflict (season_id) where thread_type='viewer' do nothing;

  select id into v_main from public.chat_threads where season_id=new.season_id and thread_type='main_house';
  select id into v_viewer from public.chat_threads where season_id=new.season_id and thread_type='viewer';

  if new.event_type='meal_judging_completed' then
    v_body := 'Meal judging completed: ' || coalesce(new.payload->>'dish_name','meal') ||
      '. Viewer scores: taste ' || coalesce(new.payload->'scores'->>'taste','0') ||
      ', portions ' || coalesce(new.payload->'scores'->>'portions','0') ||
      ', budget ' || coalesce(new.payload->'scores'->>'budget','0') ||
      ', creativity ' || coalesce(new.payload->'scores'->>'creativity','0') ||
      '. Verdict: ' || coalesce(new.payload->>'verdict','No verdict recorded') || '.';
  elsif new.event_type='chore_skipped' then
    v_body := 'A house chore was skipped: ' || coalesce(new.payload->>'chore_key','chore') ||
      '. House Cred penalty: ' || coalesce(new.payload->>'house_cred_penalty','0') || '.';
  else
    v_body := 'A house chore was excused: ' || coalesce(new.payload->>'chore_key','chore') ||
      '. Reason: ' || coalesce(new.payload->>'reason','No reason supplied') || '.';
  end if;

  insert into public.chat_messages(thread_id,message_kind,body,system_event_type,source_event_id)
  values(v_main,'system',v_body,new.event_type,new.id),
        (v_viewer,'system',v_body,new.event_type,new.id)
  on conflict (source_event_id,thread_id) where source_event_id is not null do nothing;
  return new;
end
$$;
revoke all on function private.stage07_publish_house_event() from public,anon,authenticated;
create trigger stage07_publish_house_event_after_insert
after insert on public.house_events
for each row execute function private.stage07_publish_house_event();

insert into public.chat_threads(season_id,thread_type)
select id,'main_house' from public.seasons
on conflict (season_id) where thread_type='main_house' do nothing;
insert into public.chat_threads(season_id,thread_type)
select id,'viewer' from public.seasons
on conflict (season_id) where thread_type='viewer' do nothing;

-- New seasons receive their two shared threads immediately, before the first
-- public house event or first chat message is produced.
create or replace function private.stage07_create_season_chat_threads()
returns trigger
language plpgsql
security definer
set search_path=''
as $seasonthreads$
begin
  insert into public.chat_threads(season_id,thread_type)
  values(new.id,'main_house')
  on conflict (season_id) where thread_type='main_house' do nothing;
  insert into public.chat_threads(season_id,thread_type)
  values(new.id,'viewer')
  on conflict (season_id) where thread_type='viewer' do nothing;
  return new;
end
$seasonthreads$;
revoke all on function private.stage07_create_season_chat_threads() from public,anon,authenticated;
create trigger stage07_create_chat_threads_after_season_insert
after insert on public.seasons
for each row execute function private.stage07_create_season_chat_threads();

do $$
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(
       select 1 from pg_publication_tables
       where pubname='supabase_realtime' and schemaname='public' and tablename='chat_messages'
     ) then
    alter publication supabase_realtime add table public.chat_messages;
  end if;
end
$$;

commit;
