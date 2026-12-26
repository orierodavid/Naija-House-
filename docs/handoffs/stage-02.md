# Stage 2 — Character Data Layer Handoff

## Status

Files are prepared for branch `stage-02-characters` in `orierodavid/Naija-House-`. The five Stage 2 files are committed on the branch, and a pull request is open. No Supabase projects are connected to this ChatGPT account, so the migration and tests have not been executed against a database.

The source catalog contains all **15 characters**. The public JSON seed contains the 15 card records and excludes secret text.

## Files

- `supabase/migrations/202612212000_stage02_character_data_layer.sql`
- `supabase/seed/characters.json`
- `packages/shared/src/types.ts`
- `supabase/tests/stage02_characters_rls.test.sql`

## Tables retained

1. `public.characters` — public card data, including editable catchphrase and catalog version.
2. `public.character_secrets` — secret text, reveal timestamp and admin actor.
3. `public.character_assignments` — private season/user/character mapping.

No fourth table was added. `season_id` is not a foreign key yet because the seasons table belongs to Stage 4.

## Security and behaviour

- Each character version is immutable after publication.
- Admin edits create a new version using `public.publish_character_version(...)`.
- Existing assignments keep their original `character_id`, so running seasons do not change.
- Direct client-side writes to character cards and secrets are revoked.
- Secrets are readable by the assigned player and admin before reveal.
- Admins reveal a version's secret through `public.reveal_character_secret(p_character_id)`.
- Reveal timestamp and admin user ID are stored on the matching secret row.
- Viewers can read a secret only after it is revealed.
- `public.viewer_characters` contains card data only and uses `security_invoker = true`.
- Viewers cannot read assignment rows. Housemates can read only their own assignment.
- The private helper checks assignment ownership without exposing the assignment table.

## RPCs

- `public.publish_character_version(...)` — admin-only; creates the next version and its secret.
- `public.reveal_character_secret(p_character_id)` — admin-only; idempotently records the first reveal timestamp and actor.

## Tests

Run with:

```bash
supabase test db
```

The 13 pgTAP assertions cover:
- Viewer card view excludes secrets.
- Viewer can read public cards.
- Viewer cannot read assignments.
- Viewer cannot read unrevealed secrets.
- Assigned housemate can read their own secret.
- Housemate cannot read another housemate's secret.
- Housemate cannot reveal a secret.
- Admin can reveal a secret.
- Reveal actor and timestamp are recorded.
- Viewer can read the secret after reveal.
- Admin can publish a new version.
- Publishing adds a version without replacing the original.
- The original catchphrase remains unchanged.

## Migration ordering

The migration is self-contained and can run on an empty Supabase database. It creates the enum, helper functions, three tables, RLS policies, viewer view, RPCs and all 15 seed records. Do not apply the supplied `07_0001_characters.sql` first; keep it as the source/reference file.

## Open checks

1. Connect the intended Supabase project and run the migration and tests locally.
2. Confirm PostgreSQL 15+ support for `security_invoker` views.
3. Run database advisors after migration and address findings.
4. Confirm whether `orierodavid/Naija-House-` is the final repo name; the architecture document describes a private monorepo named `gist-house`.

## Environment and scheduled jobs

- New environment variables: none.
- Scheduled jobs: none.
- External services: none.

## Not changed

No Stage 3 personality-test logic was modified. The supplied `GROUPS` mapping is retained.
