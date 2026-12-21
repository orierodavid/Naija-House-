# Stage 5 game UI

This folder follows the Gist House repository architecture. Each game concept has its own folder and exports a typed definition. The shared mobile-first player is `GamePlayer.tsx`.

## Use

The housemate game route should:

1. Call the `start-game` Edge Function with the scheduled `session_id`.
2. Pass the returned game metadata, public challenge, `attempt_id`, `server_started_at`, and `server_deadline` to `GamePlayer`.
3. Implement `onSubmitAttempt` by calling `submit-game-attempt` with the attempt ID and answer object.
4. For Speed Tap, implement `onRecordAction` by calling `record-game-action`. Do not send a signal index or client score.
5. Render the returned server score only after the submit endpoint responds.

The player never receives an answer key and never calculates a score. The server is authoritative for attempt eligibility, time limits, timed actions and scoring.

## Game modules

The 15 folders map to the approved Nigerian game concepts. Multiple catalogue slugs can share one engine; the slug/content set still determines the challenge returned by the server.

## Lightweight UI rules

- No third-party UI or game engine dependency.
- Native buttons, inputs and selects only.
- Large tap targets for phone use.
- No canvas, video, sound or large image assets.
- The countdown is a display aid only. The server enforces the deadline.

## Integration boundary

The current repository has no Next.js `src/app` route scaffold or `apps/web/package.json`. This commit therefore provides the reusable game UI and typed integration contract under the approved `apps/web/src/games/` location. The eventual housemate route can import this player without changing its scoring rules.
