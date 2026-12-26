begin;
select plan(5);

insert into public.seasons(id,name,season_weeks,housemates_start,finalists,immunity_weeks)
values('41111111-1111-1111-1111-111111111111'::uuid,'Immunity save test season',4,4,2,1);
insert into auth.users(id,aud,role,email,encrypted_password,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('42222222-2222-2222-2222-222222222222','authenticated','authenticated','save-hoh@invalid.local','','{"role":"housemate"}','{}',now(),now()),
 ('43333333-3333-3333-3333-333333333333','authenticated','authenticated','save-target@invalid.local','','{"role":"housemate"}','{}',now(),now());
insert into public.character_assignments(season_id,character_id,user_id) values
 ('41111111-1111-1111-1111-111111111111','bfb1fc99-3f23-47cb-aef0-58ffcb819c2c','42222222-2222-2222-2222-222222222222'),
 ('41111111-1111-1111-1111-111111111111','65d69023-1f5f-465b-aa98-6b33b765f25f','43333333-3333-3333-3333-333333333333');
insert into public.housemates(season_id,user_id,character_id) values
 ('41111111-1111-1111-1111-111111111111','42222222-2222-2222-2222-222222222222','bfb1fc99-3f23-47cb-aef0-58ffcb819c2c'),
 ('41111111-1111-1111-1111-111111111111','43333333-3333-3333-3333-333333333333','65d69023-1f5f-465b-aa98-6b33b765f25f');
insert into public.season_weeks(season_id,week_number)
values('41111111-1111-1111-1111-111111111111',3);
update public.weekly_state
set hoh_user_id='42222222-2222-2222-2222-222222222222',
    immunity_winner_user_id='42222222-2222-2222-2222-222222222222'
where season_id='41111111-1111-1111-1111-111111111111' and week_number=3;

select ok(to_regprocedure('public.stage05_save_housemate(uuid,smallint,uuid)') is not null,'immunity save RPC exists');
select set_config('request.jwt.claims','{"sub":"42222222-2222-2222-2222-222222222222","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select is(public.stage05_save_housemate(
 '41111111-1111-1111-1111-111111111111'::uuid,3::smallint,
 '43333333-3333-3333-3333-333333333333'::uuid)->>'status','saved','immunity winner can save one active housemate');
select is((select saved_housemate_user_id from public.weekly_state where season_id='41111111-1111-1111-1111-111111111111' and week_number=3),'43333333-3333-3333-3333-333333333333'::uuid,'saved housemate is stored in weekly state');
select is((select visibility from public.house_events where season_id='41111111-1111-1111-1111-111111111111' and event_type='stage05_immunity_save'),'housemates'::public.house_event_visibility,'save event is visible to housemates, not viewers');
select throws_ok($q$select public.stage05_save_housemate('41111111-1111-1111-1111-111111111111'::uuid,3::smallint,'43333333-3333-3333-3333-333333333333'::uuid)$q$,'23505',null,'immunity save cannot be used twice');

select * from finish();
rollback;
