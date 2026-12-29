begin;

-- Phone numbers remain in Supabase Auth and the private uniqueness claim table,
-- but no authenticated client (including admins) can select the raw E.164 value.
revoke select on public.stage08_viewer_phone_claims from anon,authenticated;
grant select(user_id,verified_at) on public.stage08_viewer_phone_claims to authenticated;

commit;