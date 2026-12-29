"use strict";

/* Opens every screen of the desktop console, served by the real core, and checks
 * that it works, reads well and survives random taps. Run: npm test (in tests/web)
 */

const assert = require("node:assert/strict");
const { after, before, test } = require("node:test");
const h = require("./helpers.js");

const TABS = ["vpn", "routes", "split", "settings"];
const SIZES = {
  desktop: { width: 1280, height: 800 },
  // A 640px wide window at 200% zoom, and a phone-width window.
  "zoomed-in": { width: 320, height: 640 }
};
let core;
let browser;

before(async () => {
  core = await h.startCore();
  browser = await h.chromium.launch({ args: h.OFFLINE_ARGS });
});
after(async () => {
  await browser?.close();
  core?.stop();
});

/**
 * Speed and Mask need a tunnel engine, which these tests never have, so the
 * connected and failed screens come from a changed copy of the core's own status.
 */
async function open({ size = "desktop", theme = "light", status } = {}) {
  const context = await browser.newContext({ viewport: SIZES[size], reducedMotion: "reduce" });
  await context.addInitScript((t) => localStorage.setItem("onevpn-theme", t), theme);
  const page = await context.newPage();
  const problems = h.watch(page);
  if (status) {
    await page.route("**/api/status", async (route) => {
      const response = await route.fetch();
      await route.fulfill({ response, json: { ...(await response.json()), ...status } });
    });
  }
  await page.goto(core.url);
  await page.getByText("Companion Live").waitFor();
  return { page, problems, close: () => context.close() };
}

const showTab = (page, tab) => page.locator(`.nav-tab[data-tab=${tab}]`).click();
const toggleOn = (page, id) => page.locator(id).getAttribute("aria-checked");

async function screenProblems(page) {
  return [
    ...(await h.layoutProblems(page)),
    ...(await h.targetProblems(page)),
    ...(await h.axeProblems(page)),
    ...(await h.contrastProblems(page))
  ];
}

for (const theme of ["light", "dark"]) {
  for (const size of Object.keys(SIZES)) {
    test(`every tab is readable and accessible: ${theme}, ${size}`, async () => {
      const { page, problems, close } = await open({ size, theme });
      for (const tab of TABS) {
        await showTab(page, tab);
        if (tab === "settings") await page.locator("summary").click();
        await h.screenshot(page, `desktop-${theme}-${size}-${tab}`);
        problems.push(...(await screenProblems(page)).map((p) => `${tab}: ${p}`));
      }
      assert.deepEqual(problems, []);
      await close();
    });
  }

  test(`every mode is readable and accessible: ${theme}`, async () => {
    const all = [];
    for (const mode of ["dns", "speed", "mask"]) {
      for (const connected of [true, false]) {
        const { page, problems, close } = await open({ theme, status: { mode, connected } });
        const name = `${mode}-${connected ? "connected" : "dropped"}`;
        await h.screenshot(page, `desktop-${theme}-${name}`);
        problems.push(...(await screenProblems(page)));
        all.push(...problems.map((p) => `${name}: ${p}`));
        await close();
      }
    }
    assert.deepEqual(all, []);
  });
}

test("nothing skips the VPN on a new install", async () => {
  const { page, close } = await open();
  await page.locator("#activeSplitSummary", { hasText: "0 apps · 0 custom rules" }).waitFor();
  await close();
});

test("the keyboard reaches every control", async () => {
  const { page, close } = await open();
  const problems = [];
  for (const tab of TABS) {
    await showTab(page, tab);
    if (tab === "settings") await page.locator("summary").click();
    problems.push(...(await h.keyboardProblems(page)).map((p) => `${tab}: ${p}`));
  }
  assert.deepEqual(problems, []);
  await close();
});

test("the keyboard focus stays put while the page refreshes itself", async () => {
  const { page, close } = await open();
  await showTab(page, "routes");
  await page.getByRole("radio", { name: /Germany/ }).focus();
  const refreshed = () => page.waitForResponse("**/api/status");
  await refreshed();
  await refreshed();
  assert.match(await page.evaluate(() => document.activeElement.textContent), /Germany/);
  await close();
});

test("cards, routes and switches work from the keyboard", async () => {
  const { page, problems, close } = await open();
  await page.getByRole("button", { name: /Active Route/ }).press("Enter");
  assert.ok(await page.locator("#panel-routes").isVisible());

  await page.getByRole("radio", { name: /Germany/ }).press("Space");
  await page.getByRole("radio", { name: /Germany/, checked: true }).waitFor();
  await page.keyboard.press("ArrowDown");
  await page.keyboard.press("Space");
  await page.getByRole("radio", { name: /Netherlands/, checked: true }).waitFor();

  await showTab(page, "vpn");
  await page.locator("#activeRouteName", { hasText: "Netherlands" }).waitFor();
  await page.getByRole("slider").press("ArrowRight");
  await page.locator("#heroTitle", { hasText: "DNS Protected" }).waitFor();
  assert.equal(await page.getByRole("slider").getAttribute("aria-valuetext"), "DNS Only");
  await page.getByRole("slider").press("Home");
  await page.locator("#heroTitle", { hasText: "Standby" }).waitFor();
  assert.deepEqual(problems, []);
  await close();
});

test("a mode that cannot connect says so and never looks protected", async () => {
  const { page, close } = await open();
  await page.locator("[data-stop='2']").click({ force: true });
  await page.locator("#stopHint", { hasText: "Could not connect" }).waitFor();
  assert.notEqual(await page.locator("#heroTitle").textContent(), "Full Speed");
  await page.locator("[data-stop='0']").click({ force: true });
  await page.locator("#heroTitle", { hasText: "Standby" }).waitFor();
  await close();
});

test("Cloudflare's terms are readable, and only agreeing connects", async () => {
  const all = [];
  for (const theme of ["light", "dark"]) {
    for (const size of Object.keys(SIZES)) {
      const { page, problems, close } = await open({ theme, size });
      // The core only asks when an engine is installed, so its answer is made up here.
      const asked = [];
      let accepted = false;
      await page.route("**/api/mode", async (route) => {
        const { mode } = route.request().postDataJSON();
        asked.push(mode);
        if (mode !== "speed" || accepted) return route.continue();
        await route.fulfill({ status: 409, json: { error: "accept Cloudflare's terms first", code: "cloudflare-terms" } });
      });
      await page.route("**/api/cloudflare-terms", async (route) => {
        accepted = true;
        await route.continue();
      });
      const terms = page.getByRole("dialog", { name: "Cloudflare's terms" });

      await page.locator("[data-stop='2']").click({ force: true });
      await terms.waitFor();
      await h.screenshot(page, `desktop-${theme}-${size}-terms`);
      const name = `${theme}, ${size}`;
      all.push(...(await screenProblems(page)).map((p) => `${name}: ${p}`));
      await page.getByRole("button", { name: "Not now" }).click();
      await terms.waitFor({ state: "hidden" });
      await page.locator("#heroTitle", { hasText: "Standby" }).waitFor();
      assert.equal(accepted, false);

      await page.locator("[data-stop='2']").click({ force: true });
      await page.getByRole("button", { name: "Agree and connect" }).click();
      await page.locator("#stopHint", { hasText: "Could not connect" }).waitFor();
      assert.equal(accepted, true);
      assert.equal(asked.at(-1), "speed");
      await page.locator("[data-stop='0']").click({ force: true });
      await page.locator("#heroTitle", { hasText: "Standby" }).waitFor();
      all.push(...problems.map((p) => `${name}: ${p}`));
      await close();
    }
  }
  assert.deepEqual(all, []);
});

test("every setting changes, and is still changed after a reload", async () => {
  const { page, problems, close } = await open();
  const toggles = {
    split: ["#regionalDirectToggle", "#lanBypassToggle"],
    settings: ["#blockAdsToggle", "#blockTrackersToggle", "#trafficPaddingToggle", "#killSwitchToggle",
      "#postQuantumToggle", "#tlsFragToggle", "#hotSwapToggle"]
  };
  const expected = {};
  for (const [tab, ids] of Object.entries(toggles)) {
    await showTab(page, tab);
    for (const id of ids) {
      expected[id] = (await toggleOn(page, id)) === "true" ? "false" : "true";
      await page.locator(id).click();
      await page.locator(`${id}[aria-checked=${expected[id]}]`).waitFor();
    }
  }
  await page.locator("#dnsProviderSelect").selectOption("quad9-doh");
  await page.locator("#protocolSelect").selectOption("wireguard");
  const oldId = await page.locator("#anonymousIdText").textContent();
  await page.locator("#regenIdBtn").click();
  await page.waitForFunction((old) => document.getElementById("anonymousIdText").textContent !== old, oldId);

  await showTab(page, "split");
  await page.locator("#splitIncludeBtn").click();
  for (const wrong of ["not a site", "10.0.0.0/99", "300.1.1.1", "https://example.com/page"]) {
    await page.locator("#customRuleInput").fill(wrong);
    await page.getByRole("button", { name: "Add" }).click();
    await page.getByText("Enter a website or IP address").waitFor();
  }
  assert.equal(await page.locator("#customRulesList .row").count(), 0);
  await page.locator("#customRuleInput").fill("nas.example");
  await page.getByRole("button", { name: "Add" }).click();
  await page.getByText("nas.example").waitFor();
  await page.locator("#appSearchInput").fill("youtube");
  assert.equal(await page.locator("#appPacksList .row").count(), 1);

  await showTab(page, "routes");
  await page.locator("#importInput").fill("hy2://made-up@hy.example:8443#Test profile");
  await page.getByRole("button", { name: "Import Profile" }).click();
  await page.getByRole("radio", { name: /Test profile/ }).waitFor();

  await page.reload();
  await page.getByText("Companion Live").waitFor();
  for (const [id, value] of Object.entries(expected)) assert.equal(await toggleOn(page, id), value, id);
  assert.equal(await page.locator("#dnsProviderSelect").inputValue(), "quad9-doh");
  assert.equal(await page.locator("#protocolSelect").inputValue(), "wireguard");
  await showTab(page, "split");
  await page.locator("#splitIncludeBtn[aria-checked=true]").waitFor();
  await page.getByRole("button", { name: "Remove nas.example" }).click();
  await page.getByText("nas.example").waitFor({ state: "detached" });
  await showTab(page, "routes");
  await page.getByRole("button", { name: "Remove Test profile" }).click();
  await page.getByText("No custom profiles imported yet").waitFor();
  assert.deepEqual(problems, []);
  await close();
});

test("random taps never break the console", { timeout: 300_000 }, async () => {
  for (const size of Object.keys(SIZES)) {
    const { page, problems, close } = await open({ size });
    await h.randomTaps(page, { steps: 400, problems });
    await page.reload();
    await page.getByText("Companion Live").waitFor();
    for (const tab of TABS) await showTab(page, tab);
    assert.deepEqual([...problems, ...(await h.layoutProblems(page))], []);
    await close();
  }
});
