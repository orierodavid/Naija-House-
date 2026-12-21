begin;
create policy wager_entries_self_read on public.wager_entries for select to authenticated using(user_id=auth.uid());
create or replace function public.stage05_enter_wager(p_session_id uuid,p_choice text)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.game_sessions; v_active boolean;
begin
 if auth.uid() is null or p_choice not in ('entered','skipped') then raise exception using errcode='42501',message='Authenticated housemate and valid choice required'; end if;
 select * into v from public.game_sessions where id=p_session_id and session_type='wager' for update;
 if not found or v.status not in ('open','scheduled','scoring') or now()>=v.closes_at then raise exception using errcode='22023',message='Wager entry is closed'; end if;
 select exists(select 1 from public.housemates where season_id=v.season_id and user_id=auth.uid() and status='active') into v_active;
 if not v_active then raise exception using errcode='42501',message='Active housemates only'; end if;
 insert into public.wager_entries(session_id,user_id,choice) values(p_session_id,auth.uid(),p_choice)
 on conflict(session_id,user_id) do nothing;
 if not found then raise exception using errcode='23505',message='Wager choice is already recorded'; end if;
end $$;
commit;