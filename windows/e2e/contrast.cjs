// Lesbarkeitsprüfung aller sichtbaren Schaltflächen, Auswahllisten und Eingabefelder: Hell/Dunkel × Akzentfarben, Startseite und alle Einstellungs-Tabs.
// Meldet jede Schaltfläche, deren Schrift zum tatsächlichen Hintergrund ein Kontrastverhältnis unter 3:1 hat.
// Aufruf: npm run build && node e2e/contrast.cjs
const { _electron: electron } = require("playwright");
const fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { defaultSettings } = require("../dist/core/types.js");

const MEASURE = () => {
  const parse = (c) => { const m = c.match(/rgba?\(([^)]+)\)/); if (!m) return [0, 0, 0, 0]; const p = m[1].split(/[ ,/]+/).filter(Boolean).map(Number); return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1]; };
  const over = (top, under) => { const a = top[3]; return [0, 1, 2].map((i) => top[i] * a + under[i] * (1 - a)).concat(1); };
  const lum = (c) => { const f = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }; return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]); };
  const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
  const bgOf = (el) => {
    const chain = []; for (let e = el; e; e = e.parentElement) chain.unshift(e);
    let bg = parse(getComputedStyle(document.documentElement).backgroundColor); if (bg[3] === 0) bg = parse(getComputedStyle(document.body).backgroundColor); if (bg[3] === 0) bg = [255, 255, 255, 1];
    for (const e of chain) { const s = getComputedStyle(e); const c = parse(s.backgroundColor); if (c[3] > 0) bg = over(c, bg); }
    return bg;
  };
  const out = [];
  for (const el of document.querySelectorAll("button, .btn, [role=button], .chip, a, select, input:not([type=checkbox]):not([type=radio]):not([type=range]), textarea")) {
    const r = el.getBoundingClientRect(); if (r.width < 4 || r.height < 4) continue;
    const s = getComputedStyle(el); if (s.visibility === "hidden" || s.display === "none" || Number(s.opacity) === 0) continue;
    const text = (el.tagName === "SELECT" ? el.selectedOptions[0]?.text : el.tagName === "INPUT" || el.tagName === "TEXTAREA" ? (el.value || el.placeholder || el.type) : el.innerText || "").trim(); if (!text) continue;
    const disabled = el.disabled || el.getAttribute("aria-disabled") === "true";
    const bg = bgOf(el), fg = over(parse(s.color), bg);
    const cr = ratio(fg, bg);
    if (cr < (disabled ? 1.6 : 3)) out.push({ text: text.slice(0, 40), ratio: Math.round(cr * 100) / 100, fg: s.color, bg: `rgb(${bg.slice(0, 3).map(Math.round).join(",")})`, cls: el.className });
  }
  return out;
};

(async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-contrast-"));
  const data = path.join(tmp, "data"); fs.mkdirSync(data, { recursive: true });
  fs.writeFileSync(path.join(data, "settings.json"), JSON.stringify({ ...defaultSettings(), reduceMotion: true, localAI: { ...defaultSettings().localAI, provider: "ollama", schedule: { ...defaultSettings().localAI.schedule, enabled: true, onlyInWindow: true } } }));
  const app = await electron.launch({ executablePath: require(path.join(__dirname, "..", "node_modules", "electron")), args: ["--no-sandbox", path.join(__dirname, "..")], env: { ...process.env, UNISHEETS_DATA_DIR: data } });
  const win = await app.firstWindow();
  await win.setViewportSize({ width: 1280, height: 900 });
  await win.waitForSelector(".bubble");
  const settingsID = await win.evaluate(async () => Object.values((await window.unisheets.call("getState")).graph.nodes).find((n) => n.kind === "settings").id);
  const problems = [];
  const tabs = ["general", "appearance", "ai", "data", "privacy"];
  const combos = [];
  for (const appearance of ["light", "dark"]) {
    for (const accent of ["monochrome", "graphite", "blue", "orange"]) combos.push({ appearance, accent, contrast: "standard" });
    for (const contrast of ["soft", "high"]) combos.push({ appearance, accent: "monochrome", contrast });
  }
  for (const { appearance, accent, contrast } of combos) {
    await win.evaluate((p) => window.unisheets.call("updateSettings", p), { appearance, accent, contrast });
    await win.waitForSelector(".bubble", { timeout: 10000 });
    await win.waitForTimeout(400);
    const where = `${appearance}/${accent}/${contrast}`;
    if (!(await win.locator(".settings-tabs").count())) for (const p of await win.evaluate(MEASURE)) problems.push({ where, screen: "start", ...p });
    await win.locator(".bubble", { hasText: "Einstellungen" }).first().click({ force: true });
    await win.waitForSelector(".settings-tabs", { timeout: 10000 }).catch(async (e) => { await win.screenshot({ path: path.join(tmp, "fail.png") }); console.log("fail.png in", tmp); throw e; });
    for (const tab of tabs) {
      await win.evaluate((t) => window.unisheets.call("updateSettings", { settingsTab: t }), tab);
      await win.waitForTimeout(250);
      for (const p of await win.evaluate(MEASURE)) problems.push({ where, screen: tab, ...p });
    }
    await win.keyboard.press("Alt+ArrowLeft");
    await win.waitForSelector(".settings-tabs", { state: "detached", timeout: 10000 });
  }
  const shot = path.join(tmp, "dark-ai.png");
  await win.evaluate((p) => window.unisheets.call("updateSettings", p), { appearance: "dark", accent: "monochrome", settingsTab: "ai" });
  await win.locator(".bubble", { hasText: "Einstellungen" }).first().click({ force: true });
  await win.waitForSelector(".settings-tabs"); await win.waitForTimeout(400); await win.screenshot({ path: shot, fullPage: true });
  for (const appearance of ["dark", "light"]) {
    await win.evaluate((p) => window.unisheets.call("updateSettings", p), { appearance });
    for (const [i, h] of ["Auswertung", "Geplanter Durchlauf"].entries()) {
      const card = win.locator(".group", { has: win.getByRole("heading", { name: h, exact: true }) });
      await card.scrollIntoViewIfNeeded(); await win.waitForTimeout(200);
      await card.screenshot({ path: path.join(tmp, `${appearance}-card-${i + 1}.png`) });
    }
  }
  const seen = new Set(), uniq = problems.filter((p) => { const k = `${p.where}|${p.screen}|${p.text}`; return !seen.has(k) && seen.add(k); });
  console.log(uniq.length ? "Schlecht lesbar:\n" + uniq.map((p) => `  [${p.where} ${p.screen}] „${p.text}“ ${p.ratio}:1 (${p.fg} auf ${p.bg}, .${p.cls})`).join("\n") : "Alle Schaltflächen lesbar (≥ 3:1).");
  console.log("Bildschirmfotos:", tmp);
  await app.close();
  if (uniq.length) process.exitCode = 1;
})().catch((e) => { console.error(e); process.exit(1); });
