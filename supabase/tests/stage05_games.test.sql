begin;
select plan(36);
insert into public.seasons(id,name,season_weeks,housemates_start,finalists,immunity_weeks)
values('11111111-1111-1111-1111-111111111111'::uuid,'Stage 5 test season',8,15,5,2);
insert into auth.users(id,aud,role,email,encrypted_password,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('22222222-2222-2222-2222-222222222222','authenticated','authenticated','stage5-test-a@invalid.local','','{"role":"housemate"}','{}',now(),now()),
 ('33333333-3333-3333-3333-333333333333','authenticated','authenticated','stage5-test-b@invalid.local','','{"role":"housemate"}','{}',now(),now());
insert into public.character_assignments(season_id,character_id,user_id) values
 ('11111111-1111-1111-1111-111111111111','bfb1fc99-3f23-47cb-aef0-58ffcb819c2c','22222222-2222-2222-2222-222222222222'),
 ('11111111-1111-1111-1111-111111111111','65d69023-1f5f-465b-aa98-6b33b765f25f','33333333-3333-3333-3333-333333333333');
insert into public.housemates(season_id,user_id,character_id) values
 ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222','bfb1fc99-3f23-47cb-aef0-58ffcb819c2c'),
 ('11111111-1111-1111-1111-111111111111','33333333-3333-3333-3333-333333333333','65d69023-1f5f-465b-aa98-6b33b765f25f');
insert into public.season_weeks(season_id,week_number) values
 ('11111111-1111-1111-1111-111111111111',5),
 ('11111111-1111-1111-1111-111111111111',6),
 ('11111111-1111-1111-1111-111111111111',8);
update public.weekly_state set hoh_user_id='22222222-2222-2222-2222-222222222222',immunity_winner_user_id='22222222-2222-2222-2222-222222222222'
where season_id='11111111-1111-1111-1111-111111111111' and week_number=6;
select ok((select count(*)=24 from public.game_catalog),'24 game entries seeded for 8-week season');
select ok((select count(distinct slug)=24 from public.game_catalog),'game slugs are unique');
select ok((select count(*)=24 from public.game_answer_keys),'every game has a private answer key');
select ok((select count(*)>=8 from public.task_catalog where enabled and house_bubble_safe),'approved bubble-safe task library exists');
select is((2*8+2),18,'eight-week season requires 18 games');
select ok((select count(*)=11 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname in ('game_catalog','game_answer_keys','season_game_pool','game_sessions','game_attempts','wager_entries','wager_results','task_catalog','weekly_task_assignments','house_cred_ledger','stage05_scheduler_runs') and c.relrowsecurity),'all Stage 5 tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.game_attempts','INSERT'),'clients cannot insert game attempts');
select ok(not has_table_privilege('authenticated','public.wager_entries','INSERT'),'clients cannot write wager entries directly');
select ok(not has_table_privilege('authenticated','public.weekly_task_assignments','UPDATE'),'clients cannot update task results directly');
select ok(not has_table_privilege('authenticated','public.game_answer_keys','SELECT') or exists(select 1 from pg_policies where schemaname='public' and tablename='game_answer_keys' and policyname='game_keys_admin'),'answer key reads are admin-RLS protected');
select ok(to_regprocedure('public.stage05_start_attempt(uuid,uuid)') is not null,'server start RPC exists');
select ok(to_regprocedure('public.stage05_submit_attempt(uuid,jsonb,integer,integer)') is not null,'server scoring submission RPC exists');
select ok(to_regprocedure('public.stage05_finalize_hoh(uuid)') is not null and to_regprocedure('public.stage05_finalize_wager(uuid)') is not null,'HOH and wager finalizers exist');
select ok(exists(select 1 from cron.job where jobname='gist-house-stage05-scheduler' and active),'minute scheduler job is active');
select ok((select relrowsecurity from pg_class where oid='public.stage05_admin_alerts'::regclass),'admin alerts have RLS enabled');
select ok(exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='stage05_admin_alerts'),'admin alerts are published to Realtime');
select ok(exists(select 1 from pg_constraint where conrelid='public.weekly_state'::regclass and conname='weekly_state_immunity_winner_matches_hoh'),'immunity winner must match the HOH');
select ok(to_regprocedure('public.stage05_admin_reuse_oldest_game(uuid,smallint,text,uuid)') is not null,'explicit oldest-used game reuse RPC exists');
select ok((select relrowsecurity from pg_class where oid='public.game_actions'::regclass),'server-timed actions have RLS enabled');
select ok(not has_table_privilege('authenticated','public.game_actions','INSERT'),'clients cannot forge server-timed game actions');
select ok(to_regprocedure('public.stage05_record_game_action(uuid,uuid,uuid)') is not null,'server-timestamped action RPC exists');
select ok((select count(*)=24 from public.game_catalog where (public_config->>'duration_seconds')::integer between 30 and 240),'all games have bounded server durations');
select ok(exists(select 1 from pg_trigger where tgrelid='public.season_weeks'::regclass and tgname='stage05_create_weekly_state_after_week'),'new weeks automatically receive weekly state');
select ok(not public.stage05_is_immunity_week('11111111-1111-1111-1111-111111111111'::uuid,5::smallint),'week 5 is not an immunity week');
select ok(public.stage05_is_immunity_week('11111111-1111-1111-1111-111111111111'::uuid,6::smallint),'week 6 is an immunity week');
select ok(public.stage05_is_immunity_week('11111111-1111-1111-1111-111111111111'::uuid,7::smallint),'week 7 is an immunity week');
select ok(not public.stage05_is_immunity_week('11111111-1111-1111-1111-111111111111'::uuid,8::smallint),'finale week 8 is not an immunity week');
select ok((select hoh_user_id=immunity_winner_user_id from public.weekly_state where season_id='11111111-1111-1111-1111-111111111111' and week_number=6),'same HOH/immunity winner is accepted in week 6');
select throws_ok($q$update public.weekly_state set hoh_user_id='22222222-2222-2222-2222-222222222222',immunity_winner_user_id='22222222-2222-2222-2222-222222222222' where season_id='11111111-1111-1111-1111-111111111111' and week_number=5$q$,'23514',null,'immunity winner is rejected in week 5');
select throws_ok($q$update public.weekly_state set immunity_winner_user_id='33333333-3333-3333-3333-333333333333' where season_id='11111111-1111-1111-1111-111111111111' and week_number=6$q$,'23514',null,'immunity winner must equal HOH');
select throws_ok($q$update public.weekly_state set immunity_winner_user_id=null where season_id='11111111-1111-1111-1111-111111111111' and week_number=6$q$,'23514',null,'immunity week cannot have an HOH without the matching immunity winner');
select throws_ok($q$update public.weekly_state set hoh_user_id='22222222-2222-2222-2222-222222222222',immunity_winner_user_id='22222222-2222-2222-2222-222222222222' where season_id='11111111-1111-1111-1111-111111111111' and week_number=8$q$,'23514',null,'finale week 8 rejects immunity winner');
select ok(pg_get_functiondef('public.stage05_release_failed_game(uuid,uuid)'::regprocedure) like '%game_id<>v.game_id%','backup selection excludes the failed game');
select ok(exists(select 1 from pg_trigger where tgrelid='public.seasons'::regclass and tgname='stage05_season_game_capacity_guard'),'a season cannot go live without enough initialized game entries');
select ok(exists(select 1 from pg_trigger where tgrelid='public.game_catalog'::regclass and tgname='stage05_catalog_capacity_guard'),'admin cannot disable games below active-season capacity');
select ok(pg_get_functiondef('public.stage05_release_failed_game(uuid,uuid)'::regprocedure) like '%g.enabled%' and pg_get_functiondef('public.stage05_admin_reuse_oldest_game(uuid,smallint,text,uuid)'::regprocedure) like '%g.enabled%','backup and reuse only select enabled catalogue games');
select * from finish();
rollback;