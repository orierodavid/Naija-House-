begin;

-- Prize share is intentionally unset until an admin configures it; do not invent a payout percentage.
alter table public.stage08_vote_settings add column if not exists prize_percent numeric(5,2);
alter table public.stage08_vote_settings drop constraint if exists stage08_vote_settings_prize_percent_check;
alter table public.stage08_vote_settings add constraint stage08_vote_settings_prize_percent_check
 check(prize_percent between 5 and 100);

create or replace function public.stage08_update_vote_settings(p_season_id uuid,p_settings jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare v_free_per_eviction smallint;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if jsonb_typeof(p_settings)<>'object' then raise exception 'Settings must be an object'; end if;
 if coalesce((p_settings->>'live_payments_enabled')::boolean,false) then
  raise exception 'Live Paystack payments are locked until David confirms Nigerian legal clearance';
 end if;
 if p_settings ? 'free_votes_per_eviction' then
  v_free_per_eviction:=(p_settings->>'free_votes_per_eviction')::smallint;
  if v_free_per_eviction<0 or v_free_per_eviction>100 then raise exception 'free_votes_per_eviction must be between 0 and 100'; end if;
  update public.seasons set free_votes_per_eviction=v_free_per_eviction where id=p_season_id;
  if not found then raise exception 'Season not found'; end if;
 end if;
 update public.stage08_vote_settings set
  vote_price_ngn=coalesce((p_settings->>'vote_price_ngn')::numeric,vote_price_ngn),
  prize_percent=coalesce((p_settings->>'prize_percent')::numeric,prize_percent),
  free_votes_finale=coalesce((p_settings->>'free_votes_finale')::integer,free_votes_finale),
  account_submissions_per_minute=coalesce((p_settings->>'account_submissions_per_minute')::integer,account_submissions_per_minute),
  ip_review_submissions_per_minute=coalesce((p_settings->>'ip_review_submissions_per_minute')::integer,ip_review_submissions_per_minute),
  multi_account_ip_count=coalesce((p_settings->>'multi_account_ip_count')::integer,multi_account_ip_count),
  multi_account_window_minutes=coalesce((p_settings->>'multi_account_window_minutes')::integer,multi_account_window_minutes),
  multi_account_device_count=coalesce((p_settings->>'multi_account_device_count')::integer,multi_account_device_count),
  new_account_age_hours=coalesce((p_settings->>'new_account_age_hours')::integer,new_account_age_hours),
  new_account_units_threshold=coalesce((p_settings->>'new_account_units_threshold')::integer,new_account_units_threshold),
  spike_multiplier=coalesce((p_settings->>'spike_multiplier')::numeric,spike_multiplier),
  spike_min_submissions=coalesce((p_settings->>'spike_min_submissions')::integer,spike_min_submissions),
  webhook_signature_failures=coalesce((p_settings->>'webhook_signature_failures')::integer,webhook_signature_failures),
  webhook_failure_window_minutes=coalesce((p_settings->>'webhook_failure_window_minutes')::integer,webhook_failure_window_minutes),
  risk_thresholds_approved=coalesce((p_settings->>'risk_thresholds_approved')::boolean,risk_thresholds_approved),
  tiebreaker_game_id=coalesce((p_settings->>'tiebreaker_game_id')::uuid,tiebreaker_game_id),
  finale_show_at=coalesce((p_settings->>'finale_show_at')::timestamptz,finale_show_at),
  live_payments_enabled=false,updated_at=clock_timestamp()
 where season_id=p_season_id;
 if not found then raise exception 'Stage 8 settings not initialized for season'; end if;
end $$;
revoke all on function public.stage08_update_vote_settings(uuid,jsonb) from public,anon;
grant execute on function public.stage08_update_vote_settings(uuid,jsonb) to authenticated;

commit;