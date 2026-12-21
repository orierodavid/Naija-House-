import { test, expect, type Page } from "@playwright/test";

const admin = { email: "admin@gist-house.test", password: "GistHouse-Local-E2E-2026!" };
const housemate = { email: "housemate-1@gist-house.test", password: "GistHouse-Local-E2E-2026!" };
const viewer = { email: "viewer@gist-house.test", password: "GistHouse-Local-E2E-2026!" };

async function signIn(page: Page, account: { email: string; password: string }) {
  await page.goto("/login");
  await page.getByLabel("Email").fill(account.email);
  await page.getByLabel("Password").fill(account.password);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/chores$/);
}

test("admin can access Stage 6 controls but not viewer judging", async ({ page }) => {
  await signIn(page, admin);
  await expect(page.getByRole("heading", { name: "Stage 6 admin controls" })).toBeVisible();
  await expect(page.getByText("Generate today’s chores")).toBeVisible();
  await page.goto("/meals");
  await expect(page.getByText("Viewer meal judging is available to signed-in viewer accounts only.")).toBeVisible();
});

test("housemate sees own chores and cannot access admin or viewer controls", async ({ page }) => {
  await signIn(page, housemate);
  await expect(page.getByRole("heading", { name: "Your daily chores" })).toBeVisible();
  await expect(page.getByText("Stage 6 admin controls")).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Complete" })).toBeVisible();
  await page.getByRole("button", { name: "Complete" }).click();
  await expect(page.getByRole("status").filter({ hasText: "Chore marked complete." })).toBeVisible();
  await page.goto("/meals");
  await expect(page.getByText("Viewer meal judging is available to signed-in viewer accounts only.")).toBeVisible();
});

test("viewer can open meal judging and cannot access housemate chores", async ({ page }) => {
  await signIn(page, viewer);
  await page.goto("/meals");
  await expect(page.getByRole("heading", { name: "House Kitchen" })).toBeVisible();
  await expect(page.getByText("Viewer judging is not open right now.")).toBeVisible();
  await page.goto("/chores");
  await expect(page.getByText("This area is for signed-in housemates and admins.")).toBeVisible();
});

test("signed-out visitor cannot access housemate workflows", async ({ page }) => {
  await page.goto("/chores");
  await expect(page.getByText("Sign in to access the house.")).toBeVisible();
});
