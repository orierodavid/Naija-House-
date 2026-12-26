begin;
create or replace function private.is_housemate_in_season(p_season_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.housemates h where h.season_id=p_season_id and h.user_id=auth.uid() and h.status='active');
$$;
create or replace function private.is_alliance_member(p_alliance_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.house_alliance_members m join public.housemates h on h.id=m.housemate_id
 where m.alliance_id=p_alliance_id and m.left_at is null and h.user_id=auth.uid());
$$;
revoke all on function private.is_housemate_in_season(uuid) from public,anon;
revoke all on function private.is_alliance_member(uuid) from public,anon;
grant execute on function private.is_housemate_in_season(uuid) to authenticated;
grant execute on function private.is_alliance_member(uuid) to authenticated;

drop policy if exists seasons_housemate_read on public.seasons;
create policy seasons_housemate_read on public.seasons for select to authenticated using(private.is_housemate_in_season(id));
drop policy if exists season_weeks_housemate_read on public.season_weeks;
create policy season_weeks_housemate_read on public.season_weeks for select to authenticated using(private.is_housemate_in_season(season_id));
drop policy if exists housemates_roster_read on public.housemates;
create policy housemates_roster_read on public.housemates for select to authenticated using(private.is_housemate_in_season(season_id) or coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer');
drop policy if exists weekly_state_housemate_read on public.weekly_state;
create policy weekly_state_housemate_read on public.weekly_state for select to authenticated using(private.is_housemate_in_season(season_id));
drop policy if exists house_events_audience_read on public.house_events;
create policy house_events_audience_read on public.house_events for select to authenticated using(
 visibility='everyone'
 or (visibility='viewers' and coalesce(auth.jwt()->'app_metadata'->>'role','')='viewer')
 or (visibility='housemates' and private.is_housemate_in_season(season_id))
);
drop policy if exists alliances_member_read on public.house_alliances;
create policy alliances_member_read on public.house_alliances for select to authenticated using(private.is_alliance_member(id));
drop policy if exists alliance_members_self_read on public.house_alliance_members;
create policy alliance_members_self_read on public.house_alliance_members for select to authenticated using(private.is_alliance_member(alliance_id));

-- Public helpers are no longer exposed as RPCs.
drop function if exists public.is_housemate_in_season(uuid);
drop function if exists public.is_alliance_member(uuid);
revoke all on function public.initialize_housemate_social_state() from public,anon,authenticated;

create or replace function public.relationship_label(p_score smallint)
returns public.relationship_label language sql immutable strict set search_path=''
as $$
 select case when p_score>=25 then 'friend'::public.relationship_label
 when p_score<=-25 then 'rival'::public.relationship_label else 'neutral'::public.relationship_label end;
$$;
revoke all on function public.relationship_label(smallint) from public,anon;
grant execute on function public.relationship_label(smallint) to authenticated,service_role;
commit;