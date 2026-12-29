# Stage 8 advertising payments

## Required Supabase Edge Function secrets

Configure these in the Supabase project before enabling checkout:

- `PAYSTACK_SECRET_KEY`: Paystack test secret key for test mode; replace with live secret only after end-to-end test approval.
- `PAYSTACK_WEBHOOK_SECRET`: Paystack webhook signing secret (`whsec_...`) for the same mode.
- `PAYSTACK_CALLBACK_URL`: absolute HTTPS return URL, e.g. `https://YOUR-PRODUCTION-DOMAIN/advertise/payment-return`.
- `APP_ORIGIN`: exact allowed web origin for the payment initialization response CORS header.

Supabase injects `SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY`; never put the service-role key or Paystack secret in a `NEXT_PUBLIC_*` variable or browser code.

## Functions

- `initialize-ad-payment` requires the advertiser's Supabase JWT and an admin-approved booking. It loads the authoritative amount from the booking and initializes a NGN Paystack transaction server-side.
- `paystack-ad-webhook` is the public webhook endpoint. JWT verification is disabled for this endpoint only; it verifies the Paystack timestamped HMAC signature, verifies the transaction with Paystack, checks amount and currency against the server-created payment record, then marks the booking paid.
- Configure the Paystack webhook URL as `https://YOUR-PROJECT-REF.supabase.co/functions/v1/paystack-ad-webhook`.

## Activation checklist

1. Apply migrations in order, including the Stage 8 advertising, booking hardening, carousel capacity and payment migrations.
2. Set the secrets above using the Supabase Dashboard or `supabase secrets set`.
3. Deploy both Edge Functions.
4. Configure the webhook URL in Paystack test mode and use test credentials.
5. Submit a booking, approve it in the admin page, pay in test mode, and verify the webhook updates the booking.
6. Only after successful end-to-end testing should live Paystack credentials be configured.

The advertiser request flow is not payment confirmation. A booking is considered paid only after the signed webhook and server-side transaction verification succeed. Refunds, chargebacks and reconciliation are not yet automated.
