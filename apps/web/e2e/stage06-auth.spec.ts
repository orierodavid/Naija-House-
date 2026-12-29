import { test, expect, type Browser, type Page } from "@playwright/test";
import { createClient } from "@supabase/supabase-js";

const password = "GistHouse-Local-E2E-2026!";
const admin = { email: "admin@gist-house.test", password };
const housemate = { email: "housemate-1@gist-house.test", password };
const wagerWinner = { email: "housemate-4@gist-house.test", password };
const viewer = { email: "viewer@gist-house.test", password };
const viewer2 = { email: "viewer-2@gist-house.test", password };

async function signIn(page: Page, account: { email: string; password: string }) {
  await page.goto("/login");
  await page.getByLabel("Email").fill(account.email);
  await page.getByLabel("Password").fill(account.password);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/chores$/);
}

function serviceClient() {
  const url = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) throw new Error("Local Supabase service credentials are required by the E2E verifier.");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

async function waitFor<T>(read: () => Promise<T | null>, description: string, timeoutMs = 120_000): Promise<T> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const value = await read();
    if (value !== null) return value;
    await new Promise((resolve) => setTimeout(resolve, 3_000));
  }
  throw new Error(`Timed out waiting for ${description}.`);
}

async function createWindowAndExpire(
  db: ReturnType<typeof serviceClient>,
  seasonId: string,
  week: number,
  hohUserId: string,
) {
  const { error: weekError } = await db.from("season_weeks").upsert(
    { season_id: seasonId, week_number: week },
    { onConflict: "season_id,week_number" },
  );
  if (weekError) throw weekError;

  // The four-week fixture has one immunity week (week 3). Keep the
  // Stage 5 invariant intact whenever the fixture seeds an HOH in that week.
  const { data: seasonConfig, error: seasonConfigError } = await db.from("seasons")
    .select("season_weeks,immunity_weeks").eq("id", seasonId).single();
  if (seasonConfigError) throw seasonConfigError;
  const isImmunityWeek = week >= seasonConfig.season_weeks - seasonConfig.immunity_weeks && week < seasonConfig.season_weeks;
  const { error: stateError } = await db.from("weekly_state").upsert(
    {
      season_id: seasonId,
      week_number: week,
      hoh_user_id: hohUserId,
      immunity_winner_user_id: isImmunityWeek ? hohUserId : null,
    },
    { onConflict: "season_id,week_number" },
  );
  if (stateError) throw stateError;

  const { error: expireError } = await db.from("stage06_cook_selection_windows")
    .update({
      opened_at: new Date(Date.now() - 6 * 60_000).toISOString(),
      closes_at: new Date(Date.now() - 60_000).toISOString(),
    })
    .eq("season_id", seasonId)
    .eq("week_number", week);
  if (expireError) throw expireError;
}

test("housemate can start and submit a server-scored Speed Tap game", async ({ page }) => {
  const db = serviceClient();
  await signIn(page, housemate);
  await page.goto("/games");
  await expect(page.getByRole("heading", { name: "Today’s house game" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Start game" })).toBeVisible();
  await page.getByRole("button", { name: "Start game" }).click();
  await expect(page.getByRole("button", { name: "TAP NOW" })).toBeVisible();
  await page.getByRole("button", { name: "TAP NOW" }).click();
  await expect(page.getByText(/Tap recorded at/)).toBeVisible();
  await page.getByRole("button", { name: "Submit answers" }).click();
  await expect(page.getByRole("heading", { name: "Game result" })).toBeVisible();
  const { data: season } = await db.from("seasons").select("id").eq("name", "Local E2E Test Season").single();
  const { data: session } = await db.from("game_sessions").select("id")
    .eq("season_id", season!.id).eq("week_number", 1).eq("session_type", "hoh").single();
  const { data: user } = await db.auth.admin.listUsers({ page: 1, perPage: 100 });
  const userId = user.users.find((entry) => entry.email === housemate.email)!.id;
  const { data: attempt } = await db.from("game_attempts").select("status,server_score")
    .eq("session_id", session!.id).eq("user_id", userId).single();
  expect(attempt?.status).toBe("submitted");
  expect(Number.isInteger(attempt?.server_score)).toBe(true);
});

test("admin can access Stage 6 controls but not viewer judging", async ({ page }) => {
  await signIn(page, admin);
  await expect(page.getByRole("heading", { name: "Stage 6 admin controls" })).toBeVisible();
  await expect(page.getByText("Generate today’s chores")).toBeVisible();
  await page.goto("/meals");
  await expect(page.getByText("Viewer meal judging is available to signed-in viewer accounts only.")).toBeVisible();
});

test("complete HOH, wager role, chores, cooking, budget, pantry and timed viewer judging workflows", async ({ browser }) => {
  test.setTimeout(360_000);
  const db = serviceClient();
  const anonKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  const url = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL;
  if (!anonKey || !url) throw new Error("Local Supabase browser credentials are required.");

  const adminContext = await browser.newContext();
  const hohContext = await browser.newContext();
  const wagerContext = await browser.newContext();
  const viewerContext = await browser.newContext();

  const adminPage = await adminContext.newPage();
  const hohPage = await hohContext.newPage();
  const wagerPage = await wagerContext.newPage();
  const viewerPage = await viewerContext.newPage();

  await signIn(adminPage, admin);
  await expect(adminPage.getByRole("button", { name: "Randomize remaining roles" })).toBeDisabled();

  const adminRpc = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error: adminRpcAuthError } = await adminRpc.auth.signInWithPassword(admin);
  if (adminRpcAuthError) throw adminRpcAuthError;
  const { data: initialSeason } = await db.from("seasons").select("id").eq("name", "Local E2E Test Season").single();
  if (!initialSeason) throw new Error("The local E2E season was not found.");
  const blockedCookOverride = await adminRpc.rpc("stage06_assign_role", {
    p_season_id: initialSeason.id, p_week: 1, p_role: "cook",
    p_housemate_user_id: (await db.auth.admin.listUsers({ page: 1, perPage: 100 })).data.users.find((u) => u.email === "housemate-3@gist-house.test")!.id,
    p_reason: "Must not race the HOH window",
  });
  expect(blockedCookOverride.error?.message).toContain("HOH selection window");
  const blockedEarlyRandomize = await adminRpc.rpc("stage06_randomize_remaining_roles", {
    p_season_id: initialSeason.id, p_week: 1,
  });
  expect(blockedEarlyRandomize.error?.message).toContain("Wait for the HOH cook-selection window");

  // HOH chooses themselves inside the five-minute server-controlled window.
  await signIn(hohPage, housemate);
  await expect(hohPage.getByRole("heading", { name: "Choose this week’s cook" })).toBeVisible();
  await hohPage.getByLabel("Select the cook").selectOption({ label: "Test Housemate 1 (You)" });
  await hohPage.getByRole("button", { name: "Confirm cook" }).click();
  await expect(hohPage.getByText("Cook selection confirmed: Test Housemate 1 is this week’s cook.")).toBeVisible();

  const { data: season } = await db.from("seasons").select("id").eq("name", "Local E2E Test Season").single();
  if (!season) throw new Error("The local E2E season was not found.");
  const { data: housemate1 } = await db.auth.admin.listUsers({ page: 1, perPage: 100 });
  const housemate1Id = housemate1.users.find((u) => u.email === housemate.email)?.id;
  const housemate2Id = housemate1.users.find((u) => u.email === "housemate-2@gist-house.test")?.id;
  const housemate3Id = housemate1.users.find((u) => u.email === "housemate-3@gist-house.test")?.id;
  const housemate4Id = housemate1.users.find((u) => u.email === wagerWinner.email)?.id;
  if (!housemate1Id || !housemate2Id || !housemate3Id || !housemate4Id) throw new Error("Local housemate fixtures are incomplete.");

  const { data: cookWindow } = await db.from("stage06_cook_selection_windows")
    .select("status,cook_user_id").eq("season_id", season.id).eq("week_number", 1).single();
  expect(cookWindow?.status).toBe("chosen");
  expect(cookWindow?.cook_user_id).toBe(housemate1Id);

  // The completed Stage 5 wager winner can claim one non-cook role.
  await signIn(wagerPage, wagerWinner);
  await expect(wagerPage.getByRole("button", { name: "cook" })).toHaveCount(0);
  const wagerRpc = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error: wagerRpcAuthError } = await wagerRpc.auth.signInWithPassword(wagerWinner);
  if (wagerRpcAuthError) throw wagerRpcAuthError;
  const forbiddenCookClaim = await wagerRpc.rpc("stage06_wager_claim_role", {
    p_season_id: initialSeason.id, p_week: 1, p_role: "cook",
  });
  expect(forbiddenCookClaim.error?.message).toContain("cannot claim cook");
  await wagerPage.getByRole("button", { name: "shopper" }).click();
  await expect(wagerPage.getByText("Wager perk role claimed.")).toBeVisible();
  const duplicateWagerClaim = await wagerRpc.rpc("stage06_wager_claim_role", {
    p_season_id: initialSeason.id, p_week: 1, p_role: "cleaner",
  });
  expect(duplicateWagerClaim.error?.message).toContain("already hold a role");
  await expect(wagerPage.getByText("Shopper").locator("..").getByText("Test Housemate 4")).toBeVisible();

  // Admin randomizes only the roles left after cook and wager winner claims.
  await adminPage.reload();
  await expect(adminPage.getByRole("button", { name: "Randomize remaining roles" })).toBeEnabled();
  await adminPage.getByRole("button", { name: "Randomize remaining roles" }).click();
  await expect(adminPage.getByRole("status").filter({ hasText: "Remaining roles assigned." })).toBeVisible();

  const { data: roles } = await db.from("weekly_house_roles")
    .select("role,housemate_user_id").eq("season_id", season.id).eq("week_number", 1);
  if (!roles) throw new Error("Weekly roles were not returned.");
  expect(roles).toHaveLength(4);
  expect(roles.find((r) => r.role === "cook")?.housemate_user_id).toBe(housemate1Id);
  expect(roles.find((r) => r.role === "shopper")?.housemate_user_id).toBe(housemate4Id);
  expect(new Set(roles.map((r) => r.housemate_user_id)).size).toBe(4);

  // Admin pantry catalogue CRUD and immutable price history.
  await adminPage.getByLabel("New item").fill("Beans E2E");
  await adminPage.getByLabel("Unit").fill("kg");
  await adminPage.getByLabel("Price (₦)").fill("3000");
  await adminPage.getByRole("button", { name: "Add pantry item" }).click();
  const beansCard = adminPage.locator("article").filter({ hasText: "Beans E2E" });
  await expect(beansCard).toBeVisible();
  await beansCard.getByPlaceholder("New price (₦)").fill("3200");
  await beansCard.getByRole("button", { name: "Save price" }).click();
  await expect(adminPage.getByRole("status").filter({ hasText: "New price saved." })).toBeVisible();
  await beansCard.getByRole("button", { name: "Deactivate" }).click();
  await expect(adminPage.getByRole("status").filter({ hasText: "Pantry item deactivated." })).toBeVisible();
  const { data: beans } = await db.from("pantry_items").select("id,active").eq("slug", "beans-e2e").single();
  expect(beans?.active).toBe(false);
  const { data: beanPrices } = await db.from("pantry_prices").select("price_ngn").eq("pantry_item_id", beans!.id).order("effective_from", { ascending: true });
  expect(beanPrices).toHaveLength(2);
  expect(Number(beanPrices?.[1].price_ngn)).toBe(3200);

  // Housemate completes one due chore; admin skips and later excuses another.
  const completeCard = hohPage.locator("article").filter({ hasText: "e2e complete me" });
  await expect(completeCard.getByRole("button", { name: "Complete" })).toBeVisible();
  await completeCard.getByRole("button", { name: "Complete" }).click();
  await expect(hohPage.getByRole("status").filter({ hasText: "Chore marked complete." })).toBeVisible();

  // The assigned cook creates a meal. Client-side estimate blocks an overspend;
  // the server still applies current prices, Strategy discount and weekly serialization.
  await hohPage.reload();
  await expect(hohPage.getByRole("heading", { name: "Prepare the house meal" })).toBeVisible();
  await hohPage.getByLabel("Dish name").fill("E2E jollof rice");
  await hohPage.getByRole("button", { name: "Add ingredient" }).click();
  const quantity = hohPage.getByLabel("Quantity");
  await quantity.fill("26");
  await expect(hohPage.getByRole("button", { name: "Cook meal" })).toBeDisabled();
  await quantity.fill("2");
  await hohPage.getByRole("button", { name: "Cook meal" }).click();
  await expect(hohPage.getByRole("status").filter({ hasText: "Meal saved. Admin can now open viewer judging." })).toBeVisible();

  const { data: meal } = await db.from("cooking_sessions")
    .select("id,spent_ngn,budget_snapshot_ngn,price_snapshot,status")
    .eq("season_id", season.id).eq("week_number", 1).single();
  if (!meal) throw new Error("Cooked meal was not saved.");
  expect(meal.status).toBe("cooked");
  expect(Number(meal.spent_ngn)).toBeLessThanOrEqual(50_000);
  expect(Number(meal.budget_snapshot_ngn)).toBe(50_000);
  expect(meal.price_snapshot).toEqual(expect.arrayContaining([
    expect.objectContaining({ name: "Test rice", unit_price_ngn: 2000 }),
  ]));

  // A later pantry price update must not rewrite the meal's saved snapshot.
  await adminPage.reload();
  const riceCard = adminPage.locator("article").filter({ hasText: "Test rice" });
  await riceCard.getByPlaceholder("New price (₦)").fill("2500");
  await riceCard.getByRole("button", { name: "Save price" }).click();
  await expect(adminPage.getByRole("status").filter({ hasText: "New price saved." })).toBeVisible();
  const { data: riceSnapshot } = await db.from("cooking_session_items")
    .select("unit_price_snapshot_ngn").eq("session_id", meal.id).single();
  expect(Number(riceSnapshot?.unit_price_snapshot_ngn)).toBe(2000);

  // Generate today's chores twice: the unique key makes the operation idempotent.
  await adminPage.reload();
  await adminPage.getByRole("button", { name: "Generate today’s chores" }).click();
  await expect(adminPage.getByRole("status").filter({ hasText: "Today's chores generated." })).toBeVisible();
  await adminPage.getByRole("button", { name: "Generate today’s chores" }).click();
  const todayWAT = new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Lagos" }).format(new Date());
  const { data: generatedChores } = await db.from("chore_assignments")
    .select("chore_key").eq("season_id", season.id).eq("week_number", 1).eq("chore_date", todayWAT)
    .in("chore_key", ["kitchen_cleanup", "common_area_cleaning", "daily_supplies_check", "waste_sorting"]);
  expect(generatedChores).toHaveLength(4);

  // Skip and excuse the second seeded chore; the actual deduction is refunded once.
  await adminPage.reload();
  const skipCard = adminPage.locator("div.rounded-lg.border.p-2").filter({ hasText: "e2e skip me" });
  await expect(skipCard.getByRole("button", { name: "Record skip" })).toBeVisible();
  await skipCard.getByRole("button", { name: "Record skip" }).click();
  await expect(skipCard.getByRole("button", { name: "Excuse this chore" })).toBeVisible();
  await adminPage.getByPlaceholder("Required override / excuse reason").fill("Approved E2E excuse");
  await skipCard.getByRole("button", { name: "Excuse this chore" }).click();
  await expect(adminPage.getByRole("status").filter({ hasText: "Chore excused." })).toBeVisible();

  const { data: ledger } = await db.from("house_cred_ledger")
    .select("source_type,points").eq("season_id", season.id).eq("housemate_user_id", housemate1Id);
  expect(ledger?.filter((x) => x.source_type === "skipped_chore")).toHaveLength(1);
  expect(ledger?.filter((x) => x.source_type === "task_result_adjustment")).toHaveLength(1);
  expect(ledger?.reduce((sum, row) => sum + row.points, 0)).toBe(5);
  const { data: choreEvents } = await db.from("house_events")
    .select("event_type,visibility").eq("season_id", season.id)
    .in("event_type", ["chore_skipped", "chore_excused"]);
  expect(choreEvents?.filter((x) => x.visibility === "everyone")).toHaveLength(2);

  // Admin opens the configured one-minute viewer judging window.
  await adminPage.reload();
  await adminPage.getByRole("button", { name: "Open viewer judging" }).click();
  const openedMeal = await waitFor(async () => {
    const { data, error } = await db.from("cooking_sessions").select("status").eq("id", meal.id).single();
    if (error) throw error;
    if (data.status === "judging") return data;
    const alerts = (await adminPage.getByRole("alert").allTextContents())
      .map((message) => message.trim())
      .filter(Boolean);
    if (alerts.length) throw new Error("Admin judging open failed: " + alerts.join(" | "));
    return null;
  }, "admin opening the meal judging window", 15_000);
  expect(openedMeal.status).toBe("judging");
  await expect(adminPage.getByText(/Judging closes at/)).toBeVisible();

  await signIn(viewerPage, viewer);
  await viewerPage.goto("/meals");
  await expect(viewerPage.getByRole("heading", { name: "House Kitchen" })).toBeVisible();
  await expect(viewerPage.getByRole("heading", { name: "Judge this meal" })).toBeVisible();
  await viewerPage.getByRole("button", { name: "Submit my rating" }).click();
  await expect(viewerPage.getByText("Your rating has been saved. You can update it before time runs out.")).toBeVisible();

  // A different viewer cannot read the first viewer's private rating row.
  const otherViewer = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error: viewer2AuthError } = await otherViewer.auth.signInWithPassword(viewer2);
  if (viewer2AuthError) throw viewer2AuthError;
  const { data: hiddenRatings, error: hiddenRatingsError } = await otherViewer.from("meal_viewer_ratings")
    .select("id").eq("session_id", meal.id);
  if (hiddenRatingsError) throw hiddenRatingsError;
  expect(hiddenRatings).toHaveLength(0);

  const taste = viewerPage.locator('input[type="range"]').nth(0);
  await taste.focus();
  await taste.press("ArrowRight");
  await taste.press("ArrowRight");
  await taste.press("ArrowRight");
  await viewerPage.getByRole("button", { name: "Update my rating" }).click();
  const { data: savedRating } = await db.from("meal_viewer_ratings")
    .select("taste,portions,budget,creativity").eq("session_id", meal.id).eq("viewer_user_id", (await db.auth.admin.listUsers({ page: 1, perPage: 100 })).data.users.find((u) => u.email === viewer.email)!.id).single();
  expect(savedRating).toEqual({ taste: 8, portions: 5, budget: 5, creativity: 5 });

  const judged = await waitFor(async () => {
    const { data, error } = await db.from("cooking_sessions")
      .select("status,final_scores").eq("id", meal.id).single();
    if (error) throw error;
    return data.status === "judged" ? data : null;
  }, "automatic meal judging finalization", 150_000);
  expect(judged.final_scores).toMatchObject({ taste: 8, portions: 5, budget: 5, creativity: 5, viewer_count: 1 });
  const { data: mealEvents } = await db.from("house_events")
    .select("visibility,payload").eq("season_id", season.id).eq("event_type", "meal_judging_completed");
  expect(mealEvents).toHaveLength(1);
  expect(mealEvents?.[0].visibility).toBe("everyone");

  // Viewer and housemate route boundaries remain enforced after judging closes.
  await viewerPage.goto("/chores");
  await expect(viewerPage.getByText("This area is for signed-in housemates and admins.")).toBeVisible();
  await hohPage.goto("/meals");
  await expect(hohPage.getByText("Viewer meal judging is available to signed-in viewer accounts only.")).toBeVisible();

  // The admin may set a future week's budget before it opens, but cannot change week 1 after start.
  const { error: week4Error } = await db.from("season_weeks").upsert(
    { season_id: season.id, week_number: 4, opened_at: null },
    { onConflict: "season_id,week_number" },
  );
  if (week4Error) throw week4Error;
  const futureBudget = await adminRpc.rpc("stage06_set_weekly_budget", {
    p_season_id: season.id, p_week: 4, p_budget: 52000,
  });
  expect(futureBudget.error).toBeNull();
  const { data: futureBudgetRow } = await db.from("weekly_food_budgets")
    .select("budget_ngn").eq("season_id", season.id).eq("week_number", 4).single();
  expect(Number(futureBudgetRow?.budget_ngn)).toBe(52000);
  const { error: markWeekStartedError } = await db.from("season_weeks")
    .update({ opened_at: new Date().toISOString() }).eq("season_id", season.id).eq("week_number", 1);
  if (markWeekStartedError) throw markWeekStartedError;
  const lockedBudget = await adminRpc.rpc("stage06_set_weekly_budget", {
    p_season_id: season.id, p_week: 1, p_budget: 60000,
  });
  expect(lockedBudget.error?.message).toContain("locked because the week has started");
  const { data: unchangedBudget } = await db.from("weekly_food_budgets")
    .select("budget_ngn").eq("season_id", season.id).eq("week_number", 1).single();
  expect(Number(unchangedBudget?.budget_ngn)).toBe(50000);

  // Exercise the real 15-second cook fallback and the fewer-than-four admin safeguard.
  await createWindowAndExpire(db, season.id, 2, housemate2Id);
  const randomized = await waitFor(async () => {
    const { data, error } = await db.from("stage06_cook_selection_windows")
      .select("status,cook_user_id").eq("season_id", season.id).eq("week_number", 2).single();
    if (error) throw error;
    return data.status === "randomized" ? data : null;
  }, "random cook fallback", 35_000);
  expect(randomized.cook_user_id).toBeTruthy();
  const { data: randomRole } = await db.from("weekly_house_roles")
    .select("assignment_method,housemate_user_id").eq("season_id", season.id).eq("week_number", 2).eq("role", "cook").single();
  expect(randomRole?.assignment_method).toBe("random");
  expect(randomRole?.housemate_user_id).toBe(randomized.cook_user_id);

  const { error: evictError } = await db.from("housemates").update({ status: "evicted", evicted_week: 3 })
    .eq("season_id", season.id).eq("user_id", housemate4Id);
  if (evictError) throw evictError;
  await createWindowAndExpire(db, season.id, 3, housemate2Id);
  const failed = await waitFor(async () => {
    const { data, error } = await db.from("stage06_cook_selection_windows")
      .select("status,failure_reason").eq("season_id", season.id).eq("week_number", 3).single();
    if (error) throw error;
    return data.status === "failed" ? data : null;
  }, "admin fallback when fewer than four housemates remain", 35_000);
  expect(failed.failure_reason).toContain("Fewer than four active housemates");
  const { data: adminAlert } = await db.from("stage05_admin_alerts")
    .select("alert_type").eq("season_id", season.id).eq("week_number", 3)
    .eq("alert_type", "stage06_cook_assignment_admin_required").single();
  expect(adminAlert).toBeTruthy();
  // The immunity winner gets one server-validated save selection in week 3.
  await db.from("seasons").update({ current_week: 3 }).eq("id", season.id);
  const immunityContext = await browser.newContext();
  const immunityPage = await immunityContext.newPage();
  await signIn(immunityPage, { email: "housemate-2@gist-house.test", password });
  await expect(immunityPage.getByRole("heading", { name: "Use your immunity save" })).toBeVisible();
  await immunityPage.getByLabel("Housemate to save").selectOption({ label: "Test Housemate 1" });
  await immunityPage.getByRole("button", { name: "Confirm immunity save" }).click();
  await expect(immunityPage.getByRole("status").filter({ hasText: "Immunity save confirmed." })).toBeVisible();
  const { data: immunityState } = await db.from("weekly_state")
    .select("saved_housemate_user_id").eq("season_id", season.id).eq("week_number", 3).single();
  expect(immunityState?.saved_housemate_user_id).toBe(housemate1Id);
  await immunityContext.close();


  await Promise.all([adminContext.close(), hohContext.close(), wagerContext.close(), viewerContext.close()]);
});

test("signed-out visitor cannot access housemate workflows", async ({ page }) => {
  await page.goto("/chores");
  await expect(page.getByText("Sign in to access the house.")).toBeVisible();
});


test("Stage 7 housemate and viewer chat is authenticated, persistent and private", async ({ browser }) => {
  test.setTimeout(180_000);
  const db = serviceClient();
  const url = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL!;
  const anonKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!;
  const { data: season } = await db.from("seasons").select("id").eq("name", "Local E2E Test Season").single();
  if (!season) throw new Error("Local E2E season missing for Stage 7 chat test.");
  const { data: users } = await db.auth.admin.listUsers({ page: 1, perPage: 100 });
  const findUser = (email: string) => users.users.find((u) => u.email === email)?.id;
  const housemate1Id = findUser("housemate-1@gist-house.test");
  const housemate2Id = findUser("housemate-2@gist-house.test");
  const housemate3Id = findUser("housemate-3@gist-house.test");
  if (!housemate1Id || !housemate2Id || !housemate3Id) throw new Error("Housemate fixtures missing for private chat test.");

  const housemateContext = await browser.newContext();
  const secondContext = await browser.newContext();
  const viewerContext = await browser.newContext();
  const housematePage = await housemateContext.newPage();
  const secondPage = await secondContext.newPage();
  const viewerPage = await viewerContext.newPage();

  await signIn(housematePage, housemate);
  await housematePage.goto("/house-chat");
  await expect(housematePage.getByRole("heading", { name: "House chat" })).toBeVisible();
  await expect(housematePage.getByText("Main house chat")).toBeVisible();
  const houseMessage = "Stage 7 house chat E2E " + Date.now();
  await housematePage.getByLabel("Chat message").fill(houseMessage);
  await housematePage.getByRole("button", { name: "Send message" }).click();
  await expect(housematePage.getByText(houseMessage)).toBeVisible();

  await housematePage.getByLabel("Participants").selectOption([housemate2Id, housemate3Id]);
  await housematePage.getByLabel("Conversation name (optional)").fill("Private E2E chat");
  await housematePage.getByRole("button", { name: "Create private chat" }).click();
  await expect(housematePage.getByText("Private conversation created. Only its participants can read it.")).toBeVisible();
  await expect(housematePage.getByLabel("Chat message")).toBeEnabled();
  const privateMessage = "Private Stage 7 E2E " + Date.now();
  await housematePage.getByLabel("Chat message").fill(privateMessage);
  await housematePage.getByRole("button", { name: "Send message" }).click();
  await expect(housematePage.getByText(privateMessage)).toBeVisible();

  await signIn(secondPage, { email: "housemate-2@gist-house.test", password });
  await secondPage.goto("/house-chat");
  await expect(secondPage.getByRole("button", { name: /Private E2E chat/ })).toBeVisible();
  await secondPage.getByRole("button", { name: /Private E2E chat/ }).click();
  await expect(secondPage.getByText(privateMessage)).toBeVisible();

  const { data: privateThread } = await db.from("chat_threads").select("id")
    .eq("season_id", season.id).eq("thread_type", "private").eq("title", "Private E2E chat")
    .order("created_at", { ascending: false }).limit(1).single();
  if (!privateThread) throw new Error("Private chat thread fixture was not found.");
  const adminClient = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error: adminAuthError } = await adminClient.auth.signInWithPassword(admin);
  if (adminAuthError) throw adminAuthError;
  const { error: noticeError } = await adminClient.rpc("stage07_request_private_chat_disclosure", { p_thread_id: privateThread.id });
  if (noticeError) throw noticeError;

  await expect(housematePage.getByText("Admin disclosure notice")).toBeVisible();
  await housematePage.getByRole("button", { name: "Acknowledge notice" }).click();
  await expect(housematePage.getByText(/You've acknowledged this notice/)).toBeVisible();

  await expect(secondPage.getByText("Admin disclosure notice")).toBeVisible();
  await secondPage.getByRole("button", { name: "Acknowledge notice" }).click();
  await expect(secondPage.getByText(/You've acknowledged this notice/)).toBeVisible();

  const { data: sharedCount, error: shareError } = await adminClient.rpc("stage07_share_private_chat_with_viewers", { p_thread_id: privateThread.id });
  if (shareError) throw shareError;
  expect(Number(sharedCount)).toBeGreaterThan(0);

  await signIn(viewerPage, viewer);
  await viewerPage.goto("/live");
  await expect(viewerPage.getByText("Viewer chat")).toBeVisible();
  await expect(viewerPage.getByText("Shared private chat (Housemate): " + privateMessage)).toBeVisible();
  const viewerMessage = "Stage 7 viewer chat E2E " + Date.now();
  await viewerPage.getByLabel("Chat message").fill(viewerMessage);
  await viewerPage.getByRole("button", { name: "Send message" }).click();
  await expect(viewerPage.getByText(viewerMessage)).toBeVisible();

  const viewerClient = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error: viewerAuthError } = await viewerClient.auth.signInWithPassword(viewer);
  if (viewerAuthError) throw viewerAuthError;
  const { data: privateRows, error: privateReadError } = await viewerClient.from("chat_threads")
    .select("id").eq("id", (await db.from("chat_threads").select("id").eq("season_id", season.id).eq("thread_type", "private").order("created_at", { ascending: false }).limit(1).single()).data!.id);
  if (privateReadError) throw privateReadError;
  expect(privateRows).toHaveLength(0);

  await housemateContext.close();
  await secondContext.close();
  await viewerContext.close();
});
