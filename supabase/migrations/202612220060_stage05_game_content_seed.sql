begin;
insert into public.game_answer_keys(game_id,answer_key,scoring_version)
select g.id,x.answer_key,1
from (values
('danfo-memory-01','{"public_challenge":{"prompt":"Memorise the danfo conductor calls, then enter them in order.","items":["Ojuelegba","Yaba","CMS"],"display_seconds":7},"answers":{"order":["Ojuelegba","Yaba","CMS"]},"points_per_correct":10}'::jsonb),
('danfo-memory-02','{"public_challenge":{"prompt":"Remember this new bus route call sequence.","items":["Ikeja","Oshodi","Mile 2","Festac"],"display_seconds":7},"answers":{"order":["Ikeja","Oshodi","Mile 2","Festac"]},"points_per_correct":10}'::jsonb),
('market-maths-01','{"public_challenge":{"questions":[{"id":"q1","prompt":"A basket costs ₦2,450 and tomatoes cost ₦1,300. What is the total?"},{"id":"q2","prompt":"You pay ₦5,000 for goods worth ₦3,750. What is your change?"}]},"answers":{"q1":3750,"q2":1250},"points_per_correct":10}'::jsonb),
('market-maths-02','{"public_challenge":{"questions":[{"id":"q1","prompt":"Three oranges cost ₦900 each. What is the total?"},{"id":"q2","prompt":"A buyer spends ₦2,800 from ₦5,000. What is left?"}]},"answers":{"q1":2700,"q2":2200},"points_per_correct":10}'::jsonb),
('spot-difference-01','{"public_challenge":{"scene_a":["red danfo","three plantain bunches","blue umbrella","two baskets"],"scene_b":["red danfo","two plantain bunches","yellow umbrella","two baskets"],"prompt":"Select each item that changed."},"answers":{"differences":["plantain bunches","umbrella"]},"points_per_correct":10}'::jsonb),
('spot-difference-02','{"public_challenge":{"scene_a":["yellow keke","four oranges","green sign","one wheelbarrow"],"scene_b":["yellow keke","five oranges","white sign","one wheelbarrow"],"prompt":"Spot the differences in the street scene."},"answers":{"differences":["oranges","sign"]},"points_per_correct":10}'::jsonb),
('speed-tap-01','{"public_challenge":{"signals":["green","red","green","yellow","green","red"],"instruction":"Tap only on green. Ignore red and yellow."},"answers":{"taps":[1,3,5]},"points_per_correct":10}'::jsonb),
('speed-tap-02','{"public_challenge":{"signals":["bell","whistle","bell","clap","bell","whistle"],"instruction":"Tap only when the market bell rings."},"answers":{"taps":[1,3,5]},"points_per_correct":10}'::jsonb),
('suya-sequence-01','{"public_challenge":{"pattern":["red","yellow","red","yellow","red"],"prompt":"Continue the colour pattern."},"answers":{"next":"yellow"},"points_per_correct":10}'::jsonb),
('suya-sequence-02','{"public_challenge":{"pattern":["green","red","red","green","red","red"],"prompt":"Continue the repeating suya-stick pattern."},"answers":{"next":"green"},"points_per_correct":10}'::jsonb),
('jollof-order-01','{"public_challenge":{"steps":["wash rice","blend pepper","fry pepper base","add rice","steam"],"prompt":"Memorise the cooking steps and put them back in order."},"answers":{"order":["wash rice","blend pepper","fry pepper base","add rice","steam"]},"points_per_correct":10}'::jsonb),
('jollof-order-02','{"public_challenge":{"steps":["chop onions","heat oil","fry tomato mix","add stock","add rice"],"prompt":"Recall the order of the kitchen steps."},"answers":{"order":["chop onions","heat oil","fry tomato mix","add stock","add rice"]},"points_per_correct":10}'::jsonb),
('naija-trivia-01','{"public_challenge":{"questions":[{"id":"q1","prompt":"What is the Nigerian currency?"},{"id":"q2","prompt":"Which city is known as the Centre of Excellence?"}]},"answers":{"q1":"naira","q2":"lagos"},"points_per_correct":10}'::jsonb),
('naija-trivia-02','{"public_challenge":{"questions":[{"id":"q1","prompt":"What does 'oya' commonly mean in everyday Naija conversation?"},{"id":"q2","prompt":"Which dish is commonly made with rice and tomato-pepper sauce?"}]},"answers":{"q1":"let us go","q2":"jollof rice"},"points_per_correct":10}'::jsonb),
('market-sort-01','{"public_challenge":{"items":["tomato","pepper","mango","orange"],"categories":["vegetable","fruit"],"prompt":"Sort each item into its market category."},"answers":{"tomato":"vegetable","pepper":"vegetable","mango":"fruit","orange":"fruit"},"points_per_correct":10}'::jsonb),
('market-sort-02','{"public_challenge":{"items":["ugu","watermelon","okra","pawpaw"],"categories":["vegetable","fruit"],"prompt":"Sort the fresh goods."},"answers":{"ugu":"vegetable","watermelon":"fruit","okra":"vegetable","pawpaw":"fruit"},"points_per_correct":10}'::jsonb),
('traffic-pattern-01','{"public_challenge":{"pattern":["red","yellow","green","red","yellow"],"prompt":"Which light comes next?"},"answers":{"next":"green"},"points_per_correct":10}'::jsonb),
('traffic-pattern-02','{"public_challenge":{"pattern":["stop","go","go","stop","go","go"],"prompt":"Complete the junction sequence."},"answers":{"next":"stop"},"points_per_correct":10}'::jsonb)
) as x(slug,answer_key)
join public.game_catalog g on g.slug=x.slug
on conflict(game_id) do nothing;
commit;