# Gist House — Stage 3 Handoff: Player Entry Test

## Status and dependency
- Branch: `stage-03-entry-test`, based on `stage-02-characters`.
- Stage 2 PR #1 must merge before this PR is retargeted to `develop`.
- Stage 2 objects are reused but not modified.
- Migration and tests are committed but have not been executed against a connected Supabase project.

## Delivered files
- `supabase/migrations/202612212100_stage03_entry_test.sql`
- `supabase/migrations/202612212200_stage03_entry_test_hardening.sql`
- `supabase/migrations/202612212230_stage03_append_only_results.sql`
- `supabase/seed/entry-test-questions.json` — applicant-safe prompts and answers only; no scoring key.
- `supabase/functions/_shared/entry-test-questions.json` — private scoring bank included with Edge Function deployment.
- `packages/shared/src/entry-test.ts`
- `supabase/functions/submit-entry-test/index.ts`
- `supabase/functions/submit-entry-test/scoring.ts`
- `apps/web/src/components/entry-test/ApplicantEntryTest.tsx`
- `apps/web/src/components/admin/AdminEntryTest.tsx`
- `supabase/tests/stage03_entry_test.test.sql`
- `supabase/tests/entry-test-scoring.test.ts`

## Question bank and scoring
Eight scenario questions each offer four answers. Every question has exactly one answer for each of Chaos, Charm, Strategy and Temper, with answer order mixed. Each trait therefore has the same opportunity to score across all eight questions.
- Each selected scenario answer adds one point to one trait.
- Highest total selects the character group.
- A tie is resolved by the latest question whose trait is among the tied highest-scoring traits.
- Question 9 choices are requested from the Edge Function after the eight scenarios. The browser does not calculate the group.
- Question 9 is limited to active characters in the winning group.
- Duplicate preferences are allowed; no assignment is made automatically.
- The browser's question bank contains no trait-to-answer mapping. The private scoring bank is deployed with the Edge Function only.
- The Edge Function response omits raw answers, trait scores and the internal winning group.

## Secret policy and result card
The applicant result shows character name, title/archetype, stats, crazy part and catchphrase. It intentionally does not show the secret. Stage 2 grants secret access only to the assigned housemate and admin until public reveal. Showing a secret to an applicant who may not be selected would violate that rule.
The share card is rendered locally as a 1080×1350 PNG (4:5) for social sharing. It contains no secret, trait scores or applicant identifier.

## Tables and RLS
- `public.entry_test_settings`: singleton configuration row; controls whether tests are open and the maximum total attempts. Default is two total attempts (initial attempt plus one retake); admin may set 1–10.
- `public.entry_test_results`: append-only attempts, answer IDs, private trait scores, preferred group, preferred character ID and timestamp.
- RLS enabled on both new tables.
- Applicants can read their own safe result columns; admins can read all rows. Anonymous users cannot read results.
- Authenticated users cannot select the `trait_scores` column. Direct client writes to results are revoked.
- Service role has explicit SELECT/INSERT access needed by the Edge Function; UPDATE, DELETE and TRUNCATE are explicitly revoked to preserve append-only history.
- Admin can manage settings. Admin settings UI supports enabled/disabled and maximum total attempts.
- No scheduled jobs.

## Functions and endpoint
- `POST /functions/v1/submit-entry-test`:
  - Authenticates the applicant.
  - `action: "catchphrase-options"` validates and scores the eight scenarios server-side, then returns only the allowed character choices.
  - Final submission validates all nine answers, recomputes the score server-side, validates the catchphrase against the winning group, and stores the preference.
- `public.record_entry_test_result(...)`: service-role-only writer; validates score keys/totals, checks enabled state and attempt limit, serializes concurrent submissions per applicant, and inserts the result.
- `public.admin_assign_entry_character(...)`: admin-guarded RPC writes final assignment to the existing Stage 2 `character_assignments` table.
- The service-role key is used only by the Edge Function. Browser code never receives it.

## UI components
- Applicant: one question per screen, progress indicator, back/next, server-fetched Question 9 choices, result card and share image.
- Admin: latest attempt per applicant, final character selector, explicit assignment confirmation, and controls for entry-test availability and attempt limit.
- Components must be mounted into authenticated Next.js routes. The repository still has no complete app scaffold/client module, so route integration and the actual Supabase client import path must be completed with the web app stage.

## Environment variables
Supabase Edge Function built-ins:
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY` — Edge Function only; never expose to browser.
No Paystack, image API or other third-party service is used.

## Tests
- pgTAP: `supabase/tests/stage03_entry_test.test.sql` — schema, RLS, hidden-score column privilege, service-role grants and append-only result privileges.
- Vitest: `supabase/tests/entry-test-scoring.test.ts` — score total, one answer per trait per question, tie-break, malformed input and absence of scoring keys from applicant JSON.
- Run `supabase test db` and the repository Vitest command after local setup.
- Add integration coverage before production for concurrent submissions, closed test, retake cap, invalid group/catchphrase, non-admin assignment denial and successful admin assignment.
- Tests have been authored but not run; no CI success is claimed.

## Scheduled jobs
None. Applicant submissions trigger the test.

## Assumptions and open integration work
1. Applicants authenticate before starting/submitting.
2. Default retake limit is two total attempts, not two retakes.
3. `season_id` is nullable until Stage 4 defines season lifecycle.
4. Final assignment reuses Stage 2 `character_assignments`.
5. The exact Next.js routes and Supabase client location must be confirmed when the web app scaffold is added.
6. The admin component accepts the selected season UUID as a prop; Stage 4 should provide it from the season selector.
7. Stage 2 has no separate archetype column; the character title is used as the archetype subtitle.
8. Duplicate preferences are allowed. Final assignment remains subject to Stage 2 unique character/user per season constraints.

## HANDOFF SUMMARY

### Tables
- `entry_test_settings`
- `entry_test_results`
- Reuses Stage 2 `characters`, `character_secrets`, `character_assignments`.

### Functions
- `record_entry_test_result` — service-role-only, validates totals and enforces per-user attempt cap.
- `admin_assign_entry_character` — admin-only final assignment.
- Edge scoring and group selection in `submit-entry-test`.

### Endpoints
- `POST /functions/v1/submit-entry-test` — both Question 9 option lookup and final submission.

### Environment variables
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY` — Edge Function only.

### Scheduled jobs
- None.

### Assumptions
- Authenticated applicants; two total attempts by default; nullable season ID until Stage 4; final selection by admin; secrets withheld until assignment or reveal.

### Open questions
- Stage 4 season lifecycle and season ID; authenticated Next.js route integration; repository's Supabase client module; run migrations/tests in a local Supabase project before deployment.
