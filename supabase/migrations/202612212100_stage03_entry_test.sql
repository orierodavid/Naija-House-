-- Stage 3 entry test. Depends on Stage 2; does not modify Stage 2 objects.
begin;
create table public.entry_test_settings (
 id boolean primary key default true check(id), enabled boolean not null default true,
 max_attempts_per_applicant smallint not null default 2 check(max_attempts_per_applicant between 1 and 10),
 updated_at timestamptz not null default now(), updated_by uuid references auth.users(id)
);
insert into public.entry_test_settings(id) values(true) on conflict(id) do nothing;
create table public.entry_test_results (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 season_id uuid, attempt_number smallint not null check(attempt_number>0),
 answers jsonb not null check(jsonb_typeof(answers)='array' and jsonb_array_length(answers)=9),
 trait_scores jsonb not null check(jsonb_typeof(trait_scores)='object'),
 preferred_trait_group public.trait_group not null,
 preferred_character_id uuid not null references public.characters(id) on delete restrict,
 submitted_at timestamptz not null default now(), unique(user_id,attempt_number)
);
create index entry_test_results_user_idx on public.entry_test_results(user_id,submitted_at desc);
alter table public.entry_test_settings enable row level security;
alter table public.entry_test_results enable row level security;
create policy entry_settings_read on public.entry_test_settings for select to anon,authenticated using(enabled or public.is_admin());
create policy entry_settings_admin on public.entry_test_settings for all to authenticated using(public.is_admin()) with check(public.is_admin());
create policy entry_results_owner_read on public.entry_test_results for select to authenticated using(user_id=(select auth.uid()));
create policy entry_results_admin_read on public.entry_test_results for select to authenticated using(public.is_admin());
grant select on public.entry_test_settings to anon,authenticated;
grant insert,update,delete on public.entry_test_settings to authenticated;
grant select on public.entry_test_results to authenticated;
revoke all on public.entry_test_results from anon;
revoke insert,update,delete on public.entry_test_results from anon,authenticated;

create or replace function public.record_entry_test_result(
 p_user_id uuid,p_season_id uuid,p_answers jsonb,p_trait_scores jsonb,
 p_preferred_trait_group public.trait_group,p_preferred_character_slug text
) returns public.entry_test_results
language plpgsql security definer set search_path=''
as $fn$
declare v_limit smallint; v_attempt smallint; v_character_id uuid; v_result public.entry_test_results;
begin
 if auth.role()<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 if p_user_id is null or jsonb_typeof(p_answers)<>'array' or jsonb_array_length(p_answers)<>9
 or jsonb_typeof(p_trait_scores)<>'object' then raise exception using errcode='22023',message='Invalid submission'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,3));
 select max_attempts_per_applicant into v_limit from public.entry_test_settings where id=true and enabled=true for update;
 if v_limit is null then raise exception using errcode='55000',message='Entry test is closed'; end if;
 select coalesce(max(attempt_number),0)+1 into v_attempt from public.entry_test_results where user_id=p_user_id;
 if v_attempt>v_limit then raise exception using errcode='P0001',message='Retake limit reached'; end if;
 if (p_trait_scores->>'chaos') !~ '^[0-8]$' or (p_trait_scores->>'charm') !~ '^[0-8]$'
 or (p_trait_scores->>'strategy') !~ '^[0-8]$' or (p_trait_scores->>'temper') !~ '^[0-8]$'
 or ((p_trait_scores->>'chaos')::int+(p_trait_scores->>'charm')::int+(p_trait_scores->>'strategy')::int+(p_trait_scores->>'temper')::int)<>8
 then raise exception using errcode='22023',message='Invalid trait totals'; end if;
 select id into v_character_id from public.characters where slug=p_preferred_character_slug
 and trait_group=p_preferred_trait_group and active order by catalog_version desc limit 1;
 if v_character_id is null then raise exception using errcode='22023',message='Character not in selected group'; end if;
 insert into public.entry_test_results(user_id,season_id,attempt_number,answers,trait_scores,preferred_trait_group,preferred_character_id)
 values(p_user_id,p_season_id,v_attempt,p_answers,p_trait_scores,p_preferred_trait_group,v_character_id)
 returning * into v_result;
 return v_result;
end;$fn$;
revoke all on function public.record_entry_test_result(uuid,uuid,jsonb,jsonb,public.trait_group,text) from public,anon,authenticated;
grant execute on function public.record_entry_test_result(uuid,uuid,jsonb,jsonb,public.trait_group,text) to service_role;

create or replace function public.admin_assign_entry_character(p_result_id uuid,p_season_id uuid,p_user_id uuid,p_character_id uuid)
returns public.character_assignments language plpgsql security definer set search_path=''
as $fn$
declare v_assignment public.character_assignments;
begin
 if not coalesce(public.is_admin(),false) then raise exception using errcode='42501',message='Only admins can assign housemates'; end if;
 if not exists(select 1 from public.entry_test_results where id=p_result_id and user_id=p_user_id)
 then raise exception using errcode='22023',message='Applicant result does not match user'; end if;
 if not exists(select 1 from public.characters where id=p_character_id and active)
 then raise exception using errcode='22023',message='Character is not active'; end if;
 insert into public.character_assignments(season_id,character_id,user_id) values(p_season_id,p_character_id,p_user_id)
 on conflict(season_id,user_id) do update set character_id=excluded.character_id returning * into v_assignment;
 return v_assignment;
end;$fn$;
revoke all on function public.admin_assign_entry_character(uuid,uuid,uuid,uuid) from public,anon;
grant execute on function public.admin_assign_entry_character(uuid,uuid,uuid,uuid) to authenticated;
commit;