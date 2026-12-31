begin;

-- Active housemates need to read the nomination round metadata to submit their
-- private ballots. Ballot rows remain protected by their separate RLS policies.
drop policy if exists stage08_housemate_nomination_rounds on public.stage08_nomination_rounds;
create policy stage08_housemate_nomination_rounds
on public.stage08_nomination_rounds
for select
to authenticated
using (public.is_housemate_in_season(season_id));

commit;
