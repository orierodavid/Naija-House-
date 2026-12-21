# Stage 6 — Chores, Cooking and Viewer Meal Judging

## Scope and decisions
- Branch: `stage-06-chores-cooking`, based on `stage-05-games`.
- Stage 1–5 files are not intentionally edited.
- Admin-editable pantry catalog and NGN prices; seed source: `supabase/seed/pantry.json`. Database is authoritative; JSON is seed input only.
- Default weekly food budget ₦50,000, game money only. Editable until the week opens. Cooking session stores budget and ingredient price snapshots.
- Four roles: cook, cleaner, shopper, waste manager. HOH chooses cook (including self); if no choice by deadline, random cook. Wager winner may claim one non-cook role; remaining roles random. No double roles. If active housemates < four, admin must decide with warning. Admin overrides require reason.
- Daily chores by assigned role. Skipped chore penalty defaults to 2 House Cred, configurable, floor at zero. Excused chore requires reason. Skips create notice events.
- Character stats: Strategy reduces ingredient spend; Chaos changes disaster chance; Temper and Charm produce simulation reaction flags. Admin controls chaos base chance.
- Meal judge: viewers. One rating per viewer per meal; editable until close. Four 0–10 scores: taste, portions, budget, creativity. Default 30 minutes, admin-configurable. Admin opens the window; close timestamp is persisted. Result is arithmetic category averages plus viewer count.
- Meal ratings and chores never affect HOH, immunity, popularity ratings, nominations, votes, evictions or competition results.
- No AI/LLM, chat tables or comment UI. Native Android remains out of scope.

## Database objects
Tables: `stage06_settings`, `pantry_items`, `pantry_prices`, `weekly_food_budgets`, `weekly_house_roles`, `chore_assignments`, `cooking_sessions`, `cooking_session_items`, `meal_viewer_ratings`.
RPCs: `stage06_open_meal_judging`, `stage06_submit_meal_rating`, `stage06_finalize_meal_judging`, `stage06_record_chore_skip`, `stage06_excuse_chore`, `stage06_set_weekly_budget`, `stage06_create_cooking_session`, `stage06_assign_role`, `stage06_hoh_choose_cook`, `stage06_wager_claim_role`, `stage06_randomize_remaining_roles`, `stage06_generate_daily_chores`, `stage06_complete_chore`.

## Stage 7 event contract
Stage 6 emits `public.house_events` with `visibility='everyone'`:
- `meal_judging_completed`: payload keys `session_id`, `dish_name`, `scores` (taste, portions, budget, creativity, viewer_count), `spent_ngn`, `budget_snapshot_ngn`, `verdict`, `judged_at`; subject_id is cook user id.
- `chore_skipped`: payload keys `chore_id`, `chore_key`, `chore_date`, `house_cred_penalty`; subject_id is housemate user id.
- `chore_excused`: payload keys `chore_id`, `chore_key`, `reason`; subject_id is housemate user id.
Stage 7 should consume these event rows and publish them into main-house and viewer threads. Stage 6 creates no messages or comments.

## Migrations and deployment
Dev applied migrations:
- `stage06_chores_cooking_viewer_judging`
- `stage06_budget_cooking_and_role_controls`
- `stage06_role_assignment_function_fix`
- `stage06_automatic_meal_judging_close`
- `stage06_role_allocation_and_cred_floor`
- `stage06_role_allocation_and_cred_floor`
- `stage06_permissions_and_chore_cred_guard`
- `stage06_admin_override_and_authoritative_simulation`
- `stage06_daily_chore_generation_and_completion`
- `stage06_budget_write_lock_and_spend_serialization`
- `stage06_excused_chore_cred_refund`

Repository SQL migration sources are split into:
- `20261221213000_stage06_chores_cooking_viewer_judging.sql`
- `20261221213100_stage06_budget_cooking_and_role_controls.sql`
- `20261221213200_stage06_role_assignment_function_fix.sql`
- `20261221213300_stage06_automatic_meal_judging_close.sql`
- `20261221213400_stage06_role_allocation_and_cred_floor.sql`
- `20261221213500_stage06_permissions_and_cooking_workflow.sql`
- `20261221213600_stage06_cooking_session_budget_guard.sql`
- `20261221213700_stage06_admin_override_and_authoritative_simulation.sql`
- `20261221213800_stage06_daily_chore_generation.sql`
- `20261221213900_stage06_budget_write_lock_and_spend_serialization.sql`
- `20261221214000_stage06_excused_chore_cred_refund.sql`

The migration SQL files are the source snapshots to reconcile carefully before a clean production replay; the development project was iterated with apply_migration, so the migration names and timestamps in Supabase history are not identical to repository filenames.


## Known incomplete items / release blockers
- The HOH can choose cook; wager winner can claim cleaner/shopper/waste manager; admin randomization fills remaining roles and warns when fewer than four active housemates. The HOH selection deadline and automatic random-cook fallback are not yet scheduled because no deadline time was approved. Admin overrides require a reason and are recorded as admin assignments.
- Admin role override RPC requires a reason. The database prevents one housemate holding two roles in a week.
- Chore assignment records and skip/excuse RPCs exist, but daily chore generation, completion flow, and notice-card data wiring still need implementation.
- Skipped-chore House Cred uses the existing append-only ledger, a 2-point default setting, and clamps the deduction to current available balance. Ledger source constraint now accepts `skipped_chore`. If an admin excuses a chore after it was skipped, the prior deduction is refunded once using the existing `task_result_adjustment` source type.
- Cook-only meal creation RPC snapshots pantry prices, enforces the weekly spend ceiling and applies character stats server-side: Strategy discounts ingredient spend (capped at 20%), Chaos changes disaster odds, Temper and Charm are retained as reaction modifiers. UI currently has display cards and a viewer rating panel, but does not yet wire authenticated Supabase calls or provide the complete ingredient-picker/admin controls.
- Admin setting UI for food budget, chore penalty, chaos odds, and judging duration is not built; backend settings rows and RLS are present.
- Meal judging automatically finalizes via pg_cron each minute. The viewer rating RPC enforces role, 0–10 scores, one row per viewer/session, edits before expiry, and rejects late submissions.
- Shared cooking simulation and unit tests are authored but cannot be run until the monorepo test runner/package setup is available. No `apps/web/package.json`, `packages/shared/package.json`, or Next.js layout scaffold was found on the inspected branch.
- SQL structural/RLS checks were executed; the 18-assertion pgTAP check returned `ok 18` for the final RLS/table assertions. The earlier draft test had incorrect pgTAP signatures and was corrected.
- No authenticated viewer/housemate/admin integration tests or browser E2E tests have run. Do not treat this stage as production complete.

## Environment variables
No new secrets or Edge Functions were added. Existing server-only Supabase URL and service-role configuration remain server-side only; never expose service role to browser.

## Scheduled jobs
- `stage06-finalize-meal-judging`: pg_cron every minute; closes expired viewer meal judging sessions, calculates category averages and writes the public house event.

## Assumptions
- Meal category totals are arithmetic averages, not weighted.
- Viewer eligibility is JWT `app_metadata.role='viewer'`.
- Admin is JWT `app_metadata.role='admin'`.
- Budget consumption is charged when a cooking session is created.
- Viewer rating edits overwrite their prior rating until the close timestamp.

## HANDOFF SUMMARY

### Tables
- `stage06_settings`
- `pantry_items`
- `pantry_prices`
- `weekly_food_budgets`
- `weekly_house_roles`
- `chore_assignments`
- `cooking_sessions`
- `cooking_session_items`
- `meal_viewer_ratings`
- Reuses Stage 4 `house_events` and Stage 5 `house_cred_ledger`; no duplicate chat or cred ledger.

### Functions / RPCs
- Meal judging: `stage06_open_meal_judging`, `stage06_submit_meal_rating`, `stage06_finalize_meal_judging`, private `stage06_finalize_expired_meals`.
- Cooking: `stage06_create_cooking_session`.
- Roles: `stage06_hoh_choose_cook`, `stage06_wager_claim_role`, `stage06_randomize_remaining_roles`, `stage06_assign_role`.
- Chores: `stage06_generate_daily_chores`, `stage06_complete_chore`, `stage06_record_chore_skip`, `stage06_excuse_chore`.
- Settings: `stage06_set_weekly_budget`; other settings are admin-editable rows in `stage06_settings`.

### Endpoints
- No new Edge Function endpoints. Authenticated clients call the listed Postgres RPCs. Service role is used only by the pg_cron worker through its private function.

### Environment variables
- No new Stage 6 environment variables or secrets.

### Scheduled jobs
- `stage06-finalize-meal-judging`, every minute.

### Assumptions and open questions
- Category averages are arithmetic means.
- No HOH cook-selection deadline time was specified; automatic random-cook fallback cannot be scheduled until David confirms the deadline.
- The frontend scaffold and test runner are absent on the inspected branch; UI is component-level scaffolding, not a fully connected app.
- Admin screens, authenticated data hooks, browser E2E and full role/chore lifecycle tests remain open.

### Final status
Stage 6 database foundation, viewer judging timer backend, cron finalization, pantry seed, shared cooking simulation, component scaffolds and handoff are committed on the stage branch and deployed to development. This is **not production-complete** and must remain a draft PR until the release blockers above are closed and the SQL migration sequence is reconciled and tested on a clean database.
