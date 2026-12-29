/* One VPN Browser Extension — Popup Controller
 * License: MIT · Zero innerHTML / eval · Strict CSP compliant
 */

"use strict";

const api = typeof browser !== "undefined" ? browser : chrome;
const IS_PROMISE_API = typeof browser !== "undefined";

const MODES = ["off", "dns", "speed", "mask"];
const MODE_LABELS = {
  off: "Off",
  dns: "DNS Only",
  speed: "Full Speed",
  mask: "Full Mask"
};

const MODE_HINTS = {
  off: "Off · Normal browser network traffic",
  dns: "DNS Only · Companion encrypted DNS routing",
  speed: "Full Speed · Fastest direct proxy route",
  mask: "Full Mask · Obfuscated route via companion"
};

const SHIELD_ELEMENTS = [
  ["ads", "shieldAds"],
  ["trackers", "shieldTrackers"],
  ["linkCleaner", "shieldLinkCleaner"],
  ["httpsUpgrade", "shieldHttpsUpgrade"]
];

let snapshot = null;
let wantedIndex = null; // the mode asked for while the answer is on its way

function currentIndex() {
  if (wantedIndex !== null) return wantedIndex;
  return snapshot ? Math.max(0, MODES.indexOf(snapshot.state.mode)) : 0;
}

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

function getTrackGeometry() {
  const track = document.getElementById("masterTrack");
  const w = track && track.clientWidth ? track.clientWidth : 336;
  const inner = Math.max(0, w - 10);
  const seg = inner / 4;
  return { seg, maxX: seg * 3 };
}

function positionThumb(modeIndex, customX = null) {
  const thumb = document.getElementById("masterThumb");
  if (!thumb) return;
  const { seg, maxX } = getTrackGeometry();
  const targetX = customX !== null
    ? Math.max(0, Math.min(maxX, customX))
    : seg * modeIndex;
  thumb.style.transform = `translateX(${targetX}px)`;
}

function render(snap) {
  snapshot = snap;
  const { state, companion, proxyStatus } = snap;
  const mode = MODES.includes(state.mode) ? state.mode : "off";
  const idx = MODES.indexOf(mode);
  const isDark = state.theme === "dark";

  // Body theme & atmospheric background mode
  document.body.classList.toggle("theme-dark", isDark);
  document.body.classList.toggle("theme-light", !isDark);
  for (const m of MODES) {
    document.body.classList.toggle(`mode-${m}`, m === mode);
  }

  // Theme button icon
  document.getElementById("themeSunIcon").classList.toggle("hidden", isDark);
  document.getElementById("themeMoonIcon").classList.toggle("hidden", !isDark);

  // Header badge
  document.getElementById("modeBadge").textContent = MODE_LABELS[mode];

  // Master switch ARIA, labels & thumb styling
  const track = document.getElementById("masterTrack");
  track.setAttribute("aria-valuenow", String(idx));
  track.setAttribute("aria-valuetext", MODE_LABELS[mode]);

  const thumb = document.getElementById("masterThumb");
  thumb.classList.remove("thumb-dns", "thumb-speed", "thumb-mask");
  if (mode !== "off") {
    thumb.classList.add(`thumb-${mode}`);
  }
  positionThumb(idx);

  for (let i = 0; i < MODES.length; i++) {
    const stopEl = document.getElementById(`stop${i}`);
    stopEl.classList.remove("active-off", "active-light");
    stopEl.classList.toggle("on-dns", mode === "dns");
    if (i === idx) {
      stopEl.classList.add(i === 0 ? "active-off" : "active-light");
    }
  }
  document.getElementById("stopHintText").textContent = MODE_HINTS[mode];

  // Midpoint shield + route arc colors across all 4 modes
  const arcColor =
    mode === "dns" ? "var(--arc-dns)" :
    mode === "speed" ? "var(--arc-speed)" :
    mode === "mask" ? "var(--arc-active)" :
    "var(--arc-muted)";

  const active = mode !== "off";
  const routingActive = Boolean(proxyStatus && proxyStatus.active);
  const effectiveConnected = active && (routingActive || (companion && companion.connected));

  const arcFlow = document.getElementById("routeArcFlow");
  arcFlow.classList.toggle("hidden", !active);
  arcFlow.classList.toggle("arc-animated", active);
  arcFlow.setAttribute("stroke", arcColor);

  const relayDot = document.getElementById("relayDot");
  const relayPulse = document.getElementById("relayPulse");
  relayDot.setAttribute("fill", arcColor);
  relayPulse.classList.toggle("hidden", !active);
  relayPulse.setAttribute("fill", arcColor);

  const relayLabel = document.getElementById("relayLabel");
  if (mode === "off") {
    relayLabel.textContent = "Direct";
  } else if (state.proxy.source === "custom") {
    relayLabel.textContent = mode === "dns" ? "Direct" : "Proxy";
  } else {
    relayLabel.textContent = mode === "dns" ? "DNS" : mode === "speed" ? "Edge" : "Relay";
  }

  // Midpoint shield icon: gray (Off), amber (DNS), blue (Speed), teal (Mask)
  document.getElementById("arcMidNode").setAttribute("opacity", active ? "1" : "0.6");
  document.getElementById("arcMidRing").setAttribute("stroke", arcColor);
  document.getElementById("arcMidRing").setAttribute("stroke-opacity", active ? "0.75" : "1");

  const midShield = document.getElementById("arcMidShield");
  midShield.setAttribute("stroke", active ? arcColor : "currentColor");
  midShield.setAttribute("stroke-opacity", active ? "1" : "0.65");
  midShield.setAttribute("fill", active ? arcColor : "none");
  midShield.setAttribute("fill-opacity", effectiveConnected ? "1" : (active ? "0.22" : "0"));
  document.getElementById("arcMidCheck").classList.toggle("hidden", !effectiveConnected);

  // Hero status text & LED
  const statusLed = document.getElementById("statusLed");
  const heroTitle = document.getElementById("heroTitle");
  const heroSubtitle = document.getElementById("heroSubtitle");

  if (mode === "off") {
    statusLed.style.backgroundColor = "var(--label-3)";
    heroTitle.textContent = "Standby";
    heroSubtitle.textContent = "Slide or tap across 4 modes below";
  } else if (state.proxy.source === "custom") {
    statusLed.style.backgroundColor = mode === "dns" ? "var(--amber)" : mode === "speed" ? "var(--blue)" : "var(--teal)";
    heroTitle.textContent = MODE_LABELS[mode];
    heroSubtitle.textContent = mode === "dns"
      ? "DNS Only requires desktop companion"
      : `Routing via ${state.proxy.scheme}://${state.proxy.host}:${state.proxy.port}`;
  } else if (companion && companion.connected) {
    statusLed.style.backgroundColor = mode === "dns" ? "var(--amber)" : mode === "speed" ? "var(--blue)" : "var(--green)";
    heroTitle.textContent = mode === "dns" ? "DNS Protected" : MODE_LABELS[mode];
    const routeSuffix = companion.route ? ` · ${companion.route}` : "";
    heroSubtitle.textContent = `Desktop companion active${routeSuffix}`;
  } else {
    statusLed.style.backgroundColor = "var(--amber)";
    heroTitle.textContent = `${MODE_LABELS[mode]} · Waiting`;
    heroSubtitle.textContent = state.proxy.failClosed
      ? "Fail-closed active · Start One VPN desktop"
      : "Start One VPN desktop or set custom proxy";
  }

  // Companion indicator bar
  const compDot = document.getElementById("companionDot");
  const compText = document.getElementById("companionText");
  compDot.classList.remove("dot-muted", "dot-ok", "dot-warn");

  if (state.proxy.source === "custom") {
    compDot.classList.add(routingActive ? "dot-ok" : "dot-muted");
    compText.textContent = `Custom Proxy · ${state.proxy.host}:${state.proxy.port}`;
  } else if (companion && companion.connected) {
    compDot.classList.add("dot-ok");
    compText.textContent = `Companion Connected · 127.0.0.1:${state.proxy.port}`;
  } else {
    compDot.classList.add(active ? "dot-warn" : "dot-muted");
    compText.textContent = `Companion Offline · 127.0.0.1:${state.companion.port}`;
  }

  // Optional Privacy Shields
  let activeCount = 0;
  for (const [key, elemId] of SHIELD_ELEMENTS) {
    const on = Boolean(state.shields && state.shields[key]);
    if (on) activeCount += 1;
    const btn = document.getElementById(elemId);
    btn.classList.toggle("on", on);
    btn.setAttribute("aria-checked", on ? "true" : "false");
  }
  document.getElementById("shieldsActiveCount").textContent = `${activeCount} of 4 active`;
}

async function selectMode(modeIndex) {
  const clamped = Math.max(0, Math.min(MODES.length - 1, modeIndex));
  const mode = MODES[clamped];
  wantedIndex = clamped;
  positionThumb(clamped);
  try {
    const resp = await sendMessage({ type: "SET_MODE", mode });
    // Skip an answer that a newer choice has already replaced.
    if (resp && resp.ok && resp.data && wantedIndex === clamped) render(resp.data);
  } finally {
    if (wantedIndex === clamped) wantedIndex = null;
  }
}

function wireMasterSwitch() {
  const track = document.getElementById("masterTrack");
  const thumb = document.getElementById("masterThumb");
  let startX = 0;
  let baseOffset = 0;
  let dragged = false;
  let pointerDown = false;

  track.addEventListener("pointerdown", (e) => {
    pointerDown = true;
    dragged = false;
    startX = e.clientX;
    const currentIdx = currentIndex();
    const { seg } = getTrackGeometry();
    baseOffset = seg * currentIdx;
    thumb.classList.add("dragging");
    track.setPointerCapture(e.pointerId);
  });

  track.addEventListener("pointermove", (e) => {
    if (!pointerDown) return;
    const dx = e.clientX - startX;
    if (Math.abs(dx) > 6) dragged = true;
    const currentIdx = currentIndex();
    positionThumb(currentIdx, baseOffset + dx);
  });

  const finishDrag = (e) => {
    if (!pointerDown) return;
    pointerDown = false;
    thumb.classList.remove("dragging");
    const rect = track.getBoundingClientRect();
    const { seg, maxX } = getTrackGeometry();
    let targetIdx;
    if (!dragged) {
      const relX = e.clientX - rect.left - 5;
      targetIdx = Math.max(0, Math.min(3, Math.floor(relX / seg)));
    } else {
      const finalX = Math.max(0, Math.min(maxX, baseOffset + (e.clientX - startX)));
      targetIdx = Math.max(0, Math.min(3, Math.round(finalX / seg)));
    }
    selectMode(targetIdx);
  };

  track.addEventListener("pointerup", finishDrag);
  // The browser took the gesture away, so nothing was chosen.
  track.addEventListener("pointercancel", () => {
    pointerDown = false;
    thumb.classList.remove("dragging");
    positionThumb(currentIndex());
  });

  track.addEventListener("keydown", (e) => {
    const currentIdx = currentIndex();
    if (e.key === "ArrowRight" || e.key === "ArrowUp") {
      e.preventDefault();
      selectMode(currentIdx + 1);
    } else if (e.key === "ArrowLeft" || e.key === "ArrowDown") {
      e.preventDefault();
      selectMode(currentIdx - 1);
    } else if (e.key === "Home") {
      e.preventDefault();
      selectMode(0);
    } else if (e.key === "End") {
      e.preventDefault();
      selectMode(3);
    }
  });
}

function wireControls() {
  wireMasterSwitch();

  document.getElementById("themeToggleBtn").addEventListener("click", async () => {
    const nextTheme = snapshot && snapshot.state.theme === "dark" ? "light" : "dark";
    const resp = await sendMessage({ type: "SET_THEME", theme: nextTheme });
    if (resp && resp.ok && resp.data) render(resp.data);
  });

  document.getElementById("openOptionsBtn").addEventListener("click", () => {
    if (api.runtime && typeof api.runtime.openOptionsPage === "function") {
      api.runtime.openOptionsPage();
    }
  });

  document.getElementById("recheckCompanionBtn").addEventListener("click", async () => {
    document.getElementById("companionText").textContent = "Checking desktop companion…";
    const resp = await sendMessage({ type: "CHECK_COMPANION" });
    if (resp && resp.ok && resp.data) render(resp.data);
  });

  for (const [shieldKey, elemId] of SHIELD_ELEMENTS) {
    document.getElementById(elemId).addEventListener("click", async () => {
      const current = Boolean(snapshot && snapshot.state.shields && snapshot.state.shields[shieldKey]);
      const resp = await sendMessage({
        type: "SET_SHIELD",
        shield: shieldKey,
        enabled: !current
      });
      if (resp && resp.ok && resp.data) render(resp.data);
    });
  }
}

async function init() {
  wireControls();
  const resp = await sendMessage({ type: "GET_STATE", probeCompanion: true });
  if (resp && resp.ok && resp.data) {
    render(resp.data);
  }
}

document.addEventListener("DOMContentLoaded", init);
