begin;

create unique index if not exists stage08_vote_burst_alert_group_uq
 on public.stage08_admin_alerts((details->>'review_group_id'))
 where alert_type='vote_burst_held' and details ? 'review_group_id';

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
 on conflict do nothing;
 return new;
end $$;
revoke all on function public.stage08_alert_vote_review_group() from public,anon,authenticated;
drop trigger if exists stage08_vote_burst_admin_alert on public.stage08_vote_review_holds;
create trigger stage08_vote_burst_admin_alert after insert on public.stage08_vote_review_holds
for each row execute function public.stage08_alert_vote_review_group();

commit;