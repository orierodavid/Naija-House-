-- Stage 3: make result history append-only even for the Edge Function role.
begin;
revoke update, delete, truncate on public.entry_test_results from service_role;
commit;