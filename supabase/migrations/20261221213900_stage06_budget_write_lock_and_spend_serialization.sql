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
-- The cooking RPC uses pg_advisory_xact_lock(hashtextextended(season_id || ':' || week,0))
-- before reading cumulative spend, preventing concurrent sessions from exceeding the cap.
