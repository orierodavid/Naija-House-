# Gist House — Stage 4 Handoff: House Engine

## Branch and dependency
- Branch: `stage-04-house-engine`, created from `stage-03-entry-test`.
- Stage 4 is dependent on Stage 2 and Stage 3. Its PR initially targets `stage-03-entry-test`; retarget to `develop` after earlier stages merge.
- No Stage 2 or Stage 3 files are modified.
- No merge to `main` is performed.

## Tables
- `seasons`: phase, pause flag, current week, [season_weeks], [housemates_start], [finalists], [immunity_weeks], free votes, vote window, vote price, prize percentage and editable WAT schedule.
- `season_weeks`: week lifecycle and required/completed event checklist.
- `housemates`: season membership, Stage 2 assigned character, active/evicted/removed status and joined/evicted week.
- `weekly_state`: HOH, immunity winner, saved housemate and nominees.
- `house_events`: append-only event log with immutable visibility.
- `housemate_mood`: 0–100 mood, initial 50.
- `housemate_relationships`: directional -100..100 scores, initial 0; friend >=25, rival <=-25, otherwise neutral.
- `house_adjustment_rules`: editable default adjustment table.
- `house_alliances`, `house_alliance_members`: alliance roster and membership.
- `housemate_weekly_memories`: private per-housemate weekly AI summary, separate from Stage 7 thread summaries.
- `season_advance_requests`: idempotency receipts for safe retry.

Every table has RLS enabled. Mood, relationships, adjustment rules and memories are not granted to authenticated client roles in this initial release; admin/AI access must use a trusted server path. Housemates cannot read another housemate's private scores or memories.

## Eviction plan
TypeScript `generateEvictionPlan({season_weeks,housemates_start,finalists})` distributes total evictions across weeks 2 through penultimate week, placing remainder evictions later. Week 1 and the finale have zero evictions. Each week reports active roster, non-HOH count, nominee count and a warning flag when evictions exceed three. It throws if nominees (evictions + 2) exceed non-HOH housemates or the final count does not equal configured finalists.
Expected 15-to-5 schedules:
- 4 weeks: 0,5,5,0
- 6 weeks: 0,2,2,3,3,0
- 8 weeks: 0,1,1,2,2,2,2,0
- 10 weeks: 0,1,1,1,1,1,1,2,2,0
- Odd case: 7 weeks: 0,2,2,2,2,2,0

## Morale and relationships
The approved initial adjustment rows are stored in `house_adjustment_rules`; admins can edit them. The initial values are intentionally small. Directional relationship scores are stored separately for A→B and B→A. Threshold labels are friend (25+), neutral (-24..24), rival (-25 or below).
Scores are informational only. They do not feed votes, popularity ratings, immunity, nominations or eviction. The only approved consumers are AI host, cooking/chore events and admin reports.
Event application uses an event-type lookup; unconfigured event types do not adjust scores. Beneficiaries must be explicitly identified. The initial implementation applies the actor/subject deltas and mood deltas in the database RPC; see assumptions below for remaining refinement.

## Alliances
Housemates create alliances of 2–4; admin can manage membership. A housemate can be in one active alliance at a time unless an admin override is supplied. Viewers can read all alliances; members and admins can read their alliance; non-member housemates cannot. There is no alliance chat or gameplay power. Join, leave and betrayal are appended as house events.

## Event visibility
Visibility is set at event creation and the append-only log prevents edits:
- `admin_only`: admin.
- `housemates`: housemates and admin, never viewers.
- `viewers`: viewers and admin, not housemates.
- `everyone`: all.
- Nominations, HOH rating moves and diary-room entries are forced to start `admin_only`.
- Private-chat events must be `viewers`.
- Housemates-only messages cannot be viewer-visible.
Publishing requires a new event with `viewers` or `everyone`; the original remains unchanged.

## Season progression
- Phases move one way: setup → signups → live → finale → closed. Pausing is a separate flag.
- `transition_season_phase` is admin-only and validates allowed transitions. Live entry requires active housemates = configured starting count.
- `advance_season_week` is shared by manual/admin and service-role scheduler calls. It requires a caller-generated UUID idempotency key; retries with the same key return the existing week. It advances only one week at a time, blocks while previous required events are incomplete unless forced with a non-empty reason, and writes an admin-only event with actor label.
- Finale is entered on the configured final week and is blocked unless active housemates equal configured finalists.
- No phase or week skipping is supported.

## Edge Functions
- `POST /functions/v1/advance-season-week`: authenticated admin endpoint; calls the shared SQL advancement function.
- `POST /functions/v1/record-house-event`: authenticated housemate/admin event endpoint; checks audience rules and delegates insert/score adjustment to a service-role-only SQL function.
- Scheduler can call the same SQL advancement function with a stable idempotency key and actor label `scheduler`. Configure pg_cron/Edge Function invocation in the scheduling stage; no cron job is installed here.

## Environment variables
Built-in Supabase Edge Function environment:
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY` (server-side only; never browser exposed)
No new third-party secrets.

## Tests
- `supabase/tests/stage04_house_engine.test.sql`: pgTAP schema, RLS, privilege and RPC-presence assertions.
- `supabase/tests/eviction-plan.test.ts`: 4, 6, 8, 10 and 7-week schedules, nominee limits, warnings and relationship thresholds.
- Tests must be run with Supabase DB test runner and Vitest once the repo test runner is configured. Do not treat authored tests as passing until executed.

## Assumptions and open items
1. Eviction generator defaults to one HOH per week; caller can override `hoh_per_week` for validation.
2. Required events are explicitly configured in `season_weeks.required_events`; an empty list means no required event checklist has been configured for that week.
3. Event visibility and private chat/diary/nominations are enforced at Edge Function and SQL entry points; Stage 7 must use these event types and never directly insert around them.
4. Weekly memories are stored here, but the AI summarization pipeline and source-event filtering are implemented with the AI host stage. Stage 4 does not create or merge Stage 7 thread summaries.
5. Rating values and rating adjustment storage remain outside Stage 4. HOH rating moves are logged as admin-only events; this stage creates no rating table or read API.
6. Mood/relationship adjustment rules are database defaults and admin-editable. Only explicit events with supported participants should change scores.
7. The scheduler is not activated in this migration; the future cron job must supply a stable idempotency key per season/week and invoke the same RPC.
8. All event creators must use the Edge Function/RPC path. Housemates-only message payloads must never be published to viewers.

## HANDOFF SUMMARY

### Tables
`seasons`, `season_weeks`, `housemates`, `weekly_state`, `house_events`, `housemate_mood`, `housemate_relationships`, `house_adjustment_rules`, `house_alliances`, `house_alliance_members`, `housemate_weekly_memories`, `season_advance_requests`.

### Functions
`is_housemate_in_season`, `is_alliance_member`, `initialize_housemate_social_state`, `record_house_event` (service-role-only), `advance_season_week`, `transition_season_phase`, `set_alliance_membership`; TypeScript `generateEvictionPlan`, `relationshipLabel`.

### Endpoints
`POST /functions/v1/advance-season-week`; `POST /functions/v1/record-house-event`.

### Environment variables
`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (Edge Functions only).

### Scheduled jobs
None installed. Future scheduler calls `advance_season_week` with a stable per-week idempotency key and actor `scheduler`.

### Assumptions
One HOH per week; explicit per-week required-event checklist; server-only memory generation; rating values stay outside Stage 4; stable idempotency key required on advancement.

### Open questions
- Confirm the default adjustment rows in the live admin UI after deployment.
- Define exact required-event checklist per week when Stage 5 schedule/task requirements are implemented.
- Wire scheduler/pg_cron when schedule automation stage is built.
- Implement AI memory generation and safe source filtering with the AI host stage.
