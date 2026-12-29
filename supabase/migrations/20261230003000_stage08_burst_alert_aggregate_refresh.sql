begin;

create or replace function public.stage08_alert_vote_review_group()
returns trigger language plpgsql security definer set search_path=''
as $$
declare r public.stage08_vote_rounds;
begin
 if new.review_group_id is null then return new; end if;
 select * into r from public.stage08_vote_rounds where id=new.round_id;
 insert into public.stage08_admin_alerts(season_id,week_number,alert_type,severity,details)
 values(r.season_id,r.week_number,'vote_burst_held','warning',
  jsonb_build_object(
   'review_group_id',new.review_group_id,
   'reason_codes',new.reason_codes,
   'submission_count',(select count(*) from public.stage08_vote_review_holds where review_group_id=new.review_group_id),
   'submission_ids',(select coalesce(jsonb_agg(submission_id),'[]'::jsonb) from public.stage08_vote_review_holds where review_group_id=new.review_group_id),
   'action_required','Admin must review the full burst before the eviction/finale can publish'
  ))
 on conflict ((details->>'review_group_id'))
 where alert_type='vote_burst_held' and details ? 'review_group_id'
 do update set details=excluded.details;
 return new;
end $$;

commit;