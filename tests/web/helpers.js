"use strict";

const assert = require("node:assert/strict");
const { spawn, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright");
const axeSource = require("axe-core").source;

const ROOT = path.join(__dirname, "..", "..");
const SHOTS = path.join(__dirname, "screenshots");

// No name resolves except this computer, so a test can never reach Cloudflare
// (or anyone else), whatever a random tap switches on.
const OFFLINE_ARGS = ["--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost"];

const tempDirs = [];
function tempDir() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "onevpn-screens-"));
  tempDirs.push(dir);
  return dir;
}
process.on("exit", () => tempDirs.forEach((dir) => fs.rmSync(dir, { recursive: true, force: true })));

let coreBinary;
function buildCore() {
  if (!coreBinary) {
    coreBinary = path.join(tempDir(), process.platform === "win32" ? "onevpn-core.exe" : "onevpn-core");
    const built = spawnSync("go", ["build", "-o", coreBinary, "./cmd/onevpn-core"], {
      cwd: path.join(ROOT, "core", "go"),
      encoding: "utf8"
    });
    assert.equal(built.status, 0, built.stderr);
  }
  return coreBinary;
}

/**
 * Starts the real desktop core with an empty PATH and no engine folder. Without a
 * tunnel engine it cannot register a device with Cloudflare or connect anywhere.
 */
async function startCore() {
  const home = tempDir();
  const child = spawn(
    buildCore(),
    ["--ui", "--no-open", "--control-addr", "127.0.0.1:0", "--proxy-addr", "127.0.0.1:0", "--state-dir", home],
    { env: { HOME: home, PATH: "" }, stdio: ["ignore", "pipe", "inherit"] }
  );
  let output = "";
  const url = await new Promise((resolve, reject) => {
    child.on("exit", (code) => reject(new Error(`onevpn-core stopped (${code}): ${output}`)));
    child.stdout.on("data", (chunk) => {
      output += chunk;
      const match = /Desktop UI:\s+(\S+)/.exec(output);
      if (match) resolve(match[1]);
    });
  });
  assert.match(output, /Engines:\s+none installed/, "the tests must run without a tunnel engine");
  return { url, stop: () => child.kill() };
}

/** Collects script errors and requests that leave this computer. */
function watch(page) {
  const problems = [];
  page.on("pageerror", (err) => problems.push(`script error: ${err.message}`));
  page.on("dialog", (dialog) => {
    problems.push(`unexpected dialog: ${dialog.message()}`);
    dialog.dismiss();
  });
  page.on("request", (req) => {
    const { protocol, hostname } = new URL(req.url());
    if (protocol.startsWith("http") && hostname !== "127.0.0.1") problems.push(`outside request: ${req.url()}`);
  });
  return problems;
}

/** Makes the window as tall as the page: a "full page" screenshot misplaces a fixed background. */
async function withWholePage(page, action) {
  const size = page.viewportSize();
  const height = await page.evaluate(() => document.documentElement.scrollHeight);
  await page.setViewportSize({ width: size.width, height: Math.max(size.height, height) });
  try {
    return await action();
  } finally {
    await page.setViewportSize(size);
  }
}

/** Chromium sometimes can't take a picture on a busy machine, so it gets a second try. */
async function capture(page, options) {
  try {
    return await page.screenshot(options);
  } catch (err) {
    if (!/Unable to capture screenshot/.test(err.message)) throw err;
    await page.waitForTimeout(1000);
    return page.screenshot(options);
  }
}

async function screenshot(page, name) {
  fs.mkdirSync(SHOTS, { recursive: true });
  await withWholePage(page, () => capture(page, { path: path.join(SHOTS, `${name}.png`) }));
}

/** axe-core, WCAG 2.2 A and AA. Contrast has its own check below: axe skips gradients. */
async function axeProblems(page) {
  // evaluate() works where the page's content security policy blocks script tags.
  await page.evaluate(axeSource);
  const violations = await page.evaluate(async () => {
    const result = await window.axe.run(document, {
      runOnly: ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa", "best-practice"],
      rules: { "color-contrast": { enabled: false } }
    });
    return result.violations.map((v) => ({ id: v.id, help: v.help, nodes: v.nodes.map((n) => n.html.slice(0, 160)) }));
  });
  return violations.map((v) => `${v.id}: ${v.help}\n      ${v.nodes.slice(0, 5).join("\n      ")}`);
}

/**
 * Text that is hard to read: measures each text against the pixels really painted
 * behind it, so gradients, blur and translucent cards count. WCAG AA asks 4.5:1,
 * or 3:1 for large text. Inactive controls are exempt.
 */
const contrastProblems = (page) => withWholePage(page, () => measureContrast(page));

async function measureContrast(page) {
  const texts = await page.evaluate(() => {
    const found = [];
    const modal = document.querySelector("dialog:modal");
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    const add = (el, rects, text) => {
      const style = getComputedStyle(el);
      if (style.visibility === "hidden") return;
      const size = parseFloat(style.fontSize);
      const large = size >= 24 || (size >= 18.66 && Number(style.fontWeight) >= 700);
      const color = el instanceof SVGElement ? style.fill : style.color;
      let opacity = 1;
      for (let e = el; e; e = e.parentElement) opacity *= Number(getComputedStyle(e).opacity);
      for (const r of rects) {
        if (r.width < 2 || r.height < 2) continue;
        found.push({ text, color, opacity, need: large ? 3 : 4.5, x: r.x + scrollX, y: r.y + scrollY, w: r.width, h: r.height });
      }
    };
    while (walker.nextNode()) {
      const node = walker.currentNode;
      const el = node.parentElement;
      if (!node.data.trim() || el.closest("script, style, option, [disabled]")) continue;
      if (modal && !modal.contains(el)) continue; // the page behind is dimmed and can't be used
      const range = document.createRange();
      range.selectNodeContents(node);
      add(el, [...range.getClientRects()], node.data.trim().slice(0, 60));
    }
    return found;
  });
  await page.evaluate(() => {
    const sheet = document.createElement("style");
    sheet.id = "hide-text-for-test";
    sheet.textContent = "* { color: transparent !important; transition: none !important; } text { fill: transparent !important; }";
    document.head.append(sheet);
  });
  const png = (await capture(page, { scale: "css" })).toString("base64");
  await page.evaluate(() => document.getElementById("hide-text-for-test").remove());

  const reader = await page.context().newPage();
  try {
    return await reader.evaluate(async ({ png, texts }) => {
      const img = new Image();
      img.src = `data:image/png;base64,${png}`;
      await img.decode();
      const canvas = document.createElement("canvas");
      canvas.width = img.width;
      canvas.height = img.height;
      const ctx = canvas.getContext("2d", { willReadFrequently: true });
      const parse = (color) => {
        const n = color.match(/[\d.]+/g).map(Number);
        return { rgb: n.slice(0, 3), a: n.length > 3 ? n[3] : 1 };
      };
      const lum = (rgb) => {
        const [r, g, b] = rgb.map((v) => {
          const c = v / 255;
          return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
        });
        return 0.2126 * r + 0.7152 * g + 0.0722 * b;
      };
      ctx.drawImage(img, 0, 0);
      const worst = new Map();
      for (const t of texts) {
        const { rgb, a } = parse(t.color);
        const alpha = a * t.opacity;
        const ratios = [];
        const x0 = Math.max(0, Math.round(t.x));
        const y0 = Math.max(0, Math.round(t.y));
        const w = Math.min(img.width - x0, Math.round(t.w));
        const h = Math.min(img.height - y0, Math.round(t.h));
        if (w < 1 || h < 1) continue;
        const px = ctx.getImageData(x0, y0, w, h).data;
        for (let i = 0; i < px.length; i += 4 * 7) {
          const bg = [px[i], px[i + 1], px[i + 2]];
          const fg = rgb.map((v, k) => v * alpha + bg[k] * (1 - alpha));
          const [hi, lo] = [lum(fg), lum(bg)].sort((p, q) => q - p);
          ratios.push((hi + 0.05) / (lo + 0.05));
        }
        ratios.sort((p, q) => p - q);
        const ratio = ratios[Math.floor(ratios.length * 0.1)]; // ignores a stray edge pixel
        if (ratio < t.need - 0.005 && !(worst.get(t.text)?.ratio <= ratio)) worst.set(t.text, { ratio, need: t.need });
      }
      return [...worst].map(([text, { ratio, need }]) => `contrast ${ratio.toFixed(2)}, needs ${need}: "${text}"`);
    }, { png, texts });
  } finally {
    await reader.close();
  }
}

/** Content that is cut off, or that makes the page scroll sideways. */
function layoutProblems(page) {
  return page.evaluate(() => {
    const problems = [];
    const width = document.documentElement.clientWidth;
    if (document.documentElement.scrollWidth > width + 1) {
      problems.push(`the page is ${document.documentElement.scrollWidth}px wide on a ${width}px screen`);
    }
    for (const el of document.querySelectorAll("body *")) {
      if (el.closest("svg, script, style, option")) continue;
      const r = el.getBoundingClientRect();
      if (!r.width || !r.height) continue;
      const name = (el.id || el.textContent || el.tagName).trim().slice(0, 50);
      if (r.right > width + 1 || r.left < -1) problems.push(`off the side of the screen: ${name}`);
      const style = getComputedStyle(el);
      const ownText = [...el.childNodes].some((n) => n.nodeType === 3 && n.data.trim());
      if (ownText && style.overflowX !== "visible" && el.scrollWidth > el.clientWidth + 1) {
        problems.push(`text cut off: ${name}`);
      }
    }
    return problems;
  });
}

/** WCAG 2.2 target size: controls at least 24 by 24 pixels. */
function targetProblems(page) {
  return page.evaluate(() =>
    [...document.querySelectorAll("button, select, input, textarea, summary, [role=button], [role=slider]")]
      .filter((el) => el.checkVisibility())
      .map((el) => ({ el, r: (el.closest("label") || el).getBoundingClientRect() }))
      .filter(({ r }) => r.width && (r.width < 24 || r.height < 24))
      .map(({ el, r }) => `small target ${Math.round(r.width)}x${Math.round(r.height)}: ${el.id || el.textContent}`)
  );
}

/** Tabs through the page: every control must be reachable and show where the focus is. */
async function keyboardProblems(page) {
  const expected = await page.evaluate(() => {
    const controls = [...document.querySelectorAll(
      "button, select, input:not([type=hidden]), textarea, summary, [role=button], [role=slider], [role=radio], .row-clickable"
    )].filter((el) => el.checkVisibility() && !el.disabled);
    controls.forEach((el, i) => { el.dataset.testControl = String(i); });
    document.activeElement?.blur();
    return controls.map((el) => (el.id || el.getAttribute("aria-label") || el.textContent).trim().slice(0, 50));
  });
  const reached = new Set();
  const problems = [];
  for (let i = 0; i < expected.length * 2 + 10; i++) {
    await page.keyboard.press("Tab");
    const at = await page.evaluate(() => {
      const el = document.activeElement;
      if (!el || el === document.body) return null;
      const look = () => {
        const s = getComputedStyle(el);
        return `${s.outlineStyle === "none" ? 0 : s.outlineWidth} ${s.outlineColor} ${s.boxShadow} ${s.borderColor}`;
      };
      const focused = look();
      const visible = getComputedStyle(el).outlineStyle !== "none" && parseFloat(getComputedStyle(el).outlineWidth) > 0;
      let changed = visible;
      if (!visible) {
        el.blur();
        changed = look() !== focused;
        el.focus();
      }
      const own = el.dataset.testControl;
      // A radio group is one Tab stop; arrow keys move inside it.
      const group = el.getAttribute("role") === "radio" ? el.closest("[role=radiogroup]") : null;
      const all = group ? [...group.querySelectorAll("[role=radio]")].map((e) => e.dataset.testControl) : [own];
      return { all, changed, name: (el.id || el.textContent).trim().slice(0, 50) };
    });
    if (!at) continue;
    if (!at.changed && !at.all.every((n) => reached.has(n))) problems.push(`focus is invisible on: ${at.name}`);
    at.all.forEach((n) => reached.add(n));
  }
  expected.forEach((name, i) => {
    if (!reached.has(String(i))) problems.push(`the keyboard cannot reach: ${name}`);
  });
  return problems;
}

/** Repeatable random numbers (mulberry32). */
function random(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** Taps, drags, types and presses keys at random. SEED replays a failed run. */
async function randomTaps(page, { steps, problems, afterStep }) {
  const seed = Number(process.env.SEED) || Math.floor(Math.random() * 2 ** 31);
  console.log(`random taps: SEED=${seed}`);
  const next = random(seed);
  const pick = (list) => list[Math.floor(next() * list.length)];
  const { width, height } = page.viewportSize();
  const words = ["example.org", "10.0.0.0/8", "'; drop <b>", "🙂🙂", "-1", "99999999999", " ", "a".repeat(400)];
  const keys = ["Enter", "Space", "Escape", "Tab", "ArrowRight", "ArrowLeft", "Home", "End", "Backspace"];
  const history = [];
  const point = () => [Math.floor(next() * width), Math.floor(next() * height)];
  for (let i = 0; i < steps; i++) {
    const roll = next();
    let did;
    if (roll < 0.55) {
      // A real control on the screen, wherever it is.
      const n = next();
      const at = await page.evaluate((n) => {
        const all = [...document.querySelectorAll("button, select, input, textarea, summary, [role], .row-clickable")]
          .filter((el) => el.checkVisibility() && el.type !== "file");
        const el = all[Math.floor(n * all.length)];
        if (!el) return null;
        el.scrollIntoView({ block: "center" });
        const r = el.getBoundingClientRect();
        return { x: r.x + r.width / 2, y: r.y + r.height / 2, name: el.id || el.textContent.trim().slice(0, 30) };
      }, n);
      if (at) {
        did = `tap ${at.name}`;
        await page.mouse.click(at.x, at.y);
      }
    } else if (roll < 0.7) {
      const [x, y] = point();
      did = `tap ${x},${y}`;
      await page.mouse.click(x, y);
    } else if (roll < 0.8) {
      const [a, b] = [point(), point()];
      did = `drag ${a} to ${b}`;
      await page.mouse.move(...a);
      await page.mouse.down();
      await page.mouse.move(...b, { steps: 4 });
      await page.mouse.up();
    } else if (roll < 0.9) {
      const word = pick(words);
      did = `type ${word.slice(0, 20)}`;
      await page.keyboard.insertText(word);
    } else {
      const key = pick(keys);
      did = `press ${key}`;
      await page.keyboard.press(key);
    }
    history.push(did);
    const extra = afterStep ? await afterStep() : null;
    if (extra) problems.push(extra);
    assert.deepEqual(problems, [], `SEED=${seed}, step ${i}. Last steps:\n${history.slice(-12).join("\n")}`);
  }
}

module.exports = {
  ROOT, OFFLINE_ARGS, chromium, tempDir, startCore, watch, screenshot,
  axeProblems, contrastProblems, layoutProblems, targetProblems, keyboardProblems, randomTaps
};
