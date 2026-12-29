# Stage 6 migration ledger reconciliation

Review date: 2026-12-21  
Target: `gist-house-dev` (`vuegfyycglkjmxmgvjuf`)

## What was found

The Supabase development project's migration ledger contains 14 Stage 6 entries. The repository also contains 14 Stage 6 SQL migrations. They are **not a one-to-one filename/version match**.

The development ledger records these Stage 6 versions/names:

| Remote version | Remote migration name |
|---|---|
| 20261221215006 | stage06_chores_cooking_viewer_judging |
| 20261221215018 | stage06_budget_cooking_and_role_controls |
| 20261221215022 | stage06_role_assignment_function_fix |
| 20261221215128 | stage06_automatic_meal_judging_close |
| 20261221215218 | stage06_role_allocation_and_cred_floor |
| 20261221215256 | stage06_permissions_and_chore_cred_guard |
| 20261221215340 | stage06_admin_override_and_authoritative_simulation |
| 20261221215417 | stage06_daily_chore_generation_and_completion |
| 20261221215518 | stage06_budget_write_lock_and_spend_serialization |
| 20261221215522 | stage06_private_budget_write_guard |
| 20261221215555 | stage06_excused_chore_cred_refund |
| 20261221221708 | stage06_hoh_cook_selection_window |
| 20261221221718 | stage06_cook_selection_permission_fix |
| 20261221221913 | stage06_cook_fallback_low_housemate_guard |

The checked-in source migrations are now ordered after Stage 5 (which ends at version 202612220260):

- 20261222030000_stage06_chores_cooking_viewer_judging.sql
- 20261222030100_stage06_budget_cooking_and_role_controls.sql
- 20261222030200_stage06_role_assignment_function_fix.sql
- 20261222030300_stage06_automatic_meal_judging_close.sql
- 20261222030400_stage06_role_allocation_and_cred_floor.sql
- 20261222030500_stage06_permissions_and_cooking_workflow.sql
- 20261222030600_stage06_cooking_session_budget_guard.sql
- 20261222030700_stage06_admin_override_and_authoritative_simulation.sql
- 20261222030800_stage06_daily_chore_generation.sql
- 20261222030900_stage06_budget_write_lock_and_spend_serialization.sql
- 20261222031000_stage06_excused_chore_cred_refund.sql
- 20261222031100_stage06_hoh_cook_selection_window.sql
- 20261222031200_stage06_cook_selection_permission_fix.sql
- 20261222031300_stage06_cook_fallback_low_housemate_guard.sql

The clean replay initially failed because the original Stage 6 base migration sorted before the Stage 4 migration that creates `public.seasons`. The Stage 6 SQL contents were copied byte-for-byte to new, correctly ordered filenames; the old misordered and intermediate filenames were removed. No SQL body was intentionally changed during this filename/order correction.

## Why the remote ledger is not being rewritten

The remote ledger's migration names differ from source names in several places. In particular, the remote ledger contains `stage06_private_budget_write_guard` while the repository has `stage06_cooking_session_budget_guard`; it also records `stage06_permissions_and_chore_cred_guard` and `stage06_daily_chore_generation_and_completion`, whose source-file names differ from the current repository names.

The Supabase migration listing exposes version/name metadata, not the original SQL text that was applied. Therefore, matching the count or renaming ledger entries would not prove that the SQL bodies are equivalent. A blind `migration repair` could make the ledger look aligned while concealing a schema drift.

## Safe reconciliation status

- Repository order is corrected: all Stage 2, 3, 4, and 5 migrations precede Stage 6.
- The clean-replay workflow now verifies the checked-in chain from an empty local database and runs the SQL test suite.
- Remote development ledger has been inventoried, not modified.
- Do not run `supabase migration repair` against the dev project until a schema/function/constraint comparison establishes that each checked-in Stage 6 migration has the same effect as the corresponding applied remote SQL.
- The clean replay is not complete until GitHub Actions run `Stage 6 clean database replay` succeeds on the current PR head.

## Remaining proof needed for remote alignment

1. Export the dev schema (without data/secrets) and compare its Stage 6 tables, constraints, policies, functions, triggers, and cron jobs against the clean replay result.
2. Resolve the two differing/missing migration-name entries by tracing the original applied SQL or reconstructing an audited equivalence map.
3. Only then decide whether remote ledger repair is appropriate. Prefer leaving the dev ledger untouched if it already truthfully records the deployed changes and the repo's new chain is a clean bootstrap history.

## Updated verification checkpoint — 2026-12-22

The remote dev ledger now contains **18 Stage 6 entries**, matching the 18 checked-in Stage 6 migrations by count. Four follow-up migrations were applied normally to gist-house-dev after clean-replay review:

| Source migration | Remote version | Remote name |
|---|---:|---|
| `20261222031400_stage06_role_claim_and_assignment_guardrails.sql` | `20261222103148` | `stage06_role_claim_and_assignment_guardrails` |
| `20261222031500_stage06_wager_claim_rls_safe.sql` | `20261222103150` | `stage06_wager_claim_rls_safe` |
| `20261222031600_stage06_admin_role_override_lock_security.sql` | `20261222110334` | `stage06_admin_role_override_lock_security` |
| `20261222031700_stage06_viewer_rating_lock_security.sql` | `20261222110336` | `stage06_viewer_rating_lock_security` |

These are ordinary additive Stage 6 migrations. **No existing migration ledger entries were renamed, repaired, deleted, or replayed against dev.** The four migrations update Stage 6 functions, policies, and execute grants; they do not rewrite user data.

### Dev-versus-clean structural signature

A deterministic signature test now compares the clean replay to the dev project across:

- 11 relevant tables, including `house_cred_ledger`
- 23 Stage 6 functions, including signatures, return types, language, SECURITY DEFINER mode, `search_path`, and execute grants
- 25 relevant RLS policies
- 4 relevant triggers
- 2 Stage 6 cron jobs
- table and schema grants

Index comparison uses structural catalog fields rather than raw `pg_indexes.indexdef` text, and function comparison uses stable function/security metadata rather than formatting-sensitive `pg_get_functiondef` text. Business behavior is covered separately by the Stage 6 pgTAP assertions and authenticated browser tests. The parity test has 43 assertions and was run against dev successfully; the current clean-replay CI run must pass before this parity check is marked complete.

### Defects found while expanding workflow tests

- The wager claim originally compared against a Stage 5 outcome value (`completed`) that Stage 5 does not store. It now accepts the valid completed-result outcomes `decided` and `admin_tiebreak`. The winner-only claim uses a narrowly scoped SECURITY DEFINER RPC because Stage 5 wager results are admin-private under RLS.
- Admin cook-role override used `SELECT ... FOR UPDATE` on the cook-selection window without UPDATE privileges. It now uses a narrowly scoped SECURITY DEFINER RPC with an empty search path and explicit admin authorization.
- Viewer rating submission also locks the meal row to serialize rating writes against automatic finalization. Because viewers intentionally have no meal UPDATE policy, this is now a narrowly scoped SECURITY DEFINER RPC with explicit viewer authorization and a private rating table retained behind RLS.
- Admin randomization is blocked while the HOH cook-selection window is pending and cannot randomize the cook before the cook has been assigned.

These changes were made as new migrations 314–317; no earlier migration was edited.

### Current status

The dev project has the four follow-up migrations applied and the 43-assertion Stage 6 SQL test passes there. The clean replay and expanded browser E2E are running on the current branch. Do not mark parity or E2E complete until those GitHub runs finish successfully. The remote migration ledger remains untouched beyond recording the four new normal migrations.
## Latest index reconciliation — 2026-12-22

The dev/clean signature isolated the remaining table difference to two secondary indexes that existed in dev but were absent from the checked-in clean replay:

- `cooking_sessions_week_idx` on `(season_id, week_number, status)`
- `cooking_session_items_session_idx` on `(session_id)`

Added source migration `20261222031800_stage06_cooking_lookup_indexes.sql` with `CREATE INDEX IF NOT EXISTS` for both indexes. It was applied normally to dev (no-op because both indexes already existed), recorded as remote version `20261222111218` / name `stage06_cooking_lookup_indexes`. The dev ledger now contains **19 Stage 6 entries**, matching the 19 checked-in Stage 6 migration files by count.

The dev-side Stage 6 pgTAP/parity suite now passes **43/43 assertions** after migrations 314–318. The clean replay must still pass the same 43 assertions after replaying migration 318 before parity is considered complete. The earlier strict index text mismatch was not silently ignored; the missing clean-replay index definitions were captured in a new migration.