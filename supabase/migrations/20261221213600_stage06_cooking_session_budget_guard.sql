-- Stage 06: cooking session is created by the assigned cook, with server price snapshots and budget guard.
create or replace function public.stage06_create_cooking_session(p_season_id uuid,p_week smallint,p_dish_name text,p_portions integer,p_items jsonb)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare v_cook uuid;v_budget numeric;v_spent numeric:=0;v_prices jsonb;v_id uuid;
begin
 select housemate_user_id into v_cook from public.weekly_house_roles where season_id=p_season_id and week_number=p_week and role='cook';
 if v_cook is null or (v_cook<>(select auth.uid()) and not private.stage06_is_admin()) then raise exception 'Only the assigned cook or admin may create this meal' using errcode='42501'; end if;
 if p_portions<1 or nullif(btrim(p_dish_name),'') is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Dish, portions and ingredients are required'; end if;
 select coalesce(b.budget_ngn,s.weekly_food_budget_ngn) into v_budget from public.stage06_settings s left join public.weekly_food_budgets b on b.season_id=s.season_id and b.week_number=p_week where s.season_id=p_season_id;
 if v_budget is null then raise exception 'Food budget not configured'; end if;
 select coalesce(sum((x->>'quantity')::numeric*p.price_ngn),0),
 jsonb_agg(jsonb_build_object('pantry_item_id',i.id,'name',i.name,'unit',i.unit,'quantity',(x->>'quantity')::numeric,'unit_price_ngn',p.price_ngn))
 into v_spent,v_prices from jsonb_array_elements(p_items)x join public.pantry_items i on i.id=(x->>'pantry_item_id')::uuid and i.active
 join lateral(select price_ngn from public.pantry_prices pp where pp.pantry_item_id=i.id order by effective_from desc limit 1)p on true;
 if v_prices is null then raise exception 'Ingredient missing active price'; end if;
 if v_spent+coalesce((select sum(spent_ngn) from public.cooking_sessions where season_id=p_season_id and week_number=p_week and status<>'draft'),0)>v_budget then raise exception 'Cooking cost exceeds remaining weekly food budget'; end if;
 insert into public.cooking_sessions(season_id,week_number,cook_user_id,dish_name,portions,budget_snapshot_ngn,spent_ngn,price_snapshot,status)
 values(p_season_id,p_week,v_cook,btrim(p_dish_name),p_portions,v_budget,v_spent,v_prices,'cooked') returning id into v_id;
 insert into public.cooking_session_items(session_id,pantry_item_id,item_name_snapshot,unit_snapshot,quantity,unit_price_snapshot_ngn)
 select v_id,i.id,i.name,i.unit,(x->>'quantity')::numeric,p.price_ngn from jsonb_array_elements(p_items)x join public.pantry_items i on i.id=(x->>'pantry_item_id')::uuid
 join lateral(select price_ngn from public.pantry_prices pp where pp.pantry_item_id=i.id order by effective_from desc limit 1)p on true;
 return v_id;
end $$;
grant execute on function public.stage06_create_cooking_session(uuid,smallint,text,integer,jsonb) to authenticated;
