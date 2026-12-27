"use strict";

/* Loads settings exactly as released versions saved them, fires the browser's
 * "extension updated" event, and checks that everything is kept and applied.
 * When a test here fails, migrate the old data in background.js; never edit the
 * saved fixture. Run: node --test extensions/browser/tests/*.test.js
 */

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const EXT_DIR = path.join(__dirname, "..");
const SOURCE = fs.readFileSync(path.join(EXT_DIR, "background.js"), "utf8");
const KEY = "onevpn_ext_state_v1";

// Saved by 1.0.0 and 1.0.1, with every value changed from its default.
const SAVED_BY_1_0_1 = Object.freeze({
  mode: "speed",
  theme: "dark",
  shields: { ads: true, trackers: true, linkCleaner: true, httpsUpgrade: true },
  proxy: {
    source: "custom",
    scheme: "http",
    host: "proxy.example",
    port: 8080,
    bypassLan: false,
    customBypass: ["intranet.example", "10.1.0.0/16"],
    failClosed: true
  },
  companion: { port: 20809, syncEnabled: false }
});

const copy = (value) => JSON.parse(JSON.stringify(value));

async function updateExtension(saved, { firefox = false } = {}) {
  const storage = saved === undefined ? {} : { [KEY]: copy(saved) };
  const calls = { proxy: null, rulesets: null };
  let onInstalled;
  const method = (fn) => (...args) => {
    if (firefox) return Promise.resolve(fn(...args));
    const done = args.pop();
    done(fn(...args));
    return undefined;
  };
  const api = {
    runtime: {
      id: "test",
      onInstalled: { addListener: (fn) => { onInstalled = fn; } },
      onStartup: { addListener() {} },
      onMessage: { addListener() {} }
    },
    storage: {
      local: {
        get: method((key) => (key in storage ? { [key]: copy(storage[key]) } : {})),
        set: method((obj) => { Object.assign(storage, copy(obj)); })
      }
    },
    declarativeNetRequest: {
      updateEnabledRulesets: method((change) => { calls.rulesets = copy(change); }),
      getEnabledRulesets: method(() => [])
    },
    proxy: firefox
      ? { onRequest: { addListener() {} } }
      : {
          settings: {
            set: method((change) => { calls.proxy = copy(change.value); }),
            clear: method(() => { calls.proxy = "cleared"; })
          }
        }
  };
  vm.runInNewContext(SOURCE, {
    [firefox ? "browser" : "chrome"]: api,
    fetch: () => Promise.reject(new Error("offline")),
    AbortController,
    URL,
    setTimeout,
    clearTimeout
  });
  await onInstalled({ reason: "update", previousVersion: "1.0.1" });
  return { state: storage[KEY], calls };
}

for (const firefox of [false, true]) {
  test(`update keeps every setting (${firefox ? "Firefox" : "Chromium"})`, async () => {
    const { state, calls } = await updateExtension(SAVED_BY_1_0_1, { firefox });
    assert.deepEqual(state, SAVED_BY_1_0_1);
    assert.deepEqual(calls.rulesets.enableRulesetIds.sort(), [
      "onevpn_ads",
      "onevpn_https_upgrade",
      "onevpn_link_cleaner",
      "onevpn_trackers"
    ]);
    if (!firefox) {
      assert.deepEqual(calls.proxy.rules.singleProxy, { scheme: "http", host: "proxy.example", port: 8080 });
      assert.ok(calls.proxy.rules.bypassList.includes("intranet.example"));
    }
  });
}

test("a new install starts from safe defaults", async () => {
  const { state, calls } = await updateExtension(undefined);
  assert.equal(state.mode, "off");
  assert.deepEqual(calls.rulesets.enableRulesetIds, []);
});

test("the Firefox add-on id, which owns the saved data, never changes", () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(EXT_DIR, "manifest.json"), "utf8"));
  assert.equal(manifest.browser_specific_settings.gecko.id, "browser-extension@onevpn.app");
});
