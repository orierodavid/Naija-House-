begin;

create table public.chat_private_disclosure_notices (
  thread_id uuid not null references public.chat_threads(id) on delete cascade,
  participant_user_id uuid not null references auth.users(id) on delete cascade,
  notice_text text not null,
  requested_by uuid not null references auth.users(id),
  notified_at timestamptz not null default now(),
  acknowledged_at timestamptz,
  shared_at timestamptz,
  primary key(thread_id,participant_user_id)
);
alter table public.chat_private_disclosure_notices enable row level security;
create policy chat_private_disclosure_read_self on public.chat_private_disclosure_notices
for select to authenticated using (participant_user_id=auth.uid());
create policy chat_private_disclosure_ack_self on public.chat_private_disclosure_notices
for update to authenticated using (participant_user_id=auth.uid() and acknowledged_at is null and shared_at is null)
with check (participant_user_id=auth.uid() and acknowledged_at is not null and shared_at is null);
grant select on public.chat_private_disclosure_notices to authenticated;
grant update(acknowledged_at) on public.chat_private_disclosure_notices to authenticated;

create table public.chat_shared_transcripts (
  id uuid primary key default gen_random_uuid(),
  source_message_id uuid not null unique references public.chat_messages(id) on delete restrict,
  thread_id uuid not null references public.chat_threads(id) on delete cascade,
  season_id uuid not null references public.seasons(id) on delete cascade,
  sender_label text not null default 'Housemate',
  body text not null check (char_length(trim(body)) between 1 and 1000),
  original_created_at timestamptz not null,
  shared_at timestamptz not null default now(),
  shared_by uuid not null references auth.users(id)
);
create index chat_shared_transcripts_season_idx on public.chat_shared_transcripts(season_id,original_created_at);
alter table public.chat_shared_transcripts enable row level security;
create or replace function public.stage07_private_chat_is_shared(p_thread_id uuid)
returns boolean
language sql
stable
security definer
set search_path=''
as $stage07$
  select auth.uid() is not null
    and coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer'
    and exists(select 1 from public.chat_private_disclosure_notices d where d.thread_id=p_thread_id)
    and not exists(select 1 from public.chat_private_disclosure_notices d where d.thread_id=p_thread_id and (d.acknowledged_at is null or d.shared_at is null))
    and (select count(*) from public.chat_private_disclosure_notices d where d.thread_id=p_thread_id)
        = (select count(*) from public.chat_thread_members m where m.thread_id=p_thread_id)
$stage07$;
revoke all on function public.stage07_private_chat_is_shared(uuid) from public,anon;
grant execute on function public.stage07_private_chat_is_shared(uuid) to authenticated;

create policy chat_shared_transcripts_viewer_read on public.chat_shared_transcripts
for select to authenticated using (
  coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer'
  and public.stage07_private_chat_is_shared(thread_id)
);
grant select on public.chat_shared_transcripts to authenticated;

create or replace function public.stage07_admin_list_private_threads()
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare v_result jsonb;
begin
  if auth.uid() is null or coalesce(auth.jwt()->'app_metadata'->>'role','') <> 'admin' then
    raise exception 'Admin only' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',t.id,'title',t.title,'season_id',t.season_id,
    'participant_count',m.member_count,
    'acknowledged_count',coalesce(d.ack_count,0),
    'shared',coalesce(d.shared_count,0)=m.member_count and m.member_count>0
  ) order by t.created_at desc),'[]'::jsonb)
  into v_result
  from public.chat_threads t
  cross join lateral (
    select count(*)::integer as member_count from public.chat_thread_members x where x.thread_id=t.id
  ) m
  left join lateral (
    select count(*) filter(where acknowledged_at is not null)::integer as ack_count,
           count(*) filter(where shared_at is not null)::integer as shared_count
    from public.chat_private_disclosure_notices x where x.thread_id=t.id
  ) d on true
  where t.thread_type='private';
  return v_result;
end
$$;
revoke all on function public.stage07_admin_list_private_threads() from public,anon;
grant execute on function public.stage07_admin_list_private_threads() to authenticated;

create or replace function public.stage07_request_private_chat_disclosure(p_thread_id uuid)
returns integer
language plpgsql
security definer
set search_path=''
as $$
declare v_count integer;
begin
  if auth.uid() is null or coalesce(auth.jwt()->'app_metadata'->>'role','') <> 'admin' then
    raise exception 'Admin only' using errcode='42501';
  end if;
  if not exists(select 1 from public.chat_threads t where t.id=p_thread_id and t.thread_type='private') then
    raise exception 'Private thread not found';
  end if;
  insert into public.chat_private_disclosure_notices(thread_id,participant_user_id,notice_text,requested_by,notified_at,acknowledged_at,shared_at)
  select p_thread_id,m.user_id,
    'An admin has requested permission to share this private conversation with Gist House viewers. The transcript will remain private unless every participant acknowledges this notice.',
    auth.uid(),now(),null,null
  from public.chat_thread_members m where m.thread_id=p_thread_id
  on conflict(thread_id,participant_user_id) do update
    set notice_text=excluded.notice_text,requested_by=excluded.requested_by,
        notified_at=now(),acknowledged_at=null,shared_at=null;
  get diagnostics v_count = row_count;
  return v_count;
end
$$;
revoke all on function public.stage07_request_private_chat_disclosure(uuid) from public,anon;
grant execute on function public.stage07_request_private_chat_disclosure(uuid) to authenticated;

create or replace function public.stage07_ack_private_chat_disclosure(p_thread_id uuid)
returns void
language plpgsql
security invoker
set search_path=''
as $$
begin
  update public.chat_private_disclosure_notices
  set acknowledged_at=now()
  where thread_id=p_thread_id and participant_user_id=auth.uid()
    and acknowledged_at is null and shared_at is null;
  if not found then raise exception 'No pending disclosure notice for this account'; end if;
end
$$;
revoke all on function public.stage07_ack_private_chat_disclosure(uuid) from public,anon;
grant execute on function public.stage07_ack_private_chat_disclosure(uuid) to authenticated;

create or replace function public.stage07_share_private_chat_with_viewers(p_thread_id uuid)
returns integer
language plpgsql
security definer
set search_path=''
as $$
declare v_season uuid; v_members integer; v_notices integer; v_acknowledged integer; v_count integer;
begin
  if auth.uid() is null or coalesce(auth.jwt()->'app_metadata'->>'role','') <> 'admin' then
    raise exception 'Admin only' using errcode='42501';
  end if;
  select season_id into v_season from public.chat_threads where id=p_thread_id and thread_type='private';
  if not found then raise exception 'Private thread not found'; end if;
  select count(*)::integer into v_members from public.chat_thread_members where thread_id=p_thread_id;
  select count(*)::integer, count(*) filter(where acknowledged_at is not null)::integer
    into v_notices,v_acknowledged
  from public.chat_private_disclosure_notices where thread_id=p_thread_id;
  if v_notices <> v_members or v_acknowledged <> v_members then
    raise exception 'Every participant must be notified and acknowledge before sharing';
  end if;
  if exists (
    select 1 from public.chat_messages m
    where m.thread_id=p_thread_id and m.message_kind='user'
      and m.created_at > (select min(d.shared_at) from public.chat_private_disclosure_notices d where d.thread_id=p_thread_id)
  ) then
    raise exception 'New messages require a fresh disclosure notice to every participant';
  end if;
  insert into public.chat_shared_transcripts(source_message_id,thread_id,season_id,sender_label,body,original_created_at,shared_by)
  select m.id,m.thread_id,v_season,'Housemate',m.body,m.created_at,auth.uid()
  from public.chat_messages m
  where m.thread_id=p_thread_id and m.message_kind='user'
  on conflict(source_message_id) do nothing;
  get diagnostics v_count = row_count;
  update public.chat_private_disclosure_notices set shared_at=now()
  where thread_id=p_thread_id;
  return v_count;
end
$$;
revoke all on function public.stage07_share_private_chat_with_viewers(uuid) from public,anon;
grant execute on function public.stage07_share_private_chat_with_viewers(uuid) to authenticated;

do $$
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='chat_shared_transcripts') then
    alter publication supabase_realtime add table public.chat_shared_transcripts;
  end if;
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='chat_private_disclosure_notices') then
    alter publication supabase_realtime add table public.chat_private_disclosure_notices;
  end if;
end
$$;

commit;
