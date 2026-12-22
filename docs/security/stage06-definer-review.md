# Stage 6 SECURITY DEFINER review

Review date: 2026-12-22  
Target: `gist-house-dev` (`vuegfyycglkjmxmgvjuf`)

## Public SECURITY DEFINER RPCs

The Stage 6 workflow tests exposed three narrow cases where the caller needs an atomic row lock or access to an admin-private source row, but the caller's RLS policy intentionally does not grant the required table UPDATE/SELECT rights. These RPCs are SECURITY DEFINER, owned by `postgres`, use an explicit empty `search_path`, revoke execution from `PUBLIC` and `anon`, and grant execution only to `authenticated`.

| RPC | Caller authorization | Data/action boundary |
|---|---|---|
| `stage06_wager_claim_role` | Requires non-null `auth.uid()`, app_metadata role `housemate`, active membership, and that the caller is the winner of a completed wager with outcome `decided` or `admin_tiebreak`. | Allows only cleaner/shopper/waste-manager; rejects cook; serializes role claims and rejects a second role for the same user/week. It reads admin-private Stage 5 wager results without exposing those rows through RLS. |
| `stage06_assign_role` | Requires non-null `auth.uid()` and the admin app_metadata role; requires a reason, a valid role, and an active assignee. | Prevents one housemate holding two roles. Locks the cook-selection window and refuses admin cook overrides while HOH selection is pending or already resolved by HOH/random fallback. Admin may assign cook only after the window has failed. |
| `stage06_submit_meal_rating` | Requires non-null `auth.uid()` and viewer app_metadata role; validates all four scores are 0–10. | Locks only the requested judging session, requires status judging and an unexpired close time, and upserts only the caller's rating. The ratings table remains protected by RLS; this RPC does not expose other viewers' rows. |

## Verified live privileges

Read-only inspection of the development project confirmed all three functions are owned by `postgres`, have `search_path=""`, report SECURITY DEFINER, allow EXECUTE to `authenticated`, and deny EXECUTE to `anon`.

The private schema remains outside the configured PostgREST exposed schemas. The private helper grants needed by the public invoker wrappers and RLS expressions were not removed.

## Test coverage

- Stage 6 pgTAP verifies wager outcome values, anonymous execute denial, admin cook-window sequencing, and scoped SECURITY DEFINER/search-path settings.
- Authenticated Playwright E2E exercises admin cook-override denial during a pending window, wager winner claim restrictions, viewer rating submission/edit, and viewer rating privacy.
- Clean migration replay and the 43-assertion parity suite must remain green before sign-off.

No Stage 2–5 functions, policies, migrations, or grants were changed in this review.
