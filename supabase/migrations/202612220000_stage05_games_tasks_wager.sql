begin;

create extension if not exists pg_cron with schema pg_catalog;

create table public.game_catalog (
 id uuid primary key default gen_random_uuid(),
 slug text not null unique,
 engine_key text not null,
 content_set text not null,
 title text not null,
 category text not null,
 public_config jsonb not null default '{}'::jsonb check(jsonb_typeof(public_config)='object'),
 enabled boolean not null default true,
 created_at timestamptz not null default now(),
 unique(engine_key,content_set)
);
create table public.game_answer_keys (
 game_id uuid primary key references public.game_catalog(id) on delete cascade,
 answer_key jsonb not null check(jsonb_typeof(answer_key)='object'),
 scoring_version integer not null default 1,
 updated_at timestamptz not null default now()
);
create table public.season_game_pool (
 season_id uuid not null references public.seasons(id) on delete cascade,
 game_id uuid not null references public.game_catalog(id) on delete restrict,
 pool_status text not null default 'available' check(pool_status in ('available','used')),
 first_started_at timestamptz,
 last_mode text check(last_mode in ('hoh','wager')),
 primary key(season_id,game_id),
 check((pool_status='available' and first_started_at is null) or (pool_status='used' and first_started_at is not null))
);
create table public.game_sessions (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 session_type text not null check(session_type in ('hoh','wager','hoh_tiebreaker','wager_tiebreaker')),
 game_id uuid not null references public.game_catalog(id),
 status text not null default 'scheduled' check(status in ('scheduled','open','scoring','tiebreaker_pending','completed','failed','cancelled')),
 opens_at timestamptz not null,
 closes_at timestamptz not null,
 started_at timestamptz,
 completed_at timestamptz,
 backup_for uuid references public.game_sessions(id),
 challenge_payload jsonb not null default '{}'::jsonb,
 result jsonb not null default '{}'::jsonb,
 created_at timestamptz not null default now(),
 unique(season_id,week_number,session_type),
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade,
 check(closes_at>opens_at)
);
create index game_sessions_due_idx on public.game_sessions(status,opens_at);
create table public.game_attempts (
 id uuid primary key default gen_random_uuid(),
 session_id uuid not null references public.game_sessions(id) on delete cascade,
 season_id uuid not null references public.seasons(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete restrict,
 started_at timestamptz not null,
 deadline_at timestamptz not null,
 submitted_at timestamptz,
 elapsed_ms integer,
 answer_payload jsonb,
 server_score integer not null default 0 check(server_score>=0),
 status text not null default 'started' check(status in ('started','submitted','absent','invalid')),
 created_at timestamptz not null default now(),
 unique(session_id,user_id),
 check((status='started' and submitted_at is null) or status<>'started')
);
create table public.wager_entries (
 session_id uuid not null references public.game_sessions(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete restrict,
 choice text not null check(choice in ('entered','skipped')),
 selected_at timestamptz not null default now(),
 primary key(session_id,user_id)
);
create table public.wager_results (
 session_id uuid primary key references public.game_sessions(id) on delete cascade,
 entrants_snapshot jsonb not null check(jsonb_typeof(entrants_snapshot)='array'),
 winner_user_id uuid references auth.users(id),
 loser_user_id uuid references auth.users(id),
 outcome text not null check(outcome in ('no_contest','decided','admin_tiebreak')),
 winner_perk_type text check(winner_perk_type in ('cosmetic','chore_swap','chore_role')),
 winner_perk_value text,
 loser_extra_chore boolean not null default false,
 decided_by uuid references auth.users(id),
 decided_reason text,
 created_at timestamptz not null default now(),
 check((winner_perk_type is null and winner_perk_value is null) or (winner_perk_type is not null and winner_perk_value is not null))
);
create table public.task_catalog (
 id uuid primary key default gen_random_uuid(),
 slug text not null unique,
 title text not null,
 instructions text not null,
 category text not null,
 house_bubble_safe boolean not null default true check(house_bubble_safe),
 enabled boolean not null default true,
 house_cred_reward integer not null default 1 check(house_cred_reward>=0),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create table public.weekly_task_assignments (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 housemate_user_id uuid not null references auth.users(id) on delete restrict,
 task_id uuid not null references public.task_catalog(id) on delete restrict,
 release_day date not null,
 assignment jsonb not null check(jsonb_typeof(assignment)='object'),
 deadline_at timestamptz not null,
 submission jsonb,
 submitted_at timestamptz,
 result text not null default 'pending' check(result in ('pending','completed','missed','rejected')),
 result_note text,
 reviewed_by uuid references auth.users(id),
 override_reason text,
 created_at timestamptz not null default now(),
 unique(season_id,week_number,release_day,housemate_user_id),
 foreign key(season_id,week_number) references public.season_weeks(season_id,week_number) on delete cascade,
 check((reviewed_by is null and override_reason is null) or (reviewed_by is not null and nullif(btrim(override_reason),'') is not null))
);
create table public.house_cred_ledger (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 housemate_user_id uuid not null references auth.users(id) on delete restrict,
 source_type text not null check(source_type in ('task_result')),
 source_id uuid not null,
 points integer not null check(points>0),
 created_at timestamptz not null default now(),
 unique(source_type,source_id)
);
create table public.stage05_scheduler_runs (
 id uuid primary key default gen_random_uuid(),
 season_id uuid not null references public.seasons(id) on delete cascade,
 week_number smallint not null,
 slot text not null check(slot in ('hoh','wager','wednesday_task','thursday_task')),
 ran_at timestamptz not null default now(),
 unique(season_id,week_number,slot)
);

do $$ declare t text; begin
 foreach t in array array['game_catalog','game_answer_keys','season_game_pool','game_sessions','game_attempts','wager_entries','wager_results','task_catalog','weekly_task_assignments','house_cred_ledger','stage05_scheduler_runs'] loop
 execute format('alter table public.%I enable row level security',t);
 end loop;
end $$;

create policy game_catalog_read on public.game_catalog for select to authenticated using(true);
create policy game_catalog_admin on public.game_catalog for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy game_keys_admin on public.game_answer_keys for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy pool_admin on public.season_game_pool for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy sessions_admin on public.game_sessions for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy sessions_housemate_read on public.game_sessions for select to authenticated using(private.is_housemate_in_season(season_id));
create policy attempts_admin on public.game_attempts for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy attempts_self on public.game_attempts for select to authenticated using(user_id=auth.uid());
create policy wager_entries_admin on public.wager_entries for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy wager_entries_self on public.wager_entries for all to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
create policy wager_results_admin on public.wager_results for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy task_catalog_read on public.task_catalog for select to authenticated using(enabled or public.is_admin());
create policy task_catalog_admin on public.task_catalog for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy tasks_admin on public.weekly_task_assignments for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy tasks_self_read on public.weekly_task_assignments for select to authenticated using(housemate_user_id=auth.uid());
create policy tasks_self_submit on public.weekly_task_assignments for update to authenticated using(housemate_user_id=auth.uid()) with check(housemate_user_id=auth.uid());
create policy cred_admin on public.house_cred_ledger for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy cred_self_read on public.house_cred_ledger for select to authenticated using(housemate_user_id=auth.uid());
create policy scheduler_admin on public.stage05_scheduler_runs for all to authenticated using(public.is_admin()) with check(public.is_admin());

grant select on public.game_catalog,public.game_sessions,public.game_attempts,public.wager_entries,public.task_catalog,public.weekly_task_assignments,public.house_cred_ledger to authenticated;
grant insert,update on public.wager_entries,public.weekly_task_assignments to authenticated;
grant select,insert,update,delete on public.game_catalog,public.game_answer_keys,public.season_game_pool,public.game_sessions,public.game_attempts,public.wager_entries,public.wager_results,public.task_catalog,public.weekly_task_assignments,public.house_cred_ledger,public.stage05_scheduler_runs to service_role;
revoke all on public.game_answer_keys,public.season_game_pool,public.wager_results,public.stage05_scheduler_runs from anon,authenticated;

-- Enforce Stage 5's immunity winner contract against the existing Stage 4 column names.
alter table public.weekly_state add constraint weekly_state_immunity_winner_matches_hoh
 check(immunity_winner_user_id is null or immunity_winner_user_id=hoh_user_id);
create or replace function private.stage05_validate_immunity_week()
returns trigger language plpgsql set search_path=''
as $$
declare v_immunity_weeks smallint; v_season_weeks smallint;
begin
 select immunity_weeks,season_weeks into v_immunity_weeks,v_season_weeks from public.seasons where id=new.season_id;
 if new.immunity_winner_user_id is not null then
   if v_immunity_weeks<=0 or new.week_number<=v_season_weeks-v_immunity_weeks then
     raise exception using errcode='23514',message='Immunity winner can only be set during an immunity week';
   end if;
 end if;
 return new;
end $$;
create trigger weekly_state_stage05_immunity_guard before insert or update of immunity_winner_user_id,week_number,season_id on public.weekly_state
for each row execute function private.stage05_validate_immunity_week();
revoke all on function private.stage05_validate_immunity_week() from public,anon,authenticated;

create or replace function public.admin_update_stage05_schedule(p_season_id uuid,p_schedule jsonb)
returns void language plpgsql security definer set search_path=''
as $$
declare v_old jsonb; v_friday text; v_thursday_deadline text;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Admin only'; end if;
 select schedule_wat into v_old from public.seasons where id=p_season_id for update;
 if not found then raise exception using errcode='P0002',message='Season not found'; end if;
 v_friday:=coalesce(p_schedule->>'friday_nominations',v_old->>'friday_nominations','17:30');
 v_thursday_deadline:=coalesce(p_schedule->>'thursday_task_deadline',v_old->>'thursday_task_deadline','23:59');
 if v_thursday_deadline !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or v_friday !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or v_thursday_deadline>=v_friday then
   raise exception using errcode='22023',message='Thursday task deadline must be earlier than Friday nominations.';
 end if;
 update public.seasons set schedule_wat=v_old||p_schedule||jsonb_build_object('timezone','Africa/Lagos') where id=p_season_id;
end $$;
revoke all on function public.admin_update_stage05_schedule(uuid,jsonb) from public,anon;
grant execute on function public.admin_update_stage05_schedule(uuid,jsonb) to authenticated;

-- Catalog has 18 distinct engine/content-set pairs for the default eight-week season.
insert into public.game_catalog(slug,engine_key,content_set,title,category,public_config) values
('danfo-memory-01','memory','bus-stops-01','Danfo Bus-Stop Memory','memory','{"rounds":3}'),
('danfo-memory-02','memory','bus-stops-02','Danfo Bus-Stop Memory: New Route','memory','{"rounds":3}'),
('market-maths-01','quick-maths','market-prices-01','Market Basket Maths','maths','{"rounds":8}'),
('market-maths-02','quick-maths','market-prices-02','Market Basket Maths: Oja Edition','maths','{"rounds":8}'),
('spot-difference-01','spot-difference','compound-01','Naija Spot the Difference','observation','{"rounds":5}'),
('spot-difference-02','spot-difference','compound-02','Naija Spot the Difference: Street Edition','observation','{"rounds":5}'),
('speed-tap-01','speed-tap','lagos-signals-01','Speed Tap: Lagos Signals','reaction','{"duration_seconds":30}'),
('speed-tap-02','speed-tap','lagos-signals-02','Speed Tap: Market Bells','reaction','{"duration_seconds":30}'),
('suya-sequence-01','sequence','suya-sticks-01','Suya Stick Sequence','sequence','{"rounds":6}'),
('suya-sequence-02','sequence','suya-sticks-02','Suya Stick Sequence: Party Pack','sequence','{"rounds":6}'),
('jollof-order-01','memory','jollof-ingredients-01','Jollof Ingredient Order','memory','{"rounds":5}'),
('jollof-order-02','memory','jollof-ingredients-02','Jollof Ingredient Order: Home Edition','memory','{"rounds":5}'),
('naija-trivia-01','trivia','everyday-life-01','Nigerian Life Trivia','trivia','{"rounds":10}'),
('naija-trivia-02','trivia','everyday-life-02','Nigerian Life Trivia: Gist Edition','trivia','{"rounds":10}'),
('market-sort-01','sorting','market-stalls-01','Market Stall Sort','sorting','{"rounds":8}'),
('market-sort-02','sorting','market-stalls-02','Market Stall Sort: Fresh Goods','sorting','{"rounds":8}'),
('traffic-pattern-01','pattern','lagos-traffic-01','Lagos Traffic Recall','pattern','{"rounds":6}'),
('traffic-pattern-02','pattern','lagos-traffic-02','Lagos Traffic Recall: Junctions','pattern','{"rounds":6}')
on conflict(slug) do nothing;

insert into public.task_catalog(slug,title,instructions,category,house_cred_reward) values
('tidy-corner','Tidy Your Corner','Neatly arrange your own assigned corner of the house. Do not enter another housemate’s private space.','chores',2),
('water-check','Water Check','Check the shared water area and report its level to the house. Do not contact anyone outside.','house',2),
('table-setting','Set the Table','Set the shared dining table neatly before the deadline.','chores',2),
('gist-recap','House Gist Recap','Write a short recap of one funny moment that happened inside the house.','creative',2),
('recycling-sort','Waste Sort','Sort the household waste into the labelled bins.','chores',2),
('market-list','Market List','Prepare a shopping list using only items already discussed inside the house.','creative',2),
('stretch-break','Stretch Break','Complete a short stretch routine and submit a simple completion note.','wellbeing',1),
('naija-riddle','Naija Riddle','Solve the riddle provided with your task assignment.','puzzle',2)
on conflict(slug) do nothing;

commit;