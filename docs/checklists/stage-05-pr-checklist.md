# Stage 5 PR Checklist

## Scope and compatibility
- [x] New Stage 5 migrations only; no Stage 2–4 migration or function edited.
- [x] Existing Stage 4 `weekly_state` column names preserved.
- [x] One shared season-wide pool; used on first start; pre-score failure returns to pool; backups must be different games.
- [x] A season cannot go live without a sufficiently sized initialized pool; active seasons cannot disable games below capacity.
- [x] Empty pool creates an admin alert and requires explicit oldest-used reuse.
- [x] Wager entrants and skips stored; no contest for fewer than two entrants.
- [x] Tiebreakers are 60 seconds; admin decision is limited to still-tied players and reason is event-logged.
- [x] Week advancement is blocked while a tiebreaker is unresolved.
- [x] Wager perks and task House Cred do not affect votes, ratings, immunity, nominations or eviction.
- [x] Individual Wednesday/Thursday tasks only; bubble-safe content validation.
- [x] Immunity winner equals HOH in immunity weeks; null in normal weeks.
- [x] Immunity winner save-selection RPC, housemate-only event visibility and pgTAP coverage added in the Stage 5 follow-up migration.
- [x] WAT schedule values converted to UTC; scheduler runs independently for game and task slots.

## Database and security
- [x] All 13 new tables have RLS enabled.
- [x] Client cannot directly insert game attempts or timed actions.
- [x] Client cannot directly write wager entries or task results.
- [x] Private game answer keys are admin/service-role only.
- [x] Server-side attempt deadlines and scoring RPCs.
- [x] Retried starts, identical submissions, wager entries, task submissions, reviews, perk choices, tie decisions and explicit reuse are idempotent.
- [x] Speed Tap requests use a stable client action UUID; RPC execution is restricted to service role.
- [x] Admin tie/empty-pool alerts published to Supabase Realtime.
- [x] pg_cron scheduler installed.

## Code and tests
- [x] Shared TypeScript game catalogue and runtime.
- [x] Shared task/wager types.
- [x] Edge Functions deployed with JWT verification.
- [x] 63 pgTAP assertions passed in dev (36 core + 15 retry/RPC-permission + 12 runtime retry tests).
- [ ] Vitest/TypeScript tests run after root test tooling is agreed.
- [ ] Full authenticated-user gameplay integration test.
- [x] Mobile-first reusable React game player and 15 per-game modules added under `apps/web/src/games/`.
- [ ] Mount the player in a housemate route after the Next.js `src/app` scaffold exists.
- [ ] Provisional game scoring and House Cred values approved for production.

## Release
- [ ] Rebase/retarget to `develop` after Stage 2–4 dependency PRs are merged.
- [ ] Review migration order and deploy from migrations.
- [ ] Verify Edge Function versions and environment variables.
- [ ] Verify pg_cron job and admin Realtime alert subscription in the UI.
- [ ] David merges to `main`; ChatGPT does not merge to `main`.
