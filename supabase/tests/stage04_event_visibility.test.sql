begin;
select plan(23);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at,raw_app_meta_data,raw_user_meta_data)
values
('a1000000-0000-4000-8000-000000000001','authenticated','authenticated','stage4-housemate@test.invalid','',now(),now(),now(),'{"role":"housemate"}','{}'),
('a1000000-0000-4000-8000-000000000002','authenticated','authenticated','stage4-viewer@test.invalid','',now(),now(),now(),'{"role":"viewer"}','{}'),
('a1000000-0000-4000-8000-000000000003','authenticated','authenticated','stage4-admin@test.invalid','',now(),now(),now(),'{"role":"admin"}','{}'),
('a1000000-0000-4000-8000-000000000004','authenticated','authenticated','stage4-housemate2@test.invalid','',now(),now(),now(),'{"role":"housemate"}','{}'),
('a1000000-0000-4000-8000-000000000005','authenticated','authenticated','stage4-housemate3@test.invalid','',now(),now(),now(),'{"role":"housemate"}','{}')
on conflict(id) do nothing;
insert into public.seasons(id,name,phase,housemates_start,finalists)
values('a2000000-0000-4000-8000-000000000001','RLS fixture','live',3,2);
insert into public.character_assignments(season_id,character_id,user_id)
select 'a2000000-0000-4000-8000-000000000001',c.id,'a1000000-0000-4000-8000-000000000001'
from public.characters c where c.slug='ngozi-dont-test-me' and c.catalog_version=1;
insert into public.housemates(season_id,user_id,character_id,status,joined_week)
select 'a2000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001',c.id,'active',1
from public.characters c where c.slug='ngozi-dont-test-me' and c.catalog_version=1;
insert into public.character_assignments(season_id,character_id,user_id)
select 'a2000000-0000-4000-8000-000000000001',c.id,'a1000000-0000-4000-8000-000000000004'
from public.characters c where c.slug='mimi-gold' and c.catalog_version=1;
insert into public.housemates(season_id,user_id,character_id,status,joined_week)
select 'a2000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000004',c.id,'active',1
from public.characters c where c.slug='mimi-gold' and c.catalog_version=1;
insert into public.character_assignments(season_id,character_id,user_id)
select 'a2000000-0000-4000-8000-000000000001',c.id,'a1000000-0000-4000-8000-000000000005'
from public.characters c where c.slug='bimpe-fire' and c.catalog_version=1;
insert into public.housemates(season_id,user_id,character_id,status,joined_week)
select 'a2000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000005',c.id,'active',1
from public.characters c where c.slug='bimpe-fire' and c.catalog_version=1;
insert into public.season_weeks(season_id,week_number) values('a2000000-0000-4000-8000-000000000001',1);
insert into public.weekly_state(season_id,week_number,hoh_user_id,nominees)
values('a2000000-0000-4000-8000-000000000001',1,'a1000000-0000-4000-8000-000000000001',array['a1000000-0000-4000-8000-000000000004'::uuid]);
insert into public.house_alliances(id,season_id,name,created_by)
values('a3000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','Test Alliance','a1000000-0000-4000-8000-000000000001');
insert into public.house_alliance_members(alliance_id,housemate_id)
select 'a3000000-0000-4000-8000-000000000001',id from public.housemates
where user_id in ('a1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000004');
insert into public.housemate_weekly_memories(season_id,week_number,housemate_id,summary)
select 'a2000000-0000-4000-8000-000000000001',1,id,'Private test memory' from public.housemates where season_id='a2000000-0000-4000-8000-000000000001';
insert into public.house_events(season_id,week_number,event_type,visibility) values
('a2000000-0000-4000-8000-000000000001',1,'fixture_admin','admin_only'),
('a2000000-0000-4000-8000-000000000001',1,'fixture_housemates','housemates'),
('a2000000-0000-4000-8000-000000000001',1,'fixture_viewers','viewers'),
('a2000000-0000-4000-8000-000000000001',1,'fixture_everyone','everyone');

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"a1000000-0000-4000-8000-000000000002","role":"authenticated","app_metadata":{"role":"viewer"}}',true);
select is((select count(*)::int from public.house_events where event_type like 'fixture_%'),2,'viewer sees viewers and everyone only');
select is((select count(*)::int from public.house_alliances),1,'viewer can see every alliance');
select is((select count(*)::int from public.house_alliance_members),2,'viewer can see all alliance memberships');
select ok(not exists(select 1 from public.house_events where event_type='fixture_housemates'),'viewer cannot see housemates-only event');
select ok(not exists(select 1 from public.house_events where event_type='fixture_admin'),'viewer cannot see admin-only event');
select set_config('request.jwt.claims','{"sub":"a1000000-0000-4000-8000-000000000001","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select is((select count(*)::int from public.house_events where event_type like 'fixture_%'),2,'housemate sees housemates and everyone only');
select ok(not exists(select 1 from public.house_events where event_type='fixture_viewers'),'housemate cannot see viewers-only event');
select ok(not exists(select 1 from public.house_events where event_type='fixture_admin'),'housemate cannot see admin-only event');
select is((select count(*)::int from public.housemate_mood),0,'housemate cannot read mood scores');
select is((select count(*)::int from public.housemate_relationships),0,'housemate cannot read relationships');
select is((select count(*)::int from public.housemate_weekly_memories),0,'housemate cannot read AI memories');
select is((select cardinality(nominees) from public.housemate_get_weekly_state('a2000000-0000-4000-8000-000000000001') where week_number=1),1,'housemate can read nominee state through guarded RPC');
select is((select count(*)::int from public.house_alliances),1,'alliance member can see own alliance');
select is((select count(*)::int from public.house_alliance_members),2,'alliance member can see own alliance roster');
select set_config('request.jwt.claims','{"sub":"a1000000-0000-4000-8000-000000000005","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select is((select count(*)::int from public.house_alliances),0,'non-member housemate cannot see another alliance');
select is((select count(*)::int from public.house_alliance_members),0,'non-member housemate cannot see alliance membership');
select set_config('request.jwt.claims','{"sub":"a1000000-0000-4000-8000-000000000003","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select is((select count(*)::int from public.house_events where event_type like 'fixture_%'),4,'admin sees all four visibility levels');
select is((select count(*)::int from public.housemate_mood),3,'admin can read mood scores');
select is((select count(*)::int from public.housemate_relationships),6,'admin can read directional relationships');
select is((select count(*)::int from public.housemate_weekly_memories),3,'admin can read AI memories');
select is((select count(*)::int from public.house_alliances),1,'admin can manage and read all alliances');
reset role;
set local role anon;
select is((select count(*)::int from public.house_events where event_type like 'fixture_%'),0,'anonymous users see no house events');
select is((select count(*)::int from public.house_alliances),0,'anonymous users see no alliances');
reset role;
rollback;