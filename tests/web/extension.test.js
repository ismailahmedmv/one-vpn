"use strict";

/* Loads the real extension in Chromium and checks that the popup and the options
 * page work, read well and survive random taps. Run: npm test (in tests/web)
 */

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { after, afterEach, before, test } = require("node:test");
const h = require("./helpers.js");

// A copy, because Chromium writes files into the folder it loads.
const EXTENSION = h.tempDir();
fs.cpSync(path.join(h.ROOT, "extensions", "browser"), EXTENSION, { recursive: true });
const POPUP = { width: 364, height: 600 };
const OPTIONS = { desktop: { width: 1100, height: 800 }, "zoomed-in": { width: 320, height: 640 } };
const MODES = ["off", "dns", "speed", "mask"];
let core;

before(async () => { core = await h.startCore(); });
after(() => core?.stop());

// Closed here, not in each test: a browser left open by a failed test hangs the run.
const opened = [];
afterEach(async () => {
  for (const context of opened.splice(0)) await context.close();
});

/** A new browser profile each time, so tests cannot change each other's settings. */
async function install() {
  const context = await h.chromium.launchPersistentContext(h.tempDir(), {
    channel: "chromium",
    reducedMotion: "reduce",
    args: [...h.OFFLINE_ARGS, `--disable-extensions-except=${EXTENSION}`, `--load-extension=${EXTENSION}`]
  });
  opened.push(context);
  const worker = context.serviceWorkers()[0] || (await context.waitForEvent("serviceworker"));
  const origin = worker.url().replace("/background.js", "");
  const open = async (file, size) => {
    const page = await context.newPage();
    const problems = h.watch(page);
    await page.setViewportSize(size);
    await page.goto(`${origin}/${file}`);
    await page.getByText(/Companion Offline|Companion Connected|Custom Proxy ·/).first().waitFor();
    return { page, problems };
  };
  return {
    context,
    popup: () => open("popup.html", POPUP),
    options: (size = "desktop") => open("options.html", OPTIONS[size]),
    proxy: () => worker.evaluate(() => chrome.proxy.settings.get({}).then((s) => s.value))
  };
}

async function screenProblems(page) {
  return [
    ...(await h.layoutProblems(page)),
    ...(await h.targetProblems(page)),
    ...(await h.axeProblems(page)),
    ...(await h.contrastProblems(page))
  ];
}

const slider = (page) => page.getByRole("slider");
async function setMode(page, index) {
  await slider(page).press("Home");
  await page.locator('#masterTrack[aria-valuenow="0"]').waitFor();
  for (let i = 0; i < index; i++) {
    await slider(page).press("ArrowRight");
    await page.locator(`#masterTrack[aria-valuenow="${i + 1}"]`).waitFor();
  }
}

for (const theme of ["light", "dark"]) {
  test(`the popup is readable and accessible in every mode: ${theme}`, async () => {
    const ext = await install();
    const { page, problems } = await ext.popup();
    if (theme === "dark") await page.locator("#themeToggleBtn").click();
    await page.locator(`body.theme-${theme}`).waitFor();
    for (const [index, mode] of MODES.entries()) {
      await setMode(page, index);
      await h.screenshot(page, `popup-${theme}-${mode}`);
      problems.push(...(await screenProblems(page)).map((p) => `${mode}: ${p}`));
    }
    assert.deepEqual(problems, []);
    });

  for (const size of Object.keys(OPTIONS)) {
    test(`the options page is readable and accessible: ${theme}, ${size}`, async () => {
      const ext = await install();
      const { page, problems } = await ext.options(size);
      await page.getByRole("radio", { name: theme === "dark" ? "Dark" : "Light" }).click();
      await page.locator(`body.theme-${theme}`).waitFor();
      for (const source of ["Desktop Companion", "Custom Proxy"]) {
        await page.getByRole("radio", { name: source }).click();
        const name = source.split(" ")[0].toLowerCase();
        await h.screenshot(page, `options-${theme}-${size}-${name}`);
        problems.push(...(await screenProblems(page)).map((p) => `${name}: ${p}`));
      }
      assert.deepEqual(problems, []);
        });
  }
}

test("the keyboard reaches every control", async () => {
  const ext = await install();
  const popup = (await ext.popup()).page;
  const problems = (await h.keyboardProblems(popup)).map((p) => `popup: ${p}`);
  const options = (await ext.options()).page;
  problems.push(...(await h.keyboardProblems(options)).map((p) => `companion options: ${p}`));
  await options.getByRole("radio", { name: "Custom Proxy" }).click();
  problems.push(...(await h.keyboardProblems(options)).map((p) => `custom options: ${p}`));
  assert.deepEqual(problems, []);
});

test("a custom proxy is saved, used in Speed and Mask, and removed in Off", async () => {
  const ext = await install();
  const { page, problems } = await ext.options();
  await page.getByRole("radio", { name: "Custom Proxy" }).click();
  await page.locator("#customHost").fill("not a host");
  await page.getByRole("button", { name: "Save Settings" }).click();
  await page.getByText("Enter a valid proxy hostname").waitFor();
  await page.locator("#customHost").fill("proxy.example");
  await page.locator("#customPort").fill("8080");
  await page.locator("#customScheme").selectOption("https");
  await page.getByRole("button", { name: "Save Settings" }).click();
  await page.getByText("Settings saved.").waitFor();

  const popup = await ext.popup();
  for (const [index, used] of [false, false, true, true].entries()) {
    await setMode(popup.page, index);
    const { mode, rules } = await ext.proxy();
    assert.equal(mode === "fixed_servers", used, MODES[index]);
    if (used) assert.deepEqual(rules.singleProxy, { scheme: "https", host: "proxy.example", port: 8080 });
  }
  await setMode(popup.page, 0);
  assert.notEqual((await ext.proxy()).mode, "fixed_servers");
  assert.deepEqual([...problems, ...popup.problems], []);
});

test("quick changes end in the last chosen mode", async () => {
  const ext = await install();
  const options = (await ext.options()).page;
  await options.getByRole("radio", { name: "Custom Proxy" }).click();
  await options.locator("#customHost").fill("proxy.example");
  await options.getByRole("button", { name: "Save Settings" }).click();
  await options.getByText("Settings saved.").waitFor();
  const { page } = await ext.popup();
  for (const [keys, index] of [[["End", "Home", "End", "Home"], 0], [["ArrowRight", "ArrowRight", "ArrowRight"], 3]]) {
    await slider(page).evaluate((el, keys) => {
      for (const key of keys) el.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true }));
    }, keys);
    await page.locator(`#masterTrack[aria-valuenow="${index}"]`).waitFor();
    // Answers arrive in order, so this one comes after every change above.
    await page.evaluate(() => chrome.runtime.sendMessage({ type: "GET_STATE" }));
    assert.equal(await slider(page).getAttribute("aria-valuenow"), String(index));
    assert.equal((await ext.proxy()).mode === "fixed_servers", index === 3);
  }
});

test("the popup controls the desktop companion and shows its state", async () => {
  const ext = await install();
  const options = (await ext.options()).page;
  await options.locator("#companionControlPort").fill(new URL(core.url).port);
  await options.getByRole("button", { name: "Save Settings" }).click();
  await options.getByText("Companion Connected").waitFor();

  const { page, problems } = await ext.popup();
  await setMode(page, 1);
  await page.getByText("DNS Protected").waitFor();
  const status = async () => (await fetch(`${core.url}api/status`)).json();
  assert.equal((await status()).mode, "dns");
  await setMode(page, 0);
  assert.equal((await status()).mode, "off");
  assert.deepEqual(problems, []);
});

test("other buttons keep what is typed but not saved", async () => {
  const ext = await install();
  const { page } = await ext.options();
  await page.getByRole("radio", { name: "Desktop Companion" }).press("ArrowRight");
  await page.locator("#customHost").fill("proxy.example");
  await page.getByRole("switch", { name: "Block Ads" }).click();
  await page.locator("#optShieldAds[aria-checked=true]").waitFor();
  await page.getByRole("radio", { name: "Dark" }).click();
  await page.locator("body.theme-dark").waitFor();
  assert.ok(await page.locator("#customHost").isVisible());
  assert.equal(await page.locator("#customHost").inputValue(), "proxy.example");
});

test("every shield switches on and off", async () => {
  const ext = await install();
  const { page, problems } = await ext.popup();
  const shields = page.getByRole("switch");
  assert.equal(await shields.count(), 4);
  for (let i = 0; i < 4; i++) {
    await shields.nth(i).click();
    await page.getByText(`${i + 1} of 4 active`).waitFor();
  }
  await page.reload();
  await page.getByText("4 of 4 active").waitFor();
  const options = (await ext.options()).page;
  await options.getByRole("button", { name: "Reset Defaults" }).click();
  await options.getByText("Restored default settings").waitFor();
  await page.reload();
  await page.getByText("0 of 4 active").waitFor();
  assert.deepEqual(problems, []);
});

test("random taps never break the popup or the options page", { timeout: 300_000 }, async () => {
  const ext = await install();
  for (const file of ["popup", "options"]) {
    const { page, problems } = await ext[file]();
    // The popup's options button opens a tab in front, and a page behind it is slowed down.
    const closeOthers = (other) => other.close().catch(() => {});
    ext.context.on("page", closeOthers);
    await h.randomTaps(page, { steps: 400, problems });
    await page.reload();
    await page.getByText(/Companion Offline|Companion Connected|Custom Proxy ·/).first().waitFor();
    assert.deepEqual([...problems, ...(await h.layoutProblems(page))], []);
    ext.context.off("page", closeOthers);
    await page.close();
  }
});
