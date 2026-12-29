begin;

-- Stage 8 follows the Game Bible: no week-1 nominations, Friday 17:30 WAT,
-- two private choices (2 and 1 points), nominees = evictions + 2,
-- immunity weeks automatically nominate everyone except HOH and HOH's save.
alter table public.game_sessions drop constraint if exists game_sessions_session_type_check;
alter table public.game_sessions add constraint game_sessions_session_type_check
 check(session_type in ('hoh','wager','hoh_tiebreaker','wager_tiebreaker',
   'nomination_tiebreaker','vote_tiebreaker','finale_tiebreaker'));

create table public.stage08_eviction_plan (
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 evictions_scheduled smallint not null check(evictions_scheduled>=0),
 created_at timestamptz not null default now(),
 primary key(season_id,week_number),
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade
);

create table public.stage08_vote_settings (
 season_id uuid primary key references public.seasons(id) on delete cascade,
 vote_price_ngn numeric(12,2) not null default 50 check(vote_price_ngn>=50),
 free_votes_finale integer not null default 5 check(free_votes_finale>=0),
 account_submissions_per_minute integer not null default 10 check(account_submissions_per_minute between 1 and 100),
 ip_review_submissions_per_minute integer not null default 300 check(ip_review_submissions_per_minute>=1),
 multi_account_ip_count integer not null default 10 check(multi_account_ip_count>=2),
 multi_account_window_minutes integer not null default 5 check(multi_account_window_minutes between 1 and 60),
 multi_account_device_count integer not null default 4 check(multi_account_device_count>=2),
 new_account_age_hours integer not null default 24 check(new_account_age_hours between 1 and 168),
 new_account_units_threshold integer not null default 25 check(new_account_units_threshold>=1),
 spike_multiplier numeric(6,2) not null default 5 check(spike_multiplier>=1),
 spike_min_submissions integer not null default 30 check(spike_min_submissions>=1),
 webhook_signature_failures integer not null default 5 check(webhook_signature_failures>=1),
 webhook_failure_window_minutes integer not null default 5 check(webhook_failure_window_minutes between 1 and 60),
 risk_thresholds_approved boolean not null default false,
 tiebreaker_game_id uuid references public.game_catalog(id) on delete set null,
 live_payments_enabled boolean not null default false,
 updated_at timestamptz not null default now()
);

create table public.stage08_vote_packs (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 pack_code text not null,
 label text not null,
 vote_quantity integer not null check(vote_quantity>0),
 price_ngn numeric(12,2) not null check(price_ngn>=50),
 active boolean not null default false,
 test_only boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(season_id,pack_code)
);

create table public.stage08_nomination_rounds (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 round_type text not null check(round_type in ('normal','immunity')),
 status text not null default 'scheduled' check(status in ('scheduled','open','tiebreaker_pending','finalized','blocked','cancelled')),
 opens_at timestamptz not null,
 closes_at timestamptz not null,
 evictions_scheduled smallint not null check(evictions_scheduled>=0),
 nominee_target smallint not null check(nominee_target>=0),
 tiebreaker_id uuid,
 finalized_at timestamptz,
 created_at timestamptz not null default now(),
 unique(season_id,week_number),
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade,
 check(closes_at>opens_at)
);

create table public.stage08_nomination_ballots (
 id uuid primary key default gen_random_uuid(),
 round_id uuid not null references public.stage08_nomination_rounds(id) on delete cascade,
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 nominator_user_id uuid not null references auth.users(id) on delete restrict,
 first_choice_user_id uuid not null references auth.users(id) on delete restrict,
 second_choice_user_id uuid not null references auth.users(id) on delete restrict,
 submitted_at timestamptz not null default clock_timestamp(),
 unique(round_id,nominator_user_id),
 check(first_choice_user_id<>second_choice_user_id),
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade
);

create table public.stage08_nominees (
 round_id uuid not null references public.stage08_nomination_rounds(id) on delete cascade,
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 nominee_user_id uuid not null references auth.users(id) on delete restrict,
 source text not null check(source in ('ballot','admin','immunity_auto','nomination_tiebreaker')),
 nomination_points integer not null default 0 check(nomination_points>=0),
 admin_reason text,
 added_by uuid references auth.users(id),
 created_at timestamptz not null default now(),
 primary key(round_id,nominee_user_id),
 check((source='admin' and nullif(btrim(admin_reason),'') is not null and added_by is not null) or source<>'admin'),
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade
);

create table public.stage08_vote_rounds (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 round_type text not null check(round_type in ('eviction','finale')),
 status text not null default 'scheduled' check(status in ('scheduled','open','closed','tiebreaker_pending','published','blocked')),
 nominee_user_ids uuid[] not null,
 evictions_scheduled smallint not null default 0 check(evictions_scheduled>=0),
 opens_at timestamptz not null,
 closes_at timestamptz not null,
 show_at timestamptz not null,
 tie_resolution jsonb not null default '{}'::jsonb,
 created_at timestamptz not null default now(),
 published_at timestamptz,
 unique(season_id,week_number,round_type),
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade,
 check(cardinality(nominee_user_ids)>0),
 check(closes_at>opens_at),
 check(show_at>=closes_at)
);

create table public.stage08_vote_payments (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 round_id uuid not null references public.stage08_vote_rounds(id) on delete restrict,
 user_id uuid not null references auth.users(id) on delete restrict,
 pack_id uuid not null references public.stage08_vote_packs(id) on delete restrict,
 payment_reference text not null unique,
 idempotency_key uuid not null,
 amount_kobo bigint not null check(amount_kobo>=5000),
 vote_quantity integer not null check(vote_quantity>0),
 currency text not null default 'NGN' check(currency='NGN'),
 status text not null default 'initialized' check(status in ('initialized','pending','paid','failed','partially_refunded','refunded')),
 authorization_url text,
 paystack_transaction_id text,
 paid_at timestamptz,
 refunded_kobo bigint not null default 0 check(refunded_kobo>=0 and refunded_kobo<=amount_kobo),
 created_at timestamptz not null default now(),
 unique(user_id,idempotency_key),
 unique(paystack_transaction_id)
);

create table public.stage08_vote_submissions (
 id uuid primary key default gen_random_uuid(),
 round_id uuid not null references public.stage08_vote_rounds(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete restrict,
 idempotency_key uuid not null,
 created_at timestamptz not null default clock_timestamp(),
 unique(round_id,user_id,idempotency_key)
);

create table public.stage08_vote_review_holds (
 id uuid primary key default gen_random_uuid(),
 round_id uuid not null references public.stage08_vote_rounds(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete restrict,
 submission_id uuid references public.stage08_vote_submissions(id) on delete restrict,
 reason_codes text[] not null,
 status text not null default 'open' check(status in ('open','released','voided')),
 reviewed_by uuid references auth.users(id),
 review_reason text,
 created_at timestamptz not null default now(),
 reviewed_at timestamptz,
 check((status='open' and reviewed_by is null and reviewed_at is null) or (status<>'open' and reviewed_by is not null and reviewed_at is not null and nullif(btrim(review_reason),'') is not null))
);

create table public.stage08_vote_ledger (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 round_id uuid not null references public.stage08_vote_rounds(id) on delete restrict,
 user_id uuid not null references auth.users(id) on delete restrict,
 entry_type text not null check(entry_type in ('free_grant','purchase_credit','cast','refund_reversal')),
 vote_delta integer not null,
 candidate_user_id uuid references auth.users(id) on delete restrict,
 candidate_vote_delta integer not null default 0,
 funding_source text not null check(funding_source in ('free','paid','none')),
 source_payment_id uuid references public.stage08_vote_payments(id) on delete restrict,
 submission_id uuid references public.stage08_vote_submissions(id) on delete restrict,
 hold_id uuid references public.stage08_vote_review_holds(id) on delete restrict,
 metadata jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata)='object'),
 created_at timestamptz not null default clock_timestamp(),
 check((entry_type='free_grant' and vote_delta>0 and candidate_vote_delta=0 and funding_source='free' and source_payment_id is null)
    or (entry_type='purchase_credit' and vote_delta>0 and candidate_vote_delta=0 and funding_source='paid' and source_payment_id is not null)
    or (entry_type='cast' and vote_delta<0 and candidate_vote_delta>0 and candidate_user_id is not null and funding_source in ('free','paid'))
    or (entry_type='refund_reversal' and (vote_delta<>0 or candidate_vote_delta<0) and funding_source in ('free','paid','none')))
);

create unique index stage08_free_grant_once on public.stage08_vote_ledger(round_id,user_id) where entry_type='free_grant';
create unique index stage08_purchase_credit_once on public.stage08_vote_ledger(source_payment_id) where entry_type='purchase_credit';
create index stage08_ledger_user_round_idx on public.stage08_vote_ledger(round_id,user_id,created_at);
create index stage08_ledger_candidate_idx on public.stage08_vote_ledger(round_id,candidate_user_id);

create table public.stage08_vote_rate_events (
 id uuid primary key default gen_random_uuid(),
 round_id uuid not null references public.stage08_vote_rounds(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete restrict,
 ip_hash text,
 device_hash text,
 submitted_units integer not null,
 created_at timestamptz not null default clock_timestamp()
);
create index stage08_rate_user_idx on public.stage08_vote_rate_events(user_id,created_at);
create index stage08_rate_ip_idx on public.stage08_vote_rate_events(ip_hash,created_at) where ip_hash is not null;
create index stage08_rate_device_idx on public.stage08_vote_rate_events(device_hash,created_at) where device_hash is not null;

create table public.stage08_vote_payment_events (
 id uuid primary key default gen_random_uuid(),
 payment_id uuid not null references public.stage08_vote_payments(id) on delete restrict,
 event_type text not null check(event_type in ('initialized','webhook_verified','failed','refund_requested','refund_processed','refund_failed')),
 event_key text not null unique,
 amount_kobo bigint not null default 0,
 vote_units integer not null default 0,
 payload jsonb not null default '{}'::jsonb check(jsonb_typeof(payload)='object'),
 created_at timestamptz not null default now()
);

create table public.stage08_webhook_security_events (
 id uuid primary key default gen_random_uuid(),
 event_type text not null check(event_type in ('signature_failed','verification_failed','reference_unknown','amount_mismatch')),
 source_hash text,
 payment_reference text,
 created_at timestamptz not null default clock_timestamp()
);
create index stage08_webhook_security_window_idx on public.stage08_webhook_security_events(event_type,source_hash,created_at);

create table public.stage08_viewer_phone_claims (
 user_id uuid primary key references auth.users(id) on delete cascade,
 phone_e164 text not null unique,
 verified_at timestamptz not null default now()
);

create table public.stage08_tiebreakers (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 tie_kind text not null check(tie_kind in ('nomination','eviction','finale')),
 session_id uuid not null unique references public.game_sessions(id) on delete restrict,
 candidate_user_ids uuid[] not null,
 remaining_tied_user_ids uuid[] not null,
 context jsonb not null default '{}'::jsonb check(jsonb_typeof(context)='object'),
 status text not null default 'open' check(status in ('open','admin_decision_required','resolved','cancelled')),
 winner_user_id uuid references auth.users(id),
 decided_by uuid references auth.users(id),
 decision_reason text,
 created_at timestamptz not null default now(),
 resolved_at timestamptz,
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade,
 check(cardinality(candidate_user_ids)>=2),
 check(cardinality(remaining_tied_user_ids)>=1)
);
create unique index stage08_one_open_tie_per_kind on public.stage08_tiebreakers(season_id,week_number,tie_kind,created_at);

create table public.stage08_admin_alerts (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint,
 alert_type text not null,
 severity text not null default 'warning' check(severity in ('info','warning','critical')),
 details jsonb not null default '{}'::jsonb,
 resolved_at timestamptz,
 resolved_by uuid references auth.users(id),
 created_at timestamptz not null default now()
);

create table public.stage08_housemate_ratings (
 season_id uuid not null references public.seasons(id) on delete cascade,
 housemate_user_id uuid not null references auth.users(id) on delete restrict,
 rating smallint not null default 50 check(rating between 0 and 100),
 updated_at timestamptz not null default now(),
 primary key(season_id,housemate_user_id)
);

create table public.stage08_rating_moves (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 hoh_user_id uuid not null references auth.users(id) on delete restrict,
 target_user_id uuid not null references auth.users(id) on delete restrict,
 delta smallint not null check(delta in (-1,1)),
 created_at timestamptz not null default now(),
 unique(season_id,week_number),
 check(hoh_user_id<>target_user_id)
);

create table public.stage08_rating_snapshots (
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 housemate_user_id uuid not null references auth.users(id) on delete restrict,
 rating smallint not null check(rating between 0 and 100),
 hoh_user_id uuid references auth.users(id),
 hoh_target_user_id uuid references auth.users(id),
 hoh_delta smallint check(hoh_delta in (-1,1)),
 published_at timestamptz,
 primary key(season_id,week_number,housemate_user_id),
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade
);

create table public.stage08_eviction_results (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 vote_round_id uuid references public.stage08_vote_rounds(id) on delete restrict,
 evicted_user_ids uuid[] not null default '{}',
 vote_totals jsonb not null default '{}'::jsonb,
 hoh_user_id uuid,
 hoh_target_user_id uuid,
 hoh_delta smallint,
 published_at timestamptz not null default now(),
 unique(season_id,week_number),
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade
);

create table public.stage08_finale_results (
 season_id uuid primary key references public.seasons(id) on delete cascade,
 vote_round_id uuid not null unique references public.stage08_vote_rounds(id) on delete restrict,
 ranking jsonb not null,
 winner_user_id uuid not null references auth.users(id),
 published_at timestamptz not null default now()
);

create table public.stage08_prize_audits (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 gross_paid_kobo bigint not null,
 refunded_kobo bigint not null,
 net_paid_kobo bigint not null,
 prize_percent numeric(5,2) not null,
 prize_amount_kobo bigint not null,
 calculation jsonb not null check(jsonb_typeof(calculation)='object'),
 calculated_by uuid references auth.users(id),
 created_at timestamptz not null default now()
);

do $$
declare t text;
begin
 foreach t in array array[
 'stage08_eviction_plan','stage08_vote_settings','stage08_vote_packs','stage08_nomination_rounds',
 'stage08_nomination_ballots','stage08_nominees','stage08_vote_rounds','stage08_vote_payments',
 'stage08_vote_submissions','stage08_vote_review_holds','stage08_vote_ledger','stage08_vote_rate_events',
 'stage08_vote_payment_events','stage08_webhook_security_events','stage08_viewer_phone_claims',
 'stage08_tiebreakers','stage08_admin_alerts','stage08_housemate_ratings','stage08_rating_moves',
 'stage08_rating_snapshots','stage08_eviction_results','stage08_finale_results','stage08_prize_audits'
 ] loop execute format('alter table public.%I enable row level security',t); end loop;
end $$;

-- No direct client writes to nominations, votes, payments, ratings or results.
revoke all on public.stage08_nomination_ballots,public.stage08_nominees,public.stage08_vote_ledger,
 public.stage08_vote_payments,public.stage08_vote_payment_events,public.stage08_viewer_phone_claims,
 public.stage08_housemate_ratings,public.stage08_rating_moves,public.stage08_prize_audits from anon,authenticated;
revoke all on public.stage08_vote_settings,public.stage08_vote_packs,public.stage08_eviction_plan,
 public.stage08_nomination_rounds,public.stage08_vote_rounds,public.stage08_vote_review_holds,
 public.stage08_tiebreakers,public.stage08_admin_alerts,public.stage08_rating_snapshots,
 public.stage08_eviction_results,public.stage08_finale_results from anon,authenticated;

grant select on public.stage08_vote_packs,public.stage08_vote_rounds,public.stage08_nominees,
 public.stage08_rating_snapshots,public.stage08_eviction_results,public.stage08_finale_results to authenticated;

create policy stage08_admin_settings_read on public.stage08_vote_settings for select to authenticated using(public.is_admin());
create policy stage08_admin_packs_read on public.stage08_vote_packs for select to authenticated using(public.is_admin());
create policy stage08_admin_plan_read on public.stage08_eviction_plan for select to authenticated using(public.is_admin());
create policy stage08_admin_nomination_rounds on public.stage08_nomination_rounds for select to authenticated using(public.is_admin());
create policy stage08_admin_ballots_read on public.stage08_nomination_ballots for select to authenticated using(public.is_admin());
create policy stage08_housemate_ballot_self on public.stage08_nomination_ballots for select to authenticated using(nominator_user_id=auth.uid());
create policy stage08_admin_nominees_read on public.stage08_nominees for select to authenticated using(public.is_admin());
create policy stage08_public_nominees on public.stage08_nominees for select to authenticated
 using(exists(select 1 from public.stage08_vote_rounds v where v.season_id=stage08_nominees.season_id and v.week_number=stage08_nominees.week_number and v.status in ('open','closed','published')));
create policy stage08_admin_vote_rounds on public.stage08_vote_rounds for select to authenticated using(public.is_admin());
create policy stage08_viewer_vote_rounds on public.stage08_vote_rounds for select to authenticated
 using(coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');
create policy stage08_admin_holds on public.stage08_vote_review_holds for select to authenticated using(public.is_admin());
create policy stage08_admin_rate_events on public.stage08_vote_rate_events for select to authenticated using(public.is_admin());
create policy stage08_admin_payment_read on public.stage08_vote_payments for select to authenticated using(public.is_admin());
create policy stage08_payment_owner_read on public.stage08_vote_payments for select to authenticated using(user_id=auth.uid());
create policy stage08_admin_payment_events on public.stage08_vote_payment_events for select to authenticated using(public.is_admin());
create policy stage08_admin_webhook_security on public.stage08_webhook_security_events for select to authenticated using(public.is_admin());
create policy stage08_admin_phone_claims on public.stage08_viewer_phone_claims for select to authenticated using(public.is_admin());
create policy stage08_admin_tiebreakers on public.stage08_tiebreakers for select to authenticated using(public.is_admin());
create policy stage08_admin_alerts_read on public.stage08_admin_alerts for select to authenticated using(public.is_admin());
create policy stage08_admin_ratings_read on public.stage08_housemate_ratings for select to authenticated using(public.is_admin());
create policy stage08_admin_rating_moves_read on public.stage08_rating_moves for select to authenticated using(public.is_admin());
create policy stage08_viewer_rating_snapshots on public.stage08_rating_snapshots for select to authenticated
 using(published_at is not null and coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');
create policy stage08_admin_rating_snapshots on public.stage08_rating_snapshots for select to authenticated using(public.is_admin());
create policy stage08_viewer_eviction_results on public.stage08_eviction_results for select to authenticated using(true);
create policy stage08_viewer_finale_results on public.stage08_finale_results for select to authenticated using(true);
create policy stage08_admin_prize_audits on public.stage08_prize_audits for select to authenticated using(public.is_admin());

-- Authenticated reads are intentionally narrow; all mutations use SECURITY DEFINER RPCs.
grant select on public.stage08_vote_packs,public.stage08_vote_rounds,public.stage08_nominees,
 public.stage08_rating_snapshots,public.stage08_eviction_results,public.stage08_finale_results to authenticated;

create or replace function public.stage08_default_eviction_plan(p_weeks integer,p_start integer,p_finalists integer)
returns integer[] language plpgsql immutable set search_path=''
as $$
declare v_total integer:=p_start-p_finalists; v_slots integer:=p_weeks-2; v_base integer; v_rem integer; v_plan integer[]:='{}'; i integer; v_evictions integer;
begin
 if p_weeks<4 or p_start<2 or p_finalists<2 or p_finalists>=p_start then raise exception 'Invalid season configuration'; end if;
 v_base:=floor(v_total::numeric/v_slots)::integer; v_rem:=v_total%v_slots;
 v_plan:=array[0];
 for i in 1..v_slots loop
   v_evictions:=v_base+case when i>v_slots-v_rem then 1 else 0 end;
   v_plan:=array_append(v_plan,v_evictions);
 end loop;
 v_plan:=array_append(v_plan,0);
 return v_plan;
end $$;

create or replace function public.stage08_is_immunity_week(p_season_id uuid,p_week_number smallint)
returns boolean language sql stable security definer set search_path=''
as $$
 select p_week_number>=s.season_weeks-s.immunity_weeks and p_week_number<s.season_weeks
 from public.seasons s where s.id=p_season_id
$$;

create or replace function public.stage08_initialize_season(p_season_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare s public.seasons; p integer[]; i integer;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 select * into s from public.seasons where id=p_season_id for update;
 if not found then raise exception 'Season not found'; end if;
 p:=public.stage08_default_eviction_plan(s.season_weeks,s.housemates_start,s.finalists);
 insert into public.stage08_vote_settings(season_id) values(p_season_id) on conflict do nothing;
 for i in 1..s.season_weeks loop
   insert into public.stage08_eviction_plan(season_id,week_number,evictions_scheduled)
   values(p_season_id,i,p[i]) on conflict(season_id,week_number) do nothing;
 end loop;
 insert into public.stage08_housemate_ratings(season_id,housemate_user_id,rating)
 select p_season_id,h.user_id,50 from public.housemates h where h.season_id=p_season_id
 on conflict(season_id,housemate_user_id) do nothing;
end $$;
revoke all on function public.stage08_initialize_season(uuid) from public,anon;
grant execute on function public.stage08_initialize_season(uuid) to authenticated;

create or replace function public.stage08_sync_housemate_rating()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 insert into public.stage08_housemate_ratings(season_id,housemate_user_id,rating)
 values(new.season_id,new.user_id,50) on conflict(season_id,housemate_user_id) do nothing;
 return new;
end $$;
create trigger stage08_housemate_rating_seed after insert on public.housemates
for each row execute function public.stage08_sync_housemate_rating();

create or replace function public.stage08_guard_tiebreaker_attempt()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_type text;
begin
 select session_type into v_type from public.game_sessions where id=new.session_id;
 if v_type in ('nomination_tiebreaker','vote_tiebreaker','finale_tiebreaker')
   and not exists(select 1 from public.stage08_tiebreakers t where t.session_id=new.session_id and new.user_id=any(t.candidate_user_ids)) then
   raise exception using errcode='42501',message='Only the tied housemates may enter this tiebreaker';
 end if;
 return new;
end $$;
create trigger stage08_tiebreaker_attempt_guard before insert on public.game_attempts
for each row execute function public.stage08_guard_tiebreaker_attempt();

-- Append-only vote ledger: corrections are new rows, never UPDATE or DELETE.
create or replace function public.stage08_reject_ledger_mutation()
returns trigger language plpgsql set search_path=''
as $$ begin raise exception using errcode='55000',message='Stage 8 vote ledger is append-only'; end $$;
create trigger stage08_vote_ledger_append_only before update or delete on public.stage08_vote_ledger
for each row execute function public.stage08_reject_ledger_mutation();

create or replace function public.stage08_update_vote_settings(
 p_season_id uuid,p_settings jsonb
) returns void language plpgsql security definer set search_path=''
as $$
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if jsonb_typeof(p_settings)<>'object' then raise exception 'Settings must be an object'; end if;
 update public.stage08_vote_settings set
  vote_price_ngn=coalesce((p_settings->>'vote_price_ngn')::numeric,vote_price_ngn),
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
  live_payments_enabled=coalesce((p_settings->>'live_payments_enabled')::boolean,live_payments_enabled),
  updated_at=clock_timestamp()
 where season_id=p_season_id;
 if not found then raise exception 'Stage 8 settings not initialized for season'; end if;
end $$;
revoke all on function public.stage08_update_vote_settings(uuid,jsonb) from public,anon;
grant execute on function public.stage08_update_vote_settings(uuid,jsonb) to authenticated;

create or replace function public.stage08_upsert_vote_pack(
 p_season_id uuid,p_pack_code text,p_label text,p_vote_quantity integer,p_price_ngn numeric,p_active boolean default false,p_test_only boolean default true
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_vote_quantity<1 or p_price_ngn<50 or nullif(btrim(p_pack_code),'') is null or nullif(btrim(p_label),'') is null then raise exception 'Invalid vote pack'; end if;
 insert into public.stage08_vote_packs(season_id,pack_code,label,vote_quantity,price_ngn,active,test_only)
 values(p_season_id,btrim(p_pack_code),btrim(p_label),p_vote_quantity,p_price_ngn,p_active,p_test_only)
 on conflict(season_id,pack_code) do update set label=excluded.label,vote_quantity=excluded.vote_quantity,
 price_ngn=excluded.price_ngn,active=excluded.active,test_only=excluded.test_only,updated_at=clock_timestamp()
 returning id into v_id;
 return v_id;
end $$;
revoke all on function public.stage08_upsert_vote_pack(uuid,text,text,integer,numeric,boolean,boolean) from public,anon;
grant execute on function public.stage08_upsert_vote_pack(uuid,text,text,integer,numeric,boolean,boolean) to authenticated;

create or replace function public.stage08_claim_verified_phone(p_user_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare v_phone text; v_confirmed timestamptz;
begin
 select phone,phone_confirmed_at into v_phone,v_confirmed from auth.users where id=p_user_id;
 if v_phone is null or v_confirmed is null then raise exception using errcode='42501',message='A verified phone number is required to vote'; end if;
 insert into public.stage08_viewer_phone_claims(user_id,phone_e164,verified_at)
 values(p_user_id,v_phone,v_confirmed)
 on conflict(user_id) do update set phone_e164=excluded.phone_e164,verified_at=excluded.verified_at;
exception when unique_violation then
 raise exception using errcode='23505',message='This verified phone number is already linked to another voting account';
end $$;
revoke all on function public.stage08_claim_verified_phone(uuid) from public,anon,authenticated;
grant execute on function public.stage08_claim_verified_phone(uuid) to service_role;

create or replace function public.stage08_open_tiebreaker(
 p_season_id uuid,p_week_number smallint,p_tie_kind text,p_candidate_user_ids uuid[],p_context jsonb
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_session_type text; v_game uuid; v_session uuid; v_tie uuid; v_variant smallint;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if cardinality(p_candidate_user_ids)<2 or p_tie_kind not in ('nomination','eviction','finale') then raise exception 'Invalid tiebreaker candidates or kind'; end if;
 v_session_type:=case p_tie_kind when 'nomination' then 'nomination_tiebreaker' when 'eviction' then 'vote_tiebreaker' else 'finale_tiebreaker' end;
 select t.id into v_tie from public.stage08_tiebreakers t where t.season_id=p_season_id and t.week_number=p_week_number and t.tie_kind=p_tie_kind and t.status in ('open','admin_decision_required');
 if v_tie is not null then return v_tie; end if;
 select tiebreaker_game_id into v_game from public.stage08_vote_settings where season_id=p_season_id;
 if v_game is null then select id into v_game from public.game_catalog where enabled order by slug limit 1; end if;
 if v_game is null then raise exception 'No enabled Stage 5 game is available for the tiebreaker'; end if;
 select coalesce(max(session_variant),-1)+1 into v_variant from public.game_sessions where season_id=p_season_id and week_number=p_week_number and session_type=v_session_type;
 insert into public.game_sessions(season_id,week_number,session_type,game_id,status,opens_at,closes_at,challenge_payload,session_variant)
 values(p_season_id,p_week_number,v_session_type,v_game,'open',clock_timestamp(),clock_timestamp()+interval '60 seconds',
  jsonb_build_object('tied_users',to_jsonb(p_candidate_user_ids),'stage08',true),v_variant)
 returning id into v_session;
 insert into public.stage08_tiebreakers(season_id,week_number,tie_kind,session_id,candidate_user_ids,remaining_tied_user_ids,context)
 values(p_season_id,p_week_number,p_tie_kind,v_session,p_candidate_user_ids,p_candidate_user_ids,coalesce(p_context,'{}'::jsonb))
 returning id into v_tie;
 update public.game_sessions set challenge_payload=challenge_payload||jsonb_build_object('stage08_tiebreaker_id',v_tie) where id=v_session;
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 values(p_season_id,p_week_number,'stage08_tiebreaker_opened','warning',jsonb_build_object('tiebreaker_id',v_tie,'kind',p_tie_kind,'candidate_user_ids',p_candidate_user_ids));
 return v_tie;
end $$;
revoke all on function public.stage08_open_tiebreaker(uuid,smallint,text,uuid[],jsonb) from public,anon,authenticated;
grant execute on function public.stage08_open_tiebreaker(uuid,smallint,text,uuid[],jsonb) to service_role;

create or replace function public.stage08_open_nomination_round(p_season_id uuid,p_week_number smallint)
returns uuid language plpgsql security definer set search_path=''
as $$
declare s public.seasons; w public.season_weeks; v_e integer; v_open timestamptz; v_close timestamptz; v_show timestamptz; v_round uuid; v_immunity boolean; v_hoh uuid; v_saved uuid;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into s from public.seasons where id=p_season_id;
 select * into w from public.season_weeks where season_id=p_season_id and week_number=p_week_number;
 select evictions_scheduled into v_e from public.stage08_eviction_plan where season_id=p_season_id and week_number=p_week_number;
 if not found or w.opened_at is null then raise exception 'Season week or eviction plan not initialized'; end if;
 if v_e=0 or p_week_number=s.season_weeks then return null; end if;
 v_immunity:=public.stage08_is_immunity_week(p_season_id,p_week_number);
 v_open:=((w.opened_at at time zone 'Africa/Lagos')::date+4+(s.schedule_wat->>'friday_nominations')::time) at time zone 'Africa/Lagos';
 v_close:=((w.opened_at at time zone 'Africa/Lagos')::date+5+(s.schedule_wat->>'saturday_voting')::time) at time zone 'Africa/Lagos';
 v_show:=((w.opened_at at time zone 'Africa/Lagos')::date+6+(s.schedule_wat->>'sunday_eviction')::time) at time zone 'Africa/Lagos';
 insert into public.stage08_nomination_rounds(season_id,week_number,round_type,status,opens_at,closes_at,evictions_scheduled,nominee_target)
 values(p_season_id,p_week_number,case when v_immunity then 'immunity' else 'normal' end,
  case when v_immunity then 'finalized' else 'open' end,v_open,v_close,v_e,case when v_immunity then 0 else v_e+2 end)
 on conflict(season_id,week_number) do update set season_id=excluded.season_id
 returning id into v_round;
 if v_immunity then
  select hoh_user_id,saved_housemate_user_id into v_hoh,v_saved from public.weekly_state where season_id=p_season_id and week_number=p_week_number;
  if v_hoh is null then raise exception 'Immunity week cannot open without the HOH'; end if;
  insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source)
  select v_round,p_season_id,p_week_number,h.user_id,'immunity_auto'
  from public.housemates h where h.season_id=p_season_id and h.status='active' and h.user_id<>v_hoh
   and (v_saved is null or h.user_id<>v_saved)
  on conflict(round_id,nominee_user_id) do nothing;
  update public.stage08_nomination_rounds set finalized_at=clock_timestamp() where id=v_round;
 end if;
 return v_round;
end $$;
revoke all on function public.stage08_open_nomination_round(uuid,smallint) from public,anon,authenticated;
grant execute on function public.stage08_open_nomination_round(uuid,smallint) to service_role;

create or replace function public.stage08_submit_nomination(
 p_round_id uuid,p_first_choice uuid,p_second_choice uuid
) returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_nomination_rounds; v_user uuid:=auth.uid(); v_hoh uuid;
begin
 if v_user is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'housemate' then raise exception using errcode='42501',message='Housemate role required'; end if;
 select * into r from public.stage08_nomination_rounds where id=p_round_id for update;
 if not found or r.status<>'open' or r.round_type<>'normal' or clock_timestamp()<r.opens_at or clock_timestamp()>=r.closes_at then raise exception 'Nominations are not open'; end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=r.season_id and week_number=r.week_number;
 if v_user=v_hoh then raise exception using errcode='42501',message='The HOH cannot submit nominations'; end if;
 if p_first_choice=p_second_choice or p_first_choice=v_user or p_second_choice=v_user or p_first_choice=v_hoh or p_second_choice=v_hoh then raise exception 'Choose two different eligible housemates; self and HOH are not eligible'; end if;
 if (select count(*) from public.housemates where season_id=r.season_id and status='active' and user_id in (p_first_choice,p_second_choice))<>2 then raise exception 'Both nominees must be active housemates'; end if;
 insert into public.stage08_nomination_ballots(round_id,season_id,week_number,nominator_user_id,first_choice_user_id,second_choice_user_id)
 values(r.id,r.season_id,r.week_number,v_user,p_first_choice,p_second_choice);
end $$;
revoke all on function public.stage08_submit_nomination(uuid,uuid,uuid) from public,anon;
grant execute on function public.stage08_submit_nomination(uuid,uuid,uuid) to authenticated;

create or replace function public.stage08_admin_add_nominee(p_round_id uuid,p_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare r public.stage08_nomination_rounds; v_hoh uuid;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reason is required'; end if;
 select * into r from public.stage08_nomination_rounds where id=p_round_id for update;
 if not found or r.status in ('published','cancelled') then raise exception 'Nomination round not editable'; end if;
 select hoh_user_id into v_hoh from public.weekly_state where season_id=r.season_id and week_number=r.week_number;
 if p_user_id=v_hoh then raise exception 'The HOH cannot be nominated or evicted'; end if;
 if not exists(select 1 from public.housemates where season_id=r.season_id and user_id=p_user_id and status='active') then raise exception 'Only active housemates can be added'; end if;
 insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,admin_reason,added_by)
 values(r.id,r.season_id,r.week_number,p_user_id,'admin',btrim(p_reason),auth.uid())
 on conflict(round_id,nominee_user_id) do nothing;
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 values(r.season_id,r.week_number,'admin_nominee_added','info',jsonb_build_object('housemate_user_id',p_user_id,'reason',btrim(p_reason),'added_by',auth.uid()));
end $$;
revoke all on function public.stage08_admin_add_nominee(uuid,uuid,text) from public,anon;
grant execute on function public.stage08_admin_add_nominee(uuid,uuid,text) to authenticated;

create or replace function public.stage08_finalize_nominations(p_round_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_nomination_rounds; v_cutoff integer; v_above integer; v_slots integer; v_tied uuid[]; v_tie uuid;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into r from public.stage08_nomination_rounds where id=p_round_id for update;
 if not found or r.round_type<>'normal' or r.status not in ('open','tiebreaker_pending') or clock_timestamp()<r.closes_at then raise exception 'Nominations are not ready to finalize'; end if;
 if r.status='tiebreaker_pending' then return jsonb_build_object('status','tiebreaker_pending','tiebreaker_id',r.tiebreaker_id); end if;
 if (select count(*) from public.stage08_nomination_ballots where round_id=r.id)=0 then
  update public.stage08_nomination_rounds set status='blocked' where id=r.id;
  insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
  values(r.season_id,r.week_number,'no_nomination_ballots','critical',jsonb_build_object('round_id',r.id));
  return jsonb_build_object('status','blocked','reason','No nomination ballots');
 end if;
 with points as (
  select nominee, sum(score)::integer points from (
   select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
   union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
  ) x group by nominee
 )
 select points into v_cutoff from points order by points desc,nominee offset r.nominee_target-1 limit 1;
 if v_cutoff is null then raise exception 'Not enough nomination candidates to fill nominee target'; end if;
 with points as (
  select nominee,sum(score)::integer points from (
   select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
   union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
  ) x group by nominee
 )
 select count(*) filter(where points>v_cutoff),array_agg(nominee order by nominee) filter(where points=v_cutoff)
 into v_above,v_tied from points;
 v_slots:=r.nominee_target-v_above;
 with points as (
  select nominee,sum(score)::integer points from (
   select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
   union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
  ) x group by nominee
 )
 insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,nomination_points)
 select r.id,r.season_id,r.week_number,nominee,'ballot',points from points where points>v_cutoff
 on conflict(round_id,nominee_user_id) do nothing;
 if cardinality(v_tied)>v_slots then
  v_tie:=public.stage08_open_tiebreaker(r.season_id,r.week_number,'nomination',v_tied,jsonb_build_object('round_id',r.id,'slots',v_slots,'cutoff_points',v_cutoff));
  update public.stage08_nomination_rounds set status='tiebreaker_pending',tiebreaker_id=v_tie where id=r.id;
  return jsonb_build_object('status','tiebreaker_pending','tiebreaker_id',v_tie,'tied_user_ids',v_tied);
 end if;
 with points as (
  select nominee,sum(score)::integer points from (
   select first_choice_user_id nominee,2 score from public.stage08_nomination_ballots where round_id=r.id
   union all select second_choice_user_id nominee,1 score from public.stage08_nomination_ballots where round_id=r.id
  ) x group by nominee
 )
 insert into public.stage08_nominees(round_id,season_id,week_number,nominee_user_id,source,nomination_points)
 select r.id,r.season_id,r.week_number,nominee,'ballot',points from points where points=v_cutoff
 order by nominee limit v_slots
 on conflict(round_id,nominee_user_id) do nothing;
 update public.stage08_nomination_rounds set status='finalized',finalized_at=clock_timestamp() where id=r.id;
 return jsonb_build_object('status','finalized','nominee_count',(select count(*) from public.stage08_nominees where round_id=r.id));
end $$;
revoke all on function public.stage08_finalize_nominations(uuid) from public,anon,authenticated;
grant execute on function public.stage08_finalize_nominations(uuid) to service_role;

create or replace function public.stage08_cast_votes(
 p_round_id uuid,p_idempotency_key uuid,p_allocations jsonb,p_ip_hash text default null,p_device_hash text default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds; s public.stage08_vote_settings; v_user uuid:=auth.uid();
 v_units integer:=0; v_balance integer; v_free integer; v_remaining integer; v_take integer;
 v_item jsonb; v_candidate uuid; v_hold uuid; v_reasons text[]:='{}'; v_submission uuid;
 v_phone text; v_created timestamptz; v_ip_count integer; v_multi integer; v_device_multi integer; v_new_units integer;
 v_spike numeric; v_avg numeric; p record;
begin
 if v_user is null or coalesce(auth.jwt()->'app_metadata'->>'role','')<>'viewer' then raise exception using errcode='42501',message='Verified viewer account required'; end if;
 if jsonb_typeof(p_allocations)<>'array' or jsonb_array_length(p_allocations)=0 then raise exception 'At least one vote allocation is required'; end if;
 select * into r from public.stage08_vote_rounds where id=p_round_id for update;
 if not found or r.status<>'open' or clock_timestamp()<r.opens_at or clock_timestamp()>=r.closes_at then raise exception 'Voting is not open'; end if;
 perform public.stage08_claim_verified_phone(v_user);
 select * into s from public.stage08_vote_settings where season_id=r.season_id;
 if not found then raise exception 'Vote settings missing'; end if;
 select created_at into v_created from auth.users where id=v_user;
 select coalesce(sum(vote_delta),0)::integer into v_balance from public.stage08_vote_ledger where round_id=r.id and user_id=v_user;
 select coalesce(sum(vote_delta),0)::integer into v_free from public.stage08_vote_ledger where round_id=r.id and user_id=v_user and funding_source='free';
 for v_item in select value from jsonb_array_elements(p_allocations) loop
  v_candidate:=(v_item->>'nominee_user_id')::uuid;
  v_take:=(v_item->>'votes')::integer;
  if v_take is null or v_take<1 or not (v_candidate=any(r.nominee_user_ids)) then raise exception 'Invalid nominee allocation'; end if;
  v_units:=v_units+v_take;
 end loop;
 if v_units>v_balance then raise exception using errcode='22023',message='Insufficient vote balance'; end if;
 if (select count(*) from jsonb_array_elements(p_allocations))<>(select count(distinct (value->>'nominee_user_id')::uuid) from jsonb_array_elements(p_allocations)) then raise exception 'Duplicate nominee allocations are not allowed'; end if;
 if (select count(*) from public.stage08_vote_rate_events where user_id=v_user and created_at>clock_timestamp()-interval '1 minute')>=s.account_submissions_per_minute then
  raise exception using errcode='42900',message='Vote submission rate limit exceeded';
 end if;
 insert into public.stage08_vote_submissions(round_id,user_id,idempotency_key) values(r.id,v_user,p_idempotency_key)
 on conflict(round_id,user_id,idempotency_key) do nothing returning id into v_submission;
 if v_submission is null then return jsonb_build_object('status','duplicate','credited',false); end if;
 insert into public.stage08_vote_rate_events(round_id,user_id,ip_hash,device_hash,submitted_units)
 values(r.id,v_user,p_ip_hash,p_device_hash,v_units);
 if p_ip_hash is not null then
  select count(*) into v_ip_count from public.stage08_vote_rate_events where ip_hash=p_ip_hash and created_at>clock_timestamp()-interval '1 minute';
  if v_ip_count>s.ip_review_submissions_per_minute then v_reasons:=array_append(v_reasons,'ip_submission_burst'); end if;
  select count(distinct user_id) into v_multi from public.stage08_vote_rate_events where ip_hash=p_ip_hash and created_at>clock_timestamp()-make_interval(mins=>s.multi_account_window_minutes);
  if s.risk_thresholds_approved and v_multi>=s.multi_account_ip_count then v_reasons:=array_append(v_reasons,'multiple_accounts_same_ip'); end if;
 end if;
 if p_device_hash is not null and s.risk_thresholds_approved then
  select count(distinct user_id) into v_device_multi from public.stage08_vote_rate_events where device_hash=p_device_hash and created_at>clock_timestamp()-make_interval(mins=>s.multi_account_window_minutes);
  if v_device_multi>=s.multi_account_device_count then v_reasons:=array_append(v_reasons,'multiple_accounts_same_device'); end if;
 end if;
 if s.risk_thresholds_approved and v_created>clock_timestamp()-make_interval(hours=>s.new_account_age_hours) and v_units>s.new_account_units_threshold then
  v_reasons:=array_append(v_reasons,'new_account_high_vote_units');
 end if;
 if s.risk_thresholds_approved then
  select count(*) into v_ip_count from public.stage08_vote_rate_events where user_id=v_user and created_at>clock_timestamp()-interval '5 minutes';
  select coalesce(avg(cnt),0) into v_avg from (
   select date_trunc('minute',created_at) m,count(*) cnt from public.stage08_vote_rate_events
   where user_id=v_user and created_at>clock_timestamp()-interval '65 minutes' and created_at<=clock_timestamp()-interval '5 minutes'
   group by 1
  ) q;
  v_spike:=case when v_avg=0 then s.spike_min_submissions else v_avg*5*s.spike_multiplier end;
  if v_ip_count>=s.spike_min_submissions and v_ip_count>=v_spike then v_reasons:=array_append(v_reasons,'abnormal_account_spike'); end if;
 end if;
 if cardinality(v_reasons)>0 then
  insert into public.stage08_vote_review_holds(round_id,user_id,submission_id,reason_codes)
  values(r.id,v_user,v_submission,v_reasons) returning id into v_hold;
 end if;
 -- Free votes are consumed first; purchased vote lots are consumed oldest first.
 for v_item in select value from jsonb_array_elements(p_allocations) loop
  v_candidate:=(v_item->>'nominee_user_id')::uuid; v_remaining:=(v_item->>'votes')::integer;
  v_take:=least(v_remaining,greatest(v_free,0));
  if v_take>0 then
   insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,funding_source,submission_id,hold_id)
   values(r.season_id,r.id,v_user,'cast',-v_take,v_candidate,v_take,'free',v_submission,v_hold);
   v_remaining:=v_remaining-v_take; v_free:=v_free-v_take;
  end if;
  for p in
   select source_payment_id,sum(vote_delta)::integer available
   from public.stage08_vote_ledger where round_id=r.id and user_id=v_user and funding_source='paid' and source_payment_id is not null
   group by source_payment_id having sum(vote_delta)>0 order by min(created_at)
  loop
   exit when v_remaining=0;
   v_take:=least(v_remaining,p.available);
   if v_take>0 then
    insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_user_id,candidate_vote_delta,funding_source,source_payment_id,submission_id,hold_id)
    values(r.season_id,r.id,v_user,'cast',-v_take,v_candidate,v_take,'paid',p.source_payment_id,v_submission,v_hold);
    v_remaining:=v_remaining-v_take;
   end if;
  end loop;
  if v_remaining>0 then raise exception 'Vote balance allocation failed'; end if;
 end loop;
 return jsonb_build_object('status',case when v_hold is null then 'accepted' else 'held_for_review' end,'submission_id',v_submission,'hold_id',v_hold);
end $$;
revoke all on function public.stage08_cast_votes(uuid,uuid,jsonb,text,text) from public,anon;
grant execute on function public.stage08_cast_votes(uuid,uuid,jsonb,text,text) to authenticated;

create or replace function public.stage08_review_vote_hold(p_hold_id uuid,p_action text,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare h public.stage08_vote_review_holds;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 if p_action not in ('release','void') or nullif(btrim(p_reason),'') is null then raise exception 'Choose release or void and provide a reason'; end if;
 select * into h from public.stage08_vote_review_holds where id=p_hold_id for update;
 if not found or h.status<>'open' then raise exception 'Review hold is not open'; end if;
 if p_action='void' then
  insert into public.stage08_vote_ledger(season_id,round_id,user_id,entry_type,vote_delta,candidate_vote_delta,funding_source,metadata)
  select l.season_id,l.round_id,l.user_id,'refund_reversal',-l.vote_delta,0,l.funding_source,
   jsonb_build_object('voided_hold_id',h.id,'reason',btrim(p_reason))
  from public.stage08_vote_ledger l where l.hold_id=h.id and l.entry_type='cast';
 end if;
 update public.stage08_vote_review_holds set status=case when p_action='release' then 'released' else 'voided' end,
  reviewed_by=auth.uid(),review_reason=btrim(p_reason),reviewed_at=clock_timestamp() where id=h.id;
end $$;
revoke all on function public.stage08_review_vote_hold(uuid,text,text) from public,anon;
grant execute on function public.stage08_review_vote_hold(uuid,text,text) to authenticated;

commit;