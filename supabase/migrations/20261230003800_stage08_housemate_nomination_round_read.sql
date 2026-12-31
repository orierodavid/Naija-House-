begin;

-- Keep the active-housemate predicate available in a clean replay even if an
-- earlier environment omitted the Stage 4 helper. SECURITY DEFINER avoids
-- recursion through the housemates table's own RLS policies.
create or replace function public.is_housemate_in_season(p_season_id uuid)
returns boolean
language sql
stable
security definer
set search_path=''
as $$
  select exists (
    select 1
    from public.housemates h
    where h.season_id = p_season_id
      and h.user_id = auth.uid()
      and h.status = 'active'
  );
$$;

revoke all on function public.is_housemate_in_season(uuid) from public, anon;
grant execute on function public.is_housemate_in_season(uuid) to authenticated;

-- Active housemates need to read nomination-round metadata to submit their
-- private ballots. Ballot rows remain protected by their separate RLS policies.
drop policy if exists stage08_housemate_nomination_rounds on public.stage08_nomination_rounds;
create policy stage08_housemate_nomination_rounds
on public.stage08_nomination_rounds
for select
to authenticated
using (public.is_housemate_in_season(season_id));

commit;
