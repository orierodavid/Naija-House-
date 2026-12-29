# HANDOFF SUMMARY — Stage 8: Nominations, Viewer Voting, Vote Payments, Eviction and Finale

## Scope lock

Stage 8 covers only:
- Private housemate nominations.
- Viewer voting to save nominees.
- Paid vote packs and Paystack test-mode checkout.
- Vote ledger, payment/refund events, fraud review and receipts.
- Scheduled eviction-show processing and HOH ratings publication.
- Finale ranking and winner announcement.
- Admin settings, nominee overrides, fraud-review decisions, tiebreaker decisions and prize audit.

Advertising inventory, advertising payments, sponsor placements and advertising admin controls are explicitly excluded. They belong to Stages 9, 12 and 13. Stage 8 has no advertising tables, references or payment records.

## Game Bible and locked rules

This implementation follows `01_Game_Bible.docx` and the user's Stage 8 decisions:
- Normal nominations open Friday 17:30 WAT. Each active non-HOH housemate submits two different active housemates privately: first choice = 2 points, second = 1 point.
- Nominee target is the scheduled evictions that week plus two. A tie for the final slot opens a 60-second Stage 5 tiebreaker.
- The HOH is never eligible for nomination or eviction.
- Admin can add any other active housemate, including the saved housemate during immunity weeks. Admin must supply a reason; an audit alert records the actor, target and reason. An admin addition never removes an existing nominee. Additions stop when voting closes.
- Immunity weeks have no nominations. All active housemates except the HOH and saved housemate are automatically nominated. Admin may additionally nominate the saved housemate, but not the HOH.
- Viewer voting is to save. The lowest vote totals are evicted. The voting window is exactly 24 hours ending at the scheduled live show.
- Free votes = `seasons.free_votes_per_eviction` multiplied by the scheduled eviction count. They are one weekly round, do not roll over, and are not stored as an editable balance. Finale free votes are separately configured in Stage 8 settings (default 5).
- A cast vote is final. A viewer cannot move or withdraw it.
- Every viewer must have a verified Supabase Auth phone number. The private phone-claim table enforces one account per verified phone number; raw phone values are not selectable by authenticated clients, including admins.
- Ties in nomination, eviction voting and finale ranking use the Stage 5 game engine. If that game remains tied, the system stops and alerts the admin. Admin may choose only from the remaining tied candidates and must record a reason. The week/finale cannot publish while the tie is unresolved.
- The eviction show closes voting, checks holds and ties, counts votes, evicts housemates, records the HOH rating move, snapshots ratings and publishes the result in one database transaction.
- Ratings start at 50 on a 0–100 scale. Only the HOH's +1 or -1 normal-week move changes them; immunity weeks disable the move. Values are clamped to 0–100. The HOH RPC returns only a status string and never returns a rating.
- Housemates and the HOH have no rating-table or rating-move read policy. Viewers receive snapshots only after the show publishes.
- The finale ranks exactly five active finalists by viewer votes and crowns the top-ranked finalist. Any vote ties are resolved before publication.
- The prize calculation uses the Game Bible's 5% starting share of season-wide paid vote revenue, net of refunds; admins can increase the share. It is an auditable calculation only; no winner payout workflow exists in Stage 8.

## Database migrations

The Stage 8 migrations are additive and numbered after existing migrations:

1. `20261230000000_stage08_nominations_voting_core.sql` — nomination rounds/ballots/nominees, vote rounds, settings and packs, append-only ledger, phone claims, rate events, rating tables, show/finale results and RLS.
2. `20261230000100_stage08_vote_payments_refunds.sql` — Paystack payment orders, payment events, refunds, idempotent crediting, prize audit.
3. `20261230000200_stage08_tiebreakers_eviction_ratings_finale.sql` — nomination submission/finalization, vote casting, tie resolution, HOH rating power, eviction/finale processing and scheduler.
4. `20261230000300_stage08_security_hardening.sql` — privacy and privilege hardening, server-authoritative pack pricing, idempotent checkout/refunds and review alerts.
5. `20261230000400_stage08_tie_and_show_resolution.sql` — score-group tie resolution, admin-only remaining-tie decisions and atomic show publication.
6. `20261230000500_stage08_release_guards_and_audit_fixes.sql` — release guards, tie-state constraints and Stage 5 game reuse rules.
7. `20261230000600_stage08_schedule_phone_and_admin_controls.sql` — WAT scheduling, exact 24-hour vote windows, finale timestamp, verified-phone synchronization, HOH power expiry and vote balance.
8. `20261230000700_stage08_nomination_fallbacks_and_show_guards.sql` — insufficient-ballot admin fallback and show publication guards.
9. `20261230000800_stage08_ledger_and_webhook_audit_fixes.sql` — held-cast/refund balance handling and webhook security alert de-duplication.
10. `20261230000900_stage08_receipt_and_refund_idempotency.sql` — refund idempotency and in-app receipt details.
11. `20261230001000_stage08_webhook_inbox.sql` — durable, replay-safe Paystack webhook inbox.
12. `20261230001100_stage08_vote_price_floor_correction.sql` — initial pack-price floor logic, superseded by migration 20 where the reference price is informational and discounted packs are allowed.
13. `20261230001200_stage08_sync_season_vote_price.sql` — keeps the existing `seasons.vote_price` field synchronized as the single admin reference price.
14. `20261230001300_stage08_payment_identity_and_result_totals.sql` — verified-phone checkout enforcement, additive nominee changes while voting remains open and complete zero-inclusive published vote totals.
15. `20261230001400_stage08_refund_lifecycle_hardening.sql` — Paystack pending/processing/needs-attention refund states, refund events and admin alerts.
16. `20261230001500_stage08_payment_failure_and_refund_finalization.sql` — idempotent payment failure, refund failure and transactional refund finalization RPCs.
17. `20261230001600_stage08_refund_vote_unit_consistency.sql` — requires matching paid vote-unit reversal for refunds while voting is open.
18. `20261230001700_stage08_single_pending_refund_per_payment.sql` — serializes refunds per payment so Paystack's pending webhook can be matched safely.
19. `20261230001800_stage08_admin_nominee_publication_guard.sql` — prevents nominee changes after results are published.
20. `20261230001900_stage08_dedicated_tiebreaker_game.sql` — initially reserves an enabled Stage 5 game for Stage 8 ties.
21. `20261230002000_stage08_pack_reference_price_display.sql` — treats the single-vote price as a comparison reference, exposes per-vote pack cost to admins and enforces only the NGN 50 checkout floor.
22. `20261230002100_stage08_reuse_stage5_tiebreaker_without_pool_consumption.sql` — reuses Stage 5's start-attempt RPC while preventing Stage 8 tiebreakers from consuming regular HOH/wager pool entries; permits any enabled Stage 5 game.
23. `20261230002200_stage08_admin_prize_and_free_vote_settings.sql` — exposes the Game Bible 5% starting prize share and per-eviction free-vote allowance to admin settings; admins may increase the prize share but cannot reduce it below 5%.
24. `20261230002300_stage08_phone_claim_privacy.sql` — prevents authenticated clients, including admins, from selecting raw verified phone numbers; only user ID and verification timestamp are selectable.
25. `20261230002400_stage08_require_immunity_save_before_auto_nominations.sql` — prevents immunity nominations from opening until the HOH's saved housemate is confirmed and alerts admins if the save is missing.
26. `20261230002500_stage08_exact_voting_window_after_tiebreakers.sql` — reserves the final minute before voting for the 60-second nomination tiebreaker and shifts a delayed show to preserve a full 24-hour voting window.
27. `20261230002600_stage08_voting_window_shift_audit_fix.sql` — records the original scheduled show time and the new time when a delayed voting opening requires a shift.
28. `20261230002700_stage08_hold_suspicious_vote_bursts.sql` — groups all submissions in a suspicious IP/device/account burst, supports group review, and appends both balance and nominee-total reversals when a hold is voided.
29. `20261230002800_stage08_vote_burst_admin_alert.sql` — creates one deduplicated admin alert for each suspicious burst, including the full review-group submission list.
30. `20261230003000_stage08_burst_alert_aggregate_refresh.sql` — refreshes the alert details as all submissions in a burst are inserted, ensuring the alert contains the complete group.
31. `20261230003100_stage08_season_wide_burst_hold_scope.sql` — applies IP/device/account burst detection and review holds across the whole season, not just one voting round.
32. `20261230003200_stage08_hoh_rating_power_expiry.sql` — expires the HOH's rating-move power when the next week becomes current.
33. `20261230003300_stage08_sync_season_reference_vote_price.sql` — keeps the existing `seasons.vote_price` field synchronized with Stage 8's admin-configured reference price.
34. `20261230003400_stage08_vote_payment_initialization_lock.sql` — serializes Paystack initialization, prevents concurrent double-tap requests, and adds safe release/admin-reset paths for stale attempts.
35. `20261230003500_stage08_resolve_stale_payment_init_alert.sql` — resolves the stale-initialization alert when an admin resets a stuck payment lock.
36. `20261230003600_stage08_sync_season_prize_percent.sql` — synchronizes the Game Bible prize percentage between Stage 8 admin settings and the existing season record.
37. `20261230003700_stage08_block_show_on_any_season_hold.sql` — blocks any eviction or finale publication while any review hold remains open anywhere in the season.

## Edge Functions

- `submit-nomination` — housemate-authenticated private ballot submission.
- `admin-add-nominee` — admin override with mandatory reason.
- `cast-vote` — viewer vote submission; hashes IP/device signals before calling the database.
- `initialize-vote-payment` — server-side Paystack TEST checkout; amount comes only from the approved server-side pack.
- `paystack-vote-webhook` — public endpoint with timestamped HMAC-SHA512 signature validation, durable inbox and server-side transaction verification.
- `refund-vote-payment` — admin-only Paystack TEST refund initiation and provider reconciliation.
- `retry-vote-refund` — admin-only retry for Paystack refunds marked `needs_attention`; bank details are sent directly to Paystack and never stored by Gist House.
- `get-vote-receipt` — owner/admin receipt retrieval.
- `resolve-stage08-tiebreaker` — admin-only reasoned decision among candidates still tied after the 60-second game.

Stage 8 reuses the existing Stage 5 `start-game` and `submit-game-attempt` Edge Functions for tied nominees/finalists. The database restricts attempts to the candidate list and the Stage 8 scheduler finalizes the session after 60 seconds. Any enabled Stage 5 game can be used. Stage 8 extends the existing Stage 5 start-attempt RPC additively so Stage 8 tiebreaker sessions do not consume regular HOH/wager pool entries.
- `hoh-rating-move` — housemate endpoint; database verifies current HOH and returns no rating.
- `calculate-season-prize` — admin-only auditable calculation.

The admin RPCs include `stage08_update_vote_settings` (including `free_votes_per_eviction`, `free_votes_finale`, `prize_percent` and fraud thresholds), `stage08_upsert_vote_pack` and `stage08_review_vote_hold`. The scheduled database function `stage08_process_due()` runs once per minute through pg_cron. It opens nominations and voting at their WAT schedule, finalizes due 60-second games, and attempts the show/finale only at the configured show time. Open holds or unresolved ties prevent publication.

## Payment and pricing rules

- The existing `seasons.vote_price` is the single reference price. Its Stage 8 default is NGN 50 per vote; Stage 8 settings stay synchronized with it.
- Each admin-created pack has a vote quantity and NGN price. Admin independently sets each pack's total NGN price and vote quantity. The admin pack view displays both the pack's effective price per vote and the reference price per vote; discounted packs are allowed. Each checkout total must still be at least NGN 50.
- No real packs or real prices are seeded. Staging packs must be clearly labelled TEST ONLY and have `test_only=true`.
- Payment amounts are computed server-side and sent to Paystack in kobo.
- Checkout is protected by user/idempotency key and unique payment reference. Successful webhook replay cannot credit twice.
- The webhook validates the Paystack signature, checks timestamp freshness, verifies the transaction directly with Paystack, and checks reference, amount and NGN currency before crediting the ledger. Failed inbox processing returns a retryable response so Paystack can redeliver; duplicate event keys and database RPCs are idempotent.
- Refunds are admin-initiated, full or partial, and use a unique idempotency key. The original payment and vote records are never edited or deleted. A processed refund appends a payment event and ledger reversal.
- If voting is still open, refund reversals remove the matching paid votes. If voting has closed, the refund is money-only: published votes/results never change. All refunds reduce the net paid revenue used for the prize calculation.
- The receipt reports reference, original amount, refunded amount, original votes credited, votes reversed, currency, status and paid timestamp. Only one refund may be pending per payment at a time. If Paystack marks a refund `needs-attention`, the admin retry endpoint sends the customer's bank details directly to Paystack; Gist House does not persist them.
- `live_payments_enabled` is locked false. The Edge Functions require `sk_test_` and the webhook requires a TEST webhook signing secret. No live key can be used by this implementation.

### Paystack minimum — confirmed

Paystack's current official Supported Currencies documentation lists Nigeria's general transaction minimum as **NGN 50 (5,000 kobo)**. API amounts are sent in the currency's lowest unit, so NGN 50 is sent as 5,000. This is the general transaction minimum; the current Payment Channels guide does not establish a separate NGN 100 minimum for Pay with Transfers. The implementation therefore allows a single-vote pack at NGN 50 and offers the supported Nigeria channels configured for the merchant: card, bank, bank transfer, USSD and QR. Actual channel availability remains subject to the merchant's Paystack account and channel eligibility.

David confirmed NGN 50 per vote. A single-vote pack at exactly NGN 50 is allowed and meets Paystack's general Nigerian minimum. Paystack separately rejects Pay with Transfers transactions below NGN 100, so the initializer omits only `bank_transfer` for checkouts below NGN 100; card, bank, USSD and QR remain available where enabled for the merchant. At NGN 100 and above, `bank_transfer` is included.

Official references:
- Paystack Supported Currencies and transaction minimums: https://paystack.com/docs/v2/api/supported-currencies/
- Paystack transaction error for Pay with Transfers below NGN 100: https://paystack.com/docs/api/errors/transaction/
- Paystack payment channels: https://paystack.com/docs/payments/payment-channels/
- Paystack refunds: https://paystack.com/docs/api/refund/

## Fraud controls and pending thresholds

Approved hard limits:
- 10 vote submissions per account per minute. This counts submissions, not vote units; exceeding it is rejected.
- More than 300 submissions per IP per minute is a review signal only. It is never an IP hard block.

Proposed defaults, stored as admin settings but not automatically enabled until `risk_thresholds_approved=true`:
- 10 or more distinct accounts per IP in 5 minutes — flag coordinated activity without blocking shared carrier IPs.
- 4 or more distinct accounts per device in 5 minutes — flag possible multi-account activity; devices can be shared.
- Account created within the last 24 hours spending more than 25 vote units in 10 minutes — hold for review.
- At least 5× the rolling baseline and at least 30 submissions in 5 minutes — hold the burst.
- Five failed webhook signatures from one hashed source within 5 minutes — critical admin alert. Unsigned requests never credit votes; pending payment orders remain uncredited until a valid webhook arrives.

A viewer attempting to cast more than their ledger-derived balance is rejected immediately, not held. Every submission in a detected burst is linked to one review group. Held submissions remain visible to admins, are excluded from official results until released, and block eviction/finale publication while any hold is open. Voiding a group appends reversal ledger entries that restore the viewers' balances and subtract the nominee vote totals; original cast rows are never edited.

### Device identifier limitation

Supabase Auth does not supply a stable hardware/device identifier. The `cast-vote` Edge Function accepts an app-generated `X-Device-ID` and HMAC-hashes it with `STAGE08_RISK_HASH_SECRET`. The PWA must generate a random identifier and persist it locally. It is a weak risk signal only: users can clear storage, rotate or spoof it, and shared devices are possible. It is never a hard identity check.

## Required Supabase Edge Function secrets

Set securely in the Supabase dashboard; never paste secrets into chat or commit them:
- `PAYSTACK_SECRET_KEY` — TEST key beginning `sk_test_`.
- `PAYSTACK_WEBHOOK_SECRET` — TEST webhook signing secret beginning `whsec_`.
- `PAYSTACK_VOTE_CALLBACK_URL` — optional callback URL for the eventual viewer payment-return page.
- `STAGE08_RISK_HASH_SECRET` — high-entropy random secret used to HMAC IP/device signals.

Supabase injects `SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY`. The service-role key must remain server-side.

Webhook URL:
`https://<SUPABASE_PROJECT_REF>.supabase.co/functions/v1/paystack-vote-webhook`

## Legal checklist — Nigerian counsel must review before live payments

1. Legal classification and permissibility of paid votes and the season prize arrangement.
2. Whether any gaming, lottery, promotion, consumer-protection or payment rules apply.
3. The refund rule: after voting closes, a refund returns money but never changes votes or published results; refunds reduce the prize basis.
4. Phone verification, IP/device signals, retention periods, privacy notice, data subject rights and Nigerian data-protection compliance.
5. Paystack channel restrictions and minimums.
6. Terms explaining free votes, paid vote packs, one-way final cast votes, voting windows, tiebreakers and admin review holds.

Live keys, live payments and production paid voting must remain disabled until David explicitly confirms legal review is complete.

## Tests added

- `supabase/tests/stage08_nominations_voting.test.sql` — 92 pgTAP assertions covering Game Bible eviction plans, private nominations, nomination tie, admin tie choice, immunity auto-nominations and missing-save guard, saved-housemate admin override, HOH exclusion, rating move/privacy, free vote grants for one/two evictions, double-tap vote submission, idempotent checkout, replayed payment credit, refund replay, refund before/after voting closes, receipt, prize calculation, finale tie ranking, eviction tie resolution, Stage 5 tiebreaker participation guard, discounted pack per-vote display, admin prize/free-vote settings, Paystack initialization lock double-tap behavior, phone uniqueness/privacy, ledger append-only, burst-wide holds across rounds, admin burst alerts, season-wide show blocking, group voiding and nominee-total reversals, HOH power expiry, viewer-only rating visibility, and season/reference-price/prize-share synchronization.
- `supabase/functions/_shared/paystack-signature.test.ts` — valid timestamped signature, multiple v1 signatures, raw-body tampering, stale timestamp and malformed header.
- `.github/workflows/stage08-security-checks.yml` — clean full migration replay, Stage 8 pgTAP suite, Deno signature tests and Edge Function type checks.

## Deployment / merge status

This is the current authoritative Stage 8 handoff summary; it supersedes `docs/handoffs/stage-08.md`.

This is backend implementation on branch `stage-08-nominations-voting-release`, based directly on `develop` so it does not bundle Stage 6 or advertising changes. Do not merge or deploy until the new clean replay, SQL suite, Deno tests, Edge Function checks and review of any failures are green. No migrations have been applied to the user's dev or production Supabase project by this handoff. No Edge Functions have been deployed. No Paystack secrets have been configured. No real or live payments have been made.

## Known follow-up before public release

- Run the clean migration replay and fix every SQL failure.
- Run the Stage 8 SQL and Deno tests; inspect logs, do not assume success.
- Add the viewer voting/checkout/receipt screens and admin settings/review screens, wired only to the RPC/Edge Function APIs described above.
- Generate and send the PWA device identifier header.
- Configure TEST secrets and perform a real Paystack test-mode checkout, webhook replay, partial/full refund and receipt verification.
- Obtain David's approval of the proposed fraud-review thresholds.
- Obtain explicit legal clearance before any live-mode release.
