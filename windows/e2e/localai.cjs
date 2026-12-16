// Echter Probelauf der lokalen KI in der Electron-App: Einstellungs-Tabs, Tab „Lokale KI“, Hintergrund-Auswertung
// eines generierten Moduls und KI-Fassung in der Stichpunkt-Karte. Braucht ein laufendes Ollama mit Modell
// (Standard qwen3.5:4b, sonst UNISHEETS_AI_MODEL). Aufruf: npm run build && node e2e/localai.cjs
const { _electron: electron } = require("playwright");
const fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { makePDF } = require("./pdf-helper.cjs");
const { BubbleGraph } = require("../dist/core/graph.js");
const { defaultSettings } = require("../dist/core/types.js");

(async () => {
  const model = process.env.UNISHEETS_AI_MODEL || "qwen3.5:4b";
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-ai-e2e-"));
  const uni = path.join(tmp, "Studium"), data = path.join(tmp, "data"), shots = process.env.SHOTS || path.join(tmp, "shots");
  fs.mkdirSync(shots, { recursive: true });
  const mod = path.join(uni, "Inhalt", "1. Semester", "Elektrotechnik");
  fs.mkdirSync(mod, { recursive: true });
  const slide = (t, b) => [{ text: t, size: 28, bold: true }, ...b.map((x) => ({ text: "• " + x, size: 16 }))];
  fs.writeFileSync(path.join(mod, "VL1_Gleichstrom.pdf"), makePDF([
    slide("Vorlesung 1", ["Gleichstromnetze"]),
    slide("Ohmsches Gesetz", ["Die Spannung U an einem Widerstand R ist proportional zum Strom I.", "U = R * I", "Der Widerstand wird in Ohm angegeben."]),
    slide("Kirchhoffsche Regeln", ["Knotenregel: Die Summe aller Stroeme in einem Knoten ist null.", "Maschenregel: Die Summe aller Spannungen in einer Masche ist null."]),
  ], true));
  const g = BubbleGraph.createDefault();
  const docs = g.documentsNode; docs.link = { rootPath: uni, relativePath: "", target: "folder" }; docs.autoSyncEnabled = true; docs.title = "Studium";
  fs.mkdirSync(data, { recursive: true });
  fs.writeFileSync(path.join(data, "graph.json"), JSON.stringify(g.toJSON()));
  const settings = { ...defaultSettings(), settingsTab: "ai", localAI: { ...defaultSettings().localAI, provider: "ollama", model, keepAliveMinutes: 1 } };
  fs.writeFileSync(path.join(data, "settings.json"), JSON.stringify(settings));

  const app = await electron.launch({ executablePath: require(path.join(__dirname, "..", "node_modules", "electron")), args: ["--no-sandbox", path.join(__dirname, "..")], env: { ...process.env, UNISHEETS_DATA_DIR: data } });
  const win = await app.firstWindow();
  const errors = [];
  win.on("pageerror", (e) => errors.push(String(e)));
  win.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });
  await win.setViewportSize({ width: 1280, height: 860 });
  await win.waitForSelector(".bubble");
  await win.evaluate(async () => { const s = await window.unisheets.call("getState"); const d = Object.values(s.graph.nodes).find((n) => n.kind === "documents"); await window.unisheets.call("syncNode", d.id); });
  await win.waitForTimeout(2500);
  // Einstellungen → Tab „Lokale KI“
  const settingsID = await win.evaluate(async () => Object.values((await window.unisheets.call("getState")).graph.nodes).find((n) => n.kind === "settings").id);
  await win.locator(".bubble", { hasText: "Einstellungen" }).first().click().catch(async () => { await win.evaluate((id) => window.unisheets.call("updateSettings", { lastOpenedNodeID: id }), settingsID); });
  await win.waitForSelector(".settings-tabs", { timeout: 10000 });
  await win.waitForSelector(".ai-status .dot.ok", { timeout: 30000 });
  await win.screenshot({ path: path.join(shots, "ai-1-tab.png"), fullPage: true });
  const tabs = await win.$$eval(".settings-tabs button", (b) => b.map((x) => x.textContent));
  console.log("Tabs:", tabs.join(" | "));
  // Hintergrund-Auswertung abwarten
  const modID = await win.evaluate(async () => Object.values((await window.unisheets.call("getState")).graph.nodes).find((n) => n.kind === "module").id);
  await win.evaluate(() => window.unisheets.call("aiRefine", null, false));
  const t0 = Date.now(); let refined = null;
  while (Date.now() - t0 < 300000) {
    refined = await win.evaluate(async (m) => (await window.unisheets.call("getIndex", m))?.documents.find((d) => d.notes?.aiRefinedAt) ?? null, modID);
    if (refined) break;
    await win.waitForTimeout(3000);
  }
  if (!refined) throw new Error("KI-Auswertung nicht fertig geworden");
  console.log(`KI-Auswertung nach ${Math.round((Date.now() - t0) / 1000)} s:`, refined.notes.aiOverview);
  await win.screenshot({ path: path.join(shots, "ai-2-done.png"), fullPage: true });
  // Andere Tabs ansehen
  for (const t of ["Allgemein", "Darstellung", "Daten", "Datenschutz"]) { await win.getByRole("tab", { name: t, exact: true }).click(); await win.waitForTimeout(300); }
  await win.screenshot({ path: path.join(shots, "ai-3-privacy-tab.png") });
  console.log("Fehler:", errors.length ? errors.join("\n") : "keine");
  await app.close();
  console.log("Screenshots:", shots);
})().catch((e) => { console.error(e); process.exit(1); });
