-- Run with: supabase test db
-- Run after the self-contained Stage 2 migration on a local Supabase database.
begin;

create extension if not exists pgtap with schema extensions;
select plan(13);

insert into auth.users (id, email) values
  ('10000000-0000-4000-8000-000000000001', 'stage2-viewer@example.test'),
  ('10000000-0000-4000-8000-000000000002', 'stage2-housemate-a@example.test'),
  ('10000000-0000-4000-8000-000000000003', 'stage2-housemate-b@example.test'),
  ('10000000-0000-4000-8000-000000000004', 'stage2-admin@example.test');

insert into public.characters (
  id, slug, name, title, trait_group, chaos, charm, strategy, temper,
  crazy_part, catchphrase, catalog_version, active
) values
  ('20000000-0000-4000-8000-000000000001', 'test-a', 'Test A', null, 'chaos', 5, 5, 5, 5, 'Test A crazy part', 'A!', 1, true),
  ('20000000-0000-4000-8000-000000000002', 'test-b', 'Test B', null, 'charm', 5, 5, 5, 5, 'Test B crazy part', 'B!', 1, true);

insert into public.character_secrets (character_id, secret) values
  ('20000000-0000-4000-8000-000000000001', 'Secret A'),
  ('20000000-0000-4000-8000-000000000002', 'Secret B');

insert into public.character_assignments (season_id, character_id, user_id) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002'),
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000003');

select ok(
  not exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'viewer_characters'
      and column_name = 'secret'
  ),
  'viewer_characters has no secret column'
);

set local role authenticated;
select set_config(
  'request.jwt.claims',
  '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","app_metadata":{"role":"viewer"}}',
  true
);

select is(
  (select count(*)::integer from public.viewer_characters),
  17,
  'viewer can read the 15 seeded cards and 2 isolated test cards'
);

select is(
  (select count(*)::integer from public.character_assignments),
  0,
  'viewer cannot read character assignments'
);

select is(
  (select count(*)::integer from public.character_secrets),
  0,
  'viewer cannot read unrevealed character secrets'
);

select set_config(
  'request.jwt.claims',
  '{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated","app_metadata":{"role":"housemate"}}',
  true
);

select is(
  (select secret from public.character_secrets
   where character_id = '20000000-0000-4000-8000-000000000001'),
  'Secret A',
  'housemate can read their assigned character secret'
);

select is(
  (select count(*)::integer from public.character_secrets
   where character_id = '20000000-0000-4000-8000-000000000002'),
  0,
  'housemate cannot read another housemate secret'
);

select throws_ok(
  $$select public.reveal_character_secret('20000000-0000-4000-8000-000000000002')$$,
  '42501',
  'Only admins can reveal character secrets',
  'housemate cannot call the reveal function'
);

select set_config(
  'request.jwt.claims',
  '{"sub":"10000000-0000-4000-8000-000000000004","role":"authenticated","app_metadata":{"role":"admin"}}',
  true
);

select lives_ok(
  $$select public.reveal_character_secret('20000000-0000-4000-8000-000000000002')$$,
  'admin can reveal a character secret'
);

select ok(
  exists (
    select 1 from public.character_secrets
    where character_id = '20000000-0000-4000-8000-000000000002'
      and revealed_at is not null
      and revealed_by = '10000000-0000-4000-8000-000000000004'
  ),
  'reveal timestamp and admin are recorded'
);

select set_config(
  'request.jwt.claims',
  '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","app_metadata":{"role":"viewer"}}',
  true
);
select is(
  (select secret from public.character_secrets
   where character_id = '20000000-0000-4000-8000-000000000002'),
  'Secret B',
  'viewer can read the secret after it is revealed'
);

select set_config(
  'request.jwt.claims',
  '{"sub":"10000000-0000-4000-8000-000000000004","role":"authenticated","app_metadata":{"role":"admin"}}',
  true
);
select lives_ok(
  $$select public.publish_character_version(
    'test-a', 'Test A v2', null, 'chaos'::public.trait_group,
    6::smallint, 5::smallint, 5::smallint, 5::smallint,
    'Updated crazy part', 'A version 2!', 'Secret A v2', true
  )$$,
  'admin can publish a new character version'
);

select is(
  (select count(*)::integer from public.characters where slug = 'test-a'),
  2,
  'publishing creates a second version instead of replacing the first'
);

select is(
  (select catchphrase from public.characters
   where slug = 'test-a' and catalog_version = 1),
  'A!',
  'the original version keeps its original catchphrase'
);

select * from finish();
rollback;
