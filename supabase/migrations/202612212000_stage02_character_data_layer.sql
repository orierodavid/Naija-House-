-- Gist House Stage 2: complete character data layer.
-- Self-contained: can run on an empty Supabase database.
-- Creates exactly three Stage 2 tables: characters, character_secrets,
-- character_assignments. Secrets are never included in the viewer card view.

begin;

create type public.trait_group as enum ('chaos', 'charm', 'strategy', 'temper');

create or replace function public.is_admin()
returns boolean
language sql
stable
set search_path = ''
as $function$
  select coalesce((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin', false);
$function$;

create table public.characters (
  id uuid primary key default gen_random_uuid(),
  slug text not null,
  name text not null,
  title text,
  trait_group public.trait_group not null,
  chaos smallint not null check (chaos between 0 and 10),
  charm smallint not null check (charm between 0 and 10),
  strategy smallint not null check (strategy between 0 and 10),
  temper smallint not null check (temper between 0 and 10),
  crazy_part text not null,
  catchphrase text not null,
  catalog_version integer not null default 1 check (catalog_version > 0),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint characters_slug_catalog_version_key unique (slug, catalog_version)
);

create table public.character_secrets (
  character_id uuid primary key references public.characters(id) on delete restrict,
  secret text not null,
  revealed_at timestamptz,
  revealed_by uuid references auth.users(id),
  constraint character_secrets_reveal_actor_check
    check ((revealed_at is null) = (revealed_by is null))
);

create table public.character_assignments (
  season_id uuid not null,
  character_id uuid not null references public.characters(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  assigned_at timestamptz not null default now(),
  primary key (season_id, character_id),
  unique (season_id, user_id)
);

create index character_assignments_user_idx
  on public.character_assignments (user_id, season_id);
create index character_assignments_character_idx
  on public.character_assignments (character_id);

alter table public.characters enable row level security;
alter table public.character_secrets enable row level security;
alter table public.character_assignments enable row level security;

-- Public card data. No client can directly insert, edit or delete a catalog row.
-- Admin changes go through the version-publishing function below.
create policy characters_public_read
  on public.characters for select
  to anon, authenticated
  using (true);

grant select on public.characters to anon, authenticated;
revoke insert, update, delete on public.characters from anon, authenticated;

-- Assignment rows are private. Housemates can read their own assignment;
-- admins can manage all assignments. Viewers cannot read the mapping.
create policy assignments_owner_read
  on public.character_assignments for select
  to authenticated
  using (user_id = (select auth.uid()));

create policy assignments_admin_all
  on public.character_assignments for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

grant select, insert, update, delete on public.character_assignments to authenticated;
revoke all on public.character_assignments from anon;

-- Private helper checks assignment ownership without exposing assignment rows.
create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to anon, authenticated;

create or replace function private.can_read_character_secret(p_character_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select
    coalesce(public.is_admin(), false)
    or exists (
      select 1
      from public.character_assignments as a
      where a.character_id = p_character_id
        and a.user_id = auth.uid()
    );
$function$;

revoke all on function private.can_read_character_secret(uuid) from public;
grant execute on function private.can_read_character_secret(uuid) to anon, authenticated;

create policy character_secrets_authorized_read
  on public.character_secrets for select
  to anon, authenticated
  using (
    revealed_at is not null
    or private.can_read_character_secret(character_id)
  );

-- No direct client-side secret writes. Publishing and reveal RPCs are the
-- only write paths, so a running season's character version cannot be changed.
grant select on public.character_secrets to anon, authenticated;
revoke insert, update, delete on public.character_secrets from anon, authenticated;

-- The view contains public card columns only and runs with caller privileges.
create view public.viewer_characters
with (security_invoker = true)
as
select
  id,
  slug,
  name,
  title,
  trait_group,
  chaos,
  charm,
  strategy,
  temper,
  crazy_part,
  catchphrase,
  catalog_version,
  active,
  created_at
from public.characters;

grant select on public.viewer_characters to anon, authenticated;

-- Admins publish edits as new versions. Existing assignments keep their old id.
create or replace function public.publish_character_version(
  p_slug text,
  p_name text,
  p_title text,
  p_trait_group public.trait_group,
  p_chaos smallint,
  p_charm smallint,
  p_strategy smallint,
  p_temper smallint,
  p_crazy_part text,
  p_catchphrase text,
  p_secret text,
  p_active boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_version integer;
  v_character_id uuid;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception using errcode = '42501',
      message = 'Only admins can publish character versions';
  end if;

  if nullif(btrim(p_slug), '') is null
     or nullif(btrim(p_name), '') is null
     or nullif(btrim(p_crazy_part), '') is null
     or nullif(btrim(p_catchphrase), '') is null
     or nullif(btrim(p_secret), '') is null then
    raise exception using errcode = '22023',
      message = 'Slug, name, crazy_part, catchphrase and secret are required';
  end if;

  if p_chaos not between 0 and 10
     or p_charm not between 0 and 10
     or p_strategy not between 0 and 10
     or p_temper not between 0 and 10 then
    raise exception using errcode = '22023',
      message = 'Character traits must be between 0 and 10';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_slug, 0));

  select coalesce(max(c.catalog_version), 0) + 1
    into v_version
  from public.characters as c
  where c.slug = p_slug;

  update public.characters
  set active = false
  where slug = p_slug and active;

  insert into public.characters (
    slug, name, title, trait_group, chaos, charm, strategy, temper,
    crazy_part, catchphrase, catalog_version, active
  )
  values (
    p_slug, p_name, p_title, p_trait_group, p_chaos, p_charm, p_strategy, p_temper,
    p_crazy_part, p_catchphrase, v_version, coalesce(p_active, true)
  )
  returning id into v_character_id;

  insert into public.character_secrets (character_id, secret)
  values (v_character_id, p_secret);

  return v_character_id;
end;
$function$;

revoke all on function public.publish_character_version(
  text, text, text, public.trait_group, smallint, smallint, smallint, smallint,
  text, text, text, boolean
) from public, anon;
grant execute on function public.publish_character_version(
  text, text, text, public.trait_group, smallint, smallint, smallint, smallint,
  text, text, text, boolean
) to authenticated;

-- Admin reveals a character version's secret to viewers. The first timestamp
-- and admin actor are retained if this function is called again.
create or replace function public.reveal_character_secret(p_character_id uuid)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_revealed_at timestamptz;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception using errcode = '42501',
      message = 'Only admins can reveal character secrets';
  end if;

  update public.character_secrets
  set
    revealed_at = coalesce(revealed_at, now()),
    revealed_by = coalesce(revealed_by, auth.uid())
  where character_id = p_character_id
  returning revealed_at into v_revealed_at;

  if v_revealed_at is null then
    raise exception using errcode = 'P0002',
      message = 'No secret exists for this character version';
  end if;

  return v_revealed_at;
end;
$function$;

revoke all on function public.reveal_character_secret(uuid) from public, anon;
grant execute on function public.reveal_character_secret(uuid) to authenticated;

-- Seed the 15 source characters.
insert into public.characters (
  slug, name, title, trait_group, chaos, charm, strategy, temper, crazy_part, catchphrase
) values
('ngozi-dont-test-me','Ngozi','Don''t Test Me','temper',9,6,5,9,'Holds a trial at the dining table.','Don''t test me o.'),
('mimi-gold','Mimi Gold',null,'strategy',6,9,9,5,'Changes outfits for every task and calls each one a strategy.','Strategy, darling.'),
('bimpe-fire','Bimpe','Fire','chaos',10,5,4,10,'Keeps a receipts notebook.','I have receipts.'),
('slim-tall-tayo','Slim Tall Tayo',null,'charm',8,8,3,3,'Talks to a houseplant and asks it for nomination advice.','Who, me? I dey sleep.'),
('iyabo-untouchable','Iyabo','Untouchable','charm',5,9,8,6,'Demands to be called Madam President.','Madam President is speaking.'),
('wale-showmance-king','Wale','the Showmance King','charm',7,10,3,4,'Writes a love poem for every nominee.','Love is a strategy.'),
('pastor-tobi','Pastor Tobi',null,'strategy',7,7,8,5,'Declares deliverance sessions at 3am.','God dey see una.'),
('chidera-omo-lagos','Chidera','Omo Lagos','chaos',9,7,7,6,'Fakes an accent that changes with the listener.','Na Lagos born me.'),
('tunde-area-boy','Tunde','Area Boy','temper',8,7,3,9,'Runs a gang of three who must greet him daily.','Area na my area.'),
('aunty-nkechi','Aunty Nkechi',null,'strategy',5,8,9,4,'Runs the kitchen like a bank and lends rice for favours.','Rice for favour.'),
('hauwa-the-diva','Hauwa','the Diva','charm',6,9,5,7,'Refuses tasks unless the lighting is right.','Fix the lighting first.'),
('emeka-the-prophet','Emeka','the Prophet','chaos',9,4,5,8,'Predicts evictions.','I saw it in a dream.'),
('sade-the-banker','Sade','the Banker','strategy',4,6,10,3,'Tracks every housemate''s debt with interest.','Interest dey run.'),
('coach-dayo','Coach Dayo',null,'temper',5,7,4,7,'Forces a 5am workout and keeps a skip leaderboard.','5am, no excuses.'),
('baba-ibeji','Baba Ibeji',null,'chaos',8,6,7,5,'Proverbs that start wars.','A proverb has two sides.');

insert into public.character_secrets (character_id, secret)
select c.id, s.secret
from (values
  ('ngozi-dont-test-me','Scared of being alone.'),
  ('mimi-gold','Luxury lifestyle is on credit.'),
  ('bimpe-fire','Starts fights to avoid being the target.'),
  ('slim-tall-tayo','Far smarter than he acts.'),
  ('iyabo-untouchable','Rigs her popularity with a hidden fan group.'),
  ('wale-showmance-king','Falls for whoever is closest to winning.'),
  ('pastor-tobi','Prays for people to be evicted.'),
  ('chidera-omo-lagos','Has never left Nigeria.'),
  ('tunde-area-boy','Hides that he struggles to read.'),
  ('aunty-nkechi','Sells gossip for food.'),
  ('hauwa-the-diva','Cannot swim.'),
  ('emeka-the-prophet','Fakes visions from overheard gist.'),
  ('sade-the-banker','Paid to throw one game.'),
  ('coach-dayo','Anxious, hides it with workouts.'),
  ('baba-ibeji','Is secretly twin brothers who swap.')
) as s(slug, secret)
join public.characters as c
  on c.slug = s.slug and c.catalog_version = 1;

commit;
