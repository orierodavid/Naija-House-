# Stage 5 game UI

This folder follows the Gist House repository architecture. Each game concept has its own folder and exports a typed definition. The shared mobile-first player is `GamePlayer.tsx`.

## Use

The housemate game route should render `GamePlayer` with the selected game metadata and callbacks:

1. `onStartAttempt` calls the `start-game` Edge Function with the scheduled `session_id` when the housemate taps **Start game**. Map `attempt_id`, `attempt_status`, `challenge`, `server_started_at`, and `server_deadline` into the returned `GameStartPayload`. Do not start the attempt before the player taps the button.
2. `onSubmitAttempt` calls `submit-game-attempt` with the attempt ID and answer object. Return the server response; do not calculate a score in the browser.
3. For Speed Tap, `onRecordAction` calls `record-game-action` with the attempt ID and a stable `client_action_id` UUID. Reuse the same UUID when retrying the same tap request. `GamePlayer` keeps the pending ID until the server confirms the tap. Do not send a signal index, latency or client score.
4. Render the score returned by the server only after the submit endpoint responds.

The player never receives an answer key and never calculates a score. The server is authoritative for attempt eligibility, time limits, timed actions and scoring.

## Game modules

The 15 folders map to the approved Nigerian game concepts. Multiple catalogue slugs can share one engine; the slug/content set still determines the challenge returned by the server.

## Lightweight UI rules

- No third-party UI or game engine dependency.
- Native buttons, inputs and selects only.
- Large tap targets for phone use.
- No canvas, video, sound or large image assets.
- The countdown is a display aid only. The server enforces the deadline.
- The setup screen calls the server only after the housemate chooses to start, so the attempt timer does not run while the player is reading the instructions.

## Integration boundary

The current repository has no Next.js `src/app` route scaffold or `apps/web/package.json`. This commit therefore provides the reusable game UI and typed integration contract under the approved `apps/web/src/games/` location. The eventual housemate route can import this player without changing its scoring rules.
