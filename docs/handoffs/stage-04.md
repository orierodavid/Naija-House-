# Gist House — Stage 4 Handoff: House Engine

## Branch and dependency
- Branch: `stage-04-house-engine`, created from `stage-03-entry-test`.
- Stage 4 PR initially targets `stage-03-entry-test`; retarget to `develop` only after Stage 2 and Stage 3 PRs merge.
- No Stage 2 or Stage 3 files are modified.
- No merge to `main` is performed.

## Delivered migrations
All Stage 4 migrations are additive and numbered; no earlier migration was edited:
1. `supabase/migrations/202612212300_stage04_house_engine.sql`
2. `supabase/migrations/202612212310_stage04_house_engine_hardening.sql`
3. `supabase/migrations/202612212320_stage04_house_engine_access_hardening.sql`
4. `supabase/migrations/202612212330_stage04_house_engine_alliance_and_grants.sql`
5. `supabase/migrations/202612212340_stage04_house_engine_private_helpers.sql`
6. `supabase/migrations/202612212350_stage04_house_engine_alliance_helper_fix.sql`
7. `supabase/migrations/202612212360_stage04_enable_pgtap.sql`
8. `supabase/migrations/202612212370_stage04_house_engine_housemate_state_and_alliance_controls.sql`
9. `supabase/migrations/202612212380_stage04_house_engine_memory_guard.sql`
10. `supabase/migrations/202612212390_stage04_house_engine_memory_and_alliance_hardening.sql`

## Tables
- `seasons`: phase, pause flag, current week, `season_weeks`, `housemates_start`, `finalists`, `immunity_weeks`, free votes, vote window, vote price, prize percentage and editable WAT schedule.
- `season_weeks`: week lifecycle and required/completed event checklist.
- `housemates`: season membership, Stage 2 final character assignment, active/evicted/removed status and joined/evicted week.
- `weekly_state`: HOH, immunity winner, saved housemate and nominees.
- `house_events`: append-only event log with immutable visibility.
- `housemate_mood`: 0–100 mood, initial 50.
- `housemate_relationships`: directional -100..100 scores, initial 0; friend >=25, rival <=-25, otherwise neutral.
- `house_adjustment_rules`: 14 approved initial adjustment rows; admin-editable.
- `house_alliances`, `house_alliance_members`: alliance roster and membership.
- `housemate_weekly_memories`: private per-housemate weekly AI summary, separate from Stage 7 thread summaries.
- `season_advance_requests`: idempotency receipts for safe retry.

All 12 Stage 4 tables have RLS enabled. Mood, relationships and memories are readable to admins and the trusted service role/AI host only. Authenticated users have table privileges required for admin access, but RLS policies deny non-admin rows. Every Stage 4 table has explicit service-role grants where required.

## Eviction plan
TypeScript `generateEvictionPlan({season_weeks,housemates_start,finalists})` distributes total evictions across weeks 2 through penultimate week, placing remainder evictions later. Week 1 and the finale have zero evictions. Each week reports active roster, non-HOH count, nominee count and a warning flag when evictions exceed three. It throws if nominees (evictions + 2) exceed non-HOH housemates or the final count does not equal configured finalists.
Expected 15-to-5 schedules:
- 4 weeks: 0,5,5,0
- 6 weeks: 0,2,2,3,3,0
- 8 weeks: 0,1,1,2,2,2,2,0
- 10 weeks: 0,1,1,1,1,1,1,2,2,0
- Odd case, 7 weeks: 0,2,2,2,2,2,0

## Morale and relationships
The approved initial adjustment rows live in `house_adjustment_rules` and admins can edit them. Values are small. Directional relationship scores are stored separately for A→B and B→A. Threshold labels are friend (25+), neutral (-24..24), rival (-25 or below).
These scores never feed votes, popularity ratings, immunity, nominations or eviction. Their permitted uses remain the AI host, cooking/chore events and admin reports. Event adjustments are database-driven; alliance join/leave/betrayal RPCs also apply their configured deltas. Scores are not exposed to housemates or viewers.

## Alliances
- Housemates create alliances of 2–4 members; the creator must be included.
- One active alliance per housemate is enforced by a partial unique index. Admin can override membership through the audited RPC.
- Admin can update/deactivate alliances through an admin-only RPC.
- Viewers can read all alliances; members and admins can read their alliance; non-member housemates cannot.
- No alliance chat and no alliance power over votes or results.
- Join, leave and betrayal are logged as events and apply the editable relationship/mood adjustment defaults.

## Event visibility
Visibility is set at creation and the append-only log prevents edits:
- `admin_only`: admin.
- `housemates`: housemates and admin, never viewers.
- `viewers`: viewers and admin, not housemates.
- `everyone`: all authenticated audiences.
- Nominations, HOH rating moves and diary-room entries are forced to start `admin_only`.
- A housemate may submit only their own diary entry as `admin_only`; only admins can create airing/reveal events.
- Private-chat events must be `viewers`.
- Housemates-only messages cannot be viewer-visible.
- Publishing requires a new event with the approved audience; the original remains unchanged.

RLS tests cover all four visibility levels, including viewer, housemate, admin and anonymous access.

## Weekly AI memories
- Memory rows are separate from Stage 7 thread summaries.
- `save_housemate_weekly_memory(...)` is service-role-only.
- It accepts source events visible to that housemate (`everyone` or `housemates`) plus that housemate's own diary-room entries.
- It rejects private chats, viewer-only events, another housemate's diary entries, HOH rating moves, payloads containing rating fields and summary text containing rating references.
- Memories remain readable only by admins and the AI host/service role.
- The AI summary-generation prompt/pipeline itself belongs to the AI host stage; this stage provides the guarded storage boundary.

## Weekly state privacy
- `house_weekly_state_public` is a security-invoker view exposing public weekly fields only. The `nominees` column is not granted to client roles.
- `housemate_get_weekly_state(season_id)` is a guarded RPC for housemates/admins to read full house state, including nominees.
- `admin_get_weekly_state(season_id)` is admin-only.
- Stage 4 does not create a rating table or any rating read API. HOH rating moves remain admin-only events.

## Season progression
- Phases move one way: setup → signups → live → finale → closed. Pausing is a separate flag.
- `transition_season_phase` is admin-only and validates allowed transitions. Live entry requires active housemates = configured starting count.
- `advance_season_week` is shared by manual/admin and service-role scheduler calls. It requires a caller-generated UUID idempotency key; retries with the same key return the existing week. It advances only one week at a time, blocks while previous required events are incomplete unless forced with a non-empty reason, and writes an admin-only event with actor label.
- Finale is entered on the configured final week and is blocked unless active housemates equal configured finalists.
- No phase or week skipping is supported.
- Required event names are configured in `season_weeks.required_events`; an empty list means no checklist has been configured for that week.

## Edge Functions and database functions
Edge Functions:
- `POST /functions/v1/advance-season-week`: authenticated admin endpoint; calls the shared SQL advancement function.
- `POST /functions/v1/record-house-event`: authenticated housemate/admin event endpoint; validates visibility rules and delegates insert/score adjustment to a service-role-only SQL function.

Important SQL functions:
- `transition_season_phase`
- `advance_season_week`
- `record_house_event` (service-role-only)
- `create_house_alliance`, `set_alliance_membership`, `admin_update_house_alliance`
- `housemate_get_weekly_state`, `admin_get_weekly_state`
- `save_housemate_weekly_memory` (service-role-only)
- `relationship_label`
- Private RLS helpers in schema `private`.

Scheduler calls `advance_season_week` directly with a stable per-week idempotency key and actor label `scheduler`. The pg_cron job itself is not installed in this stage.

## Environment variables
Built-in Supabase Edge Function environment:
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY` (server-side only; never browser exposed)
No new third-party secrets.

## Tests and verification
- `supabase/tests/stage04_house_engine.test.sql`: 22 pgTAP assertions — passed against `gist-house-dev`.
- `supabase/tests/stage04_event_visibility.test.sql`: 23 pgTAP assertions — passed against `gist-house-dev`.
- `supabase/tests/stage04_memory_guard.test.sql`: 8 pgTAP assertions — passed against `gist-house-dev`.
- `supabase/tests/eviction-plan.test.ts`: Vitest test file covers 4, 6, 8, 10 and 7 weeks, nominee validation, warning flags and relationship thresholds. The expected schedules were independently checked; the Vitest file itself has not been executed because this repository does not yet have a root test-runner/package setup.
- pgTAP was enabled in the dev database by the Stage 4 test-support migration.
- Security advisors report no anonymous-accessible Stage 4 definer helpers. The remaining 10 authenticated SECURITY DEFINER warnings include seven Stage 4 RPCs and three pre-existing Stage 2/3 RPCs; each Stage 4 RPC checks admin, active-housemate ownership, or service-role authorization in its body. Review them again before production.
- Tests were run against the dev project via the Supabase SQL interface; no local CLI/CI test run is claimed.

## Deployment status
- Supabase project: `gist-house-dev`, project ref `vuegfyycglkjmxmgvjuf`, region `eu-west-1`.
- All ten Stage 4 migration files have been applied successfully. During iteration, the stage04_house_engine_housemate_state_and_alliance_controls migration was applied twice; it uses CREATE OR REPLACE and safe privilege changes, so this created a duplicate migration-history entry but no duplicate schema objects.
- Edge Functions `advance-season-week` (v1) and `record-house-event` (v2) are ACTIVE with JWT verification enabled.
- No cron jobs are installed.
- No Next.js app routes or admin UI are added; this stage is the backend engine and shared TypeScript logic.

## Assumptions and open integration work
1. Eviction generator defaults to one HOH per week; callers may override `hoh_per_week` for validation.
2. Required events are explicitly configured in `season_weeks.required_events`; no default checklist is imposed here.
3. Stage 7 must create chat events through the event endpoint and use the approved event types/audiences.
4. AI memory generation is implemented by the AI host stage; this stage enforces its source-event and storage privacy boundary.
5. Rating values and rating adjustment storage remain outside Stage 4.
6. The scheduler is not activated; its future pg_cron job must supply a stable idempotency key per season/week and invoke the same RPC.
7. The Stage 4 Vitest file still needs a configured root test runner before it can be run.

## HANDOFF SUMMARY

### Tables
`seasons`, `season_weeks`, `housemates`, `weekly_state`, `house_events`, `housemate_mood`, `housemate_relationships`, `house_adjustment_rules`, `house_alliances`, `house_alliance_members`, `housemate_weekly_memories`, `season_advance_requests`.

### Functions
`transition_season_phase`, `advance_season_week`, `record_house_event`, `create_house_alliance`, `set_alliance_membership`, `admin_update_house_alliance`, `housemate_get_weekly_state`, `admin_get_weekly_state`, `save_housemate_weekly_memory`, `relationship_label`, private RLS helpers, and TypeScript `generateEvictionPlan`.

### Endpoints
`POST /functions/v1/advance-season-week`; `POST /functions/v1/record-house-event`.

### Environment variables
`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (Edge Functions only).

### Scheduled jobs
None installed. Future scheduler calls `advance_season_week` with a stable per-week idempotency key and actor `scheduler`.

### Assumptions
One HOH per week; explicit per-week required-event checklist; server-only AI memory generation; rating storage remains outside Stage 4; idempotency key required for advancement.

### Open questions
- Configure the root Vitest/test runner and run the TypeScript suite.
- Define exact required-event checklist per week with the schedule/task stage.
- Install the pg_cron schedule in the schedule automation stage.
- Implement the AI summary-generation prompt/pipeline in the AI host stage.
