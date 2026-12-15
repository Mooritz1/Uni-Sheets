// Probelauf „Feinabstimmung“, „Bestes Modell finden“ und Modell-Einschätzung im Tab „Lokale KI“.
// Braucht ein laufendes Ollama mit mindestens einem Modell. Aufruf: npm run build && node e2e/localai-models.cjs
// BENCH=1 startet zusätzlich den Vergleich über die Oberfläche (dauert je Modell etwa eine Minute).
const { _electron: electron } = require("playwright");
const fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { defaultSettings } = require("../dist/core/types.js");

(async () => {
  const model = process.env.UNISHEETS_AI_MODEL || "qwen3.5:4b";
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-ai-models-"));
  const data = path.join(tmp, "data"), shots = process.env.SHOTS || path.join(tmp, "shots");
  fs.mkdirSync(shots, { recursive: true }); fs.mkdirSync(data, { recursive: true });
  const settings = { ...defaultSettings(), settingsTab: "ai", localAI: { ...defaultSettings().localAI, provider: "ollama", model, keepAliveMinutes: 1 } };
  fs.writeFileSync(path.join(data, "settings.json"), JSON.stringify(settings));
  const app = await electron.launch({ executablePath: require(path.join(__dirname, "..", "node_modules", "electron")), args: ["--no-sandbox", path.join(__dirname, "..")], env: { ...process.env, UNISHEETS_DATA_DIR: data } });
  const win = await app.firstWindow();
  const errors = [];
  win.on("pageerror", (e) => errors.push(String(e)));
  win.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });
  await win.setViewportSize({ width: 1280, height: 900 });
  await win.waitForSelector(".bubble");
  const settingsID = await win.evaluate(async () => Object.values((await window.unisheets.call("getState")).graph.nodes).find((n) => n.kind === "settings").id);
  await win.locator(".bubble", { hasText: "Einstellungen" }).first().click().catch(async () => { await win.evaluate((id) => window.unisheets.call("updateSettings", { lastOpenedNodeID: id }), settingsID); });
  await win.waitForSelector(".settings-tabs", { timeout: 10000 });
  await win.waitForSelector(".ai-status .dot.ok", { timeout: 30000 });
  await win.getByText("Feinabstimmung", { exact: true }).waitFor();
  await win.getByText(/Gut geeignet|Eingeschränkt|Nicht nutzbar/).first().waitFor({ timeout: 30000 });
  await win.screenshot({ path: path.join(shots, "models-1.png"), fullPage: true });
  // Eigene Werte: Regler erscheinen, Auswahl wird gespeichert
  await win.locator(".seg button", { hasText: "Eigene" }).click();
  await win.getByText("Auflösung der Seitenbilder").waitFor();
  const saved = await win.evaluate(async () => (await window.unisheets.call("getState")).settings.localAI);
  console.log("Feinabstimmung:", saved.preset, saved.contextTokens, saved.imageMaxSide, saved.imagesPerCall, saved.thinking);
  if (saved.preset !== "custom") throw new Error("Voreinstellung nicht gespeichert");
  await win.locator(".seg button", { hasText: "Ausgewogen" }).click();
  await win.getByText("Ollama-Einstellungen").waitFor();
  for (const [i, h] of ["Feinabstimmung", "Bestes Modell finden", "Modelle verwalten", "Ollama-Einstellungen"].entries()) {
    const card = win.locator(".group", { has: win.getByRole("heading", { name: h, exact: true }) });
    await card.scrollIntoViewIfNeeded(); await card.screenshot({ path: path.join(shots, `models-card-${i + 1}.png`) });
  }
  const verdicts = await win.$$eval(".ai-installed", (rows) => rows.map((r) => r.innerText.replace(/\n/g, " / ")));
  console.log("Modelle:\n  " + verdicts.join("\n  "));
  if (process.env.BENCH) {
    await win.getByRole("button", { name: /Modelle vergleichen|Erneut vergleichen/ }).click();
    await win.getByText(/Teste \d+ von \d+/).waitFor({ timeout: 10000 });
    await win.getByText("Beste Wahl").waitFor({ timeout: 900000 });
    await win.waitForFunction(() => !document.body.innerText.match(/Teste \d+ von \d+/), null, { timeout: 900000 });
    const bench = await win.evaluate(async () => (await window.unisheets.call("getState")).ai.benchmark);
    console.log("Vergleich:", JSON.stringify(bench.results.map((r) => ({ model: r.model, total: r.score?.total, s: r.ms && Math.round(r.ms / 1000), error: r.error }))));
    const card = win.locator(".group", { has: win.getByRole("heading", { name: "Bestes Modell finden", exact: true }) });
    await card.scrollIntoViewIfNeeded(); await card.screenshot({ path: path.join(shots, "models-bench.png") });
  }
  console.log("Bildschirmfotos:", shots);
  if (errors.length) { console.log("Fehler:", errors); process.exitCode = 1; }
  await app.close();
})().catch((e) => { console.error(e); process.exit(1); });
