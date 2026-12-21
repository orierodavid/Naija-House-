-- Stage 3 hardening: keep scoring metadata private and grant only required service access.
begin;

grant select on public.characters to service_role;
grant select, insert on public.entry_test_results to service_role;

-- Applicants/admins can read safe result fields only. trait_scores stays server-side.
revoke select on public.entry_test_results from authenticated;
grant select (
 id,user_id,season_id,attempt_number,answers,preferred_trait_group,
 preferred_character_id,submitted_at
) on public.entry_test_results to authenticated;

create or replace function public.record_entry_test_result(
 p_user_id uuid,p_season_id uuid,p_answers jsonb,p_trait_scores jsonb,
 p_preferred_trait_group public.trait_group,p_preferred_character_slug text
) returns public.entry_test_results
language plpgsql security definer set search_path=''
as $fn$
declare v_limit smallint; v_attempt smallint; v_character_id uuid; v_result public.entry_test_results;
begin
 if coalesce(auth.jwt()->>'role','')<>'service_role' then
  raise exception using errcode='42501',message='Service role required';
 end if;
 if p_user_id is null or jsonb_typeof(p_answers)<>'array' or jsonb_array_length(p_answers)<>9
 or jsonb_typeof(p_trait_scores)<>'object' or jsonb_object_length(p_trait_scores)<>4
 or (p_trait_scores - array['chaos','charm','strategy','temper'])<>'{}'::jsonb then
  raise exception using errcode='22023',message='Invalid submission';
 end if;
 if coalesce(p_trait_scores->>'chaos','') !~ '^(0|[1-8])$'
 or coalesce(p_trait_scores->>'charm','') !~ '^(0|[1-8])$'
 or coalesce(p_trait_scores->>'strategy','') !~ '^(0|[1-8])$'
 or coalesce(p_trait_scores->>'temper','') !~ '^(0|[1-8])$'
 or ((p_trait_scores->>'chaos')::int+(p_trait_scores->>'charm')::int+
     (p_trait_scores->>'strategy')::int+(p_trait_scores->>'temper')::int)<>8 then
  raise exception using errcode='22023',message='Invalid trait totals';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,3));
 select max_attempts_per_applicant into v_limit
 from public.entry_test_settings where id=true and enabled=true;
 if v_limit is null then raise exception using errcode='55000',message='Entry test is closed'; end if;
 select coalesce(max(attempt_number),0)+1 into v_attempt
 from public.entry_test_results where user_id=p_user_id;
 if v_attempt>v_limit then raise exception using errcode='P0001',message='Retake limit reached'; end if;
 select id into v_character_id from public.characters
 where slug=p_preferred_character_slug and trait_group=p_preferred_trait_group and active
 order by catalog_version desc limit 1;
 if v_character_id is null then
  raise exception using errcode='22023',message='Character not in selected group';
 end if;
 insert into public.entry_test_results(
  user_id,season_id,attempt_number,answers,trait_scores,preferred_trait_group,preferred_character_id
 ) values(p_user_id,p_season_id,v_attempt,p_answers,p_trait_scores,p_preferred_trait_group,v_character_id)
 returning * into v_result;
 return v_result;
end;$fn$;

commit;