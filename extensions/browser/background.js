/* One VPN — Manifest V3 Background Service Worker / Event Page
 * License: MIT
 * Supports Chrome, Edge, Brave (service worker + chrome.proxy.settings)
 * and Firefox (event page + browser.proxy.onRequest).
 */

"use strict";

const api = typeof browser !== "undefined" ? browser : chrome;
const IS_PROMISE_API = typeof browser !== "undefined";
const IS_FIREFOX_PROXY = Boolean(
  api.proxy &&
  api.proxy.onRequest &&
  typeof api.proxy.onRequest.addListener === "function"
);

const COMPANION_PROBE_TTL_MS = 30000;

const STORAGE_KEY = "onevpn_ext_state_v1";

const VALID_MODES = Object.freeze(["off", "dns", "speed", "mask"]);
const VALID_SCHEMES = Object.freeze(["socks5", "http", "https"]);
const VALID_THEMES = Object.freeze(["light", "dark"]);

const SHIELD_RULESETS = Object.freeze({
  ads: "onevpn_ads",
  trackers: "onevpn_trackers",
  linkCleaner: "onevpn_link_cleaner",
  httpsUpgrade: "onevpn_https_upgrade"
});

const MODE_META = Object.freeze({
  off: {
    label: "Off",
    badgeText: "",
    badgeColor: "#8e8e93",
    title: "One VPN — Off"
  },
  dns: {
    label: "DNS Only",
    badgeText: "DNS",
    badgeColor: "#ff9500",
    title: "One VPN — DNS Only"
  },
  speed: {
    label: "Full Speed",
    badgeText: "SPD",
    badgeColor: "#0a74eb",
    title: "One VPN — Full Speed"
  },
  mask: {
    label: "Full Mask",
    badgeText: "MSK",
    badgeColor: "#0a8490",
    title: "One VPN — Full Mask"
  }
});

const LOOPBACK_BYPASS_REQUIRED = Object.freeze([
  "127.0.0.1",
  "[::1]",
  "localhost"
]);

const LAN_BYPASS_DEFAULTS = Object.freeze([
  "<local>",
  "10.0.0.0/8",
  "172.16.0.0/12",
  "192.168.0.0/16",
  "169.254.0.0/16",
  "fe80::/10",
  "fc00::/7"
]);

function createDefaultState() {
  return {
    mode: "off",
    theme: "light",
    shields: {
      ads: false,
      trackers: false,
      linkCleaner: false,
      httpsUpgrade: false
    },
    proxy: {
      source: "companion", // "companion" | "custom"
      scheme: "socks5",    // "socks5" | "http" | "https"
      host: "127.0.0.1",
      port: 10808,
      bypassLan: true,
      customBypass: [],
      failClosed: false
    },
    companion: {
      port: 10809,
      syncEnabled: true
    }
  };
}

// Runtime-only ephemeral state (rehydrated from storage when worker wakes).
let runtimeState = null;
let runtimeCompanion = {
  connected: false,
  checked: false,
  mode: null,
  route: null,
  version: null,
  lastChecked: 0,
  detail: "Not checked"
};
let runtimeProxyActive = false;
let runtimeProxyEndpoint = null;
let inFlightCompanionProbe = null;

// --- Cross-browser callback/Promise wrappers ---

function callApi(target, method, ...args) {
  if (!target || typeof target[method] !== "function") {
    return Promise.reject(new Error(`Unavailable API: ${method}`));
  }
  // Firefox browser.* APIs are strictly Promise-based and reject extra callback arguments.
  if (IS_PROMISE_API) {
    try {
      return Promise.resolve(target[method](...args));
    } catch (err) {
      return Promise.reject(err);
    }
  }
  return new Promise((resolve, reject) => {
    try {
      target[method](...args, (value) => {
        const err = api.runtime && api.runtime.lastError;
        if (err) {
          reject(new Error(err.message || String(err)));
        } else {
          resolve(value);
        }
      });
    } catch (err) {
      reject(err);
    }
  });
}

async function storageGet(key) {
  const data = await callApi(api.storage.local, "get", key);
  return data ? data[key] : undefined;
}

async function storageSet(obj) {
  await callApi(api.storage.local, "set", obj);
}

// --- Validation helpers ---

const HOST_REGEX = /^(?:\[[0-9a-fA-F:]+\]|[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*)$/;
const BYPASS_REGEX = /^(?:<local>|(?:\*\.)?[a-zA-Z0-9.-]{1,253}(?:\/[0-9]{1,2})?|\[[0-9a-fA-F:]+\])$/;

function sanitizePort(value, fallback, min = 1, max = 65535) {
  const n = Number(value);
  if (Number.isInteger(n) && n >= min && n <= max) {
    return n;
  }
  return fallback;
}

function sanitizeHost(value, fallback) {
  if (typeof value !== "string") return fallback;
  const trimmed = value.trim();
  if (!trimmed || trimmed.length > 253 || !HOST_REGEX.test(trimmed)) {
    return fallback;
  }
  return trimmed;
}

function sanitizeBypassList(entries) {
  if (!Array.isArray(entries)) return [];
  const out = [];
  const seen = new Set();
  for (const raw of entries) {
    if (typeof raw !== "string") continue;
    const item = raw.trim();
    if (!item || item.length > 253 || !BYPASS_REGEX.test(item)) continue;
    const key = item.toLowerCase();
    if (!seen.has(key)) {
      seen.add(key);
      out.push(item);
    }
  }
  return out;
}

function normalizeState(raw) {
  const def = createDefaultState();
  if (!raw || typeof raw !== "object") return def;

  const mode = VALID_MODES.includes(raw.mode) ? raw.mode : def.mode;
  const theme = VALID_THEMES.includes(raw.theme) ? raw.theme : def.theme;

  const rawShields = raw.shields && typeof raw.shields === "object" ? raw.shields : {};
  const shields = {
    ads: Boolean(rawShields.ads),
    trackers: Boolean(rawShields.trackers),
    linkCleaner: Boolean(rawShields.linkCleaner),
    httpsUpgrade: Boolean(rawShields.httpsUpgrade)
  };

  const rawProxy = raw.proxy && typeof raw.proxy === "object" ? raw.proxy : {};
  const proxy = {
    source: rawProxy.source === "custom" ? "custom" : "companion",
    scheme: VALID_SCHEMES.includes(rawProxy.scheme) ? rawProxy.scheme : def.proxy.scheme,
    host: sanitizeHost(rawProxy.host, def.proxy.host),
    port: sanitizePort(rawProxy.port, def.proxy.port, 1, 65535),
    bypassLan: rawProxy.bypassLan === undefined ? true : Boolean(rawProxy.bypassLan),
    customBypass: sanitizeBypassList(rawProxy.customBypass),
    failClosed: Boolean(rawProxy.failClosed)
  };

  const rawComp = raw.companion && typeof raw.companion === "object" ? raw.companion : {};
  const companion = {
    port: sanitizePort(rawComp.port, def.companion.port, 1024, 65535),
    syncEnabled: rawComp.syncEnabled === undefined ? true : Boolean(rawComp.syncEnabled)
  };

  return { mode, theme, shields, proxy, companion };
}

async function loadState() {
  if (runtimeState) return runtimeState;
  const stored = await storageGet(STORAGE_KEY);
  runtimeState = normalizeState(stored);
  return runtimeState;
}

async function saveState(state) {
  runtimeState = normalizeState(state);
  await storageSet({ [STORAGE_KEY]: runtimeState });
  return runtimeState;
}

// --- Companion Loopback API (strictly 127.0.0.1 only) ---

function companionUrl(port, path) {
  const safePort = sanitizePort(port, 10809, 1024, 65535);
  return `http://127.0.0.1:${safePort}${path}`;
}

async function fetchLoopbackJson(url, options = {}, timeoutMs = 1500) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const resp = await fetch(url, {
      ...options,
      signal: controller.signal,
      cache: "no-store"
    });
    if (!resp.ok) {
      throw new Error(`HTTP ${resp.status}`);
    }
    const text = await resp.text();
    return text ? JSON.parse(text) : {};
  } finally {
    clearTimeout(timer);
  }
}

function extractCompanionSnapshot(data, port) {
  const safeStr = (val) => (typeof val === "string" && val.length <= 120 ? val : null);
  return {
    connected: true,
    checked: true,
    mode: VALID_MODES.includes(data && data.mode) ? data.mode : null,
    route: safeStr(data && (data.activeRoute || data.route || data.profile)),
    version: safeStr(data && data.version),
    lastChecked: Date.now(),
    detail: `Connected on 127.0.0.1:${port}`
  };
}

async function probeCompanion(state) {
  if (inFlightCompanionProbe) {
    return inFlightCompanionProbe;
  }
  const port = state.companion.port;
  inFlightCompanionProbe = (async () => {
    try {
      const data = await fetchLoopbackJson(companionUrl(port, "/api/status"), { method: "GET" }, 1400);
      runtimeCompanion = extractCompanionSnapshot(data, port);
    } catch (_err) {
      runtimeCompanion = {
        connected: false,
        checked: true,
        mode: null,
        route: null,
        version: null,
        lastChecked: Date.now(),
        detail: `Desktop companion not detected on 127.0.0.1:${port}`
      };
    }
    return runtimeCompanion;
  })();

  try {
    return await inFlightCompanionProbe;
  } finally {
    inFlightCompanionProbe = null;
  }
}

async function pushCompanionMode(state, mode) {
  const port = state.companion.port;
  if (!state.companion.syncEnabled) {
    return probeCompanion(state);
  }
  try {
    const data = await fetchLoopbackJson(
      companionUrl(port, "/api/mode"),
      {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ mode })
      },
      1800
    );
    runtimeCompanion = extractCompanionSnapshot(data, port);
    if (!runtimeCompanion.mode) {
      runtimeCompanion.mode = mode;
    }
  } catch (_err) {
    runtimeCompanion = {
      connected: false,
      checked: true,
      mode: null,
      route: null,
      version: null,
      lastChecked: Date.now(),
      detail: `Desktop companion not detected on 127.0.0.1:${port}`
    };
  }
  return runtimeCompanion;
}

// --- LAN / Bypass Matching (for Firefox proxy.onRequest) ---

function ipv4ToInt(ip) {
  const parts = ip.split(".");
  if (parts.length !== 4) return null;
  let val = 0;
  for (let i = 0; i < 4; i++) {
    if (!/^[0-9]{1,3}$/.test(parts[i])) return null;
    const oct = Number(parts[i]);
    if (oct < 0 || oct > 255) return null;
    val = (val * 256) + oct;
  }
  return val >>> 0;
}

function ipInCidr(ipInt, cidr) {
  const slash = cidr.indexOf("/");
  if (slash === -1) return false;
  const netInt = ipv4ToInt(cidr.slice(0, slash));
  const prefix = Number(cidr.slice(slash + 1));
  if (netInt === null || !Number.isInteger(prefix) || prefix < 0 || prefix > 32) {
    return false;
  }
  if (prefix === 0) return true;
  const mask = (0xffffffff << (32 - prefix)) >>> 0;
  return (ipInt & mask) === (netInt & mask);
}

function isLocalOrPrivateHost(host) {
  const h = host.toLowerCase();
  const bare = h.replace(/^\[|\]$/g, "");
  if (bare === "localhost" || bare === "::1" || (!bare.includes(".") && !bare.includes(":"))) {
    return true;
  }
  if (bare.includes(":")) {
    // IPv6 loopback, link-local (fe80::/10), unique local (fc00::/7), unspecified (::)
    return /^(?:::1?|fe[89ab][0-9a-f]:|f[cd][0-9a-f]{2}:)/i.test(bare);
  }
  if (bare.endsWith(".local") || bare.endsWith(".lan") || bare.endsWith(".home.arpa") || bare.endsWith(".localhost")) {
    return true;
  }
  const ipInt = ipv4ToInt(bare);
  if (ipInt !== null) {
    return (
      ipInCidr(ipInt, "127.0.0.0/8") ||
      ipInCidr(ipInt, "10.0.0.0/8") ||
      ipInCidr(ipInt, "172.16.0.0/12") ||
      ipInCidr(ipInt, "192.168.0.0/16") ||
      ipInCidr(ipInt, "169.254.0.0/16") ||
      ipInt === 0
    );
  }
  return false;
}

function hostMatchesBypass(hostname, bypassList) {
  const h = hostname.toLowerCase();
  const ipInt = ipv4ToInt(h);

  for (const rawRule of bypassList) {
    const rule = rawRule.toLowerCase();
    if (rule === "<local>") {
      if (isLocalOrPrivateHost(h)) return true;
      continue;
    }
    if (rule.includes("/") && ipInt !== null) {
      if (ipInCidr(ipInt, rule)) return true;
      continue;
    }
    if (rule.startsWith("*.")) {
      const suffix = rule.slice(2);
      if (h === suffix || h.endsWith("." + suffix)) return true;
      continue;
    }
    if (rule.startsWith(".")) {
      const suffix = rule.slice(1);
      if (h === suffix || h.endsWith("." + suffix)) return true;
      continue;
    }
    const cleanRule = rule.replace(/^\[|\]$/g, "");
    const cleanHost = h.replace(/^\[|\]$/g, "");
    if (cleanHost === cleanRule || cleanHost.endsWith("." + cleanRule)) {
      return true;
    }
  }
  return false;
}

function isLoopbackHost(host) {
  const bare = host.toLowerCase().replace(/^\[|\]$/g, "");
  if (bare === "localhost" || bare === "::1" || bare.endsWith(".localhost")) {
    return true;
  }
  const ipInt = ipv4ToInt(bare);
  return ipInt !== null && ipInCidr(ipInt, "127.0.0.0/8");
}

function buildEffectiveBypassList(proxy) {
  const combined = [];
  const seen = new Set();
  const base = proxy.bypassLan
    ? [...LOOPBACK_BYPASS_REQUIRED, ...LAN_BYPASS_DEFAULTS]
    : [...LOOPBACK_BYPASS_REQUIRED];
  for (const entry of [...base, ...proxy.customBypass]) {
    const key = entry.toLowerCase();
    if (!seen.has(key)) {
      seen.add(key);
      combined.push(entry);
    }
  }
  return combined;
}

function computeProxyTarget(state) {
  if (state.mode === "off") {
    return { active: false, scheme: null, host: null, port: null, bypassList: [] };
  }

  const bypassList = buildEffectiveBypassList(state.proxy);

  if (state.proxy.source === "custom") {
    // Custom proxy routes Full Speed & Full Mask; DNS Only stays direct
    // unless a desktop companion is used.
    if (state.mode === "dns") {
      return { active: false, scheme: null, host: null, port: null, bypassList };
    }
    return {
      active: true,
      scheme: state.proxy.scheme,
      host: state.proxy.host,
      port: state.proxy.port,
      bypassList
    };
  }

  // Companion proxy mode (127.0.0.1:<port>, default 10808)
  const shouldApply = runtimeCompanion.connected || state.proxy.failClosed;
  if (!shouldApply) {
    return { active: false, scheme: null, host: null, port: null, bypassList };
  }

  return {
    active: true,
    scheme: state.proxy.scheme,
    host: "127.0.0.1",
    port: state.proxy.port,
    bypassList
  };
}

async function applyProxyConfiguration(state) {
  const target = computeProxyTarget(state);
  runtimeProxyActive = target.active;
  runtimeProxyEndpoint = target.active
    ? `${target.scheme}://${target.host}:${target.port}`
    : null;

  // Chromium browsers (Chrome, Edge, Brave): chrome.proxy.settings
  if (!IS_FIREFOX_PROXY && api.proxy && api.proxy.settings) {
    try {
      if (!target.active) {
        await callApi(api.proxy.settings, "clear", { scope: "regular" });
      } else {
        await callApi(api.proxy.settings, "set", {
          scope: "regular",
          value: {
            mode: "fixed_servers",
            rules: {
              singleProxy: {
                scheme: target.scheme,
                host: target.host,
                port: target.port
              },
              bypassList: target.bypassList
            }
          }
        });
      }
    } catch (_err) {
      // Proxy setting may be controlled by another extension or enterprise policy.
      runtimeProxyActive = false;
      runtimeProxyEndpoint = null;
    }
  }
}

// Top-level Firefox proxy.onRequest registration (MV3 event page safe)
if (IS_FIREFOX_PROXY) {
  api.proxy.onRequest.addListener(
    async (details) => {
      let hostname;
      try {
        hostname = new URL(details.url).hostname;
      } catch (_err) {
        return { type: "direct" };
      }
      // Always bypass loopback immediately (prevents proxy loops and deadlocks during companion probes).
      if (isLoopbackHost(hostname)) {
        return { type: "direct" };
      }

      const state = await loadState();
      if (state.mode === "off") {
        return { type: "direct" };
      }

      // After MV3 event-page suspend/wake, lazily re-probe companion (deduplicated) before deciding proxy route.
      if (
        state.proxy.source === "companion" &&
        !state.proxy.failClosed &&
        (!runtimeCompanion.checked || (Date.now() - runtimeCompanion.lastChecked > COMPANION_PROBE_TTL_MS))
      ) {
        await probeCompanion(state);
        const refreshed = computeProxyTarget(state);
        runtimeProxyActive = refreshed.active;
        runtimeProxyEndpoint = refreshed.active
          ? `${refreshed.scheme}://${refreshed.host}:${refreshed.port}`
          : null;
      }

      const target = computeProxyTarget(state);
      if (!target.active) {
        return { type: "direct" };
      }
      if (hostMatchesBypass(hostname, target.bypassList)) {
        return { type: "direct" };
      }
      if (target.scheme === "socks5") {
        return {
          type: "socks",
          host: target.host,
          port: target.port,
          proxyDNS: true
        };
      }
      return {
        type: target.scheme,
        host: target.host,
        port: target.port
      };
    },
    { urls: ["http://*/*", "https://*/*"] }
  );
}

// --- Declarative Net Request (DNR) Shield Rulesets ---

async function applyShieldRulesets(shields) {
  if (!api.declarativeNetRequest || typeof api.declarativeNetRequest.updateEnabledRulesets !== "function") {
    return;
  }
  const enableRulesetIds = [];
  const disableRulesetIds = [];

  for (const [key, rulesetId] of Object.entries(SHIELD_RULESETS)) {
    if (shields[key]) {
      enableRulesetIds.push(rulesetId);
    } else {
      disableRulesetIds.push(rulesetId);
    }
  }

  await callApi(api.declarativeNetRequest, "updateEnabledRulesets", {
    enableRulesetIds,
    disableRulesetIds
  });
}

async function getEnabledRulesetIds() {
  if (!api.declarativeNetRequest || typeof api.declarativeNetRequest.getEnabledRulesets !== "function") {
    return [];
  }
  try {
    const ids = await callApi(api.declarativeNetRequest, "getEnabledRulesets");
    return Array.isArray(ids) ? ids : [];
  } catch (_err) {
    return [];
  }
}

// --- Toolbar Badge ---

async function updateBadge(state) {
  const actionApi = api.action;
  if (!actionApi) return;

  const meta = MODE_META[state.mode] || MODE_META.off;
  try {
    await callApi(actionApi, "setBadgeText", { text: meta.badgeText });
    await callApi(actionApi, "setBadgeBackgroundColor", { color: meta.badgeColor });
    if (typeof actionApi.setBadgeTextColor === "function") {
      await callApi(actionApi, "setBadgeTextColor", { color: "#ffffff" });
    }
    await callApi(actionApi, "setTitle", { title: meta.title });
  } catch (_err) {
    // Ignore minor platform badge API differences.
  }
}

// --- Full State Snapshot for Popup & Options ---

async function buildPublicSnapshot(state) {
  const enabledRulesets = await getEnabledRulesetIds();
  return {
    state,
    enabledRulesets,
    companion: runtimeCompanion,
    proxyStatus: {
      active: runtimeProxyActive,
      endpoint: runtimeProxyEndpoint,
      engine: IS_FIREFOX_PROXY ? "firefox-proxy-onRequest" : "chromium-proxy-settings"
    }
  };
}

async function syncAll(state, { pushMode = false, probe = false } = {}) {
  if (pushMode) {
    await pushCompanionMode(state, state.mode);
  } else if (probe) {
    await probeCompanion(state);
  }
  await applyProxyConfiguration(state);
  await applyShieldRulesets(state.shields);
  await updateBadge(state);
  return buildPublicSnapshot(state);
}

// --- Lifecycle Hooks ---

api.runtime.onInstalled.addListener(async () => {
  const existing = await storageGet(STORAGE_KEY);
  const state = existing ? normalizeState(existing) : createDefaultState();
  await saveState(state);
  await syncAll(state, { probe: true });
});

if (api.runtime.onStartup) {
  api.runtime.onStartup.addListener(async () => {
    const state = await loadState();
    await syncAll(state, { probe: true });
  });
}

// --- Message Handler (strictly restricted to this extension's own pages) ---

// One change at a time: two overlapping ones could leave the browser unprotected
// while the popup shows a protected mode.
let lastChange = Promise.resolve();

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!sender || sender.id !== api.runtime.id) {
    return false;
  }
  if (!message || typeof message.type !== "string") {
    return false;
  }

  const handleAsync = lastChange.then(async () => {
    const state = await loadState();

    switch (message.type) {
      case "GET_STATE": {
        const shouldProbe = Boolean(message.probeCompanion);
        if (shouldProbe) {
          await probeCompanion(state);
          await applyProxyConfiguration(state);
        }
        await updateBadge(state);
        return { ok: true, data: await buildPublicSnapshot(state) };
      }

      case "SET_MODE": {
        if (!VALID_MODES.includes(message.mode)) {
          return { ok: false, error: "Invalid VPN mode." };
        }
        const next = await saveState({ ...state, mode: message.mode });
        const snap = await syncAll(next, { pushMode: true });
        return { ok: true, data: snap };
      }

      case "SET_SHIELD": {
        if (!Object.prototype.hasOwnProperty.call(SHIELD_RULESETS, message.shield)) {
          return { ok: false, error: "Unknown privacy shield." };
        }
        const nextShields = {
          ...state.shields,
          [message.shield]: Boolean(message.enabled)
        };
        const next = await saveState({ ...state, shields: nextShields });
        await applyShieldRulesets(next.shields);
        return { ok: true, data: await buildPublicSnapshot(next) };
      }

      case "SET_THEME": {
        if (!VALID_THEMES.includes(message.theme)) {
          return { ok: false, error: "Invalid theme." };
        }
        const next = await saveState({ ...state, theme: message.theme });
        return { ok: true, data: await buildPublicSnapshot(next) };
      }

      case "SAVE_OPTIONS": {
        const payload = message.options && typeof message.options === "object" ? message.options : {};
        const requestedSource = payload.proxySource === "custom" ? "custom" : "companion";
        if (requestedSource === "custom" && payload.proxyHost !== undefined) {
          const checkedHost = sanitizeHost(payload.proxyHost, "");
          if (!checkedHost) {
            return { ok: false, error: "Invalid proxy host. Use a hostname or IP address without a scheme or path." };
          }
        }
        const nextProxy = {
          source: requestedSource,
          scheme: VALID_SCHEMES.includes(payload.proxyScheme) ? payload.proxyScheme : state.proxy.scheme,
          host: sanitizeHost(payload.proxyHost, state.proxy.host),
          port: sanitizePort(payload.proxyPort, state.proxy.port, 1, 65535),
          bypassLan: payload.bypassLan === undefined ? state.proxy.bypassLan : Boolean(payload.bypassLan),
          customBypass: payload.customBypass !== undefined
            ? sanitizeBypassList(payload.customBypass)
            : state.proxy.customBypass,
          failClosed: payload.failClosed === undefined ? state.proxy.failClosed : Boolean(payload.failClosed)
        };
        const nextCompanion = {
          port: sanitizePort(payload.companionPort, state.companion.port, 1024, 65535),
          syncEnabled: payload.syncEnabled === undefined ? state.companion.syncEnabled : Boolean(payload.syncEnabled)
        };
        const nextTheme = VALID_THEMES.includes(payload.theme) ? payload.theme : state.theme;
        const next = await saveState({
          ...state,
          theme: nextTheme,
          proxy: nextProxy,
          companion: nextCompanion
        });
        const snap = await syncAll(next, { probe: true });
        return { ok: true, data: snap };
      }

      case "CHECK_COMPANION": {
        await probeCompanion(state);
        await applyProxyConfiguration(state);
        return { ok: true, data: await buildPublicSnapshot(state) };
      }

      case "RESET_DEFAULTS": {
        const reset = await saveState(createDefaultState());
        const snap = await syncAll(reset, { pushMode: false, probe: true });
        return { ok: true, data: snap };
      }

      default:
        return { ok: false, error: "Unsupported message type." };
    }
  }).catch((err) => ({
    ok: false,
    error: err && err.message ? err.message : "Operation failed."
  }));
  lastChange = handleAsync;

  if (IS_PROMISE_API) {
    return handleAsync;
  }
  handleAsync.then(sendResponse);
  return true;
});
