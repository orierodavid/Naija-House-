begin;

create or replace function public.stage08_sync_season_reference_vote_price()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 update public.seasons s set vote_price=new.vote_price_ngn,prize_percent=coalesce(new.prize_percent,s.prize_percent),updated_at=clock_timestamp() where s.id=new.season_id;
 return new;
end $$;
revoke all on function public.stage08_sync_season_reference_vote_price() from public,anon,authenticated;
drop trigger if exists stage08_sync_season_vote_price on public.stage08_vote_settings;
create trigger stage08_sync_season_vote_price after insert or update of vote_price_ngn,prize_percent on public.stage08_vote_settings
for each row execute function public.stage08_sync_season_reference_vote_price();

update public.seasons s set vote_price=v.vote_price_ngn,prize_percent=coalesce(v.prize_percent,s.prize_percent),updated_at=clock_timestamp()
from public.stage08_vote_settings v where v.season_id=s.id
 and (s.vote_price is distinct from v.vote_price_ngn or s.prize_percent is distinct from v.prize_percent);

commit;