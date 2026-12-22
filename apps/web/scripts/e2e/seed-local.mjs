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
];

const users = {};
for (const account of accounts) {
  const { data, error } = await db.auth.admin.createUser({
    email: account.email,
    password,
    email_confirm: true,
    app_metadata: { role: account.role },
  });
  if (error) throw new Error(`Could not create local test user ${account.email}: ${error.message}`);
  users[account.email] = data.user;
}

const adminId = users["admin@gist-house.test"].id;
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

const roles = ["cleaner", "cook", "shopper", "waste_manager"];
const { error: roleError } = await db.from("weekly_house_roles").insert(
  housemateRows.map((h, i) => ({
    season_id: season.id,
    week_number: 1,
    role: roles[i],
    housemate_user_id: h.user_id,
    assigned_by: adminId,
    assignment_method: "random",
  })),
);
if (roleError) throw roleError;

const { error: budgetError } = await db.from("weekly_food_budgets").insert({
  season_id: season.id,
  week_number: 1,
  budget_ngn: 50000,
});
if (budgetError) throw budgetError;

const today = new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Lagos" }).format(new Date());
const { error: choreError } = await db.from("chore_assignments").insert({
  season_id: season.id,
  week_number: 1,
  housemate_user_id: users["housemate-1@gist-house.test"].id,
  role: "cleaner",
  chore_date: today,
  chore_key: "wipe_kitchen_counters",
  status: "assigned",
});
if (choreError) throw choreError;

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

process.stdout.write("Created isolated local E2E users and Stage 6 fixture data.\n");
