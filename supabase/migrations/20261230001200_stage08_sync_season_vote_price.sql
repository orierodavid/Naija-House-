begin;

-- Stage 4 already owns seasons.vote_price; Stage 8 uses it as the single admin reference price.
update public.seasons set vote_price=50 where vote_price<50;
alter table public.seasons alter column vote_price set default 50;
alter table public.seasons drop constraint if exists seasons_vote_price_check;
alter table public.seasons add constraint seasons_vote_price_check check(vote_price>=50);

update public.stage08_vote_settings v set vote_price_ngn=s.vote_price
from public.seasons s where s.id=v.season_id;

create or replace function public.stage08_sync_vote_price_from_season()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 update public.stage08_vote_settings set vote_price_ngn=new.vote_price,updated_at=clock_timestamp()
 where season_id=new.id and vote_price_ngn is distinct from new.vote_price;
 return new;
end $$;
create trigger stage08_sync_vote_price_after_season_update
after update of vote_price on public.seasons
for each row execute function public.stage08_sync_vote_price_from_season();

create or replace function public.stage08_update_vote_settings(p_season_id uuid,p_settings jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare v_price numeric;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if jsonb_typeof(p_settings)<>'object' then raise exception 'Settings must be an object'; end if;
 if coalesce((p_settings->>'live_payments_enabled')::boolean,false) then
  raise exception 'Live Paystack payments are locked until David confirms Nigerian legal clearance';
 end if;
 v_price:=coalesce((p_settings->>'vote_price_ngn')::numeric,null);
 if v_price is not null and v_price<50 then raise exception 'Reference vote price cannot be below NGN 50'; end if;
 update public.stage08_vote_settings set
  vote_price_ngn=coalesce(v_price,vote_price_ngn),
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
 if v_price is not null then update public.seasons set vote_price=v_price where id=p_season_id; end if;
end $$;
revoke all on function public.stage08_update_vote_settings(uuid,jsonb) from public,anon;
grant execute on function public.stage08_update_vote_settings(uuid,jsonb) to authenticated;

commit;