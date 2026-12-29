import { test, expect } from "@playwright/test";
import { createClient } from "@supabase/supabase-js";

test("guest can view public house updates but participation requires an account", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByRole("heading", { name: "Inside Gist House" })).toBeVisible();
  await expect(page.getByText("Guest mode · read only")).toBeVisible();
  await expect(page.getByRole("link", { name: "Sign up" })).toHaveAttribute("href", "/signup");
  await expect(page.getByRole("link", { name: "Sign in" })).toHaveAttribute("href", "/login");
  await expect(page.getByRole("link", { name: "Sign up" })).toHaveCount(1);
  await expect(page.getByRole("link", { name: "Sign in" })).toHaveCount(1);
  await expect(page.locator('[aria-label="Gist House living room from the supplied 3D viewer design"]')).toBeVisible();
  await expect(page.getByText("Guest viewing is read-only.")).toBeVisible();
  await page.goto("/meals");
  await expect(page.getByText("Sign in to access the house.", { exact: true })).toBeVisible();
});

test("anonymous public feed exposes only the public feed contract", async () => {
  const url = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!url || !key) throw new Error("Public Supabase credentials are required.");
  const anon = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data, error } = await anon.rpc("get_public_house_feed");
  expect(error).toBeNull();
  expect(data).toHaveProperty("season");
  expect(data).toHaveProperty("housemates");
  expect(data).toHaveProperty("events");
  expect(Object.keys(data).sort()).toEqual(["events", "housemates", "season", "updated_at"]);
  for (const person of data.housemates ?? []) {
    expect(Object.keys(person).sort()).toEqual(["name", "status", "title"]);
  }
  for (const event of data.events ?? []) {
    expect(Object.keys(event).sort()).toEqual(["created_at", "label", "payload", "type", "week"]);
  }
});
