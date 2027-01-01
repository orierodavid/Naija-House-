begin;
create extension if not exists pgtap with schema extensions;
select plan(93);

select is(public.stage08_default_eviction_plan(8,15,5),array[0,1,1,2,2,2,2,0]::integer[],'8-week eviction plan matches the Game Bible');
select is(public.stage08_default_eviction_plan(6,15,5),array[0,2,2,3,3,0]::integer[],'6-week eviction plan matches the Game Bible');

insert into auth.users(id,aud,role,email,encrypted_password,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,phone,phone_confirmed_at)
values
 ('10000000-0000-4000-8000-000000000001','authenticated','authenticated','stage8-housemate-1@example.test','','{"role":"housemate"}','{}',now(),now(),null,null),
 ('10000000-0000-4000-8000-000000000002','authenticated','authenticated','stage8-housemate-2@example.test','','{"role":"housemate"}','{}',now(),now(),null,null),
 ('10000000-0000-4000-8000-000000000003','authenticated','authenticated','stage8-housemate-3@example.test','','{"role":"housemate"}','{}',now(),now(),null,null),
 ('10000000-0000-4000-8000-000000000004','authenticated','authenticated','stage8-housemate-4@example.test','','{"role":"housemate"}','{}',now(),now(),null,null),
 ('10000000-0000-4000-8000-000000000005','authenticated','authenticated','stage8-housemate-5@example.test','','{"role":"housemate"}','{}',now(),now(),null,null),
 ('10000000-0000-4000-8000-000000000006','authenticated','authenticated','stage8-viewer-1@example.test','','{"role":"viewer"}','{}',now(),now(),'+2348000000006',now()),
 ('10000000-0000-4000-8000-000000000007','authenticated','authenticated','stage8-viewer-2@example.test','','{"role":"viewer"}','{}',now(),now(),'+2348000000007',now()),
 ('10000000-0000-4000-8000-000000000008','authenticated','authenticated','stage8-admin@example.test','','{"role":"admin"}','{}',now(),now(),null,null);

insert into public.seasons(id,name,phase,season_weeks,housemates_start,finalists,immunity_weeks,current_week,created_by,prize_percent)
values('30000000-0000-4000-8000-000000000001','Stage 8 security test','setup',8,15,5,2,2,'10000000-0000-4000-8000-000000000008',5);

insert into public.season_weeks(season_id,week_number,opened_at)
select '30000000-0000-4000-8000-000000000001',g,
 (date_trunc('week',now())+(g-1)*interval '7 days')::timestamptz
from generate_series(1,8) g;


insert into public.characters(id,slug,name,title,trait_group,chaos,charm,strategy,temper,crazy_part,catchphrase,catalog_version,active)
values
 ('20000000-0000-4000-8000-000000000001','stage8-test-1','Stage8 Test 1',null,'chaos',5,5,5,5,'test','one',1,true),
 ('20000000-0000-4000-8000-000000000002','stage8-test-2','Stage8 Test 2',null,'charm',5,5,5,5,'test','two',1,true),
 ('20000000-0000-4000-8000-000000000003','stage8-test-3','Stage8 Test 3',null,'strategy',5,5,5,5,'test','three',1,true),
 ('20000000-0000-4000-8000-000000000004','stage8-test-4','Stage8 Test 4',null,'temper',5,5,5,5,'test','four',1,true),
 ('20000000-0000-4000-8000-000000000005','stage8-test-5','Stage8 Test 5',null,'chaos',5,5,5,5,'test','five',1,true);

insert into public.character_assignments(season_id,character_id,user_id)
select '30000000-0000-4000-8000-000000000001',c.id,u.user_id
from (values
 ('20000000-0000-4000-8000-000000000001'::uuid,'10000000-0000-4000-8000-000000000001'::uuid),
 ('20000000-0000-4000-8000-000000000002'::uuid,'10000000-0000-4000-8000-000000000002'::uuid),
 ('20000000-0000-4000-8000-000000000003'::uuid,'10000000-0000-4000-8000-000000000003'::uuid),
 ('20000000-0000-4000-8000-000000000004'::uuid,'10000000-0000-4000-8000-000000000004'::uuid),
 ('20000000-0000-4000-8000-000000000005'::uuid,'10000000-0000-4000-8000-000000000005'::uuid)
) u(character_id,user_id) join public.characters c on c.id=u.character_id;

insert into public.housemates(season_id,user_id,character_id)
select '30000000-0000-4000-8000-000000000001',user_id,character_id
from public.character_assignments where season_id='30000000-0000-4000-8000-000000000001';

update public.weekly_state set hoh_user_id='10000000-0000-4000-8000-000000000001'
where season_id='30000000-0000-4000-8000-000000000001' and week_number in (2,3,4,6,7,8);
update public.weekly_state set saved_housemate_user_id='10000000-0000-4000-8000-000000000002',
 immunity_winner_user_id='10000000-0000-4000-8000-000000000001'
where season_id='30000000-0000-4000-8000-000000000001' and week_number=6;
-- Match production setup: an admin explicitly initializes the season-wide Stage 5 game pool before going live.
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select ok(public.stage05_initialize_game_pool('30000000-0000-4000-8000-000000000001')>=18,'admin initializes the required season game pool before launch');
reset role;
update public.seasons set phase='live' where id='30000000-0000-4000-8000-000000000001';

select is((select vote_price from public.seasons where id='30000000-0000-4000-8000-000000000001'),50::numeric,'season reference vote price defaults to NGN 50');
select is((select vote_price_ngn from public.stage08_vote_settings where season_id='30000000-0000-4000-8000-000000000001'),50::numeric,'Stage 8 settings stay synchronized to seasons.vote_price');
select is((select free_votes_finale from public.stage08_vote_settings where season_id='30000000-0000-4000-8000-000000000001'),5,'finale free-vote default is five');
select ok(not (select live_payments_enabled from public.stage08_vote_settings where season_id='30000000-0000-4000-8000-000000000001'),'live payments are disabled by default');
select ok(not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname like 'stage08_%' and c.relkind='r' and not c.relrowsecurity),'every Stage 8 table has RLS enabled');
select ok(not has_table_privilege('authenticated','public.stage08_vote_ledger','INSERT'),'clients cannot insert vote ledger rows');
select ok(not has_table_privilege('authenticated','public.stage08_vote_ledger','UPDATE'),'clients cannot update vote ledger rows');
select ok(not exists(select 1 from pg_policies where schemaname='public' and tablename='stage08_housemate_ratings' and policyname ilike '%housemate%'),'housemates have no rating read policy');
select is(pg_get_function_result('public.stage08_apply_hoh_rating_move(uuid,smallint,uuid,smallint)'::regprocedure),'text','HOH rating function returns only a status, never a rating');
select is((select count(*)::integer from public.stage08_housemate_ratings where season_id='30000000-0000-4000-8000-000000000001' and rating=50),5,'all five fixture housemates start at rating 50');

select set_config('request.jwt.claim.role','service_role',true);
select public.stage08_open_nomination_round('30000000-0000-4000-8000-000000000001',2::smallint);
update public.stage08_nomination_rounds set opens_at=clock_timestamp()-interval '5 minutes',closes_at=clock_timestamp()+interval '10 minutes'
where season_id='30000000-0000-4000-8000-000000000001' and week_number=2;

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select lives_ok(format('select public.stage08_submit_nomination(%L,%L,%L)',(select id::text from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=2),'10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000004'),'housemate submits first private 2+1 nomination ballot');
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000003","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select lives_ok(format('select public.stage08_submit_nomination(%L,%L,%L)',(select id::text from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=2),'10000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000005'),'second housemate submits a private ballot');
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000004","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select lives_ok(format('select public.stage08_submit_nomination(%L,%L,%L)',(select id::text from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=2),'10000000-0000-4000-8000-000000000005','10000000-0000-4000-8000-000000000002'),'third housemate submits a private ballot');
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000005","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select lives_ok(format('select public.stage08_submit_nomination(%L,%L,%L)',(select id::text from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=2),'10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000003'),'fourth housemate submits a private ballot');
reset role;

select set_config('request.jwt.claim.role','service_role',true);
update public.stage08_nomination_rounds set closes_at=clock_timestamp()-interval '1 second' where id=(select id from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=2);
select is(public.stage08_finalize_nominations((select id from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=2))->>'status','tiebreaker_pending','tie for final nomination slot opens the 60-second game');

update public.game_sessions set opens_at=now()-interval '1 second',closes_at=now()+interval '60 seconds' where id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination');
select throws_ok(format('select public.stage05_start_attempt(%L,%L)',(select session_id::text from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination'),'10000000-0000-4000-8000-000000000001'),'42501',null,'only tied nominees may enter the Stage 5 tiebreaker');
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination'),'10000000-0000-4000-8000-000000000002');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination') and user_id='10000000-0000-4000-8000-000000000002'),'{"answer":1}'::jsonb,30,1000);
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination'),'10000000-0000-4000-8000-000000000003');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination') and user_id='10000000-0000-4000-8000-000000000003'),'{"answer":1}'::jsonb,20,1000);
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination'),'10000000-0000-4000-8000-000000000004');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination') and user_id='10000000-0000-4000-8000-000000000004'),'{"answer":1}'::jsonb,10,1000);
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination'),'10000000-0000-4000-8000-000000000005');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination') and user_id='10000000-0000-4000-8000-000000000005'),'{"answer":1}'::jsonb,10,1000);
update public.game_sessions set opens_at=now()-interval '2 minutes',closes_at=now()-interval '1 second' where id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination');
select is(public.stage08_finalize_tiebreaker((select id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination'))->>'status','admin_decision_required','a tie after the nomination tiebreaker blocks finalization');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select throws_ok(format('select public.stage08_resolve_tiebreaker_admin(%L,%L,%L)',(select id::text from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination'),'10000000-0000-4000-8000-000000000001','HOH cannot be selected'),'P0001',null,'admin cannot choose outside the tied candidate set');
select lives_ok(format('select public.stage08_resolve_tiebreaker_admin(%L,%L,%L)',(select id::text from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=2 and tie_kind='nomination'),'10000000-0000-4000-8000-000000000004','Resolved after the 60-second nomination tiebreaker'),'admin resolves only among tied nominees with a reason');
reset role;
select is((select count(*)::integer from public.stage08_nominees where round_id=(select id from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=2)),3,'normal nomination round finalizes exactly evictions plus two nominees');

select set_config('request.jwt.claim.role','service_role',true);
update public.weekly_state set saved_housemate_user_id=null where season_id='30000000-0000-4000-8000-000000000001' and week_number=6;
select is(public.stage08_open_nomination_round('30000000-0000-4000-8000-000000000001',6::smallint),null::uuid,'immunity nominations wait until the HOH save is confirmed');
select ok(exists(select 1 from public.stage08_admin_alerts where season_id='30000000-0000-4000-8000-000000000001' and week_number=6 and alert_type='immunity_saved_housemate_missing' and resolved_at is null),'missing HOH save creates an admin alert');
update public.weekly_state set saved_housemate_user_id='10000000-0000-4000-8000-000000000002' where season_id='30000000-0000-4000-8000-000000000001' and week_number=6;
select public.stage08_open_nomination_round('30000000-0000-4000-8000-000000000001',6::smallint);
select is((select count(*)::integer from public.stage08_nominees where round_id=(select id from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=6)),3,'immunity round automatically nominates everyone except HOH and saved housemate');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select lives_ok(format('select public.stage08_admin_add_nominee(%L,%L,%L)',(select id::text from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=6),'10000000-0000-4000-8000-000000000002','Saved housemate added by admin with reason'),'admin may add the saved housemate with a reason');
select is((select count(*)::integer from public.stage08_nominees where round_id=(select id from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=6)),4,'admin addition is additive and does not remove automatic nominees');
select throws_ok(format('select public.stage08_admin_add_nominee(%L,%L,%L)',(select id::text from public.stage08_nomination_rounds where season_id='30000000-0000-4000-8000-000000000001' and week_number=6),'10000000-0000-4000-8000-000000000001','Attempt to nominate HOH'),'P0001',null,'admin cannot add the HOH');
reset role;

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select lives_ok($$select public.stage08_apply_hoh_rating_move('30000000-0000-4000-8000-000000000001',2::smallint,'10000000-0000-4000-8000-000000000003',1::smallint)$$,'normal-week HOH can use the +1 rating move');
select is((select count(*)::integer from public.stage08_housemate_ratings where season_id='30000000-0000-4000-8000-000000000001' and housemate_user_id='10000000-0000-4000-8000-000000000003'),0,'housemates cannot read the private ratings table');
select throws_ok('select public.stage08_apply_hoh_rating_move(''30000000-0000-4000-8000-000000000001'',6::smallint,''10000000-0000-4000-8000-000000000003'',1::smallint)','P0001',null,'immunity week disables HOH rating power');
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select is((select rating from public.stage08_housemate_ratings where season_id='30000000-0000-4000-8000-000000000001' and housemate_user_id='10000000-0000-4000-8000-000000000003'),51::smallint,'admin can audit the HOH rating move');
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select throws_ok('select public.stage08_apply_hoh_rating_move(''30000000-0000-4000-8000-000000000001'',1::smallint,''10000000-0000-4000-8000-000000000004'',1::smallint)','P0001',null,'HOH rating power expires when the season is already in the following week');
reset role;

insert into public.stage08_vote_packs(id,season_id,pack_code,label,vote_quantity,price_ngn,active,test_only)
values('90000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','test-pack-2','TEST ONLY - 2 votes',2,100,true,true);
insert into public.stage08_vote_packs(id,season_id,pack_code,label,vote_quantity,price_ngn,active,test_only)
values('90000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000001','test-discount-pack','TEST ONLY - discounted 2 votes',2,80,false,true);
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select is((select price_per_vote_ngn from public.stage08_vote_pack_admin_view where pack_code='test-discount-pack'),40::numeric,'admin pack view displays discounted per-vote cost');
select is((select reference_price_per_vote_ngn from public.stage08_vote_pack_admin_view where pack_code='test-discount-pack'),50::numeric,'admin pack view displays the reference price beside pack cost');
reset role;

insert into public.stage08_vote_rounds(id,season_id,week_number,round_type,status,nominee_user_ids,evictions_scheduled,opens_at,closes_at,show_at)
values
 ('91000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',2,'eviction','open',
  array['10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000004']::uuid[],1,now()-interval '1 hour',now()+interval '2 hours',now()+interval '2 hours');

select is((select sum(vote_delta)::integer from public.stage08_vote_ledger where round_id='91000000-0000-4000-8000-000000000001' and user_id='10000000-0000-4000-8000-000000000006' and entry_type='free_grant'),5,'one scheduled eviction grants five free votes');

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000006","role":"authenticated","app_metadata":{"role":"viewer"}}',true);
select is((public.stage08_cast_votes('91000000-0000-4000-8000-000000000001','93000000-0000-4000-8000-000000000001','[{"nominee_user_id":"10000000-0000-4000-8000-000000000002","votes":1}]'::jsonb)->>'status'),'accepted','viewer first vote submission is accepted');
select is((public.stage08_cast_votes('91000000-0000-4000-8000-000000000001','93000000-0000-4000-8000-000000000001','[{"nominee_user_id":"10000000-0000-4000-8000-000000000002","votes":1}]'::jsonb)->>'status'),'duplicate','double-tap with the same idempotency key is not counted twice');
select is((select count(*)::integer from public.stage08_vote_ledger where round_id='91000000-0000-4000-8000-000000000001' and user_id='10000000-0000-4000-8000-000000000006' and entry_type='cast'),1,'double-tap creates exactly one cast ledger entry');

-- Payment creation, initialization and webhook credit are service-role-only operations.
-- Keep the viewer role out of this block; restore it before casting votes.
reset role;
set local role service_role;
select set_config('request.jwt.claim.role','service_role',true);
-- Credit the test-only purchase before spending beyond the four remaining free votes.
select public.stage08_create_vote_payment('10000000-0000-4000-8000-000000000006','91000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000001','94000000-0000-4000-8000-000000000001','TEST-VOTE-ONE');
select is(((public.stage08_claim_vote_payment_initialization((select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE'))->>'claimed')::boolean),true,'first checkout tap claims the Paystack initialization lock');
select is(((public.stage08_claim_vote_payment_initialization((select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE'))->>'claimed')::boolean),false,'second checkout tap cannot initialize Paystack again while first is in progress');
select public.stage08_set_vote_payment_authorization((select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE'),'https://checkout.paystack.com/test');
select is((public.stage08_claim_vote_payment_initialization((select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE'))->>'authorization_url'),'https://checkout.paystack.com/test','subsequent checkout tap reuses the persisted authorization URL');
select is((public.stage08_create_vote_payment('10000000-0000-4000-8000-000000000006','91000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000001','94000000-0000-4000-8000-000000000001','TEST-VOTE-ONE-RETRY')).id,(select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE')::uuid,'checkout double-tap returns the original payment');
select public.stage08_credit_vote_payment('TEST-VOTE-ONE','10001',10000,'NGN','charge.success:TEST-VOTE-ONE:10001','{"test":true}');
select public.stage08_credit_vote_payment('TEST-VOTE-ONE','10001',10000,'NGN','charge.success:TEST-VOTE-ONE:10001','{"test":true}');
select is((select count(*)::integer from public.stage08_vote_ledger where source_payment_id=(select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE') and entry_type='purchase_credit'),1,'replayed successful webhook credits a payment only once');
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000006","role":"authenticated","app_metadata":{"role":"viewer"}}',true);
select is((public.stage08_cast_votes('91000000-0000-4000-8000-000000000001','93000000-0000-4000-8000-000000000002','[{"nominee_user_id":"10000000-0000-4000-8000-000000000003","votes":5}]'::jsonb)->>'status'),'accepted','viewer can spend free and purchased votes in the same round');
reset role;

select set_config('request.jwt.claim.role','service_role',true);


set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select is(public.stage08_create_vote_refund_request((select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE'),5000,1,'Partial refund for one paid vote','95000000-0000-4000-8000-000000000001'),
 public.stage08_create_vote_refund_request((select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE'),5000,1,'Partial refund for one paid vote','95000000-0000-4000-8000-000000000001'),
 'refund double-tap with the same idempotency key creates one refund');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
select public.stage08_finalize_vote_refund((select id from public.stage08_vote_refunds where payment_id=(select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE')::uuid),'GHVR-TEST-ONE','{"status":"processed"}');
select public.stage08_finalize_vote_refund((select id from public.stage08_vote_refunds where payment_id=(select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE')::uuid),'GHVR-TEST-ONE','{"status":"processed"}');
select is((select count(*)::integer from public.stage08_vote_ledger where source_payment_id=(select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE') and entry_type='refund_reversal' and candidate_vote_delta<0),1,'replayed refund webhook reverses the matching paid cast once');

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000006","role":"authenticated","app_metadata":{"role":"viewer"}}',true);
select is((public.stage08_get_vote_receipt((select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE'))->>'votes_reversed')::integer,1,'viewer receipt reports paid vote reversal');
select is((public.stage08_get_vote_receipt((select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-ONE'))->>'amount_refunded_ngn')::numeric,50::numeric,'viewer receipt reports the NGN refund amount');
reset role;

insert into public.stage08_vote_rounds(id,season_id,week_number,round_type,status,nominee_user_ids,evictions_scheduled,opens_at,closes_at,show_at)
values('91000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000001',4,'eviction','open',
 array['10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000005']::uuid[],2,now()-interval '1 hour',now()+interval '2 hours',now()+interval '2 hours');
select is((select sum(vote_delta)::integer from public.stage08_vote_ledger where round_id='91000000-0000-4000-8000-000000000002' and user_id='10000000-0000-4000-8000-000000000007' and entry_type='free_grant'),10,'two scheduled evictions grant ten free votes in one round');

select public.stage08_create_vote_payment('10000000-0000-4000-8000-000000000007','91000000-0000-4000-8000-000000000002','90000000-0000-4000-8000-000000000001','94000000-0000-4000-8000-000000000002','TEST-VOTE-TWO');
select public.stage08_credit_vote_payment('TEST-VOTE-TWO','10002',10000,'NGN','charge.success:TEST-VOTE-TWO:10002','{"test":true}');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000007","role":"authenticated","app_metadata":{"role":"viewer"}}',true);
select is((public.stage08_cast_votes('91000000-0000-4000-8000-000000000002','93000000-0000-4000-8000-000000000003','[{"nominee_user_id":"10000000-0000-4000-8000-000000000004","votes":11}]'::jsonb)->>'status'),'accepted','viewer can spend ten free and one paid vote in a two-eviction round');
reset role;
update public.stage08_vote_rounds set status='closed',closes_at=now()-interval '1 second' where id='91000000-0000-4000-8000-000000000002';
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select public.stage08_create_vote_refund_request((select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-TWO'),5000,1,'Refund after voting closes','95000000-0000-4000-8000-000000000002');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
select public.stage08_finalize_vote_refund((select id from public.stage08_vote_refunds where payment_id=(select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-TWO')::uuid),'GHVR-TEST-TWO','{"status":"processed"}');
select is((select count(*)::integer from public.stage08_vote_ledger where source_payment_id=(select id from public.stage08_vote_payments where payment_reference='TEST-VOTE-TWO') and entry_type='refund_reversal' and candidate_vote_delta<0),0,'refund after voting closes changes money only and leaves votes counted');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select is((select prize_percent from public.stage08_vote_settings where season_id='30000000-0000-4000-8000-000000000001'),5::numeric,'Game Bible prize share starts at five percent');
select is((select vote_price from public.seasons where id='30000000-0000-4000-8000-000000000001'),50::numeric,'Game Bible NGN 50 reference price is synced to the season');
select lives_ok('select public.stage08_update_vote_settings(''30000000-0000-4000-8000-000000000001'',''{"prize_percent":7,"free_votes_per_eviction":6,"vote_price_ngn":60}''::jsonb)','admin can increase prize share, configure free votes and update reference price');
select is((select prize_percent from public.stage08_vote_settings where season_id='30000000-0000-4000-8000-000000000001'),7::numeric,'admin prize share increase is persisted');
select is((select prize_percent from public.seasons where id='30000000-0000-4000-8000-000000000001'),7::numeric,'admin prize share is synchronized to the season record');
select is((select free_votes_per_eviction from public.seasons where id='30000000-0000-4000-8000-000000000001'),6::smallint,'admin free votes per eviction setting is persisted');
select is((select vote_price from public.seasons where id='30000000-0000-4000-8000-000000000001'),60::numeric,'admin reference price update is synced to the season');
select throws_ok('select public.stage08_update_vote_settings(''30000000-0000-4000-8000-000000000001'',''{"prize_percent":4}''::jsonb)','23514',null,'admin cannot lower prize share below the Game Bible five percent start');
select public.stage08_update_vote_settings('30000000-0000-4000-8000-000000000001','{"prize_percent":5,"free_votes_per_eviction":5,"vote_price_ngn":50}'::jsonb);
select is((public.stage08_calculate_season_prize('30000000-0000-4000-8000-000000000001')->>'prize_amount_kobo')::bigint,500::bigint,'auditable season prize is five percent of net paid vote revenue after refunds');
reset role;
select set_config('request.jwt.claim.role','service_role',true);

-- Finale: both the top vote tie and a lower zero-vote tie must be ordered before publication.
insert into public.stage08_vote_rounds(id,season_id,week_number,round_type,status,nominee_user_ids,evictions_scheduled,opens_at,closes_at,show_at)
values('91000000-0000-4000-8000-000000000003','30000000-0000-4000-8000-000000000001',8,'finale','open',
 array['10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000005']::uuid[],0,now()-interval '2 hours',now()-interval '1 second',now()-interval '1 second');
insert into public.stage08_vote_submissions(id,round_id,user_id,idempotency_key)
values('92000000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000006','93000000-0000-4000-8000-000000000004');
insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,funding_source,submission_id)
values
 ('30000000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000006','cast',-1,'10000000-0000-4000-8000-000000000004',1,'free','92000000-0000-4000-8000-000000000001'),
 ('30000000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000006','cast',-1,'10000000-0000-4000-8000-000000000005',1,'free','92000000-0000-4000-8000-000000000001');
select set_config('request.jwt.claim.role','service_role',true);
select is(public.stage08_run_finale('91000000-0000-4000-8000-000000000003')->>'status','tiebreaker_pending','finale vote tie opens a 60-second tiebreaker');

update public.game_sessions set opens_at=now()-interval '1 second',closes_at=now()+interval '60 seconds' where id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at limit 1);
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at limit 1),'10000000-0000-4000-8000-000000000004');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at limit 1) and user_id='10000000-0000-4000-8000-000000000004'),'{"answer":1}'::jsonb,20,1000);
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at limit 1),'10000000-0000-4000-8000-000000000005');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at limit 1) and user_id='10000000-0000-4000-8000-000000000005'),'{"answer":1}'::jsonb,10,1000);
update public.game_sessions set opens_at=now()-interval '2 minutes',closes_at=now()-interval '1 second' where id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at limit 1);
select is(public.stage08_finalize_tiebreaker((select id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at limit 1))->>'status','resolved','finale tie scores uniquely order the first two finalists');
select is(public.stage08_run_finale('91000000-0000-4000-8000-000000000003')->>'status','tiebreaker_pending','second finale vote tie also blocks publication');

update public.game_sessions set opens_at=now()-interval '1 second',closes_at=now()+interval '60 seconds' where id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at desc limit 1);
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at desc limit 1),'10000000-0000-4000-8000-000000000001');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at desc limit 1) and user_id='10000000-0000-4000-8000-000000000001'),'{"answer":1}'::jsonb,30,1000);
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at desc limit 1),'10000000-0000-4000-8000-000000000002');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at desc limit 1) and user_id='10000000-0000-4000-8000-000000000002'),'{"answer":1}'::jsonb,20,1000);
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at desc limit 1),'10000000-0000-4000-8000-000000000003');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at desc limit 1) and user_id='10000000-0000-4000-8000-000000000003'),'{"answer":1}'::jsonb,10,1000);
update public.game_sessions set opens_at=now()-interval '2 minutes',closes_at=now()-interval '1 second' where id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at desc limit 1);
select is(public.stage08_finalize_tiebreaker((select id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=8 and tie_kind='finale' order by created_at desc limit 1))->>'status','resolved','second finale tie is ranked by the Stage 5 game engine');
select is(public.stage08_run_finale('91000000-0000-4000-8000-000000000003')->>'winner_user_id','10000000-0000-4000-8000-000000000004','finale crowns the highest-ranked viewer-vote finalist');
select is((select jsonb_array_length(ranking) from public.stage08_finale_results where vote_round_id='91000000-0000-4000-8000-000000000003'),5,'finale publishes a complete five-finalist ranking');

-- Eviction tie: equal viewer votes, a tied-only tiebreaker, then atomic eviction and rating snapshot.
insert into public.stage08_vote_rounds(id,season_id,week_number,round_type,status,nominee_user_ids,evictions_scheduled,opens_at,closes_at,show_at)
values('91000000-0000-4000-8000-000000000004','30000000-0000-4000-8000-000000000001',3,'eviction','open',
 array['10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000003']::uuid[],1,now()-interval '2 hours',now()-interval '1 second',now()-interval '1 second');
insert into public.stage08_vote_submissions(id,round_id,user_id,idempotency_key)
values('92000000-0000-4000-8000-000000000002','91000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000007','93000000-0000-4000-8000-000000000005');
insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,funding_source,submission_id)
values
 ('30000000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000007','cast',-1,'10000000-0000-4000-8000-000000000002',1,'free','92000000-0000-4000-8000-000000000002'),
 ('30000000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000007','cast',-1,'10000000-0000-4000-8000-000000000003',1,'free','92000000-0000-4000-8000-000000000002');
select is(public.stage08_run_eviction_show('91000000-0000-4000-8000-000000000004')->>'status','tiebreaker_pending','equal save-vote totals open an eviction tiebreaker');

update public.game_sessions set opens_at=now()-interval '1 second',closes_at=now()+interval '60 seconds' where id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=3 and tie_kind='eviction');
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=3 and tie_kind='eviction'),'10000000-0000-4000-8000-000000000002');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=3 and tie_kind='eviction') and user_id='10000000-0000-4000-8000-000000000002'),'{"answer":1}'::jsonb,10,1000);
select public.stage05_start_attempt((select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=3 and tie_kind='eviction'),'10000000-0000-4000-8000-000000000003');
select public.stage05_submit_attempt((select id from public.game_attempts where session_id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=3 and tie_kind='eviction') and user_id='10000000-0000-4000-8000-000000000003'),'{"answer":1}'::jsonb,10,1000);
update public.game_sessions set opens_at=now()-interval '2 minutes',closes_at=now()-interval '1 second' where id=(select session_id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=3 and tie_kind='eviction');
select is(public.stage08_finalize_tiebreaker((select id from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=3 and tie_kind='eviction'))->>'status','admin_decision_required','a tied eviction game blocks publication pending admin decision');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select lives_ok(format('select public.stage08_resolve_tiebreaker_admin(%L,%L,%L)',(select id::text from public.stage08_tiebreakers where season_id='30000000-0000-4000-8000-000000000001' and week_number=3 and tie_kind='eviction'),'10000000-0000-4000-8000-000000000002','Eviction tiebreaker remained tied; selected this tied nominee'),'admin resolves the remaining eviction tie with a reason');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
select is(public.stage08_run_eviction_show('91000000-0000-4000-8000-000000000004')->>'status','published','eviction show publishes only after all holds and ties are resolved');

select is((select status::text from public.housemates where season_id='30000000-0000-4000-8000-000000000001' and user_id='10000000-0000-4000-8000-000000000002'),'evicted','selected tied nominee is evicted');
select ok(exists(select 1 from public.stage08_rating_snapshots where season_id='30000000-0000-4000-8000-000000000001' and week_number=3 and housemate_user_id='10000000-0000-4000-8000-000000000003' and rating=51),'viewer rating snapshot publishes after the eviction show');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","app_metadata":{"role":"housemate"}}',true);
select is((select count(*)::integer from public.stage08_rating_snapshots where season_id='30000000-0000-4000-8000-000000000001' and week_number=3),0,'housemates cannot read published rating snapshots');
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000006","role":"authenticated","app_metadata":{"role":"viewer"}}',true);
select is((select count(*)::integer from public.stage08_rating_snapshots where season_id='30000000-0000-4000-8000-000000000001' and week_number=3),5,'viewers can read all housemate ratings after the show');
reset role;

select throws_ok($$insert into public.stage08_viewer_phone_claims(user_id,phone_e164,verified_at) values('10000000-0000-4000-8000-000000000008','+2348000000006',now())$$,'23505',null,'one verified phone number cannot be claimed by a second account');
select throws_ok($$update public.stage08_vote_ledger set metadata='{"tampered":true}' where id=(select id from public.stage08_vote_ledger limit 1)$$,'55000',null,'vote ledger is append-only');
select ok(not has_table_privilege('authenticated','public.stage08_paystack_webhook_inbox','INSERT') and (select relrowsecurity from pg_class where oid='public.stage08_paystack_webhook_inbox'::regclass),'webhook inbox is service-written and RLS-protected');
select ok((select bool_and(test_only) from public.stage08_vote_packs where season_id='30000000-0000-4000-8000-000000000001'),'all fixture vote packs are test-only');

-- A multi-account IP/device burst must hold every submission in the burst, not just the last one.
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select public.stage08_update_vote_settings('30000000-0000-4000-8000-000000000001','{"risk_thresholds_approved":true,"multi_account_ip_count":2,"multi_account_device_count":2}'::jsonb);
reset role;
select set_config('request.jwt.claim.role','service_role',true);
insert into public.stage08_vote_rounds(id,season_id,week_number,round_type,status,nominee_user_ids,evictions_scheduled,opens_at,closes_at,show_at)
values('91000000-0000-4000-8000-000000000005','30000000-0000-4000-8000-000000000001',5,'eviction','open',
 array['10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000005']::uuid[],
 1,now()-interval '1 hour',now()+interval '2 hours',now()+interval '2 hours');
insert into public.stage08_vote_rounds(id,season_id,week_number,round_type,status,nominee_user_ids,evictions_scheduled,opens_at,closes_at,show_at)
values('91000000-0000-4000-8000-000000000006','30000000-0000-4000-8000-000000000001',6,'eviction','open',
 array['10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000005']::uuid[],
 1,now()-interval '1 hour',now()+interval '2 hours',now()+interval '2 hours');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000006","role":"authenticated","app_metadata":{"role":"viewer"}}',true);
select is((public.stage08_cast_votes('91000000-0000-4000-8000-000000000005','93000000-0000-4000-8000-000000000005','[{"nominee_user_id":"10000000-0000-4000-8000-000000000003","votes":1}]'::jsonb,'burst-ip-hash','burst-device-hash')->>'status'),'accepted','first account vote in burst is initially accepted');
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000007","role":"authenticated","app_metadata":{"role":"viewer"}}',true);
select is((public.stage08_cast_votes('91000000-0000-4000-8000-000000000006','93000000-0000-4000-8000-000000000006','[{"nominee_user_id":"10000000-0000-4000-8000-000000000004","votes":1}]'::jsonb,'burst-ip-hash','burst-device-hash')->>'status'),'held_for_review','second account triggers a shared IP/device burst hold');
reset role;
select is((select count(*)::integer from public.stage08_vote_review_holds where round_id in ('91000000-0000-4000-8000-000000000005','91000000-0000-4000-8000-000000000006') and status='open'),2,'both submissions across voting rounds in the suspicious burst are held');
select is((select count(distinct review_group_id)::integer from public.stage08_vote_review_holds where round_id in ('91000000-0000-4000-8000-000000000005','91000000-0000-4000-8000-000000000006') and status='open'),1,'burst submissions across rounds share one admin review group');
select ok(exists(select 1 from public.stage08_admin_alerts where alert_type='vote_burst_held'
 and details->>'review_group_id'=(select review_group_id::text from public.stage08_vote_review_holds where round_id in ('91000000-0000-4000-8000-000000000005','91000000-0000-4000-8000-000000000006') limit 1)
 and (details->>'submission_count')::integer=2),'suspicious burst creates one admin alert with the full group');
update public.stage08_vote_rounds set status='closed',closes_at=now()-interval '2 seconds',show_at=now()-interval '1 second'
where id='91000000-0000-4000-8000-000000000005';
insert into public.stage08_vote_rounds(id,season_id,week_number,round_type,status,nominee_user_ids,evictions_scheduled,opens_at,closes_at,show_at)
values('91000000-0000-4000-8000-000000000007','30000000-0000-4000-8000-000000000001',7,'eviction','closed',
 array['10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000005']::uuid[],
 1,now()-interval '1 hour',now()-interval '2 seconds',now()-interval '1 second');
select is(public.stage08_run_eviction_show('91000000-0000-4000-8000-000000000007')->>'status','blocked','a different week cannot publish while any season-wide review hold remains open');
select is(public.stage08_run_eviction_show('91000000-0000-4000-8000-000000000005')->>'status','blocked','eviction show cannot publish while any burst hold is open');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000008","role":"authenticated","app_metadata":{"role":"admin"}}',true);
select is(public.stage08_review_vote_hold_group((select review_group_id from public.stage08_vote_review_holds where round_id='91000000-0000-4000-8000-000000000005' limit 1),'void','Shared device/IP burst failed admin review'),2,'admin can void the complete suspicious burst as one group');
reset role;
select is((select count(*)::integer from public.stage08_vote_review_holds where round_id in ('91000000-0000-4000-8000-000000000005','91000000-0000-4000-8000-000000000006') and status='voided'),2,'all burst holds across rounds are closed as voided');
select is((select sum(vote_delta)::integer from public.stage08_vote_ledger where round_id='91000000-0000-4000-8000-000000000005' and user_id='10000000-0000-4000-8000-000000000006'),5,'voiding prior burst submission restores first viewer balance');
select is((select sum(vote_delta)::integer from public.stage08_vote_ledger where round_id='91000000-0000-4000-8000-000000000006' and user_id='10000000-0000-4000-8000-000000000007'),5,'voiding current burst submission restores second viewer balance');
select is((select coalesce(sum(candidate_vote_delta),0)::integer from public.stage08_vote_ledger where round_id in ('91000000-0000-4000-8000-000000000005','91000000-0000-4000-8000-000000000006')),0,'voided burst votes are removed from nominee totals by append-only reversals');
select is((select count(*)::integer from public.stage08_vote_ledger where round_id in ('91000000-0000-4000-8000-000000000005','91000000-0000-4000-8000-000000000006') and entry_type='refund_reversal'),2,'voiding burst appends one reversal for each original cast');

select * from finish();
rollback;