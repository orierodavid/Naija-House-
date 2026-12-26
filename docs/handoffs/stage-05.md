# Gist House — Stage 5 Handoff: Games, Tasks and Wager

## Status
- Branch: `stage-05-games`
- Base: `stage-04-house-engine`
- Development Supabase project: `gist-house-dev` (`vuegfyycglkjmxmgvjuf`)
- 28 Stage 5 database migrations are now in the branch; the immunity-save follow-up migration is awaiting clean-replay validation before deployment to dev.
- Existing 11 Stage 5 Edge Functions are deployed and ACTIVE with JWT verification enabled; the new `save-immunity-housemate` function is in the branch and awaits deployment after migration validation.
- Minute scheduler installed and active.
- 63 existing Stage 5 pgTAP assertions passed: 36 core game/task/wager assertions, 15 retry-safety and RPC-permission assertions, and 12 runtime retry assertions. Five new immunity-save assertions await clean-replay validation. These include checks that weeks 6 and 7 (not finale week 8) are immunity weeks in an eight-week season.
- TypeScript tests are authored but not executed: the repository has no root `package.json`, TypeScript config, or test runner.
- The repository structure document was supplied. The mobile-first reusable player and 15 per-game modules now live under `apps/web/src/games/`.
- `start-game` is deployed as version 3 and returns the server start timestamp and attempt status for safe resume/retry.
- `record-game-action` is deployed as version 2 and requires a stable client action UUID; the new privileged RPC is executable only by `service_role`.
- `finalize-game` is deployed as version 2 and returns an already-finalized result on retry.
- PR #4 now targets `develop`. The Next.js housemate game route and authenticated Speed Tap gameplay test are implemented in the downstream Stage 6 branch, which owns the web app scaffold.

## Approved rules implemented
- One shared season-wide game pool for Monday HOH and Tuesday wager. Minimum enabled game entries: `2 * season_weeks + 2`. A game is marked used on first attempt start. A pre-score technical failure returns it to the pool; a different enabled backup game is selected, and the backup becomes used when it starts. Explicit oldest-used reuse also excludes disabled catalogue entries. Explicit oldest-used reuse also excludes disabled catalogue entries. Pool exhaustion creates an admin alert; explicit admin RPC only permits reuse of the oldest-used game. A season cannot go live without an initialized pool of the required size, and admins cannot disable catalogue entries below an active season's required capacity.
- A different content set on the same engine is a distinct catalogue entry.
- Wager records both entered and skipped housemates. Highest score wins; lowest valid entrant loses. No entrants or one entrant means no contest. Top/bottom ties get a 60-second tiebreaker; if still tied, an admin chooses only from the housemates still tied, with a reason logged. Week advancement is blocked until the tie is decided.
- Wager winner perk choices: one cosmetic, one assigned-chore swap, or choose cleaner/shopper/waste-manager role. Loser receives an extra chore. No wager output is wired into ratings, votes, immunity, nominations or eviction.
- Individual tasks only: one per active housemate on Wednesday and Thursday, from an admin-editable bubble-safe task library. Assignment, deadline, submission and result are separate fields. Admin review/override is event-logged; an override reason is required when changing a previously reviewed result. House Cred is the only task reward.
- Stage 4 weekly-state column names are retained: `hoh_user_id`, `immunity_winner_user_id`, `saved_housemate_user_id`. The HOH winner is always stored in `hoh_user_id`; in immunity weeks the same user is also stored in `immunity_winner_user_id`. The database check requires equality and the trigger restricts the immunity field to the configured weeks immediately before the finale (weeks 6–7 of an eight-week season). A new week automatically receives a weekly_state row.
- Monday HOH, Tuesday wager and Wednesday/Thursday task releases default to 17:30 WAT. Wednesday/Thursday deadlines default to 23:59 WAT on the same day. Schedule values are stored as WAT settings and converted to UTC timestamptz for scheduled records. The Thursday deadline is validated against Friday nominations.
- The scheduler runs every minute; game slots and task slots are independent. Existing Stage 4 schedule keys `monday_hoh`, `tuesday_wager`, and `friday_nominations` are preserved.

## Game library
- 24 distinct engine/content-set entries, satisfying the 18-entry minimum for an eight-week season.
- 15 game concepts: Danfo Bus-Stop Memory, Market Basket Maths, Naija Spot the Difference, Speed Tap, Suya Stick Sequence, Jollof Ingredient Order, Nigerian Life Trivia, Market Stall Sort, Lagos Traffic Recall, Aso-Ebi Pattern Match, Generator Switch Puzzle, Naija Price Check, Keke Route Puzzle, Quick Queue Challenge, and Party Preparation Rush.
- 14 engine keys, with multiple content sets for several engines.
- All 24 games have private answer keys and public challenge data separated in the database.
- Per-game server deadlines are 30, 180 or 240 seconds; the overall session window is 15 minutes.
- Speed Tap records taps through a server-timestamped Edge Function. The client cannot supply the score or signal index. A client action UUID makes request retries idempotent.

## Tables (all have RLS enabled)
1. `game_catalog`
2. `game_answer_keys`
3. `season_game_pool`
4. `game_sessions`
5. `game_attempts`
6. `game_actions`
7. `wager_entries`
8. `wager_results`
9. `task_catalog`
10. `weekly_task_assignments`
11. `house_cred_ledger`
12. `stage05_scheduler_runs`
13. `stage05_admin_alerts`

Private game answer keys are admin/service-role only. Attempts and timed actions are writable only through server-side functions. Wager choices and task submissions use narrow RPCs rather than direct client table writes. Admin alerts are published to Supabase Realtime.

## Migrations
1. `202612220000_stage05_games_tasks_wager.sql`
2. `202612220010_stage05_engine_rpc_scheduler.sql`
3. `202612220020_stage05_game_task_workflows.sql`
4. `202612220030_stage05_wager_tiebreaker_and_scheduler_hardening.sql`
5. `202612220040_stage05_backup_and_tiebreaker_hardening.sql`
6. `202612220050_stage05_scoring_privacy_and_cred_hardening.sql`
7. `202612220060_stage05_game_content_seed.sql`
8. `202612220070_stage05_final_result_and_advance_guard.sql`
9. `202612220080_stage05_add_game_variety.sql`
10. `202612220090_stage05_schedule_and_failure_guards.sql`
11. `202612220100_stage05_weekly_state_bootstrap.sql`
12. `202612220110_stage05_admin_game_key_access.sql`
13. `202612220120_stage05_attempt_write_lockdown.sql`
14. `202612220130_stage05_admin_realtime_alerts.sql`
15. `202612220140_stage05_server_timed_actions.sql`
16. `202612220150_stage05_per_game_server_deadlines.sql`
17. `202612220160_stage05_game_action_write_lockdown.sql`
18. `202612220170_stage05_schedule_defaults_and_week_anchor.sql`
19. `202612220180_stage05_admin_tie_candidate_guard.sql`
20. `202612220190_stage05_wager_entry_window.sql`
21. `202612220200_stage05_immunity_week_boundary_fix.sql`
22. `202612220210_stage05_require_immunity_hoh_pair.sql`
23. `202612220220_stage05_distinct_backup_game.sql`
24. `202612220230_stage05_live_game_capacity_guard.sql`
25. `202612220240_stage05_enabled_backup_filter.sql`
26. `202612220250_stage05_retry_safety.sql`
27. `202612220260_stage05_retry_rpc_grants.sql`
28. `202612220270_stage05_immunity_save.sql` — immunity winner save selection, one-time guard and housemates-only event.

## SQL functions and triggers
Core RPCs:
- `stage05_initialize_game_pool`
- `stage05_start_attempt`
- `stage05_submit_attempt`
- `stage05_record_game_action`
- `stage05_mark_absentees`
- `stage05_finalize_hoh`
- `stage05_finalize_wager`
- `stage05_resolve_hoh_tie`
- `stage05_resolve_wager_tie`
- `stage05_enter_wager`
- `stage05_choose_wager_perk`
- `stage05_submit_task`
- `stage05_review_task`
- `stage05_release_tasks_for_day`
- `stage05_release_failed_game`
- `stage05_admin_reuse_oldest_game`
- `stage05_scheduler_tick`
- `admin_update_stage05_schedule`
- `stage05_save_housemate` (immunity winner selects one other active housemate once during an immunity week; event visibility is housemates only)

Triggers/helpers:
- weekly_state creation on each new season week
- immunity-week winner/HOH validation
- week-advance blocker while a tiebreaker is unresolved
- bubble-safe task-content validation
- admin alert creation from tie and empty-pool events

## Edge Function endpoints (all ACTIVE; JWT verification enabled)
- `start-game` (v3; returns attempt status and server start/deadline timestamps)
- `submit-game-attempt`
- `record-game-action` (v2; requires stable client action UUID)
- `finalize-game` (v2; returns stored result on retry)
- `fail-game`
- `enter-wager`
- `choose-wager-perk`
- `resolve-game-tie`
- `generate-weekly-tasks`
- `submit-task-result`
- `review-task`
- `save-immunity-housemate` (new; authenticates housemate and invokes `stage05_save_housemate`)
- `save-immunity-housemate` (authenticated Edge Function wrapping the immunity-save RPC)

All service-role keys remain server-side. Existing Supabase environment variables:
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY` (Edge Functions only)

## Scheduled jobs
- `gist-house-stage05-scheduler`: every minute, calls `public.stage05_scheduler_tick()`.
- pg_cron is enabled in the dev project.
- The scheduler converts WAT schedule slots to UTC instants. It creates game sessions and individual task assignments independently.

## Security review
- Supabase security advisor reported 0 critical issues. There are 19 warning-level issues across the project, including Stage 5 SECURITY DEFINER RPCs that enforce admin/owner checks and use an empty search path; re-review before production.

## Tests
- `supabase/tests/stage05_immunity_save.test.sql`: 5 pgTAP assertions for RPC existence, winner authorization path, saved-housemate persistence, housemates-only visibility and one-time use (pending clean-replay validation).
- `supabase/tests/stage05_games.test.sql`: 36 pgTAP assertions passed against `gist-house-dev`.
- `supabase/tests/stage05_retry_safety.test.sql`: 15 pgTAP assertions passed for retry guards and RPC permissions.
- `supabase/tests/stage05_retry_runtime.test.sql`: 12 pgTAP assertions passed for repeated game start, game submission, Speed Tap action, wager entry and task submission.
- `supabase/tests/stage05_game_catalog.test.ts`: authored, not executed.
- The Vitest test runner is not yet configured in the repository.
- No real season/user gameplay fixture has been run end-to-end yet. There are currently no Stage 5 game sessions in the dev database; the game pool is initialized per season by calling `stage05_initialize_game_pool(p_season_id)`.

## Shared TypeScript files
- `packages/shared/src/games/catalog.ts`
- `packages/shared/src/games/runtime.ts`
- `packages/shared/src/tasks/types.ts`

## Mobile game UI
- `apps/web/src/games/GamePlayer.tsx`: shared setup, play, score and result experience; mobile-sized controls; client sends answers only and displays server score.
- `apps/web/src/games/types.ts`: typed challenge, submission and timed-action contract.
- `apps/web/src/games/registry.ts`: registry for 15 game concepts.
- 15 per-game folders under `apps/web/src/games/`, each exporting its engine and catalogue slugs.
- `apps/web/src/games/README.md`: housemate-route integration instructions.
- The player supports question inputs, ordering, pattern selection, sorting, text-scene difference selection and server-recorded Speed Tap actions.
- The `start-game` response includes `server_started_at` and `server_deadline`; the client uses these for display only. Server timestamps and scoring remain authoritative.

## Assumptions requiring product confirmation before production
- Generic game scoring currently seeds 10 points per correct answer.
- Speed Tap uses 5-second signal windows, a 1.5-second fast-response threshold, +10 for a correct fast tap and -5 for a false tap. This is an implementation default, not a previously locked product rule.
- Initial task rewards are seeded at 1–2 House Cred points. Admin can edit task rewards.
- The seeded game prompts and eight starter tasks are initial editable content.
- The wager perk is recorded in Stage 5; actual chore/role assignment effects belong to the chore/housekeeping stage.
- The scheduler anchors a week opened on Sunday to the following Monday's WAT schedule.

## Outstanding work
- Implement the immunity winner's save-selection RPC and Edge Function after the event visibility rule is confirmed; Stage 5 currently writes the HOH and immunity winner but does not yet write `saved_housemate_user_id`.
- Mount `GamePlayer` in the future housemate game route once the Next.js `apps/web/src/app` scaffold and `apps/web/package.json` exist. The supplied architecture specifies the target folder structure; the current repository does not yet contain the app route scaffold.
- Add and run the full Vitest/TypeScript suite once the root test runner is agreed.
- Add full RLS integration tests with authenticated admin/housemate users and end-to-end tests for scoring, no-repeat/backup, wager ties, task overrides and immunity-week state.
- Initialize the game pool for each season after season creation.
- Review the provisional scoring and House Cred defaults before production.

## HANDOFF SUMMARY
### Tables
13 new Stage 5 tables listed above; all RLS enabled.

### Functions
The SQL RPCs and private trigger helpers are listed above. Shared TypeScript exports include `GAME_LIBRARY`, `MIN_GAMES_FOR_SEASON`, `assertGamePoolSize`, `nextGamePhase`, `createGameRuntime`, `startGameRuntime`, `recordGameAnswer`, `prepareGameSubmission`, `markGameSubmitted`, `showGameResult`, and `toGameViewModel`.

### Endpoints
12 Edge Functions listed above.

### Environment variables
`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (server-only).

### Scheduled jobs
`gist-house-stage05-scheduler`, every minute via pg_cron.

### Assumptions
24 catalogue entries (15 concepts) for the default 8-week season; 10-point correct-answer scoring; provisional speed-tap scoring/timing; 1–2 House Cred task rewards; Sunday week-opening anchor; Stage 6 consumes the stored wager chore/role perk.

### Open questions
Confirm provisional scoring and House Cred values before production. The Next.js app route scaffold and `apps/web/package.json` are not yet in the repository. The game player is ready to be mounted when that app shell is created. The immunity save-pick event visibility is still awaiting product confirmation before the save-selection endpoint is added.
