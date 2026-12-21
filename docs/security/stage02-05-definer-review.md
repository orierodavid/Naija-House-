# Stage 2–5 SECURITY DEFINER advisor review

Review date: 2026-12-21  
Environment inspected: `gist-house-dev` (`vuegfyycglkjmxmgvjuf`)  
Scope: read-only review of the current Supabase security/performance advisor findings and the live function definitions. No Stage 2–5 source files or database objects were changed.

## Summary

The advisor reports 19 exposed `SECURITY DEFINER` functions callable by the `authenticated` role. The warning is valid as a grant-surface observation: those functions are executable through PostgREST by signed-in users. It does not, by itself, prove an authorization bypass.

The 19 functions all currently have an explicit empty function search path (`SET search_path TO ''`) and are owned by `postgres`. Their bodies use explicit schema-qualified object references. The reviewed function bodies enforce role/ownership checks as summarized below. This is a code-level review, not a substitute for adversarial role-matrix tests.

## Functions and authorization intent

### Admin-only or admin/service-only
- `admin_assign_entry_character` — checks `public.is_admin()`; validates applicant/result pairing and active character.
- `admin_get_weekly_state` — checks `public.is_admin()`.
- `admin_update_house_alliance` — checks `public.is_admin()`.
- `admin_update_stage05_schedule` — checks `public.is_admin()`.
- `advance_season_week` — checks admin or service-role scheduler context; requires idempotency key and validates season progression.
- `publish_character_version` — checks `public.is_admin()`.
- `reveal_character_secret` — checks `public.is_admin()`.
- `stage05_admin_reuse_oldest_game` — checks `public.is_admin()`.
- `stage05_initialize_game_pool` — checks `public.is_admin()`.
- `stage05_resolve_hoh_tie` — checks `public.is_admin()` and a reason; constrains the selected winner to the tied result.
- `stage05_resolve_wager_tie` — checks `public.is_admin()` and a reason; constrains winner/loser to tied candidates.
- `stage05_review_task` — checks `public.is_admin()`; requires a reason when overriding an already-reviewed result.
- `transition_season_phase` — checks `public.is_admin()` and validates one-way phase transitions.

### Housemate self-service / membership-scoped
- `housemate_get_weekly_state` — permits admin or an active housemate in the requested season.
- `create_house_alliance` — requires admin or active housemate in season; non-admin creator must be among the selected members; validates active membership, duplicate membership, and 2–4 member bounds.
- `set_alliance_membership` — non-admin can only act on their own housemate record; admin override is separately checked.
- `stage05_choose_wager_perk` — selects the wager result row by `winner_user_id = auth.uid()`; only the winner can set their perk.
- `stage05_enter_wager` — requires authenticated user, active-housemate membership in the session season, a valid choice, and an open entry window.
- `stage05_submit_task` — locks the assignment and checks `housemate_user_id = auth.uid()`, submission state, deadline, and payload size.

## Follow-up security actions

1. Keep the Stage 2–5 migrations unchanged pending owner approval. Project rules prohibit editing earlier stages without explicit approval.
2. Before production, have the Stage 2–5 owner review whether each PostgREST-callable definer should remain exposed. Where RPC is required, keep explicit in-function authorization and add negative tests for anon, viewer, unrelated housemate, and non-admin authenticated callers.
3. Consider revoking authenticated EXECUTE and routing scheduler-only functions exclusively through service-role Edge Functions where no client use case exists. Do not apply grants changes without checking all current callers.
4. Add role-matrix tests for the functions above. In particular, verify non-admin users cannot invoke admin mutation functions even though the PostgREST grant exists.
5. Re-run the Supabase advisor after any approved remediation.

## Other advisor findings

- 11 RLS policies trigger the auth initialization-plan performance warning: `game_attempts`, `house_alliance_members`, `house_alliances`, `house_cred_ledger`, `house_events`, `housemates`, `season_weeks`, `seasons`, `wager_entries`, `weekly_state`, and `weekly_task_assignments`. Suggested optimization is wrapping stable auth calls as scalar subqueries (for example, `(select auth.uid())`) after verifying each policy's semantics.
- 30 multiple-permissive-policy warnings affect 20 table/action combinations. PostgreSQL combines permissive policies with OR semantics; inspect each combination for intended union access and avoid redundant policies where they do not add a distinct access path.
- These are project-wide findings, not introduced by Stage 6. Stage 6 did not add a public SECURITY DEFINER RPC; its privileged helpers are in the private schema and the public HOH choice wrapper is SECURITY INVOKER.

## Decision

No automatic remediation was applied. The current checks show explicit empty search paths and meaningful in-function checks, but the exposed authenticated EXECUTE grants remain a production review item until the owners approve a remediation plan and the role-matrix tests pass.
