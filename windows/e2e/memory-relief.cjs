// Probelauf der Einstellung „Speicher für den Nachtlauf“ in der echten Electron-App: Standard aus, Bestätigung beim Einschalten,
// Liste/Optionen/Protokoll sichtbar, Einstellung wird gespeichert. Aufruf: npm run build && node e2e/memory-relief.cjs
const { _electron: electron } = require("playwright");
const fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { BubbleGraph } = require("../dist/core/graph.js");
const { defaultSettings } = require("../dist/core/types.js");

(async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-relief-e2e-"));
  const data = path.join(tmp, "data"), shots = process.env.SHOTS || path.join(tmp, "shots");
  fs.mkdirSync(data, { recursive: true }); fs.mkdirSync(shots, { recursive: true });
  fs.writeFileSync(path.join(data, "graph.json"), JSON.stringify(BubbleGraph.createDefault().toJSON()));
  const d = defaultSettings();
  fs.writeFileSync(path.join(data, "settings.json"), JSON.stringify({ ...d, settingsTab: "ai", localAI: { ...d.localAI, provider: "ollama", model: "qwen3.5:4b", nightModel: "qwen3.5:9b",
    schedule: { ...d.localAI.schedule, enabled: true, freeMemory: { enabled: false, allowed: [{ id: "chrome", name: "Google Chrome" }], unloadOtherModels: false, restartAfter: true } } } }));
  const app = await electron.launch({ executablePath: require(path.join(__dirname, "..", "node_modules", "electron")), args: ["--no-sandbox", path.join(__dirname, "..")], env: { ...process.env, UNISHEETS_DATA_DIR: data } });
  const win = await app.firstWindow();
  const errors = [];
  win.on("pageerror", (e) => errors.push(String(e)));
  win.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });
  await win.setViewportSize({ width: 1280, height: 1000 });
  await win.waitForSelector(".bubble");
  const settingsID = await win.evaluate(async () => Object.values((await window.unisheets.call("getState")).graph.nodes).find((n) => n.kind === "settings").id);
  await win.locator(".bubble", { hasText: "Einstellungen" }).first().click().catch(async () => { await win.evaluate((id) => window.unisheets.call("updateSettings", { lastOpenedNodeID: id }), settingsID); });
  await win.waitForSelector(".settings-tabs", { timeout: 10000 });
  const toggle = win.getByLabel("Speicher für das Nachtmodell freimachen");
  await toggle.waitFor({ timeout: 10000 });
  const fail = (m) => { console.error("FEHLER:", m); process.exitCode = 1; };
  if (await toggle.isChecked()) fail("Schalter ist nicht standardmäßig aus");
  if ((await win.getByText("Diese Programme dürfen beendet werden").count()) !== 0) fail("Liste sichtbar, obwohl aus");
  await toggle.click();
  await win.getByText("Speicherverbraucher im Nachtlauf beenden?").waitFor({ timeout: 5000 });
  await win.getByRole("button", { name: "Einschalten" }).click();
  await win.getByText("Diese Programme dürfen beendet werden").waitFor({ timeout: 5000 });
  await win.getByText("läuft gerade nicht").first().waitFor({ timeout: 5000 });
  await win.getByText("Protokoll").first().click();
  await win.getByText("Noch nichts passiert.").waitFor({ timeout: 5000 });
  await win.screenshot({ path: path.join(shots, "memory-relief.png"), fullPage: true });
  await win.getByLabel("Google Chrome darf beendet werden").click(); // nicht laufende Apps verschwinden aus der Liste, sobald sie nicht mehr erlaubt sind
  await win.waitForTimeout(800);
  await toggle.scrollIntoViewIfNeeded();
  await win.screenshot({ path: path.join(shots, "memory-relief.png"), fullPage: true });
  const saved = await win.evaluate(async () => (await window.unisheets.call("getState")).settings.localAI.schedule.freeMemory);
  console.log("Gespeichert:", JSON.stringify(saved));
  if (!saved.enabled || saved.allowed.length !== 0) fail("Einstellung nicht wie erwartet gespeichert");
  if (errors.length) fail("Konsolenfehler: " + errors.join(" | "));
  console.log(process.exitCode ? "FEHLGESCHLAGEN" : "OK");
  await app.close();
})().catch((e) => { console.error(e); process.exit(1); });
