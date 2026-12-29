/* One VPN Browser Extension — Options Page Controller
 * License: MIT · Zero innerHTML / eval · Strict CSP compliant
 */

"use strict";

const api = typeof browser !== "undefined" ? browser : chrome;
const IS_PROMISE_API = typeof browser !== "undefined";

const SHIELD_CONTROLS = [
  ["ads", "optShieldAds"],
  ["trackers", "optShieldTrackers"],
  ["linkCleaner", "optShieldLinkCleaner"],
  ["httpsUpgrade", "optShieldHttpsUpgrade"]
];

let currentSnapshot = null;
let draftSource = "companion";
let draftSyncEnabled = true;
let draftBypassLan = true;
let draftFailClosed = false;

function sendMessage(msg) {
  if (IS_PROMISE_API) {
    try {
      return Promise.resolve(api.runtime.sendMessage(msg));
    } catch (err) {
      return Promise.reject(err);
    }
  }
  return new Promise((resolve, reject) => {
    try {
      api.runtime.sendMessage(msg, (resp) => {
        const err = api.runtime && api.runtime.lastError;
        if (err) {
          reject(new Error(err.message || String(err)));
        } else {
          resolve(resp);
        }
      });
    } catch (err) {
      reject(err);
    }
  });
}

function setSwitchState(id, on) {
  const el = document.getElementById(id);
  if (!el) return;
  el.classList.toggle("on", Boolean(on));
  el.setAttribute("aria-checked", on ? "true" : "false");
}

function setFeedback(text, isError = false) {
  const el = document.getElementById("saveFeedback");
  el.textContent = text;
  el.classList.toggle("error", isError);
}

// The chosen option is the group's Tab stop; the arrow keys choose the other one.
function setChoice(id, chosen) {
  const el = document.getElementById(id);
  el.classList.toggle("active", chosen);
  el.setAttribute("aria-checked", chosen ? "true" : "false");
  el.tabIndex = chosen ? 0 : -1;
}

function wireChoiceKeys() {
  for (const group of document.querySelectorAll("[role=radiogroup]")) {
    group.addEventListener("keydown", (e) => {
      if (!["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown"].includes(e.key)) return;
      e.preventDefault();
      const other = [...group.querySelectorAll("[role=radio]")].find((el) => el !== document.activeElement);
      other.focus();
      other.click();
    });
  }
}

function renderSourcePanels() {
  const isCustom = draftSource === "custom";
  setChoice("sourceCompanionBtn", !isCustom);
  setChoice("sourceCustomBtn", isCustom);
  document.getElementById("companionFields").classList.toggle("hidden", isCustom);
  document.getElementById("customFields").classList.toggle("hidden", !isCustom);
}

// Only loading, saving and resetting fill in the form: anything else must keep
// what the user typed but has not saved yet.
function renderForm(snap) {
  const { state } = snap;
  draftSource = state.proxy.source === "custom" ? "custom" : "companion";
  draftSyncEnabled = Boolean(state.companion.syncEnabled);
  draftBypassLan = Boolean(state.proxy.bypassLan);
  draftFailClosed = Boolean(state.proxy.failClosed);
  renderSourcePanels();

  document.getElementById("companionScheme").value = state.proxy.scheme;
  document.getElementById("companionProxyPort").value = String(state.proxy.port);
  document.getElementById("companionControlPort").value = String(state.companion.port);

  document.getElementById("customScheme").value = state.proxy.scheme;
  document.getElementById("customHost").value = state.proxy.host;
  document.getElementById("customPort").value = String(state.proxy.port);

  setSwitchState("syncCompanionSwitch", draftSyncEnabled);
  setSwitchState("failClosedSwitch", draftFailClosed);
  setSwitchState("bypassLanSwitch", draftBypassLan);

  document.getElementById("customBypassInput").value = (state.proxy.customBypass || []).join("\n");
}

function render(snap) {
  currentSnapshot = snap;
  const { state, companion } = snap;
  const isDark = state.theme === "dark";

  document.body.classList.toggle("theme-dark", isDark);
  document.body.classList.toggle("theme-light", !isDark);
  setChoice("themeLightBtn", !isDark);
  setChoice("themeDarkBtn", isDark);

  // Companion connection indicator
  const dot = document.getElementById("optCompanionDot");
  const statusEl = document.getElementById("optCompanionStatus");
  const detailEl = document.getElementById("companionDetailText");
  dot.classList.remove("dot-muted", "dot-ok", "dot-warn");

  if (companion && companion.connected) {
    dot.classList.add("dot-ok");
    statusEl.textContent = `Companion Connected (127.0.0.1:${state.companion.port})`;
    const ver = companion.version ? ` · v${companion.version}` : "";
    detailEl.textContent = `Active loopback API on 127.0.0.1:${state.companion.port}${ver}`;
  } else {
    dot.classList.add("dot-warn");
    statusEl.textContent = `Companion Offline (127.0.0.1:${state.companion.port})`;
    detailEl.textContent = "Not detected on 127.0.0.1 — launch One VPN desktop or select Custom Proxy.";
  }

  for (const [shieldKey, elemId] of SHIELD_CONTROLS) {
    setSwitchState(elemId, Boolean(state.shields && state.shields[shieldKey]));
  }
}

function wireEvents() {
  wireChoiceKeys();

  document.getElementById("themeLightBtn").addEventListener("click", async () => {
    const resp = await sendMessage({ type: "SET_THEME", theme: "light" });
    if (resp && resp.ok && resp.data) render(resp.data);
  });

  document.getElementById("themeDarkBtn").addEventListener("click", async () => {
    const resp = await sendMessage({ type: "SET_THEME", theme: "dark" });
    if (resp && resp.ok && resp.data) render(resp.data);
  });

  document.getElementById("sourceCompanionBtn").addEventListener("click", () => {
    draftSource = "companion";
    renderSourcePanels();
  });

  document.getElementById("sourceCustomBtn").addEventListener("click", () => {
    draftSource = "custom";
    renderSourcePanels();
  });

  document.getElementById("syncCompanionSwitch").addEventListener("click", () => {
    draftSyncEnabled = !draftSyncEnabled;
    setSwitchState("syncCompanionSwitch", draftSyncEnabled);
  });

  document.getElementById("failClosedSwitch").addEventListener("click", () => {
    draftFailClosed = !draftFailClosed;
    setSwitchState("failClosedSwitch", draftFailClosed);
  });

  document.getElementById("bypassLanSwitch").addEventListener("click", () => {
    draftBypassLan = !draftBypassLan;
    setSwitchState("bypassLanSwitch", draftBypassLan);
  });

  document.getElementById("testCompanionBtn").addEventListener("click", async () => {
    document.getElementById("optCompanionStatus").textContent = "Checking…";
    const resp = await sendMessage({ type: "CHECK_COMPANION" });
    if (resp && resp.ok && resp.data) {
      render(resp.data);
      setFeedback(
        resp.data.companion && resp.data.companion.connected
          ? "Desktop companion responded on 127.0.0.1."
          : "Desktop companion did not respond on loopback.",
        !(resp.data.companion && resp.data.companion.connected)
      );
    }
  });

  document.getElementById("optionsForm").addEventListener("submit", async (e) => {
    e.preventDefault();
    const isCustom = draftSource === "custom";
    const proxyScheme = isCustom
      ? document.getElementById("customScheme").value
      : document.getElementById("companionScheme").value;
    const proxyHost = isCustom
      ? document.getElementById("customHost").value.trim()
      : "127.0.0.1";
    const proxyPort = Number(
      isCustom
        ? document.getElementById("customPort").value
        : document.getElementById("companionProxyPort").value
    );
    const companionPort = Number(document.getElementById("companionControlPort").value);

    const HOST_REGEX = /^(?:\[[0-9a-fA-F:]+\]|[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*)$/;
    if (!proxyHost || proxyHost.length > 253 || !HOST_REGEX.test(proxyHost)) {
      setFeedback("Enter a valid proxy hostname or IP address (no scheme or path).", true);
      return;
    }
    if (!Number.isInteger(proxyPort) || proxyPort < 1 || proxyPort > 65535) {
      setFeedback("Proxy port must be an integer between 1 and 65535.", true);
      return;
    }
    if (!Number.isInteger(companionPort) || companionPort < 1024 || companionPort > 65535) {
      setFeedback("Companion control port must be between 1024 and 65535.", true);
      return;
    }

    const customBypass = document
      .getElementById("customBypassInput")
      .value
      .split(/\r?\n/)
      .map((line) => line.trim())
      .filter(Boolean);

    const resp = await sendMessage({
      type: "SAVE_OPTIONS",
      options: {
        proxySource: draftSource,
        proxyScheme,
        proxyHost,
        proxyPort,
        companionPort,
        syncEnabled: draftSyncEnabled,
        bypassLan: draftBypassLan,
        customBypass,
        failClosed: draftFailClosed,
        theme: currentSnapshot ? currentSnapshot.state.theme : "light"
      }
    });

    if (resp && resp.ok && resp.data) {
      render(resp.data);
      renderForm(resp.data);
      setFeedback("Settings saved.");
    } else {
      setFeedback((resp && resp.error) || "Could not save settings.", true);
    }
  });

  document.getElementById("resetDefaultsBtn").addEventListener("click", async () => {
    const resp = await sendMessage({ type: "RESET_DEFAULTS" });
    if (resp && resp.ok && resp.data) {
      render(resp.data);
      renderForm(resp.data);
      setFeedback("Restored default settings (all shields off).");
    }
  });

  for (const [shieldKey, elemId] of SHIELD_CONTROLS) {
    document.getElementById(elemId).addEventListener("click", async () => {
      const current = Boolean(
        currentSnapshot && currentSnapshot.state.shields && currentSnapshot.state.shields[shieldKey]
      );
      const resp = await sendMessage({
        type: "SET_SHIELD",
        shield: shieldKey,
        enabled: !current
      });
      if (resp && resp.ok && resp.data) {
        render(resp.data);
      }
    });
  }
}

async function init() {
  wireEvents();
  const resp = await sendMessage({ type: "GET_STATE", probeCompanion: true });
  if (resp && resp.ok && resp.data) {
    render(resp.data);
    renderForm(resp.data);
  }
}

document.addEventListener("DOMContentLoaded", init);
