begin;
select plan(8);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at,raw_app_meta_data,raw_user_meta_data)
values
('b1000000-0000-4000-8000-000000000001','authenticated','authenticated','memory-owner@test.invalid','',now(),now(),now(),'{"role":"housemate"}','{}'),
('b1000000-0000-4000-8000-000000000002','authenticated','authenticated','memory-other@test.invalid','',now(),now(),now(),'{"role":"housemate"}','{}')
on conflict(id) do nothing;
insert into public.seasons(id,name,phase,housemates_start,finalists)
values('b2000000-0000-4000-8000-000000000001','Memory fixture','live',3,2);
insert into public.character_assignments(season_id,character_id,user_id)
select 'b2000000-0000-4000-8000-000000000001',c.id,'b1000000-0000-4000-8000-000000000001'
from public.characters c where c.slug='ngozi-dont-test-me' and c.catalog_version=1;
insert into public.housemates(season_id,user_id,character_id,status,joined_week)
select 'b2000000-0000-4000-8000-000000000001','b1000000-0000-4000-8000-000000000001',c.id,'active',1
from public.characters c where c.slug='ngozi-dont-test-me' and c.catalog_version=1;
insert into public.season_weeks(season_id,week_number) values('b2000000-0000-4000-8000-000000000001',1);
insert into public.house_events(id,season_id,week_number,event_type,visibility,actor_id,subject_id,payload) values
('b3000000-0000-4000-8000-000000000001','b2000000-0000-4000-8000-000000000001',1::smallint,'task_done','everyone','b1000000-0000-4000-8000-000000000001',null,'{}'),
('b3000000-0000-4000-8000-000000000002','b2000000-0000-4000-8000-000000000001',1::smallint,'housemates_only_message','housemates','b1000000-0000-4000-8000-000000000001',null,'{}'),
('b3000000-0000-4000-8000-000000000003','b2000000-0000-4000-8000-000000000001',1::smallint,'private_chat','viewers','b1000000-0000-4000-8000-000000000001','b1000000-0000-4000-8000-000000000002','{}'),
('b3000000-0000-4000-8000-000000000004','b2000000-0000-4000-8000-000000000001',1::smallint,'diary_room_entry','admin_only','b1000000-0000-4000-8000-000000000002','b1000000-0000-4000-8000-000000000002','{}'),
('b3000000-0000-4000-8000-000000000005','b2000000-0000-4000-8000-000000000001',1::smallint,'diary_room_entry','admin_only','b1000000-0000-4000-8000-000000000001','b1000000-0000-4000-8000-000000000001','{}'),
('b3000000-0000-4000-8000-000000000006','b2000000-0000-4000-8000-000000000001',1::smallint,'hoh_rating_move','admin_only','b1000000-0000-4000-8000-000000000001',null,'{"rating_delta":1}');

select ok(to_regprocedure('public.save_housemate_weekly_memory(uuid,smallint,uuid,text,uuid[])') is not null,'memory writer exists');
select ok(not has_function_privilege('authenticated','public.save_housemate_weekly_memory(uuid,smallint,uuid,text,uuid[])','execute'),'only service role can call memory writer');
set local role service_role;
select set_config('request.jwt.claim.role','service_role',true);
select lives_ok($$select public.save_housemate_weekly_memory(
'b2000000-0000-4000-8000-000000000001',1::smallint,
(select id from public.housemates where user_id='b1000000-0000-4000-8000-000000000001'),
'The housemate completed a task and reflected privately in the diary.',
array['b3000000-0000-4000-8000-000000000001'::uuid,'b3000000-0000-4000-8000-000000000002'::uuid,'b3000000-0000-4000-8000-000000000005'::uuid])$$,'visible events and own diary can be used');
select is((select cardinality(source_event_ids) from public.housemate_weekly_memories where season_id='b2000000-0000-4000-8000-000000000001'),3,'memory stores only the approved source list');
select throws_ok($$select public.save_housemate_weekly_memory('b2000000-0000-4000-8000-000000000001',1::smallint,(select id from public.housemates where user_id='b1000000-0000-4000-8000-000000000001'),'Private chat gist',array['b3000000-0000-4000-8000-000000000003'::uuid])$$,'22023','Memory source contains an event the housemate could not see','private chat cannot enter memory');
select throws_ok($$select public.save_housemate_weekly_memory('b2000000-0000-4000-8000-000000000001',1::smallint,(select id from public.housemates where user_id='b1000000-0000-4000-8000-000000000001'),'Someone else diary',array['b3000000-0000-4000-8000-000000000004'::uuid])$$,'22023','Memory source contains an event the housemate could not see','another housemate diary cannot enter memory');
select throws_ok($$select public.save_housemate_weekly_memory('b2000000-0000-4000-8000-000000000001',1::smallint,(select id from public.housemates where user_id='b1000000-0000-4000-8000-000000000001'),'No forbidden detail',array['b3000000-0000-4000-8000-000000000006'::uuid])$$,'22023','Memory source contains an event the housemate could not see','rating event cannot enter memory');
select throws_ok($$select public.save_housemate_weekly_memory('b2000000-0000-4000-8000-000000000001',1::smallint,(select id from public.housemates where user_id='b1000000-0000-4000-8000-000000000001'),'The rating changed',array['b3000000-0000-4000-8000-000000000001'::uuid])$$,'22023','Memory summary must be 1 to 2000 characters and must not contain rating information','rating text cannot enter memory summary');
reset role;
select * from finish();
rollback;