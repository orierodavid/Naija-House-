# Gist House — Stage 5 Handoff: Games, Tasks and Wager

## Status
Stage 5 branch: `stage-05-games`, based on `stage-04-house-engine`.
This handoff records the approved scope and the initial schema/catalog work. It is not a claim that the entire stage is deployed or production-ready.

## Approved rules
- One shared season-wide game pool for Monday HOH and Tuesday wager. A game is consumed when it starts. A technical failure before any score is recorded returns it to the pool; the backup that actually runs is consumed. No silent reuse. Empty pool requires an admin warning and explicit reuse choice of the oldest-used game.
- Pool size minimum is `2 * season_weeks + 2`; distinct engine/content-set pairs count as distinct games.
- Wager stores entered and skipped participants. Top score wins, bottom score loses; no entrants means no contest, one entrant means no contest, and tied top/bottom scores enter a 60-second tiebreaker.
- Wager winner perk: one cosmetic, one assigned-chore swap, or choose cleaner/shopper/waste-manager role. Loser receives an extra chore. No outcome affects votes, ratings, immunity, nominations or results.
- Tasks are individual, one per active housemate per Wednesday and Thursday, drawn from an admin-editable safe task library. Store assignment, deadline, submission and result separately. Admin overrides require a reason and event log. Task rewards are House Cred only. No outside contact or bubble-breaking tasks.
- Admin resolves a still-tied tiebreaker only among tied housemates, with reason logged; week advancement remains blocked until resolved and admin is alerted.
- Stage 4 column names are preserved: `hoh_user_id`, `immunity_winner_user_id`, `saved_housemate_user_id`. In immunity weeks, HOH and immunity winner must match; otherwise immunity winner is null.
- All schedule timestamps are UTC; WAT is Africa/Lagos. Monday HOH, Tuesday wager and Wednesday/Thursday tasks default to 17:30 WAT. Task deadlines default to 23:59 WAT. Thursday deadline must precede Friday nominations.

## Files currently added
- `supabase/migrations/202612220000_stage05_games_tasks_wager.sql`
- `packages/shared/src/games/catalog.ts`
- `supabase/tests/stage05_game_catalog.test.ts`

## Initial database objects
Tables: `game_catalog`, `game_answer_keys`, `season_game_pool`, `game_sessions`, `game_attempts`, `wager_entries`, `wager_results`, `task_catalog`, `weekly_task_assignments`, `house_cred_ledger`, `stage05_scheduler_runs`.
The migration enables RLS on every new table and adds an immunity-week guard/check against Stage 4 weekly state.

## Current catalogue
18 distinct game entries across memory, maths, observation, reaction, sequence, trivia, sorting and pattern engines. Each entry has a separate content-set key. The TypeScript catalogue exposes public instructions only; answer keys belong in the server-only database table.

## Important remaining implementation
- Add and verify pool initialization, selection, fallback/release and explicit admin reuse RPCs.
- Add Edge Functions for starting/submitting/finalizing game attempts, tiebreakers, wager entry/perk selection, task release/submission/review.
- Implement server-only score calculation, absentee zeroes, winner/loser calculation, event log/alert and week-advance guard.
- Add pg_cron minute scheduler for per-season editable WAT release times. The dev project currently has pgTAP enabled but pg_cron was not enabled at inspection.
- Add database tests for RLS, one-attempt enforcement, server deadlines, fallback rules, task safety/overrides, wager non-impact and immunity-week constraint.
- Build the mobile game shell when the Next.js app scaffold is introduced; the current repository has no web app scaffold.
- Run the new TypeScript test suite after a root test runner is configured.

## Environment variables
Existing Edge Function environment only: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (server only). No third-party secrets introduced by the current files.

## HANDOFF SUMMARY
### Tables
11 tables listed above.

### Functions
The shared TypeScript catalogue currently provides `MIN_GAMES_FOR_SEASON`, `assertGamePoolSize`, `nextGamePhase`, and `assertSubmissionShape`. SQL admin schedule RPC and complete game/task orchestration remain to be added.

### Endpoints
None added yet.

### Environment variables
`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (existing Supabase Edge Function variables).

### Scheduled jobs
None installed. pg_cron was not enabled in the development project at inspection.

### Assumptions
The 18 seeded game entries satisfy the default eight-week season. Longer seasons must have additional enabled entries before play begins. Existing Stage 4 weekly-state column names are retained.

### Open questions
No new rules questions. Remaining work is implementation and verification listed above.
