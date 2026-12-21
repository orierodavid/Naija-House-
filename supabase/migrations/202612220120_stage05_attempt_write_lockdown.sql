begin;
revoke insert,update,delete,truncate,references,trigger on public.game_attempts from authenticated,anon;
grant select on public.game_attempts to authenticated;
commit;