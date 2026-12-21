-- Excusing a previously skipped chore refunds its actual prior House Cred deduction once.
create or replace function public.stage06_excuse_chore(p_chore_id uuid,p_reason text)
returns void language plpgsql security invoker set search_path=''
as $$declare c public.chore_assignments;v_penalty integer;begin
 if not private.stage06_is_admin() then raise exception 'Admin only' using errcode='42501';end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'A reason is required';end if;
 select * into c from public.chore_assignments where id=p_chore_id for update;
 if not found or c.status not in('assigned','skipped') then raise exception 'Chore cannot be excused';end if;
 if c.status='skipped' and not exists(select 1 from public.house_cred_ledger where source_id=c.id and source_type='task_result_adjustment') then
  select coalesce(-sum(points),0)::integer into v_penalty from public.house_cred_ledger where source_id=c.id and source_type='skipped_chore';
  if v_penalty>0 then insert into public.house_cred_ledger(season_id,housemate_user_id,source_type,source_id,points) values(c.season_id,c.housemate_user_id,'task_result_adjustment',c.id,v_penalty);end if;
 end if;
 update public.chore_assignments set status='excused',excuse_reason=btrim(p_reason),reviewed_by=auth.uid(),reviewed_at=now() where id=p_chore_id;
 insert into public.house_events(season_id,week_number,event_type,visibility,actor_id,subject_id,payload) values(c.season_id,c.week_number,'chore_excused','everyone',auth.uid(),c.housemate_user_id,jsonb_build_object('chore_id',c.id,'chore_key',c.chore_key,'reason',btrim(p_reason)));
end$$;