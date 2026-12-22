-- These lookup indexes are present in gist-house-dev but were not captured
-- in the checked-in clean-replay migration chain. IF NOT EXISTS keeps dev safe.
create index if not exists cooking_sessions_week_idx
  on public.cooking_sessions using btree (season_id, week_number, status);

create index if not exists cooking_session_items_session_idx
  on public.cooking_session_items using btree (session_id);
