begin;
create table public.game_actions (
 id uuid primary key default gen_random_uuid(),
 attempt_id uuid not null references public.game_attempts(id) on delete cascade,
 session_id uuid not null references public.game_sessions(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete restrict,
 signal_index smallint not null check(signal_index>0),
 latency_ms integer not null check(latency_ms>=0),
 received_at timestamptz not null default clock_timestamp(),
 unique(attempt_id,signal_index)
);
alter table public.game_actions enable row level security;
create policy game_actions_admin_read on public.game_actions for select to authenticated using(public.is_admin());
grant select on public.game_actions to authenticated;
grant select,insert,update,delete on public.game_actions to service_role;

create or replace function public.stage05_record_game_action(p_attempt_id uuid,p_user_id uuid)
returns public.game_actions language plpgsql security definer set search_path=''
as $$
declare a public.game_attempts; s public.game_sessions; g public.game_catalog; v_elapsed integer; v_index integer; v_latency integer; v_action public.game_actions;
begin
 if current_setting('request.jwt.claim.role',true)<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
 select * into a from public.game_attempts where id=p_attempt_id for update;
 if not found or a.user_id<>p_user_id or a.status<>'started' then raise exception using errcode='42501',message='Active game attempt not found'; end if;
 if now()>a.deadline_at then raise exception using errcode='22023',message='Game attempt deadline has passed'; end if;
 select * into s from public.game_sessions where id=a.session_id;
 select * into g from public.game_catalog where id=s.game_id;
 if g.engine_key<>'speed-tap' then raise exception using errcode='22023',message='This game does not accept tap actions'; end if;
 v_elapsed:=greatest(0,floor(extract(epoch from (clock_timestamp()-a.started_at))*1000)::integer);
 v_index:=floor(v_elapsed/5000.0)::integer+1;
 v_latency:=v_elapsed-((v_index-1)*5000);
 if v_index>6 then raise exception using errcode='22023',message='The speed-tap signal sequence has ended'; end if;
 insert into public.game_actions(attempt_id,session_id,user_id,signal_index,latency_ms)
 values(a.id,a.session_id,a.user_id,v_index,v_latency) returning * into v_action;
 return v_action;
exception when unique_violation then
 raise exception using errcode='23505',message='Only one tap is allowed per signal';
end $$;
revoke all on function public.stage05_record_game_action(uuid,uuid) from public,anon,authenticated;
grant execute on function public.stage05_record_game_action(uuid,uuid) to service_role;
commit;