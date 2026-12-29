-- Protect the weekly food budget from direct table writes and serialize spend checks.
drop policy if exists weekly_food_budgets_admin_all on public.weekly_food_budgets;
revoke insert,update,delete on public.weekly_food_budgets from authenticated;
create or replace function private.stage06_set_weekly_budget_impl(p_season_id uuid,p_week smallint,p_budget numeric)
returns void language plpgsql security definer set search_path='' as $$begin
 if not private.stage06_is_admin() then raise exception 'Admin only' using errcode='42501';end if;
 if p_budget<0 then raise exception 'Budget cannot be negative';end if;
 if exists(select 1 from public.season_weeks where season_id=p_season_id and week_number=p_week and opened_at is not null) then raise exception 'Weekly food budget is locked because the week has started';end if;
 insert into public.weekly_food_budgets(season_id,week_number,budget_ngn) values(p_season_id,p_week,p_budget) on conflict(season_id,week_number) do update set budget_ngn=excluded.budget_ngn,updated_at=now();
end$$;
revoke all on function private.stage06_set_weekly_budget_impl(uuid,smallint,numeric) from public,anon;
grant execute on function private.stage06_set_weekly_budget_impl(uuid,smallint,numeric) to authenticated;
create or replace function public.stage06_set_weekly_budget(p_season_id uuid,p_week smallint,p_budget numeric)
returns void language plpgsql security invoker set search_path='' as $$begin perform private.stage06_set_weekly_budget_impl(p_season_id,p_week,p_budget);end$$;
revoke all on function public.stage06_set_weekly_budget(uuid,smallint,numeric) from public,anon;
grant execute on function public.stage06_set_weekly_budget(uuid,smallint,numeric) to authenticated;
create or replace function public.stage06_create_cooking_session(p_season_id uuid,p_week smallint,p_dish_name text,p_portions integer,p_items jsonb)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare v_cook uuid;v_budget numeric;v_raw numeric:=0;v_spent numeric:=0;v_prices jsonb;v_id uuid;
 v_strategy integer:=0;v_chaos integer:=0;v_temper integer:=0;v_charm integer:=0;v_base numeric:=10;v_discount numeric:=0;v_disaster_chance numeric:=0;v_disaster boolean:=false;v_sim jsonb;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_season_id::text||':'||p_week::text,0));
 select housemate_user_id into v_cook from public.weekly_house_roles where season_id=p_season_id and week_number=p_week and role='cook';
 if v_cook is null or (v_cook<>(select auth.uid()) and not private.stage06_is_admin()) then raise exception 'Only the assigned cook or admin may create this meal' using errcode='42501';end if;
 if p_portions<1 or nullif(btrim(p_dish_name),'') is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Dish, portions and ingredients are required';end if;
 select coalesce(b.budget_ngn,s.weekly_food_budget_ngn),s.chaos_disaster_base_percent into v_budget,v_base from public.stage06_settings s left join public.weekly_food_budgets b on b.season_id=s.season_id and b.week_number=p_week where s.season_id=p_season_id;
 if v_budget is null then raise exception 'Food budget not configured';end if;
 select c.strategy,c.chaos,c.temper,c.charm into v_strategy,v_chaos,v_temper,v_charm from public.housemates h join public.characters c on c.id=h.character_id where h.season_id=p_season_id and h.user_id=v_cook;
 select coalesce(sum((x->>'quantity')::numeric*p.price_ngn),0),jsonb_agg(jsonb_build_object('pantry_item_id',i.id,'name',i.name,'unit',i.unit,'quantity',(x->>'quantity')::numeric,'unit_price_ngn',p.price_ngn))
 into v_raw,v_prices from jsonb_array_elements(p_items)x join public.pantry_items i on i.id=(x->>'pantry_item_id')::uuid and i.active
 join lateral(select price_ngn from public.pantry_prices pp where pp.pantry_item_id=i.id order by effective_from desc limit 1)p on true;
 if v_prices is null then raise exception 'Ingredient missing active price';end if;
 v_discount:=least(0.20,greatest(0,coalesce(v_strategy,0)::numeric/500));v_spent:=round(v_raw*(1-v_discount),2);
 if v_spent+coalesce((select sum(spent_ngn) from public.cooking_sessions where season_id=p_season_id and week_number=p_week and status<>'draft'),0)>v_budget then raise exception 'Cooking cost exceeds remaining weekly food budget';end if;
 v_disaster_chance:=least(100,greatest(0,v_base+coalesce(v_chaos,0)*0.5));v_disaster:=random()*100<v_disaster_chance;
 v_sim:=jsonb_build_object('raw_cost_ngn',v_raw,'strategy_discount_percent',round(v_discount*100,2),'strategy_saving_ngn',round(v_raw-v_spent,2),'chaos_disaster_chance_percent',round(v_disaster_chance,2),'disaster',v_disaster,'temper_reaction',coalesce(v_temper,0),'charm_softening',coalesce(v_charm,0));
 insert into public.cooking_sessions(season_id,week_number,cook_user_id,dish_name,portions,budget_snapshot_ngn,spent_ngn,price_snapshot,simulation_result,status)
 values(p_season_id,p_week,v_cook,btrim(p_dish_name),p_portions,v_budget,v_spent,v_prices,v_sim,'cooked') returning id into v_id;
 insert into public.cooking_session_items(session_id,pantry_item_id,item_name_snapshot,unit_snapshot,quantity,unit_price_snapshot_ngn)
 select v_id,i.id,i.name,i.unit,(x->>'quantity')::numeric,p.price_ngn from jsonb_array_elements(p_items)x join public.pantry_items i on i.id=(x->>'pantry_item_id')::uuid
 join lateral(select price_ngn from public.pantry_prices pp where pp.pantry_item_id=i.id order by effective_from desc limit 1)p on true;
 return v_id;
end$$;
