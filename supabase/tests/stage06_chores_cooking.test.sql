begin;
select plan(41);
select has_table('public','stage06_settings','settings table exists');
select has_table('public','pantry_items','pantry catalog exists');
select has_table('public','pantry_prices','pantry prices exist');
select has_table('public','weekly_food_budgets','weekly budgets exist');
select has_table('public','weekly_house_roles','weekly roles exist');
select has_table('public','chore_assignments','chore assignments exist');
select has_table('public','cooking_sessions','cooking sessions exist');
select has_table('public','cooking_session_items','price snapshots exist');
select has_table('public','meal_viewer_ratings','viewer ratings exist');
select ok((select relrowsecurity from pg_class where oid='public.stage06_settings'::regclass),'settings RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.pantry_items'::regclass),'pantry RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.pantry_prices'::regclass),'prices RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.weekly_food_budgets'::regclass),'budget RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.weekly_house_roles'::regclass),'roles RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.chore_assignments'::regclass),'chores RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.cooking_sessions'::regclass),'sessions RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.cooking_session_items'::regclass),'items RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.meal_viewer_ratings'::regclass),'ratings RLS enabled');
select has_table('public','stage06_cook_selection_windows','HOH cook selection window table exists');
select ok((select relrowsecurity from pg_class where oid='public.stage06_cook_selection_windows'::regclass),'cook selection window RLS enabled');
select ok(exists(select 1 from pg_trigger where tgrelid='public.weekly_state'::regclass and tgname='stage06_open_cook_selection_after_hoh' and not tgisinternal),'HOH confirmation opens a cook selection window');
select ok(exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='private' and p.proname='stage06_process_expired_cook_selections'),'private timeout processor exists');
select ok(exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='private' and p.proname='stage06_choose_cook'),'private HOH choice helper exists');
select ok(exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='stage06_hoh_choose_cook' and not p.prosecdef),'public HOH RPC remains security invoker');
select ok(exists(select 1 from cron.job where jobname='stage06-cook-selection-timeout' and schedule='15 seconds' and active),'cook fallback cron is active every 15 seconds');
select ok(position('v_active_count < 4' in pg_get_functiondef('private.stage06_assign_random_cook(uuid,smallint)'::regprocedure)) > 0,'random fallback defers to admin when fewer than four housemates remain');
select ok(position('outcome in (''decided'',''admin_tiebreak'')' in pg_get_functiondef('public.stage06_wager_claim_role(uuid,smallint,text)'::regprocedure)) > 0,'wager role claim uses Stage 5 completed outcome values');
select ok((select prosecdef from pg_proc where oid='public.stage06_wager_claim_role(uuid,smallint,text)'::regprocedure),'wager claim helper safely bypasses private Stage 5 wager-result RLS');
select ok(exists(select 1 from pg_policies where schemaname='public' and tablename='weekly_house_roles' and policyname='weekly_roles_wager_insert' and with_check like '%decided%' and with_check like '%admin_tiebreak%'),'wager insert policy matches Stage 5 result values');
select ok(not has_function_privilege('anon','public.stage06_hoh_choose_cook(uuid,smallint,uuid)','EXECUTE'),'anonymous users cannot execute cook selection RPC');
select ok(not has_function_privilege('anon','public.stage06_submit_meal_rating(uuid,smallint,smallint,smallint,smallint)','EXECUTE'),'anonymous users cannot execute meal rating RPC');
select ok(position('HOH selection window' in pg_get_functiondef('public.stage06_assign_role(uuid,smallint,text,uuid,text)'::regprocedure)) > 0,'admin cook override cannot race a pending HOH selection');
select ok(position('Assign the cook before randomizing' in pg_get_functiondef('public.stage06_randomize_remaining_roles(uuid,smallint)'::regprocedure)) > 0,'remaining roles cannot be randomized before cook is assigned');
select ok(position('status = ''pending''' in pg_get_functiondef('public.stage06_randomize_remaining_roles(uuid,smallint)'::regprocedure)) > 0,'remaining role randomization waits for cook selection window');

create temp table stage06_actual_signature on commit drop as
with target_tables as (
  select c.oid,c.relname,c.relrowsecurity,c.relforcerowsecurity
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relkind in ('r','p')
    and c.relname in ('stage06_settings','pantry_items','pantry_prices','weekly_food_budgets','weekly_house_roles','chore_assignments','cooking_sessions','cooking_session_items','meal_viewer_ratings','stage06_cook_selection_windows','house_cred_ledger')
),
table_sig as (
 select string_agg(
   t.relname||'|'||t.relrowsecurity||'|'||t.relforcerowsecurity||'|'||
   coalesce((select string_agg(a.attnum||':'||a.attname||':'||format_type(a.atttypid,a.atttypmod)||':'||a.attnotnull||':'||coalesce(pg_get_expr(d.adbin,d.adrelid),''),';' order by a.attnum)
     from pg_attribute a left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum where a.attrelid=t.oid and a.attnum>0 and not a.attisdropped),'')||'|'||
   coalesce((select string_agg(conname||':'||pg_get_constraintdef(x.oid),';' order by conname) from pg_constraint x where x.conrelid=t.oid),'')||'|'||
   coalesce((select string_agg(indexname||':'||indexdef,';' order by indexname) from pg_indexes i where i.schemaname='public' and i.tablename=t.relname),''),
   E'\n' order by t.relname) s
 from target_tables t
),
policy_sig as (
 select string_agg(tablename||':'||policyname||':'||cmd||':'||roles::text||':'||coalesce(qual,'')||':'||coalesce(with_check,''),E'\n' order by tablename,policyname) s
 from pg_policies where schemaname='public' and tablename in (select relname from target_tables)
),
trigger_sig as (
 select string_agg(event_object_table||':'||trigger_name||':'||action_timing||':'||event_manipulation||':'||action_statement,E'\n' order by event_object_table,trigger_name,event_manipulation) s
 from information_schema.triggers where trigger_schema='public' and event_object_table in (select relname from target_tables union select 'weekly_state')
),
function_sig as (
 select string_agg(n.nspname||':'||p.oid::regprocedure::text||':'||l.lanname||':'||p.prosecdef||':'||coalesce(array_to_string(p.proconfig,','),'')||':'||
   has_function_privilege('anon',p.oid,'EXECUTE')||':'||has_function_privilege('authenticated',p.oid,'EXECUTE')||':'||has_function_privilege('service_role',p.oid,'EXECUTE')||':'||pg_get_functiondef(p.oid),
   E'\n' order by n.nspname,p.proname,p.oid::regprocedure::text) s
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace join pg_language l on l.oid=p.prolang
 where n.nspname in ('public','private') and p.proname like 'stage06_%'
),
cron_sig as (
 select string_agg(jobname||':'||schedule||':'||command||':'||active,E'\n' order by jobname) s
 from cron.job where jobname like 'stage06-%'
),
grant_sig as (
 select string_agg(t.relname||':'||r||':'||
   has_table_privilege(r,t.oid,'SELECT')||':'||has_table_privilege(r,t.oid,'INSERT')||':'||
   has_table_privilege(r,t.oid,'UPDATE')||':'||has_table_privilege(r,t.oid,'DELETE'),E'\n' order by t.relname,r) s
 from target_tables t cross join unnest(array['anon','authenticated','service_role']) r
),
schema_sig as (
 select string_agg(n.nspname||':'||has_schema_privilege('anon',n.oid,'USAGE')||':'||has_schema_privilege('authenticated',n.oid,'USAGE')||':'||has_schema_privilege('service_role',n.oid,'USAGE'),E'\n' order by n.nspname) s
 from pg_namespace n where n.nspname in ('public','private')
)
select
 md5(coalesce((select s from table_sig),'')) as tables_hash,
 md5(coalesce((select s from policy_sig),'')) as policies_hash,
 md5(coalesce((select s from trigger_sig),'')) as triggers_hash,
 md5(coalesce((select s from function_sig),'')) as functions_hash,
 md5(coalesce((select s from cron_sig),'')) as cron_hash,
 md5(coalesce((select s from grant_sig),'')) as grants_hash,
 md5(coalesce((select s from schema_sig),'')) as schemas_hash,
 (select count(*) from target_tables) as table_count,
 (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private') and p.proname like 'stage06_%') as function_count,
 (select count(*) from pg_policies where schemaname='public' and tablename in (select relname from target_tables)) as policy_count,
 (select count(*) from information_schema.triggers where trigger_schema='public' and event_object_table in (select relname from target_tables union select 'weekly_state')) as trigger_count,
 (select count(*) from cron.job where jobname like 'stage06-%') as cron_count
from target_tables limit 1;


create temp table stage06_table_hashes on commit drop as
with target_tables as (
 select c.oid,c.relname,c.relrowsecurity,c.relforcerowsecurity from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='public' and c.relkind in ('r','p')
 and c.relname in ('stage06_settings','pantry_items','pantry_prices','weekly_food_budgets','weekly_house_roles','chore_assignments','cooking_sessions','cooking_session_items','meal_viewer_ratings','stage06_cook_selection_windows','house_cred_ledger')
)
select t.relname,md5(
 t.relname||'|'||t.relrowsecurity||'|'||t.relforcerowsecurity||'|'||
 coalesce((select string_agg(a.attnum||':'||a.attname||':'||format_type(a.atttypid,a.atttypmod)||':'||a.attnotnull||':'||coalesce(pg_get_expr(d.adbin,d.adrelid),''),';' order by a.attnum) from pg_attribute a left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum where a.attrelid=t.oid and a.attnum>0 and not a.attisdropped),'')||'|'||
 coalesce((select string_agg(conname||':'||pg_get_constraintdef(x.oid),';' order by conname) from pg_constraint x where x.conrelid=t.oid),'')||'|'||
 coalesce((select string_agg(indexname||':'||indexdef,';' order by indexname) from pg_indexes i where i.schemaname='public' and i.tablename=t.relname),'')
) signature
from target_tables t;
select diag('STAGE06_TABLE_HASH '||relname||'='||signature) from stage06_table_hashes order by relname;

create temp table stage06_function_hashes on commit drop as
select n.nspname||'.'||p.oid::regprocedure::text object_name,md5(
 n.nspname||':'||p.oid::regprocedure::text||':'||l.lanname||':'||p.prosecdef||':'||coalesce(array_to_string(p.proconfig,','),'')||':'||
 has_function_privilege('anon',p.oid,'EXECUTE')||':'||has_function_privilege('authenticated',p.oid,'EXECUTE')||':'||has_function_privilege('service_role',p.oid,'EXECUTE')||':'||pg_get_functiondef(p.oid)
) signature
from pg_proc p join pg_namespace n on n.oid=p.pronamespace join pg_language l on l.oid=p.prolang
where n.nspname in ('public','private') and p.proname like 'stage06_%';
select diag('STAGE06_FUNCTION_HASH '||object_name||'='||signature) from stage06_function_hashes order by object_name;


create temp table stage06_table_component_hashes on commit drop as
with target_tables as (
 select c.oid,c.relname,c.relrowsecurity,c.relforcerowsecurity from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='public' and c.relkind in ('r','p') and c.relname in ('cooking_sessions','cooking_session_items')
)
select t.relname,
 md5(coalesce((select string_agg(a.attnum||':'||a.attname||':'||format_type(a.atttypid,a.atttypmod)||':'||a.attnotnull||':'||coalesce(pg_get_expr(d.adbin,d.adrelid),''),';' order by a.attnum) from pg_attribute a left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum where a.attrelid=t.oid and a.attnum>0 and not a.attisdropped),'')) columns_hash,
 md5(coalesce((select string_agg(conname||':'||pg_get_constraintdef(x.oid),';' order by conname) from pg_constraint x where x.conrelid=t.oid),'')) constraints_hash,
 md5(coalesce((select string_agg(indexname||':'||indexdef,';' order by indexname) from pg_indexes i where i.schemaname='public' and i.tablename=t.relname),'')) indexes_hash
from target_tables t;
select diag('STAGE06_TABLE_COMPONENTS '||relname||' columns='||columns_hash||' constraints='||constraints_hash||' indexes='||indexes_hash) from stage06_table_component_hashes order by relname;

create temp table stage06_function_component_hashes on commit drop as
select n.nspname||'.'||p.oid::regprocedure::text object_name,
 md5(p.prosrc) raw_source_hash,
 md5(regexp_replace(p.prosrc,'[[:space:]]+',' ','g')) normalized_source_hash,
 md5(p.prosecdef||':'||coalesce(array_to_string(p.proconfig,','),'')||':'||
   has_function_privilege('anon',p.oid,'EXECUTE')||':'||has_function_privilege('authenticated',p.oid,'EXECUTE')||':'||has_function_privilege('service_role',p.oid,'EXECUTE')) meta_hash
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname in ('public','private') and p.proname like 'stage06_%';
select diag('STAGE06_FUNCTION_COMPONENTS '||object_name||' raw='||raw_source_hash||' normalized='||normalized_source_hash||' meta='||meta_hash) from stage06_function_component_hashes order by object_name;

select diag('STAGE06_INDEX '||tablename||':'||indexname||'='||indexdef) from pg_indexes where schemaname='public' and tablename in ('cooking_sessions','cooking_session_items') order by tablename,indexname;

select is((select table_count from stage06_actual_signature),11::bigint,'clean replay matches dev Stage 6 table inventory');
select is((select tables_hash from stage06_actual_signature),'570834032604fb41a2f70ac6b76ee5db','clean replay table columns, defaults, constraints, indexes and RLS match dev');
select is((select policies_hash from stage06_actual_signature),'f776584d86b3c5478da2fd8beadf967f','clean replay RLS policies match dev');
select is((select triggers_hash from stage06_actual_signature),'d2d7addfc7628310a1673ec5fea84067','clean replay Stage 6 triggers match dev');
select is((select functions_hash from stage06_actual_signature),'12b37f2c2cf80954454182ed5c13d60e','clean replay Stage 6 function bodies, security mode, search_path and grants match dev');
select is((select cron_hash from stage06_actual_signature),'500b99e8930482cb772a82c9d916c42a','clean replay Stage 6 cron schedules and commands match dev');
select is((select grants_hash||':'||(select schemas_hash from stage06_actual_signature) from stage06_actual_signature),'f9ed04d5f6cec6e34eaca7f9ede9b1d0:45bb676eec6cf9562a3669e2cb945651','clean replay table and schema grants match dev');

select * from finish();
rollback;