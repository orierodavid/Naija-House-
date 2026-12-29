import { createClient } from "@supabase/supabase-js";

const url = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL;
const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !serviceKey) throw new Error("Local Supabase URL and service role key are required.");

const db = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
const password = "GistHouse-Local-E2E-2026!";
const accounts = [
  { email: "admin@gist-house.test", role: "admin" },
  { email: "housemate-1@gist-house.test", role: "housemate" },
  { email: "housemate-2@gist-house.test", role: "housemate" },
  { email: "housemate-3@gist-house.test", role: "housemate" },
  { email: "housemate-4@gist-house.test", role: "housemate" },
  { email: "viewer@gist-house.test", role: "viewer" },
  { email: "viewer-2@gist-house.test", role: "viewer" },
];

const users = {};
for (const account of accounts) {
  const { data, error } = await db.auth.admin.createUser({
    email: account.email,
    password,
    email_confirm: true,
    user_metadata: { username: account.email.split("@")[0].replace(/[^A-Za-z0-9_]/g, "_") },
    app_metadata: { role: account.role },
  });
  if (error) throw new Error(`Could not create local test user ${account.email}: ${error.message}`);
  users[account.email] = data.user;
}

const adminId = users["admin@gist-house.test"].id;
const housemateIds = [1, 2, 3, 4].map((n) => users[`housemate-${n}@gist-house.test`].id);
const { data: season, error: seasonError } = await db.from("seasons").insert({
  name: "Local E2E Test Season",
  phase: "setup",
  season_weeks: 4,
  housemates_start: 4,
  finalists: 2,
  immunity_weeks: 1,
  current_week: 1,
  created_by: adminId,
}).select("id").single();
if (seasonError) throw seasonError;

const characterRows = [1, 2, 3, 4].map((n) => ({
  slug: `e2e-housemate-${n}`,
  name: `Test Housemate ${n}`,
  title: "Local test character",
  trait_group: ["strategy", "charm", "chaos", "temper"][n - 1],
  chaos: 2,
  charm: 5,
  strategy: 6,
  temper: 3,
  crazy_part: "Local-only test fixture",
  catchphrase: "This is only a test",
  catalog_version: 1,
  active: true,
}));
const { data: characters, error: characterError } = await db.from("characters").insert(characterRows).select("id");
if (characterError) throw characterError;

const housemateEmails = accounts.filter((x) => x.role === "housemate").map((x) => x.email);
const assignmentRows = housemateEmails.map((email, i) => ({
  season_id: season.id,
  character_id: characters[i].id,
  user_id: users[email].id,
}));
const { error: assignmentError } = await db.from("character_assignments").insert(assignmentRows);
if (assignmentError) throw assignmentError;

const housemateRows = housemateEmails.map((email, i) => ({
  season_id: season.id,
  user_id: users[email].id,
  character_id: characters[i].id,
  status: "active",
  joined_week: 1,
}));
const { error: housemateError } = await db.from("housemates").insert(housemateRows);
if (housemateError) throw housemateError;

const { data: gameRows, error: gameCatalogError } = await db.from("game_catalog").select("id").eq("enabled", true).limit(10);
if (gameCatalogError) throw gameCatalogError;
if (!gameRows || gameRows.length < 10) throw new Error("The local Stage 5 game catalogue needs at least 10 enabled games for a four-week test season.");
const { error: gamePoolError } = await db.from("season_game_pool").insert(
  gameRows.map((game) => ({ season_id: season.id, game_id: game.id })),
);
if (gamePoolError) throw gamePoolError;

const { error: liveError } = await db.from("seasons").update({ phase: "live" }).eq("id", season.id);
if (liveError) throw liveError;

// Ensure the first week's state exists, then let the real HOH trigger open the cook window.
process.stdout.write("Seeding season week...\n");
const { error: weekError } = await db.from("season_weeks").upsert(
  { season_id: season.id, week_number: 1 },
  { onConflict: "season_id,week_number" },
);
if (weekError) throw weekError;
const { error: hohError } = await db.from("weekly_state").update({
  hoh_user_id: users["housemate-1@gist-house.test"].id,
}).eq("season_id", season.id).eq("week_number", 1);
if (hohError) throw hohError;

process.stdout.write("Seeding Stage 6 settings...\n");
const { error: settingsError } = await db.from("stage06_settings").upsert({
  season_id: season.id,
  weekly_food_budget_ngn: 50000,
  skipped_chore_penalty: 2,
  meal_judging_minutes: 1,
  chaos_disaster_base_percent: 10,
}, { onConflict: "season_id" });
if (settingsError) throw settingsError;

const { error: roleError } = await db.from("weekly_house_roles").insert({
  season_id: season.id,
  week_number: 1,
  role: "cleaner",
  housemate_user_id: users["housemate-2@gist-house.test"].id,
  assigned_by: adminId,
  assignment_method: "random",
});
if (roleError) throw roleError;

// The wager result uses the real Stage 5 outcome enum; the winner is housemate 4.
const wagerStartedAt = new Date(Date.now() - 2 * 60 * 60 * 1000).toISOString();
const wagerClosedAt = new Date(Date.now() - 60 * 60 * 1000).toISOString();
const { data: wagerSession, error: wagerSessionError } = await db.from("game_sessions").insert({
  season_id: season.id,
  week_number: 1,
  session_type: "wager",
  game_id: gameRows[0].id,
  status: "completed",
  opens_at: wagerStartedAt,
  closes_at: wagerClosedAt,
  started_at: wagerStartedAt,
  completed_at: wagerClosedAt,
  result: { winner_user_id: users["housemate-4@gist-house.test"].id },
}).select("id").single();
if (wagerSessionError) throw wagerSessionError;
const { error: wagerResultError } = await db.from("wager_results").insert({
  session_id: wagerSession.id,
  entrants_snapshot: [
    { user_id: users["housemate-4@gist-house.test"].id, choice: "entered" },
    { user_id: users["housemate-2@gist-house.test"].id, choice: "entered" },
  ],
  winner_user_id: users["housemate-4@gist-house.test"].id,
  loser_user_id: users["housemate-2@gist-house.test"].id,
  outcome: "decided",
  loser_extra_chore: true,
});
if (wagerResultError) throw wagerResultError;

// Seed one live Speed Tap HOH session so the authenticated browser suite exercises
// the actual server-timed game start, action and scoring endpoints.
const { data: speedTapGame, error: speedTapLookupError } = await db.from("game_catalog")
  .select("id,slug,engine_key").eq("enabled", true).like("slug", "speed-tap-%")
  .order("slug", { ascending: true }).limit(1).single();
if (speedTapLookupError) throw speedTapLookupError;
if (speedTapGame.engine_key !== "speed-tap") throw new Error("Speed Tap E2E fixture resolved to a non-Speed Tap game.");
process.stdout.write("Seeding Speed Tap game pool...\n");
const { error: speedTapPoolError } = await db.from("season_game_pool").upsert(
  { season_id: season.id, game_id: speedTapGame.id },
  { onConflict: "season_id,game_id", ignoreDuplicates: true },
);
if (speedTapPoolError) throw speedTapPoolError;
process.stdout.write("Seeding HOH game session...\n");
const { error: hohSessionError } = await db.from("game_sessions").insert({
  season_id: season.id,
  week_number: 1,
  session_type: "hoh",
  game_id: speedTapGame.id,
  status: "open",
  opens_at: new Date(Date.now() - 60_000).toISOString(),
  closes_at: new Date(Date.now() + 10 * 60_000).toISOString(),
});
if (hohSessionError) throw hohSessionError;

process.stdout.write("Seeding weekly food budget...\n");
const { error: budgetError } = await db.from("weekly_food_budgets").upsert({
  season_id: season.id,
  week_number: 1,
  budget_ngn: 50000,
}, { onConflict: "season_id,week_number" });
if (budgetError) throw budgetError;

const today = new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Lagos" }).format(new Date());
const choreDueDate = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString().slice(0, 10);
const { error: choreError } = await db.from("chore_assignments").insert([
  {
    season_id: season.id,
    week_number: 1,
    housemate_user_id: users["housemate-1@gist-house.test"].id,
    role: "cook",
    chore_date: choreDueDate,
    chore_key: "e2e_complete_me",
    status: "assigned",
  },
  {
    season_id: season.id,
    week_number: 1,
    housemate_user_id: users["housemate-1@gist-house.test"].id,
    role: "cook",
    chore_date: choreDueDate,
    chore_key: "e2e_skip_me",
    status: "assigned",
  },
]);
if (choreError) throw choreError;

const { error: credError } = await db.from("house_cred_ledger").insert({
  season_id: season.id,
  housemate_user_id: users["housemate-1@gist-house.test"].id,
  source_type: "task_result",
  source_id: crypto.randomUUID(),
  points: 5,
});
if (credError) throw credError;

process.stdout.write("Seeding E2E pantry item...\n");
const { data: pantryItem, error: pantryError } = await db.from("pantry_items").upsert({
  slug: "e2e-rice",
  name: "Test rice",
  unit: "kg",
  active: true,
}, { onConflict: "slug" }).select("id").single();
if (pantryError) throw pantryError;

const { error: priceError } = await db.from("pantry_prices").insert({
  pantry_item_id: pantryItem.id,
  price_ngn: 2000,
  effective_from: new Date().toISOString(),
  created_by: adminId,
});
if (priceError) throw priceError;

process.stdout.write("Created isolated local Stage 6 E2E accounts, HOH window, wager result, roles, chores, House Cred, budget and pantry.\n");
