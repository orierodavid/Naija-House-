begin;
revoke insert,update,delete,truncate,references,trigger on public.game_actions from authenticated,anon;
grant select on public.game_actions to authenticated;
commit;