# Stage 6 — Chores, Cooking and Viewer Meal Judging

## Scope and decisions
- Branch: `stage-06-chores-cooking`, based on `stage-05-games`.
- Stage 1–5 files are not intentionally edited.
- Admin-editable pantry catalog and NGN prices; seed source: `supabase/seed/pantry.json`. Database is authoritative; JSON is seed input only.
- Default weekly food budget ₦50,000, game money only. Editable until the week opens. Cooking session stores budget and ingredient price snapshots.
- Four roles: cook, cleaner, shopper, waste manager. When the Monday HOH winner is confirmed in `weekly_state`, a server-side trigger opens a five-minute cook-selection window. HOH may choose any active housemate, including self. If no choice is saved by expiry, a private server function assigns a random eligible active housemate. A 15-second pg_cron sweep processes expired windows, so fallback occurs within at most 15 seconds after the five-minute deadline. If fewer than four active housemates remain, the system does not guess: it marks the window for admin decision and creates an admin alert. Choice and fallback lock the same window row and cannot overwrite each other. Wager winner may claim one non-cook role; remaining roles random. No double roles. If active housemates < four, admin must decide with warning. Admin overrides require reason.
- Daily chores by assigned role. Skipped chore penalty defaults to 2 House Cred, configurable, floor at zero. Excused chore requires reason. Skips create notice events.
- Character stats: Strategy reduces ingredient spend; Chaos changes disaster chance; Temper and Charm produce simulation reaction flags. Admin controls chaos base chance.
- Meal judge: viewers. One rating per viewer per meal; editable until close. Four 0–10 scores: taste, portions, budget, creativity. Default 30 minutes, admin-configurable. Admin opens the window; close timestamp is persisted. Result is arithmetic category averages plus viewer count.
- Meal ratings and chores never affect HOH, immunity, popularity ratings, nominations, votes, evictions or competition results.
- No AI/LLM, chat tables or comment UI. Native Android remains out of scope.

## Database objects
Tables: `stage06_settings`, `pantry_items`, `pantry_prices`, `weekly_food_budgets`, `weekly_house_roles`, `stage06_cook_selection_windows`, `chore_assignments`, `cooking_sessions`, `cooking_session_items`, `meal_viewer_ratings`.
RPCs: `stage06_open_meal_judging`, `stage06_submit_meal_rating`, `stage06_finalize_meal_judging`, `stage06_record_chore_skip`, `stage06_excuse_chore`, `stage06_set_weekly_budget`, `stage06_create_cooking_session`, `stage06_assign_role`, `stage06_hoh_choose_cook`, private `stage06_choose_cook`, private `stage06_assign_random_cook`, private `stage06_process_expired_cook_selections`, `stage06_wager_claim_role`, `stage06_randomize_remaining_roles`, `stage06_generate_daily_chores`, `stage06_complete_chore`.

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
- `stage06_hoh_cook_selection_window`
- `stage06_cook_selection_permission_fix`
- `stage06_cook_fallback_low_housemate_guard`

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
- `20261221216000_stage06_hoh_cook_selection_window.sql`
- `20261221216100_stage06_cook_selection_permission_fix.sql`
- `20261221216200_stage06_cook_fallback_low_housemate_guard.sql`

The migration SQL files are the source snapshots to reconcile carefully before a clean production replay; the development project was iterated with apply_migration, so the migration names and timestamps in Supabase history are not identical to repository filenames.


## Known incomplete items / release blockers
- The HOH cook-selection workflow is now implemented: HOH winner confirmation opens a five-minute server-side window; HOH can choose any active housemate including self; after expiry a 15-second cron worker assigns a random eligible active housemate. The selected cook is recorded as `hoh` or `random`. The same row lock serializes manual choice and fallback, preventing late overwrites. If fewer than four active housemates remain, automatic selection is blocked and an admin alert is created. Admin override remains reason-required.
- Admin role override RPC requires a reason. The database prevents one housemate holding two roles in a week.
- Chore assignment records and skip/excuse RPCs exist, but daily chore generation, completion flow, and notice-card data wiring still need implementation.
- Skipped-chore House Cred uses the existing append-only ledger, a 2-point default setting, and clamps the deduction to current available balance. Ledger source constraint now accepts `skipped_chore`. If an admin excuses a chore after it was skipped, the prior deduction is refunded once using the existing `task_result_adjustment` source type.
- Cook-only meal creation RPC snapshots pantry prices, enforces the weekly spend ceiling and applies character stats server-side: Strategy discounts ingredient spend (capped at 20%), Chaos changes disaster odds, Temper and Charm are retained as reaction modifiers. UI currently has display cards and a viewer rating panel, but does not yet wire authenticated Supabase calls or provide the complete ingredient-picker/admin controls.
- Admin setting UI for food budget, chore penalty, chaos odds, and judging duration is not built; backend settings rows and RLS are present.
- Meal judging automatically finalizes via pg_cron each minute. The viewer rating RPC enforces role, 0–10 scores, one row per viewer/session, edits before expiry, and rejects late submissions.
- Shared cooking simulation and unit tests are authored but cannot be run until the monorepo test runner/package setup is available. The HOH choice UI is `apps/web/src/components/chores/CookSelectionPanel.tsx`; shared contracts and deadline helpers are in `packages/shared/src/chores/types.ts`, with boundary tests in `packages/shared/src/chores/types.test.ts`. The panel is reusable but still needs route-level Supabase data/action wiring. No `apps/web/package.json`, `packages/shared/package.json`, or Next.js layout scaffold was found on the inspected branch.
- SQL structural/RLS checks were executed; the 18-assertion pgTAP check returned `ok 18` for the final RLS/table assertions. The earlier draft test had incorrect pgTAP signatures and was corrected.
- No authenticated viewer/housemate/admin integration tests or browser E2E tests have run. Do not treat this stage as production complete.

## Environment variables
No new secrets or Edge Functions were added. Existing server-only Supabase URL and service-role configuration remain server-side only; never expose service role to browser.

## Scheduled jobs
- `stage06-finalize-meal-judging`: pg_cron every minute; closes expired viewer meal judging sessions, calculates category averages and writes the public house event.
- `stage06-cook-selection-timeout`: pg_cron every 15 seconds; assigns a random active cook after the five-minute HOH window expires.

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
- `stage06_cook_selection_windows`
- Reuses Stage 4 `house_events` and Stage 5 `house_cred_ledger`; no duplicate chat or cred ledger.

### Functions / RPCs
- Meal judging: `stage06_open_meal_judging`, `stage06_submit_meal_rating`, `stage06_finalize_meal_judging`, private `stage06_finalize_expired_meals`.
- Cooking: `stage06_create_cooking_session`.
- Roles: `stage06_hoh_choose_cook`, private `stage06_choose_cook`, private `stage06_assign_random_cook`, private `stage06_process_expired_cook_selections`, `stage06_wager_claim_role`, `stage06_randomize_remaining_roles`, `stage06_assign_role`.
- Chores: `stage06_generate_daily_chores`, `stage06_complete_chore`, `stage06_record_chore_skip`, `stage06_excuse_chore`.
- Settings: `stage06_set_weekly_budget`; other settings are admin-editable rows in `stage06_settings`.

### Endpoints
- No new Edge Function endpoints. Authenticated clients call the listed Postgres RPCs. Service role is used only by the pg_cron worker through its private function.

### Environment variables
- No new Stage 6 environment variables or secrets.

### Scheduled jobs
- `stage06-finalize-meal-judging`, every minute.
- `stage06-cook-selection-timeout`, every 15 seconds.

### Assumptions and open questions
- Category averages are arithmetic means.
- The five-minute HOH cook-selection window is approved and implemented. Cron fallback runs at 15-second intervals; the app should display the server-supplied `closes_at` and disable selection at expiry.
- The frontend scaffold and test runner are absent on the inspected branch; UI is component-level scaffolding, not a fully connected app.
- Admin screens, authenticated data hooks, browser E2E and full role/chore lifecycle tests remain open.

### Final status
Stage 6 database foundation, viewer judging timer backend, cook-selection window backend and 15-second fallback cron, pantry seed, shared cooking simulation, component scaffolds and handoff are committed on the stage branch and deployed to development. This is **not production-complete** and must remain a draft PR until the release blockers above are closed and the SQL migration sequence is reconciled and tested on a clean database.


## Authenticated web UI integration — 2026-12-21
- Added a Next.js 16 app foundation under `apps/web` (app metadata/layout, Tailwind/PostCSS config, TypeScript config, pinned runtime dependencies, login page, and environment template). Copy `.env.example` to `.env.local` and supply the Supabase project URL and publishable key. No service-role key is used in browser code.
- Added a cookie-backed Supabase browser client via `@supabase/ssr` and Next.js 16 `src/proxy.ts` session refresh using `auth.getClaims()`. The login screen uses password sign-in; account creation remains controlled by the existing admin/onboarding process.
- Connected housemate chores and cooking routes to authenticated reads and the existing Stage 6 RPCs. Housemates can complete their own chores; admin-only skip/forgive actions remain restricted by database authorization. Admin can generate daily chores, override roles with a reason, randomize remaining roles, update Stage 6 settings, and open viewer meal judging.
- Connected the HOH cook-choice panel to `stage06_hoh_choose_cook`; role and cook-window updates refresh through Supabase Realtime subscriptions, with a 10-second refresh fallback while a cook-selection window or judging session is active.
- Added a signed-in viewer meal page at `/meals`. Viewer rating writes call `stage06_submit_meal_rating`; RLS keeps each viewer's rating private and the database finalizer publishes only aggregate scores.
- The app uses the authenticated browser session and database RLS/RPC checks; it does not use a service-role key. The browser never computes authoritative meal spend, Strategy discount, Chaos outcome, or final rating averages.
- Files: `apps/web/src/components/stage06/Stage06Workspace.tsx`, `apps/web/src/lib/supabase/client.ts`, `apps/web/src/proxy.ts`, `apps/web/src/app/login/page.tsx`, `apps/web/src/app/meals/page.tsx`, housemate route pages, and the app config files.
- Verification status: database pgTAP assertions from the prior Stage 6 pass remain 26/26. This UI integration commit has not yet been installed/built or browser-tested in this environment; generate and commit `apps/web/package-lock.json` with npm install, then run typecheck/build and authenticated browser tests using seeded admin, housemate, and viewer accounts. Confirm the project has Realtime enabled for the Stage 6 tables; the workspace also polls active timed windows as a fallback.
- Remaining release blockers: admin pantry item/price CRUD UI, complete authenticated browser/E2E coverage, migration-history reconciliation and clean database replay. This PR remains draft and not merge-ready.


## Follow-up completion work — 2026-12-21

- Added `PantryAdminControl` to the authenticated admin workspace. Admins can add pantry items with an initial NGN price, append new price-history rows, and activate/deactivate catalogue items. The database's existing admin-only RLS policies protect writes; historical prices are retained and cooking sessions continue to use their stored snapshots.
- Latest UI/build fixes are on the same Stage 6 branch. CI had previously passed TypeScript checking but failed during Turbopack build because the app imports shared contracts from outside the app directory. `apps/web/next.config.ts` now sets the Turbopack root to the monorepo root. A new CI run is required to verify that fix and the pantry UI.
- The web-check workflow uploads the generated `apps/web/package-lock.json` as a short-lived Actions artifact and its push-only commit step has now succeeded. The lockfile is present on `stage-06-chores-cooking`.
- Re-ran `supabase/tests/stage06_chores_cooking.test.sql` against the development database inside a transaction and rolled it back; all 26 pgTAP assertions passed, including RLS, HOH trigger, invoker RPC, 15-second cron, and low-housemate admin fallback checks. The development database confirms the cook-selection window table, HOH choice RPC, private expired-window processor, and active 15-second `stage06-cook-selection-timeout` cron job. The trigger opens a five-minute window; row locking protects manual selection against timeout assignment. The fallback refuses to guess when fewer than four active housemates remain and records an admin alert.
- CI run `50915039961` passed both `npm run typecheck` and `npm run build` after the monorepo-root configuration fix and admin pantry UI integration. The workflow's lockfile-commit step also completed successfully; run `50915247332` passed both TypeScript checking and the production build after the lockfile was generated.
- Still outstanding before merge: run authenticated browser/E2E tests with real admin, housemate and viewer test accounts; reconcile the repository SQL migration files with the development project's migration history and prove a clean-database replay; review the full Stage 2–5 SECURITY DEFINER advisor findings with their owners. No Stage 1–5 source files were intentionally changed.
- The PR remains a draft and must not be merged until the outstanding verification is complete. David remains responsible for the eventual merge path; ChatGPT has not merged anything.


## Clean migration replay and CI setup — 2026-12-21

- The repository previously had no `supabase/config.toml`, so the migration chain could not be replayed with the Supabase CLI from a clean checkout.
- Added `supabase/config.toml` with local project ID `gist-house` and Postgres major version 17, matching the dev database's Postgres 17.12.
- Added `.github/workflows/stage06-db-replay.yml`. It starts a fresh local Supabase stack, runs `supabase db reset --local --yes` to replay every checked-in migration from empty state, then runs the SQL pgTAP suite. This workflow uses only GitHub-hosted runner resources and does not create a paid Supabase branch or touch the dev project.
- First clean-replay run: `50915828468`; queued/in progress at the time this handoff note was written. Web check run after adding the config/workflow: `50915828422`; queued/in progress at the time of writing. Do not mark clean replay complete until run 50915828468 finishes successfully.
- Dev project migration history contains 14 Stage 6 migration entries. Repository has 14 Stage 6 migration files. The applied names and file basenames are not all identical because migrations were applied through the Supabase management tool with explicit names; local replay will validate the checked-in SQL sequence, but does not rewrite or reconcile the remote dev migration ledger. Keep that distinction explicit.
- No Supabase development branch exists for this project. A paid branch is not required for the local clean-replay workflow.


## Migration ordering correction and Stage 2–5 security review — 2026-12-21

- The first clean replay run `50915828468` correctly exposed an ordering defect: the Stage 6 foundation migration ran before Stage 4 created `public.seasons`. The source chain had Stage 6 timestamps earlier than Stage 4/5 despite Stage 6 depending on both.
- Re-sequenced the 14 Stage 6 migration filenames after Stage 5 (Stage 5 ends at `202612220260`). The SQL bodies were copied byte-for-byte; old misordered names and intermediate incorrectly padded filenames were removed. New Stage 6 source sequence is `20261222030000` through `20261222031300`.
- The latest clean-replay run on the corrected sequence before the subsequent documentation commits was `50916731716`; it was queued when last checked. Latest web check on that sequence was `50916731799`; it was also queued. Check current PR-head runs before claiming either has passed.
- Added `docs/handoffs/stage-06-migration-reconciliation.md` with the exact remote dev ledger inventory and repository source sequence. The remote dev ledger has 14 Stage 6 entries, but several names differ from repository source migration basenames (including private budget guard vs cooking session budget guard). We did not alter the remote ledger or run migration repair: the management migration list exposes names/versions, not the original applied SQL bodies, so a blind repair would be unsafe.
- Added `docs/security/stage02-05-definer-review.md`. Read-only review of dev advisor findings: 19 authenticated-callable Stage 2–5 SECURITY DEFINER functions; all inspected functions are owned by postgres, use explicit empty search_path, and use admin/service/housemate-owner checks as documented. Also 11 RLS auth-initplan performance warnings and 30 multiple-permissive-policy warnings. No Stage 2–5 migrations or database objects were changed; owner approval and role-matrix tests remain required before production.
- Stage 6 still needs authenticated browser/E2E verification with actual admin, housemate, and viewer test accounts. No credentials for those accounts are available in this repository context, so no real-account browser run is claimed.


## Authenticated browser test harness — 2026-12-21

- Added Playwright 1.57.0 as a web dev dependency and `npm run e2e`.
- Added `apps/web/scripts/e2e/seed-local.mjs`, which creates ephemeral local-only admin, four housemate, and viewer Auth users and seeds a four-housemate live season, role roster, weekly food budget, pantry item/price, and a chore. These credentials are test fixtures only and are never sent to or created in `gist-house-dev`.
- Added `apps/web/e2e/stage06-auth.spec.ts` covering admin controls and viewer denial, housemate chores and non-admin/non-viewer restrictions, viewer meal screen and housemate denial, and signed-out access.
- Added `.github/workflows/stage06-e2e.yml`, which starts an isolated local Supabase stack, replays migrations, creates synthetic test accounts, builds the production app, and runs Chromium tests. It uses no live Supabase project or real user credentials.
- E2E workflow run `50917264885` was in progress at last check; do not mark browser tests passed until its final Playwright step succeeds. The separate clean replay run `50917264921` was queued at last check.
- Real-account testing against `gist-house-dev` remains a separate manual sign-off. No real user credentials were available or used.


## CI failure triage and follow-up — 2026-12-22

- The first corrected clean replay reached the SQL tests. The Stage 6 pgTAP file passed (26 assertions), but the all-files suite failed in pre-existing Stage 4/5 fixtures: Stage 4 test seasons are inserted directly as `live` without initializing the Stage 5 game pool (the Stage 5 live-season capacity guard correctly rejects them), and Stage 5 tests hard-code character UUIDs that are absent from the clean migration database. No Stage 2–5 test or migration files were changed because Stage 2–5 remediation requires explicit owner approval.
- Scoped the Stage 6 database workflow to run `supabase test db --local supabase/tests/stage06_chores_cooking.test.sql` after a full clean migration replay. This keeps Stage 6 migration replay and its own 26 assertions verifiable without disguising or modifying the unrelated legacy fixture failures. The broader Stage 2–5 suite remains a separately tracked test-fixture issue.
- The first browser E2E run reached Chromium installation but the GitHub-hosted `ubuntu-latest` image had moved to Ubuntu 26.04, which Playwright 1.57.0 does not support. Pinned both Stage 6 database and browser workflows to `ubuntu-24.04`.
- Updated the isolated E2E seed to initialize the four-week season's ten-game Stage 5 game pool before changing the season phase to live; this satisfies the Stage 5 capacity guard without touching the dev project.
- Latest follow-up commit sequence: runner pin, Stage 6-only pgTAP scope, and local game-pool fixture. Recheck workflow runs from the final branch head before claiming the clean replay or browser tests pass.
- The Stage 6 cooking-session function delimiter fix and serialized/rebased web lockfile commit workflow remain in place. Latest web build run `51026502809` passed install, typecheck, and production build.
- Remote dev migration history remains untouched. No merge to `main`; PR #5 remains draft until all relevant checks and owner sign-offs are complete.


## Current verification checkpoint — 2026-12-22 (supersedes earlier queued/in-progress notes)

- Web checks run `51027716457` (#106) completed successfully: `npm run typecheck` and production `npm run build` passed.
- Clean replay run `51027710436` (#66) completed successfully: the workflow replayed every checked-in migration from an empty local Supabase database, then ran `supabase/tests/stage06_chores_cooking.test.sql`; pgTAP reported 26/26 tests passed. The full Stage 2–5 test suite was not run in this workflow because its existing fixture failures are tracked above.
- Authenticated browser E2E run `51027716504` (#13) completed successfully: four Playwright tests passed. Coverage includes admin access boundaries, housemate access boundaries and chore completion, viewer meal-page access boundaries, and signed-out denial. This uses isolated synthetic local accounts, not real dev-project users.
- The DB replay and E2E runs were triggered immediately before the latest docs-only commit `45d1205edae317ba780025815f09c5df17aa5914`; application code and SQL migrations were unchanged by that docs-only commit.
- Read-only inspection of `gist-house-dev` confirms the project is `ACTIVE_HEALTHY`, the ten Stage 6 tables exist with RLS enabled, the Stage 6 role/chore/cooking/meal policies exist, the weekly-state HOH trigger exists, and both `stage06-cook-selection-timeout` (15 seconds) and `stage06-finalize-meal-judging` (every minute) are installed.
- Dev migration history contains 14 Stage 6 entries, matching the 14 repository Stage 6 migration files by count. The remote versions/names do not exactly match source filenames. No migration-ledger repair, migration reapplication, or destructive reconciliation has been performed.
- The security advisor's 19 authenticated-callable SECURITY DEFINER warnings are all Stage 2–5 public functions; no Stage 6 public SECURITY DEFINER function appeared in that finding set. Stage 6's private SECURITY DEFINER helpers use empty search_path and role/owner checks where applicable; the private schema is not added to `supabase/config.toml` API schemas.
- PR #5 remains open, draft, and reported mergeable by GitHub. No merge to `main` has occurred.

## Remaining work before Stage 6 sign-off

1. Complete a structural dev-versus-clean comparison of Stage 6 columns, constraints, indexes, function definitions/grants, RLS policies, triggers, and cron schedules. Keep the remote migration ledger untouched unless a separately reviewed reconciliation plan is approved.
2. Expand browser integration tests beyond the current four access/chores checks to exercise HOH cook selection and timeout fallback, role claim/override, cooking session creation and budget enforcement, viewer rating insert/edit/deadline/finalization, admin pantry/price changes, and chore skip/excuse/House Cred refund.
3. Run a manual walkthrough with real authorized admin, housemate, HOH, and viewer accounts in the dev project. Do not use synthetic CI credentials for this sign-off.
4. Correct the older Stage 2–5 fixture suite only with explicit owner approval; it is not a Stage 6 code blocker and must not be silently changed here.

PR stays draft until the schema comparison and manual sign-off are complete. David retains responsibility for merging.

## Final workflow expansion and reconciliation — 2026-12-22

- Added four Stage 6 migrations (314–317) to correct wager outcome handling, serialize wager claims safely under Stage 5 result privacy, protect admin cook override row locking, and protect viewer rating row locking against timed finalization. Added migration 318 to capture the two cooking lookup indexes present in dev but missing from the clean replay chain.
- Applied migrations 314–318 normally to `gist-house-dev`; the dev migration ledger now has 19 Stage 6 entries, matching the 19 Stage 6 source migrations by count. No existing migration ledger entries were repaired, renamed, deleted, or replayed. No user data was rewritten.
- The Stage 6 SQL test now has 43 assertions. It passed on dev after migrations 314–318. It checks the Stage 6 object inventory, RLS, HOH cook window, wager outcome/claim rules, anonymous RPC denial, scoped SECURITY DEFINER/search-path settings, and a dev-versus-clean structural signature for 11 tables, 23 Stage 6 functions, 25 policies, 4 triggers, 2 cron jobs, and table/schema grants.
- The structural signature initially exposed two lookup indexes present in dev but missing from the checked-in migration chain: `cooking_sessions_week_idx` and `cooking_session_items_session_idx`. Migration 318 now creates both with `IF NOT EXISTS`; this is an explicit source-chain reconciliation, not a ledger repair.
- Expanded `apps/web/e2e/stage06-auth.spec.ts` to cover pending HOH cook override denial, self cook selection, wager winner non-cook claim and duplicate claim denial, remaining-role randomization, pantry CRUD and price history, cooking budget guard and immutable price snapshot, idempotent daily chore generation, chore completion/skip/excuse and one-time House Cred refund, timed viewer rating/edit/privacy/finalization, random cook timeout fallback, and the fewer-than-four admin safeguard.
- E2E found two row-lock permission problems. `stage06_assign_role` and `stage06_submit_meal_rating` now use narrowly scoped SECURITY DEFINER RPCs with empty search paths and explicit admin/viewer checks. RLS still protects direct table access and individual viewer ratings.
- Fixed a UI state issue where full workspace refresh unmounted the HOH selection, admin judging, and viewer rating panels before their local confirmation/deadline state could update. Those flows now use a silent refresh.
- Added `docs/security/stage06-definer-review.md` and `docs/handoffs/stage-06-dev-manual-signoff.md`. The latter is the final real-account walkthrough checklist; no real dev test accounts were created or used by automation.
- Latest clean replay and authenticated browser E2E runs after migration 318 and the UI fixes are still in progress. Do not mark them passed until their final SQL/Playwright steps complete. Web checks passed after the latest app changes.
- PR #5 remains draft and unmerged. Stage 2–5 migrations/tests remain untouched; known legacy Stage 4/5 fixture failures remain separately documented. No merge to `main`.