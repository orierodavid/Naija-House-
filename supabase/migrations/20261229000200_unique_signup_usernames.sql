-- Enforce unique usernames at the database boundary, not only in the signup UI.
-- The unique expression index is case-insensitive and concurrent signups cannot race past it.
begin;

create table public.user_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  username text not null,
  created_at timestamptz not null default now(),
  constraint user_profiles_username_format_check
    check (username ~ '^[A-Za-z0-9_]{3,30}$')
);

create unique index user_profiles_username_ci_key
  on public.user_profiles (lower(username));

alter table public.user_profiles enable row level security;

create policy user_profiles_authenticated_read
  on public.user_profiles for select
  to authenticated
  using (true);

grant select on public.user_profiles to authenticated;
revoke insert, update, delete, truncate, references, trigger
  on public.user_profiles from anon, authenticated;

create or replace function public.create_signup_user_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_username text;
begin
  v_username := nullif(btrim(coalesce(new.raw_user_meta_data, '{}'::jsonb)->>'username'), '');

  -- The public signup form requires an explicit username. Older internal fixtures
  -- and service-created auth users may omit metadata; give those accounts a
  -- deterministic, non-PII fallback so historical database tests and system
  -- provisioning remain compatible. Invalid supplied usernames are still rejected.
  if v_username is null then
    v_username := 'user_' || substr(replace(new.id::text, '-', ''), 1, 20);
  elsif v_username !~ '^[A-Za-z0-9_]{3,30}

  insert into public.user_profiles(user_id, username)
  values (new.id, v_username);

  return new;
end;
$$;

revoke all on function public.create_signup_user_profile() from public, anon, authenticated;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile
  after insert on auth.users
  for each row execute function public.create_signup_user_profile();

commit;
 then
    raise exception using
      errcode = '22023',
      message = 'A username of 3-30 letters, numbers or underscores is required';
  end if;

  insert into public.user_profiles(user_id, username)
  values (new.id, v_username);

  return new;
end;
$$;

revoke all on function public.create_signup_user_profile() from public, anon, authenticated;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile
  after insert on auth.users
  for each row execute function public.create_signup_user_profile();

commit;
