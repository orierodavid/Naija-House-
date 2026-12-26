# Stage 7 — House Chat and Messaging

## Branch and dependency
- Branch: `stage-07-house-chat`
- Base: `stage-06-chores-cooking`
- Stage 6 PR #5 remains open and draft. Do not merge it automatically.
- Keep Stage 1–6 migrations and source files unchanged.

## Confirmed Stage 7 scope
- Main-house shared thread for housemates.
- Viewer shared thread for viewers.
- Realtime delivery and persisted message history.
- Publish approved Stage 6 public house events into the main-house and viewer threads.
- Weekly thread summaries remain distinct from Stage 4 AI housemate memories.
- Every new table must have RLS and role-scoped access.
- No Stage 6 chat tables, message writes, or comment UI.

## Stage 6 event publisher contract
Consume `public.house_events` where `visibility = 'everyone'` and publish these event types:

### `meal_judging_completed`
Payload: `session_id`, `dish_name`, `scores` (taste, portions, budget, creativity, viewer_count), `spent_ngn`, `budget_snapshot_ngn`, `verdict`, `judged_at`.
Subject: cook user ID.

### `chore_skipped`
Payload: `chore_id`, `chore_key`, `chore_date`, `house_cred_penalty`.
Subject: housemate user ID.

### `chore_excused`
Payload: `chore_id`, `chore_key`, `reason`.
Subject: housemate user ID.

The publisher must be idempotent: one source event can create at most one system message per destination thread. It must not expose private event payloads or Stage 4 memory content.

## UI integration
The existing house UI supplied by the project owner is the visual source of truth. Do not invent a replacement design. Integrate the messaging components into that UI once its source files, screenshots, or design link are provided.

## Decisions to confirm before schema/UI implementation
- Whether private one-to-one messages are excluded from the first release.
- Whether users can edit/delete their own messages and how moderation works.
- Whether viewers can see only the viewer thread or also a read-only main-house feed.
- Message retention and attachment support.

## Verification
- RLS tests for admin, housemate, and viewer roles.
- Realtime delivery and reconnect tests.
- Idempotent event publishing tests for the three Stage 6 event types.
- Clean database replay and authenticated browser E2E.
- Confirm event rendering never affects HOH, immunity, nominations, votes, or eviction logic.
