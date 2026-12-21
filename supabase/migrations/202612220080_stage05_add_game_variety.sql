begin;
insert into public.game_catalog(slug,engine_key,content_set,title,category,public_config) values
('aso-ebi-pattern-01','pattern-match','aso-ebi-sets-01','Aso-Ebi Pattern Match','pattern','{"rounds":6}'),
('generator-switch-01','logic-grid','generator-circuit-01','Generator Switch Puzzle','logic','{"rounds":5}'),
('naija-price-check-01','price-check','naija-staples-01','Naija Price Check','price','{"rounds":8}'),
('keke-route-01','route-planning','lagos-keke-routes-01','Keke Route Puzzle','route','{"rounds":5}'),
('quick-queue-01','queue-logic','market-queue-01','Quick Queue Challenge','logic','{"rounds":6}'),
('party-prep-01','prioritisation','owambe-prep-01','Party Preparation Rush','prioritisation','{"rounds":6}')
on conflict(slug) do nothing;
insert into public.game_answer_keys(game_id,answer_key,scoring_version)
select g.id,x.answer_key,1 from (values
('aso-ebi-pattern-01','{"public_challenge":{"pattern":["gold","blue","gold","blue","gold"],"prompt":"Continue the Aso-Ebi colour pattern."},"answers":{"next":"blue"},"points_per_correct":10}'::jsonb),
('generator-switch-01','{"public_challenge":{"switches":[{"id":"A","label":"Main power"},{"id":"B","label":"Fuel"},{"id":"C","label":"Output"}],"prompt":"For safe startup, choose the correct order: fuel, main power, output."},"answers":{"order":["B","A","C"]},"points_per_correct":10}'::jsonb),
('naija-price-check-01','{"public_challenge":{"questions":[{"id":"q1","prompt":"A bag of rice is ₦4,800 and beans are ₦2,200. Total?"},{"id":"q2","prompt":"Which is cheaper: garri ₦1,200 or yam ₦2,500? Answer with the item."}]},"answers":{"q1":7000,"q2":"garri"},"points_per_correct":10}'::jsonb),
('keke-route-01','{"public_challenge":{"stops":["Ikeja","Allen","Opebi","Maryland"],"blocked":["Allen to Maryland"],"prompt":"Visit all stops without using the blocked direct route. Give the valid order."},"answers":{"route":["Ikeja","Allen","Opebi","Maryland"]},"points_per_correct":10}'::jsonb),
('quick-queue-01','{"public_challenge":{"people":[{"name":"Ada","ticket":3},{"name":"Bola","ticket":1},{"name":"Chidi","ticket":2}],"prompt":"Arrange the queue by ticket number, lowest first."},"answers":{"queue":["Bola","Chidi","Ada"]},"points_per_correct":10}'::jsonb),
('party-prep-01','{"public_challenge":{"tasks":["serve guests","wash vegetables","set tables","turn on music"],"prompt":"Choose the best preparation order before guests arrive."},"answers":{"order":["wash vegetables","set tables","turn on music","serve guests"]},"points_per_correct":10}'::jsonb)
) x(slug,answer_key) join public.game_catalog g on g.slug=x.slug
on conflict(game_id) do nothing;
commit;