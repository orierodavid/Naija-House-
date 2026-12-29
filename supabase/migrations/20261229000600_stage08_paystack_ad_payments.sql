-- Stage 08: Paystack payment records for approved advertising bookings.
alter table public.ad_bookings
  add column if not exists payment_status text not null default 'unpaid'
    check (payment_status in ('unpaid','pending','paid','failed','refunded')),
  add column if not exists payment_reference text unique;

create table if not exists public.ad_payments (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.ad_bookings(id) on delete restrict,
  advertiser_user_id uuid not null references auth.users(id) on delete restrict,
  provider text not null default 'paystack' check (provider = 'paystack'),
  reference text not null unique,
  amount_kobo bigint not null check (amount_kobo > 0),
  currency text not null default 'NGN' check (currency = 'NGN'),
  status text not null default 'initialized'
    check (status in ('initialized','success','failed','reversed')),
  authorization_url text,
  provider_transaction_id text,
  paid_at timestamptz,
  provider_payload jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists ad_payments_booking_idx on public.ad_payments(booking_id,created_at desc);
alter table public.ad_payments enable row level security;
drop policy if exists ad_payments_owner_read on public.ad_payments;
create policy ad_payments_owner_read on public.ad_payments
  for select to authenticated using (advertiser_user_id = (select auth.uid()));
drop policy if exists ad_payments_admin_read on public.ad_payments;
create policy ad_payments_admin_read on public.ad_payments
  for select to authenticated using (private.stage06_is_admin());
grant select on public.ad_payments to authenticated;
revoke insert,update,delete on public.ad_payments from anon,authenticated;
comment on table public.ad_payments is
  'Server-created Paystack payment attempts. Only verified provider callbacks may mark payments successful.';
