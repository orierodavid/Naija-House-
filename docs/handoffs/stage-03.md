# Gist House — Stage 3 Handoff: Player Entry Test

## Status and dependency
- Branch: `stage-03-entry-test`, based on `stage-02-characters`.
- Stage 2 PR #1 must merge before this PR is retargeted to `develop`.
- No Stage 2 file, table, function or seed record is modified.
- Files are committed to the Stage 3 branch. Migration/tests have not been executed against a connected Supabase project.

## Delivered files
- `supabase/migrations/202612212100_stage03_entry_test.sql`
- `supabase/seed/entry-test-questions.json`
- `packages/shared/src/entry-test.ts`
- `supabase/functions/submit-entry-test/index.ts`
- `supabase/functions/submit-entry-test/scoring.ts`
- `apps/web/src/components/entry-test/ApplicantEntryTest.tsx`
- `apps/web/src/components/admin/AdminEntryTest.tsx`
- `supabase/tests/stage03_entry_test.test.sql`
- `supabase/tests/entry-test-scoring.test.ts`

## Question bank and scoring
Eight scenario questions each offer four answers. Each question has exactly one answer for each of Chaos, Charm, Strategy and Temper; answer order is mixed. Thus each trait appears exactly eight times across the full scenario bank and has the same maximum possible score. The applicant UI does not show trait labels.
- Each selected scenario answer adds one point to one trait.
- Highest total selects the group.
- A tie is resolved by the trait selected on the latest scenario question among the tied leaders.
- Question 9 is a character/catchphrase pick limited to the winning group.
- Character groups and all 15 names follow the Stage 2 locked catalogue.
- Duplicate preferences are allowed; no assignment is made automatically.

## Secret policy and result card
The applicant result shows character name, title/archetype, stats, crazy part and catchphrase. It intentionally does not show the secret. Stage 2 grants secret access only to the assigned housemate and admin until public reveal. Showing a secret to an applicant who may not be selected would violate that rule.
The share card is rendered locally as a 1080×1350 PNG (4:5) for social sharing. It contains no secret or applicant identifier.

## Tables and RLS
- `public.entry_test_settings`: singleton configuration row; controls enabled state and max attempts. Default is two total attempts (initial attempt plus one retake); admin may set 1–10.
- `public.entry_test_results`: append-only attempts, submitted answer IDs, trait scores, preferred group, preferred character ID and timestamp.
- RLS enabled on both new tables.
- Applicants can read only their own results; admins can read all. Anonymous users cannot read results.
- Client insert/update/delete on results is revoked.
- Settings are readable when enabled; admin can manage settings.
- No new scheduled jobs.

## Functions and endpoint
- `POST /functions/v1/submit-entry-test`: authenticates the applicant, validates all eight scenario answers and the Question 9 choice, scores in the Edge Function, applies the latest-question tie-break, and stores the preference through the service-only database function. The service-role key is used only in the Edge Function.
- `public.record_entry_test_result(...)`: service-role-only writer; checks enabled state and attempt limit, serializes concurrent submissions for one applicant, and inserts the result.
- `public.admin_assign_entry_character(...)`: admin-guarded RPC writes final assignment to the existing Stage 2 `character_assignments` table.
- Admin final assignment is a separate decision; preference is not automatically applied.

## UI components
- Applicant: one question per screen, progress indicator, back/next, mobile-first controls, result card and share image.
- Admin: applicant attempt list, preferred character, selectable final character and explicit confirmation.
- Integrate components into authenticated Next.js routes and confirm the Supabase client import path before merging. The repository currently has no app source tree in the Stage 2 branch, so these are component deliverables, not a complete route integration.

## Environment variables
Supabase Edge Function built-ins:
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY` — Edge Function only; never expose to browser.
No Paystack, image API or other third-party service is used.

## Tests
- pgTAP: `supabase/tests/stage03_entry_test.test.sql` — schema, RLS and privilege checks.
- Vitest: `supabase/tests/entry-test-scoring.test.ts` — score total, latest-question tie-break and malformed input.
- Run `supabase test db` and the repository Vitest command after local setup.
- Add integration coverage before production for concurrent submissions, closed test, retake cap, invalid group/catchphrase, non-admin assignment denial and successful admin assignment.
- Tests have been authored but not run; no CI success is claimed.

## Scheduled jobs
None. The test is applicant-triggered.

## Assumptions and open integration work
1. Applicants authenticate before starting/submitting.
2. Default retake limit is two total attempts, not two retakes.
3. `season_id` is nullable until Stage 4 defines season lifecycle.
4. Final assignment reuses Stage 2 `character_assignments`.
5. The exact existing Next.js route and Supabase client location must be confirmed; the component currently assumes `apps/web/src/lib/supabase/client`.
6. Add a small admin settings UI to change enabled state and max attempts; the protected settings table is already present.
7. Admin screen currently lists every attempt; decide whether to group by applicant/latest attempt.
8. Stage 2 has no separate archetype column; the character title is used as the archetype subtitle.
9. Stage 2 assignment constraints permit one character per housemate per season and one housemate per character per season. A duplicate preference is fine; if a selected character is already assigned, admin must choose another.

## HANDOFF SUMMARY

### Tables
- `entry_test_settings`
- `entry_test_results`
- Reuses Stage 2 `characters`, `character_secrets`, `character_assignments`.

### Functions
- `record_entry_test_result` — service-role only, transactional retake cap.
- `admin_assign_entry_character` — admin-only final assignment.
- Edge scoring function in `submit-entry-test/scoring.ts`.

### Endpoints
- `POST /functions/v1/submit-entry-test`

### Environment variables
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY` — Edge Function only.

### Scheduled jobs
- None.

### Assumptions
- Authenticated applicants; two total attempts by default; nullable season ID until Stage 4; final selection by admin; secrets withheld until assignment or reveal.

### Open questions
- Stage 4 season lifecycle and season ID; exact app routes/Supabase client location; admin settings UI; whether admin view should group attempts.
