begin;
create temporary table retry_test_output(result text);
select plan(12);

insert into public.seasons(id,name,season_weeks,housemates_start,finalists,immunity_weeks)
values('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Retry safety test',4,15,5,1);

insert into auth.users(id,aud,role,email,encrypted_password,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','authenticated','authenticated','retry-a@invalid.local','','{"role":"housemate"}','{}',now(),now()),
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','authenticated','authenticated','retry-b@invalid.local','','{"role":"housemate"}','{}',now(),now());

insert into public.character_assignments(season_id,character_id,user_id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bfb1fc99-3f23-47cb-aef0-58ffcb819c2c','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','65d69023-1f5f-465b-aa98-6b33b765f25f','cccccccc-cccc-4ccc-8ccc-cccccccccccc');

insert into public.housemates(season_id,user_id,character_id,status) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bfb1fc99-3f23-47cb-aef0-58ffcb819c2c','active'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','cccccccc-cccc-4ccc-8ccc-cccccccccccc','65d69023-1f5f-465b-aa98-6b33b765f25f','active');

insert into public.season_weeks(season_id,week_number) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',1),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',2);

insert into public.season_game_pool(season_id,game_id)
select 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',id from public.game_catalog
where slug in ('danfo-memory-01','speed-tap-01','market-maths-01');

insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at)
select 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',1,'hoh',id,'open',now()-interval '1 minute',now()+interval '10 minutes'
from public.game_catalog where slug='danfo-memory-01';

insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at)
select 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',2,'hoh',id,'open',now()-interval '1 minute',now()+interval '10 minutes'
from public.game_catalog where slug='speed-tap-01';

insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at)
select 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',1,'wager',id,'open',now()-interval '1 minute',now()+interval '10 minutes'
from public.game_catalog where slug='market-maths-01';

insert into public.weekly_task_assignments(season_id,week_number,housemate_user_id,task_id,release_day,assignment,deadline_at)
select 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',1,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
       t.id,current_date,jsonb_build_object('task_id',t.id),now()+interval '1 hour'
from public.task_catalog t where t.enabled order by t.created_at limit 1;

select set_config('request.jwt.claim.role','service_role',true);

insert into retry_test_output select is(
  (select (public.stage05_start_attempt(s.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')).id
   from public.game_sessions s where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=1 and s.session_type='hoh'),
  (select (public.stage05_start_attempt(s.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')).id
   from public.game_sessions s where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=1 and s.session_type='hoh'),
  'repeated start returns the same attempt ID'
);
insert into retry_test_output select is(
  (select count(*)::integer from public.game_attempts a join public.game_sessions s on s.id=a.session_id
   where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=1 and s.session_type='hoh'),
  1,
  'repeated start creates only one attempt'
);

insert into retry_test_output select is(
  (select (public.stage05_submit_attempt(a.id,'{"order":["Ojuelegba","Yaba","CMS"]}'::jsonb,30,1000)).server_score
   from public.game_attempts a join public.game_sessions s on s.id=a.session_id
   where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=1 and s.session_type='hoh'),
  (select (public.stage05_submit_attempt(a.id,'{"order":["Ojuelegba","Yaba","CMS"]}'::jsonb,30,1000)).server_score
   from public.game_attempts a join public.game_sessions s on s.id=a.session_id
   where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=1 and s.session_type='hoh'),
  'repeated identical game submission returns the stored score'
);
insert into retry_test_output select is(
  (select count(*)::integer from public.game_attempts a join public.game_sessions s on s.id=a.session_id
   where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=1 and s.session_type='hoh' and a.status='submitted'),
  1,
  'repeated submission leaves one submitted attempt'
);

insert into retry_test_output select is(
  (select (public.stage05_start_attempt(s.id,'cccccccc-cccc-4ccc-8ccc-cccccccccccc')).id
   from public.game_sessions s where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=2 and s.session_type='hoh'),
  (select (public.stage05_start_attempt(s.id,'cccccccc-cccc-4ccc-8ccc-cccccccccccc')).id
   from public.game_sessions s where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=2 and s.session_type='hoh'),
  'repeated Speed Tap start returns the same attempt'
);

insert into retry_test_output select is(
  (select (public.stage05_record_game_action(a.id,'cccccccc-cccc-4ccc-8ccc-cccccccccccc','dddddddd-dddd-4ddd-8ddd-dddddddddddd')).id
   from public.game_attempts a join public.game_sessions s on s.id=a.session_id
   where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=2 and s.session_type='hoh'),
  (select (public.stage05_record_game_action(a.id,'cccccccc-cccc-4ccc-8ccc-cccccccccccc','dddddddd-dddd-4ddd-8ddd-dddddddddddd')).id
   from public.game_attempts a join public.game_sessions s on s.id=a.session_id
   where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=2 and s.session_type='hoh'),
  'repeated Speed Tap action ID returns the same server action'
);
insert into retry_test_output select is(
  (select count(*)::integer from public.game_actions ga join public.game_attempts a on a.id=ga.attempt_id
   join public.game_sessions s on s.id=a.session_id
   where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.week_number=2 and s.session_type='hoh'),
  1,
  'repeated Speed Tap action creates only one action row'
);

select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true);

insert into retry_test_output select lives_ok(
  $$select public.stage05_enter_wager(s.id,'entered') from public.game_sessions s
    where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.session_type='wager'$$,
  'first wager choice is recorded'
);
insert into retry_test_output select lives_ok(
  $$select public.stage05_enter_wager(s.id,'entered') from public.game_sessions s
    where s.season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' and s.session_type='wager'$$,
  'repeated identical wager choice succeeds'
);

insert into retry_test_output select ok(
  (select submitted_at is null and result='pending' from public.weekly_task_assignments
   where season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
     and housemate_user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
  'task is pending before submission'
);
do $block$
declare v_assignment uuid;
begin
  select id into v_assignment from public.weekly_task_assignments
  where season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
    and housemate_user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  perform public.stage05_submit_task(v_assignment,'{"done":true}'::jsonb);
  perform public.stage05_submit_task(v_assignment,'{"done":true}'::jsonb);
end $block$;
insert into retry_test_output select ok(
  (select submission='{"done":true}'::jsonb and submitted_at is not null
   from public.weekly_task_assignments
   where season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
     and housemate_user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
  'same task submission is retained after retry'
);
insert into retry_test_output select is(
  (select count(*)::integer from public.weekly_task_assignments
   where season_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
     and housemate_user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and submitted_at is not null),
  1,
  'repeated task submission leaves one submitted assignment'
);

select * from finish();
select result from retry_test_output order by result;
rollback;
