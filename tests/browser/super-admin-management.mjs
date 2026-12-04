import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdir } from "node:fs/promises";
import { chromium } from "playwright";

const origin = "http://127.0.0.1:3121";
const artifactDir = "test-artifacts/super-admin-management";
const server = spawn(process.execPath, ["node_modules/next/dist/bin/next", "start", "-p", "3121", "-H", "127.0.0.1"], {
  stdio: ["ignore", "pipe", "pipe"],
});
let logs = "";
for (const stream of [server.stdout, server.stderr]) {
  stream.on("data", (chunk) => { logs = (logs + chunk).slice(-3500); });
}
let browser;
try {
  await mkdir(artifactDir, { recursive: true });
  for (let n = 0; ; n++) {
    try { if ((await fetch(origin + "/staff/admin")).ok) break; } catch {}
    if (n > 120 || server.exitCode !== null) throw new Error("Next.js startup failed: " + logs);
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({ viewport: { width: 1350, height: 920 } });
  const page = await context.newPage();
  const errors = [];
  page.on("pageerror", (err) => errors.push(err.message));

  const gym = (id, name, slug, status, provisioned = true) => ({
    id, name, shortName: name, publicEnrollmentSlug: slug,
    staffPath: "/staff/" + slug, joinPath: "/join/" + slug,
    status, staffProvisioned: provisioned, staffUsername: provisioned ? slug + "fitness" : null,
    staffSystemUserId: provisioned ? "staff-" + slug : null, staffActive: provisioned && status === "active",
    city: "", address: "", openingHours: "", phone: "", email: "", logo: "",
    latitude: "", longitude: "", virtualTourUrl: "", accentColor: "#fcb415",
    facilities: [], classes: [], featuredEquipment: [], notes: "", sortOrder: 1,
  });
  let gyms = [
    gym("bgm-birkirkara", "Birkirkara Fitness", "birkirkara", "active"),
    gym("bgm-marsa", "Marsa Fitness", "marsa", "active"),
    gym("bgm-gozo", "Gozo", "gozo", "coming_soon", false),
    gym("bgm-closed", "Closed Gym", "closed", "inactive", false),
  ];
  let users = [
    { id: "admin-root", gymId: null, username: "rootadmin", displayName: "Root Admin",
      gymName: null, isSuperAdmin: true, role: "super_admin", managerGymIds: [], managerGymNames: [],
      active: true, permissions: [], lastLoginAt: null },
    { id: "admin-second", gymId: null, username: "secondadmin", displayName: "Second Admin",
      gymName: null, isSuperAdmin: true, role: "super_admin", managerGymIds: [], managerGymNames: [],
      active: true, permissions: [], lastLoginAt: null },
    { id: "manager-legacy", gymId: null, username: "legacymanager", displayName: "Legacy Manager",
      gymName: null, isSuperAdmin: false, role: "gym_manager",
      managerGymIds: ["bgm-birkirkara", "bgm-closed"], managerGymNames: ["Birkirkara Fitness", "Closed Gym"],
      active: true, permissions: [], lastLoginAt: null },
    { id: "staff-birkirkara", gymId: "bgm-birkirkara", username: "birkirkarafitness",
      gymName: "Birkirkara Fitness", displayName: "Birkirkara Staff",
      isSuperAdmin: false, role: "gym_staff", managerGymIds: [], managerGymNames: [],
      active: true, permissions: [], lastLoginAt: null },
    { id: "staff-marsa", gymId: "bgm-marsa", username: "marsafitness",
      gymName: "Marsa Fitness", displayName: "Marsa Staff",
      isSuperAdmin: false, role: "gym_staff", managerGymIds: [], managerGymNames: [],
      active: true, permissions: [], lastLoginAt: null },
  ];
  const credentials = [];
  const provisioned = [];
  await context.route("**/api/system/auth", (route) => route.fulfill({
    json: { authenticated: true, user: { id: "admin-root", gymId: null,
      displayName: "Root Admin", isSuperAdmin: true, role: "super_admin", permissions: [] } },
  }));
  const customCovers = new Map();
  const coverWrites = [];
  const originalCover = id => id === "bgm-birkirkara" ? "/visuals/gyms/birkirkara.jpg" : id === "bgm-marsa" ? "/visuals/gyms/marsa.jpg" : "/visuals/gyms.jpg";
  await context.route("**/api/admin/gym-cover?**", async route => {
    const id = new URL(route.request().url()).searchParams.get("gymId");
    const method = route.request().method();
    if (method === "POST") {
      assert.equal(id,"bgm-naxxar");
      assert.ok(route.request().postDataBuffer().includes(Buffer.from("image/webp")));
      customCovers.set(id,"/visuals/gyms/marsa.jpg?test=custom");
      coverWrites.push([method,id]);
    } else if (method === "DELETE") {
      assert.equal(id,"bgm-naxxar");
      customCovers.delete(id);
      coverWrites.push([method,id]);
    }
    await route.fulfill({json:{coverUrl:customCovers.get(id)||originalCover(id),custom:customCovers.has(id)}});
  });
  await context.route("**/api/admin/gyms", (route) => {
    if (route.request().method() === "GET") return route.fulfill({ json: { gyms } });
    const body = route.request().postDataJSON();
    if (body.mode === "create") {
      assert.equal(body.gym.name, "Naxxar");
      assert.equal(body.gym.shortName, "NX");
      assert.equal(body.gym.status, "active");
      assert.equal(body.staffPassword, "browser-test-password");
      provisioned.push(body);
      const created = { ...gym("bgm-naxxar", "Naxxar", "naxxar", "active"),
        shortName: "NX", staffSystemUserId: "staff-naxxar", staffUsername: "naxxarfitness" };
      gyms = [...gyms, created];
      users = [...users, { id: "staff-naxxar", gymId: created.id, username: "naxxarfitness",
        gymName: "Naxxar", displayName: "NX Staff", isSuperAdmin: false, role: "gym_staff",
        managerGymIds: [], managerGymNames: [], active: true, permissions: [], lastLoginAt: null }];
      return route.fulfill({ status: 201, json: { gym: created,
        joinPath: "/join/naxxar", staffPath: "/staff/naxxar" } });
    }
    if (body.mode === "update") {
      gyms = gyms.map((entry) => entry.id === body.gym.id ? { ...entry, ...body.gym } : entry);
      return route.fulfill({ json: { gym: body.gym,
        joinPath: body.gym.joinPath, staffPath: body.gym.staffPath } });
    }
    return route.fulfill({ status: 409, json: { error: "Gym has staff or historical membership records." } });
  });
  await context.route("**/api/admin/system-users", (route) => {
    if (route.request().method() === "GET") return route.fulfill({ json: { users } });
    const body = route.request().postDataJSON();
    if (route.request().method() === "POST") {
      credentials.push({ kind: "create", ...body });
      const createdId = body.role === "gym_manager" ? "manager-new" : "admin-third";
      const managerGymNames = (body.managerGymIds || []).map((id) => gyms.find((entry) => entry.id === id)?.name || id);
      const created = { id: createdId, gymId: body.gymId, gymName: null,
        username: body.username, displayName: body.displayName,
        isSuperAdmin: body.isSuperAdmin, role: body.role,
        managerGymIds: body.managerGymIds || [], managerGymNames,
        active: true, permissions: [], lastLoginAt: null };
      users = [...users, created];
      return route.fulfill({ status: 201, json: { user: created } });
    }
    assert.equal(route.request().method(), "PATCH");
    credentials.push({ kind: "update", ...body });
    users = users.map((user) => {
      if (user.id !== body.id) return user;
      const nextManagerGymIds = body.managerGymIds ?? user.managerGymIds;
      return { ...user,
        username: body.username || user.username, displayName: body.displayName || user.displayName,
        active: body.active ?? user.active, managerGymIds: nextManagerGymIds,
        managerGymNames: nextManagerGymIds.map((id) => gyms.find((entry) => entry.id === id)?.name || id) };
    });
    return route.fulfill({ json: { user: users.find((user) => user.id === body.id) } });
  });
  await context.route("**/api/system/members/search?**", (route) =>
    route.fulfill({ json: { candidates: [], hasMore: false } }));
  await context.route("**/api/system/members/applications", (route) =>
    route.fulfill({ json: { applications: [] } }));

  await page.goto(origin + "/staff/admin");
  await page.getByRole("heading", { name: "Super Admin", exact: true }).waitFor({ state: "visible" });
  const headings = await page.locator("section[aria-label] > div > h2").allTextContents();
  assert.deepEqual(headings, ["Operations", "Management", "Membership Tools"],
    "Occasional membership tasks must appear after daily operations and management");
  for (const label of [
    "Gym locations", "Super Admin accounts", "Gym Manager accounts", "Staff Portal logins",
    "Members", "New membership", "Renew", "Waiting", "Reception tools",
  ]) {
    await page.getByRole("link", { name: new RegExp(label) }).first().waitFor({ state: "visible" });
  }

  await page.goto(origin + "/staff/admin/gyms");
  await page.getByRole("heading", { name: "Gym locations", exact: true }).waitFor({ state: "visible" });
  await page.getByRole("button", { name: /Add new gym/ }).click();
  await page.getByRole("textbox", { name: "Gym name" }).fill("Naxxar");
  await page.getByRole("textbox", { name: "Gym short name" }).fill("NX");
  await page.getByText(origin + "/staff/naxxar", { exact: true }).waitFor();
  await page.getByText(origin + "/join/naxxar", { exact: true }).waitFor();
  assert.equal(await page.getByText(origin + "/staff/nx", { exact: true }).count(), 0,
    "Short display name must not replace the gym's URL slug");
  await page.locator('input[aria-label="Gym Staff password"]').fill("browser-test-password");
  await page.getByRole("button", { name: "Add gym and create addresses" }).click();
  await page.getByRole("status").filter({ hasText: "Gym saved." }).waitFor({ state: "visible" });
  assert.equal(provisioned.length, 1, "Gym provisioning should create one shared Staff Portal account");
  await page.getByRole("link", { name: origin + "/staff/naxxar" }).waitFor({ state: "visible" });
  await page.getByRole("link", { name: origin + "/join/naxxar" }).waitFor({ state: "visible" });
  await page.screenshot({ path: artifactDir + "/gyms-and-generated-addresses.png", fullPage: true });

  // Upload on a newly saved gym, switch gyms, then restore only that gym's original cover.
  const coverInput = page.getByLabel("Upload gym cover photo");
  await page.waitForFunction(() => !document.querySelector('input[aria-label="Upload gym cover photo"]')?.disabled && Boolean(document.querySelector('input[aria-label="Upload gym cover photo"]')));
  const png = await page.evaluate(() => {
    const canvas = document.createElement("canvas");
    canvas.width = 64; canvas.height = 36;
    const ctx = canvas.getContext("2d"); ctx.fillStyle = "#ffb400"; ctx.fillRect(0,0,64,36);
    return canvas.toDataURL("image/png").split(",")[1];
  });
  const gymsBefore = JSON.stringify(gyms);
  await coverInput.setInputFiles({name:"fixture-cover.png",mimeType:"image/png",buffer:Buffer.from(png,"base64")});
  await page.getByRole("status").filter({hasText:"Cover saved for Naxxar."}).waitFor({state:"visible"});
  assert.equal(await page.getByAltText("Naxxar cover preview").getAttribute("src"),"/visuals/gyms/marsa.jpg?test=custom");
  const coverSection = page.getByRole("region",{name:"Gym cover photo"});
  await page.getByRole("button",{name:/^Birkirkara Fitness/}).click();
  await page.waitForFunction(() => !document.querySelector('input[aria-label="Upload gym cover photo"]')?.disabled && Boolean(document.querySelector('input[aria-label="Upload gym cover photo"]')));
  assert.equal(await page.getByAltText("Birkirkara Fitness cover preview").getAttribute("src"),"/visuals/gyms/birkirkara.jpg");
  assert.equal(await coverSection.getByRole("button",{name:"Restore original cover"}).count(),0);
  await page.getByRole("button",{name:/^Naxxar/}).click();
  await coverSection.getByRole("button",{name:"Restore original cover"}).waitFor({state:"visible"});
  page.once("dialog",dialog=>dialog.accept());
  await coverSection.getByRole("button",{name:"Restore original cover"}).click();
  await page.getByRole("status").filter({hasText:"Original cover restored."}).waitFor({state:"visible"});
  assert.equal(await page.getByAltText("Naxxar cover preview").getAttribute("src"),"/visuals/gyms.jpg");
  assert.deepEqual(coverWrites,[["POST","bgm-naxxar"],["DELETE","bgm-naxxar"]]);
  assert.equal(JSON.stringify(gyms),gymsBefore,"Cover edits must not change gym settings");
  // An unprovisioned coming-soon gym must request a password instead of attempting a broken activation.
  const gozoGymCard = page.locator('section[aria-label="Gym locations list"] > div').filter({ hasText: "Gozo" });
  await gozoGymCard.getByRole("button", { name: "Activate", exact: true }).click();
  await page.getByRole("status").filter({ hasText: "Set a Staff Portal password" }).waitFor({ state: "visible" });
  assert.equal(await page.getByRole("textbox", { name: "Gym name" }).inputValue(), "Gozo");
  assert.equal(await page.getByRole("combobox", { name: "Gym status" }).inputValue(), "active");
  await page.locator('input[aria-label="Gym Staff password"]').waitFor({ state: "visible" });

  await page.goto(origin + "/staff/admin/gym-managers");
  await page.getByRole("heading", { name: "Gym Manager accounts", exact: true }).waitFor({ state: "visible" });
  const managerForm = page.locator("form").first();
  await managerForm.getByLabel(/^Naxxar/).waitFor({ state: "visible" });
  await managerForm.getByLabel(/^Gozo/).waitFor({ state: "visible" });
  await managerForm.getByText("Coming soon", { exact: true }).waitFor({ state: "visible" });
  assert.equal(await managerForm.getByLabel(/^Closed Gym/).count(), 0,
    "Inactive gyms must not be available for new Gym Manager assignments");
  await managerForm.getByLabel("New login display name").fill("North Manager");
  await managerForm.getByLabel("New login username").fill("northmanager");
  await managerForm.getByLabel("New login password").fill("browser-manager-pass");
  await managerForm.getByLabel(/^Naxxar/).check();
  await managerForm.getByLabel(/^Gozo/).check();
  await managerForm.getByRole("button", { name: "Create login" }).click();
  await page.getByRole("status").filter({ hasText: "login created" }).waitFor({ state: "visible" });
  const managerCreate = credentials.find((entry) => entry.kind === "create" && entry.role === "gym_manager");
  assert.deepEqual([...managerCreate.managerGymIds].sort(), ["bgm-gozo", "bgm-naxxar"],
    "Newly created and Coming Soon gyms must be assignable to a Gym Manager");

  const legacyManager = page.getByRole("article").filter({ hasText: "Legacy Manager" });
  await legacyManager.getByText("Closed Gym", { exact: true }).first().waitFor({ state: "visible" });
  await legacyManager.getByText("Inactive", { exact: true }).first().waitFor({ state: "visible" });
  const inactiveAssignment = legacyManager.getByLabel(/^Closed Gym/);
  assert.equal(await inactiveAssignment.isChecked(), true,
    "An already-assigned inactive gym must remain visible until Super Admin removes it");
  await inactiveAssignment.uncheck();
  await legacyManager.getByRole("button", { name: "Save assigned gyms" }).click();
  await page.getByRole("status").filter({ hasText: "login updated" }).waitFor({ state: "visible" });
  assert.equal(credentials.some((entry) => entry.kind === "update" && entry.id === "manager-legacy" &&
    Array.isArray(entry.managerGymIds) && entry.managerGymIds.length === 1 && entry.managerGymIds[0] === "bgm-birkirkara"), true,
  "Super Admin must be able to explicitly remove an inactive Manager assignment");
  await page.screenshot({ path: artifactDir + "/gym-manager-account-management.png", fullPage: true });

  await page.goto(origin + "/staff/admin/super-admins");
  await page.getByRole("heading", { name: "Super Admin accounts", exact: true }).waitFor({ state: "visible" });
  await page.getByRole("article").filter({ hasText: "Root Admin" }).waitFor({ state: "visible" });
  assert.equal(await page.getByRole("article").filter({ hasText: "Birkirkara Staff" }).count(), 0,
    "Super Admin accounts must not be mixed with gym Staff logins");
  await page.getByRole("textbox", { name: "New login display name" }).fill("New Admin");
  await page.getByRole("textbox", { name: "New login username" }).fill("newadmin");
  await page.getByLabel("New login password").fill("browser-admin-pass");
  await page.getByRole("button", { name: "Create login" }).click();
  await page.getByRole("status").filter({ hasText: "login created" }).waitFor({ state: "visible" });
  assert.equal(credentials.some((entry) => entry.kind === "create" && entry.isSuperAdmin === true), true);
  const root = page.getByRole("article").filter({ hasText: "Root Admin" });
  await root.getByLabel("rootadmin new password").fill("browser-admin-reset");
  await root.getByRole("button", { name: "Change password" }).click();
  await page.getByRole("status").filter({ hasText: "login updated" }).waitFor({ state: "visible" });
  assert.equal(credentials.some((entry) => entry.kind === "update" &&
    entry.id === "admin-root" && entry.password === "browser-admin-reset"), true,
  "Super Admin must be able to reset another management password");

  await page.goto(origin + "/staff/admin/staff-logins?gymId=bgm-birkirkara");
  await page.getByRole("heading", { name: "Staff Portal logins", exact: true }).waitFor({ state: "visible" });
  await page.getByRole("article").filter({ hasText: "Birkirkara Staff" }).waitFor({ state: "visible" });
  assert.equal(await page.getByRole("article").count(), 1, "Gym link should open the matching staff login");
  const staff = page.getByRole("article").filter({ hasText: "Birkirkara Staff" });
  await staff.getByLabel("birkirkarafitness edit username").fill("birkirkara-manager");
  await staff.getByRole("button", { name: "Save details" }).click();
  await page.getByRole("status").filter({ hasText: "login updated" }).waitFor({ state: "visible" });
  assert.equal(credentials.some((entry) => entry.kind === "update" &&
    entry.id === "staff-birkirkara" && entry.username === "birkirkara-manager"), true);
  const updatedStaff = page.getByRole("article").filter({ hasText: "Birkirkara Staff" });
  await updatedStaff.getByLabel("birkirkara-manager new password").fill("browser-staff-reset");
  await updatedStaff.getByRole("button", { name: "Change password" }).click();
  await page.getByRole("status").filter({ hasText: "login updated" }).waitFor({ state: "visible" });
  assert.equal(credentials.some((entry) => entry.kind === "update" &&
    entry.id === "staff-birkirkara" && entry.password === "browser-staff-reset"), true,
  "Staff Portal passwords must be resettable per gym");
  await page.screenshot({ path: artifactDir + "/gym-staff-login-management.png", fullPage: true });

  await page.goto(origin + "/staff/admin/membership-tools?tool=members");
  await page.getByRole("heading", { name: "Membership Tools" }).waitFor({ state: "visible" });
  await page.goto(origin + "/staff/admin/membership-tools?tool=waiting");
  await page.getByRole("heading", { name: "Membership Tools" }).waitFor({ state: "visible" });
  assert.deepEqual(errors, [], "Super Admin management must not cause browser errors");
  console.log("PASS Super Admin navigation, gym/manager account assignment, isolated membership tools and staff login management");
} finally {
  if (browser) await browser.close();
  server.kill("SIGTERM");
}