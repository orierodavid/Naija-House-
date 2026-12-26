begin;
revoke all on function public.stage05_record_game_action(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.stage05_record_game_action(uuid,uuid,uuid) to service_role;
commit;
