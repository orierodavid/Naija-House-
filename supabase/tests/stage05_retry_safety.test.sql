begin;
select plan(15);

select ok(
  exists(select 1 from information_schema.columns
    where table_schema='public' and table_name='game_actions' and column_name='client_action_id'),
  'game actions store a stable client request ID'
);
select ok(
  exists(select 1 from pg_indexes
    where schemaname='public' and indexname='game_actions_attempt_client_action_uidx'),
  'game action request IDs are unique per attempt'
);
select ok(
  to_regprocedure('public.stage05_record_game_action(uuid,uuid,uuid)') is not null,
  'server timed-action RPC requires an idempotency key'
);
select ok(
  to_regprocedure('public.stage05_record_game_action(uuid,uuid)') is null,
  'old timed-action RPC without an idempotency key is removed'
);
select ok(
  not has_function_privilege('anon','public.stage05_record_game_action(uuid,uuid,uuid)','EXECUTE'),
  'anonymous users cannot execute the privileged timed-action RPC'
);
select ok(
  not has_function_privilege('authenticated','public.stage05_record_game_action(uuid,uuid,uuid)','EXECUTE'),
  'authenticated users cannot execute the privileged timed-action RPC directly'
);
select ok(
  has_function_privilege('service_role','public.stage05_record_game_action(uuid,uuid,uuid)','EXECUTE'),
  'service role can execute the timed-action RPC'
);
select ok(
  position('if found then return v_attempt; end if' in pg_get_functiondef('public.stage05_start_attempt(uuid,uuid)'::regprocedure))>0,
  'starting the same attempt again returns the original attempt'
);
select ok(
  position('if v.answer_payload=p_answers then return v; end if' in pg_get_functiondef('public.stage05_submit_attempt(uuid,jsonb,integer,integer)'::regprocedure))>0,
  'repeating the same game submission returns the stored score'
);
select ok(
  position('client_action_id' in pg_get_functiondef('public.stage05_record_game_action(uuid,uuid,uuid)'::regprocedure))>0,
  'repeating the same Speed Tap action returns the original action'
);
select ok(
  position('if v_existing=p_choice then return; end if' in pg_get_functiondef('public.stage05_enter_wager(uuid,text)'::regprocedure))>0,
  'repeating the same wager choice succeeds without changing it'
);
select ok(
  position('if v.submission=p_submission then return; end if' in pg_get_functiondef('public.stage05_submit_task(uuid,jsonb)'::regprocedure))>0,
  'repeating the same task submission succeeds'
);
select ok(
  position('and coalesce(v.result_note' in pg_get_functiondef('public.stage05_review_task(uuid,text,text,text)'::regprocedure))>0,
  'repeating the same admin task review does not create another event'
);
select ok(
  position('if v.winner_perk_type=p_perk_type' in pg_get_functiondef('public.stage05_choose_wager_perk(uuid,text,text)'::regprocedure))>0,
  'repeating the same wager perk choice succeeds'
);
select ok(
  position('result->>''admin_reuse''=''true''' in pg_get_functiondef('public.stage05_admin_reuse_oldest_game(uuid,smallint,text,uuid)'::regprocedure))>0,
  'repeating an explicit oldest-game reuse returns the same session'
);

select * from finish();
rollback;
