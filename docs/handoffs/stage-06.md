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
RPCs: `stage06_open_meal_judging`, `stage06_submit_meal_rating`, `stage06_finalize_meal_judging`, `stage06_record_chore_skip`, `stage06_excuse_chore`, `stage06_set_weekly_budget`, `stage06_create_cooking_session`, `stage06_assign_role`.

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

Repository migration snapshot: `supabase/migrations/20261221213000_stage06_chores_cooking_viewer_judging.sql` (must be reconciled with applied SQL before production merge).

## Known incomplete items / release blockers
- Role assignment RPC currently supports admin assignment/override with reason, but automated HOH deadline fallback, wager-winner claim workflow and random allocation are not yet implemented.
- Chore daily generation/completion and House Cred zero-floor ledger enforcement need end-to-end integration.
- Cooking client UI and route integration are not complete.
- Viewer judging closure needs a scheduled worker/pg_cron job; currently the RPC enforces the close timestamp on submission and an admin/service invocation is needed to finalize.
- Simulation's probabilistic disaster uses client/shared engine for preview; authoritative server simulation must be added before production.
- Pantry JSON is seed data; automated import/upsert is not yet wired.
- TypeScript tests authored but not run; repository test runner setup must be confirmed.
- No E2E/authenticated RLS test suite run. Do not treat this stage as production complete.

## Environment variables
No new secrets. Use existing server-only Supabase URL and service-role configuration only in trusted server functions; never expose service role to browser.

## Scheduled jobs
No Stage 6 scheduled job installed yet.

## Assumptions
- Meal category totals are arithmetic averages, not weighted.
- Viewer eligibility is JWT `app_metadata.role='viewer'`.
- Admin is JWT `app_metadata.role='admin'`.
- Budget consumption is charged when a cooking session is created.
- Viewer rating edits overwrite their prior rating until the close timestamp.

## Handoff status
Stage 6 foundation deployed to dev, but implementation is partial and must not be merged as complete until blockers above are closed and tests pass.
