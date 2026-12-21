begin;
select plan(22);

select has_table('public','seasons','seasons exists');
select has_table('public','season_weeks','season_weeks exists');
select has_table('public','housemates','housemates exists');
select has_table('public','weekly_state','weekly_state exists');
select has_table('public','house_events','house_events exists');
select has_table('public','housemate_mood','mood scores exist');
select has_table('public','housemate_relationships','directional relationships exist');
select has_table('public','house_alliances','alliances exist');
select has_table('public','housemate_weekly_memories','AI memories exist');
select has_table('public','house_adjustment_rules','editable adjustment table exists');

select is((select count(*)::int from public.house_adjustment_rules),14,'fourteen default adjustment rules seeded');
select ok((select bool_and(relrowsecurity) from pg_class where oid in (
 'public.seasons'::regclass,'public.season_weeks'::regclass,'public.housemates'::regclass,
 'public.weekly_state'::regclass,'public.house_events'::regclass,'public.housemate_mood'::regclass,
 'public.housemate_relationships'::regclass,'public.house_adjustment_rules'::regclass,
 'public.house_alliances'::regclass,'public.house_alliance_members'::regclass,
 'public.housemate_weekly_memories'::regclass,'public.season_advance_requests'::regclass
)),'RLS enabled on all Stage 4 tables');
select ok((select relrowsecurity from pg_class where oid='public.housemate_mood'::regclass),'mood scores are protected by RLS');
select ok((select relrowsecurity from pg_class where oid='public.housemate_relationships'::regclass),'relationships are protected by RLS');
select ok((select relrowsecurity from pg_class where oid='public.housemate_weekly_memories'::regclass),'AI memories are protected by RLS');
select ok(not has_table_privilege('authenticated','public.season_advance_requests','insert'),'authenticated cannot forge scheduler receipts');
select ok(not has_table_privilege('authenticated','public.house_events','delete'),'events cannot be deleted by authenticated users');
select ok(not has_table_privilege('authenticated','public.house_events','update'),'events cannot be edited by authenticated users');
select ok(not has_column_privilege('authenticated','public.weekly_state','nominees','select'),'nominees are hidden from direct client table access');
select ok(to_regprocedure('public.advance_season_week(uuid,uuid,boolean,text,text)') is not null,'idempotent advance RPC exists');
select ok(to_regprocedure('public.record_house_event(uuid,smallint,text,public.house_event_visibility,uuid,text,uuid,jsonb)') is not null,'event recorder exists');
select ok(to_regprocedure('public.set_alliance_membership(uuid,uuid,text,boolean)') is not null,'alliance membership RPC exists');

select * from finish();
rollback;
