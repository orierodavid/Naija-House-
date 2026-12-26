# Stage 7 — House Chat, Messaging and Live House UI

## Branch and dependency
- Branch: `stage-07-house-chat`
- Base: `stage-06-chores-cooking`
- Stage 6 PR #5 remains open and draft. Do not merge it automatically.
- Keep Stage 1–6 migrations and source files unchanged.
- The project owner's two Gist House reference screenshots (uploaded 2026-12-26) are the visual source of truth for the Stage 7 house experience.

## Visual product target

Build the supplied Gist House experience, not a generic dashboard:

1. **House overview / entry screen**
   - Premium 3D-style isometric house hero showing the living room, kitchen, garden, arena, bedroom areas, diary room and eviction stage.
   - Strong Gist House logo/brand treatment and dark navy / electric-blue / orange / gold visual system.
   - Role entry points for Viewer, Housemate and Admin.
   - Room shortcuts for Living Room, Kitchen, Garden, Arena, Bedroom and Eviction Stage.
   - Sponsor and ad placement areas for TV wall, kitchen/pantry, garden billboard, bedroom screen, arena branding, eviction stage, entrance and app banners.
2. **Viewer live experience**
   - Top navigation for Live, Vote, Highlights, Housemates, News and More.
   - Main live-house viewing area with LIVE indicator and audience count.
   - Viewer chat panel alongside the live area, with message history and composer.
   - Sponsor banner below the live area, sponsor panel, room thumbnails and quick links.
3. **Housemate experience**
   - Same house identity and room navigation.
   - Housemate tools for games, chores, chat and profile.
4. **Admin experience**
   - House overview and camera/room selection.
   - Controls for pinning events, managing ads, marking moments and viewing logs.

The reference artwork is a visual direction, not a source of working live video, camera feeds, sponsor agreements, ad inventory, vote rules or gameplay logic. Those must connect to real approved project data/workflows; do not present decorative placeholders as live integrations.

## Confirmed Stage 7 scope
- Main-house shared thread for housemates.
- Viewer shared thread for viewers.
- Realtime delivery and persisted message history.
- Publish approved Stage 6 public house events into the main-house and viewer threads.
- Weekly thread summaries remain distinct from Stage 4 AI housemate memories.
- Every new table must have RLS and role-scoped access.
- No Stage 6 chat tables, message writes, or comment UI.
- Private chats support at most three participants. Other housemates cannot read them. Admin may share a private chat with viewers only after the participants have been clearly informed; no silent disclosure.
- Viewer chat is its own viewer audience. Do not expose the private/main-house conversation to viewers by default.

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

## Data and interaction boundaries
- Persist messages and deliver them with Supabase Realtime; reconnect must recover missed messages from persisted history.
- System event messages are clearly distinguished from user-authored messages.
- Do not let chat, reactions, highlights or sponsor UI alter HOH, immunity, nominations, votes, evictions or competition results.
- The existing 2-hour expiry rule for comments is not automatically a chat-message retention rule. Keep chat history persistent unless a separate approved retention rule says otherwise.
- Never invent live streams, camera feeds, viewer counts, voting totals, ad metrics or sponsor campaign status.

## Decisions still required before implementing the corresponding behavior
- Whether users can edit/delete their own chat messages and how moderation works.
- Whether private chat transcript sharing requires an explicit participant acknowledgement flow, beyond the required prior disclosure.
- Attachment support and any retention rule for private chats.
- Exact camera/live-stream provider and sponsor/ad inventory integrations. The visual controls can be designed, but must not claim to control real feeds or ads until those services are connected.

## Implementation progress (2026-12-26)
- Added `20261226000000_stage07_chat_messaging.sql`: per-season main-house and viewer threads, private threads, membership, RLS, persisted messages and Supabase Realtime publication. A season-insert trigger creates the two shared threads immediately for each new season.
- Added an idempotent `house_events` insert trigger that publishes only `meal_judging_completed`, `chore_skipped` and `chore_excused` events with a field allowlist into the two shared threads.
- Added authenticated viewer chat to `/live` and housemate main/private chat to `/house-chat`. Private chats contain at most three active housemates; only members can read or write.
- Realtime reconnect performs a persisted-history catch-up so missed messages are recovered.
- Added `20261226003000_stage07_weekly_chat_summaries.sql` and admin publishing route `/admin/chat-summary`. Summaries are thread-scoped and do not read or mutate Stage 4 AI memories.
- Added `20261226004000_stage07_private_chat_disclosure.sql` and admin route `/admin/private-chat-disclosure`. Admin sends in-app notices; every participant must acknowledge before the transcript-sharing RPC copies messages to a viewer-readable transcript table. Admins do not gain access to private chat content.
- Added authenticated Playwright coverage for main-house chat, private thread creation/member access, and viewer isolation.
- Hardened the Stage 6 judging UI without changing existing dev-matched SQL function metadata: the control is explicitly `type=button`, and opens the window using a conditional atomic update guarded by the existing admin RLS policy.
- No Stage 1–5 source files or migrations were changed. Stage 7 remains stacked on Stage 6.

## Verification
- Stage 7 clean replay and SQL tests passed on the earlier Stage 7 migration set; the newer weekly-summary and disclosure migrations are being replayed in the latest run.
- The latest Stage 6 web typecheck passed. Clean migration replay passed; the SQL comparison test and authenticated browser E2E are being rerun after removing the temporary function-security migration and applying the UI-only judging fix.
- The previous authenticated browser run isolated the failure to the admin opening of viewer meal judging; the latest run must pass this exact workflow before Stage 6 can be called complete.
- Verify Stage 7 production build/typecheck, authenticated group/private/viewer chat E2E, disclosure RLS, and event-publisher idempotency before marking PR #6 ready.
- Verify current Vercel preview routes by HTTP response; HTTP 200 alone does not prove authenticated chat behavior.
- Confirm chat/event rendering never affects HOH, immunity, nominations, votes or eviction logic.
## Verification
- Current clean database replay and web build/typecheck must pass against the new migration.
- Add RLS tests for admin, housemate and viewer roles, including private-thread membership and disclosure boundaries.
- Add realtime delivery and reconnect tests.
- Add idempotent event publishing tests for the three Stage 6 event types.
- Complete authenticated browser E2E.
- Confirm event rendering never affects HOH, immunity, nominations, votes or eviction logic.
