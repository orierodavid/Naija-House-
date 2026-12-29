begin;

create table public.stage08_paystack_webhook_inbox (
 id uuid primary key default gen_random_uuid(),
 event_key text not null unique,
 event_type text not null,
 payment_reference text,
 payload jsonb not null,
 status text not null default 'pending' check(status in ('pending','processing','processed','failed')),
 attempt_count integer not null default 0 check(attempt_count>=0),
 last_error text,
 received_at timestamptz not null default now(),
 processed_at timestamptz
);
alter table public.stage08_paystack_webhook_inbox enable row level security;
revoke all on public.stage08_paystack_webhook_inbox from anon,authenticated;
grant select on public.stage08_paystack_webhook_inbox to authenticated;
create policy stage08_admin_webhook_inbox_read on public.stage08_paystack_webhook_inbox for select to authenticated using(public.is_admin());

commit;