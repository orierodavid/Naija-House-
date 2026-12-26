begin;

create table public.chat_weekly_summaries (
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.chat_threads(id) on delete cascade,
  week_number smallint not null check (week_number > 0),
  summary text not null check (char_length(trim(summary)) between 20 and 3000),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique(thread_id,week_number)
);
alter table public.chat_weekly_summaries enable row level security;
create policy chat_weekly_summaries_read_audience on public.chat_weekly_summaries
for select to authenticated using (
  exists (select 1 from public.chat_threads t where t.id=chat_weekly_summaries.thread_id)
);
create policy chat_weekly_summaries_insert_admin_or_private_member on public.chat_weekly_summaries
for insert to authenticated with check (
  created_by=auth.uid() and exists (
    select 1 from public.chat_threads t
    where t.id=chat_weekly_summaries.thread_id and (
      (t.thread_type in ('main_house','viewer') and coalesce(auth.jwt()->'app_metadata'->>'role','')='admin')
      or (t.thread_type='private' and exists (
        select 1 from public.chat_thread_members m where m.thread_id=t.id and m.user_id=auth.uid()
      ))
    )
  )
);
grant select,insert on public.chat_weekly_summaries to authenticated;

-- Admins can discover shared-thread metadata to publish weekly summaries, but
-- this policy deliberately does not grant access to private thread metadata.
create policy chat_threads_admin_shared_metadata on public.chat_threads
for select to authenticated using (
  thread_type in ('main_house','viewer')
  and coalesce(auth.jwt()->'app_metadata'->>'role','')='admin'
);

commit;
