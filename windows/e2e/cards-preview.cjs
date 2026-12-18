// Karten vor der Übernahme ansehen (Electron, nachgestellter Ollama-Server auf 127.0.0.1, kein echtes Modell nötig).
// Prüft: vorbereitete Karten ohne Anfrage ans Modell, Vorschau mit Seite, Abwählen, Verwerfen legt nichts ab, Übernehmen nur die Auswahl.
// Aufruf: npm run build && node e2e/cards-preview.cjs
const { _electron: electron } = require("playwright");
const assert = require("node:assert"), http = require("node:http");
const fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { makePDF } = require("./pdf-helper.cjs");
const { BubbleGraph } = require("../dist/core/graph.js");
const { defaultSettings } = require("../dist/core/types.js");

const fresh = { cards: [{ type: "basic", front: "Was sagt die Maschenregel?", back: "Die Summe aller Spannungen in einer Masche ist null.", tags: [], page: 1 }] };
const prepared = [
  { type: "basic", front: "Wie hängen Spannung und Strom am Widerstand zusammen?", back: "Nach dem ohmschen Gesetz gilt U = R · I. Steigt der Strom, steigt die Spannung im gleichen Verhältnis, solange R konstant bleibt.", tags: [], pageIndex: 1 },
  { type: "cloze", front: "Der {{c1::Widerstand}} wird in {{c2::Ohm}} angegeben.", back: "", tags: [], pageIndex: 1 },
];
let chats = 0;
const server = http.createServer((req, res) => {
  req.resume();
  req.on("end", () => {
    if (req.url === "/api/chat") chats++;
    const replies = { "/api/version": { version: "0.30.0" }, "/api/tags": { models: [{ name: "test:4b", size: 3e9, details: {} }] }, "/api/ps": { models: [] }, "/api/show": { capabilities: ["completion"], model_info: {} },
      "/api/chat": { message: { content: JSON.stringify(fresh) }, done: true, eval_count: 2, eval_duration: 1e8 } };
    res.writeHead(200, { "Content-Type": "application/json" }); res.end(JSON.stringify(replies[req.url] ?? {}));
  });
});

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-preview-e2e-"));
  const uni = path.join(tmp, "Studium"), data = path.join(tmp, "data"), shots = process.env.SHOTS || path.join(tmp, "shots");
  const mod = path.join(uni, "Inhalt", "1. Semester", "Elektrotechnik");
  for (const d of [mod, data, shots]) fs.mkdirSync(d, { recursive: true });
  const slide = (t, b) => [{ text: t, size: 28, bold: true }, ...b.map((x) => ({ text: "• " + x, size: 16 }))];
  fs.writeFileSync(path.join(mod, "VL1_Gleichstrom.pdf"), makePDF([slide("Vorlesung 1", ["Gleichstromnetze"]), slide("Ohmsches Gesetz", ["Die Spannung U ist proportional zum Strom I.", "Der Widerstand wird in Ohm angegeben."])], true));
  fs.writeFileSync(path.join(mod, "VL2_Maschen.pdf"), makePDF([slide("Kirchhoffsche Regeln", ["Maschenregel: Die Summe aller Spannungen in einer Masche ist null."])], true));
  const g = BubbleGraph.createDefault();
  Object.assign(g.documentsNode, { link: { rootPath: uni, relativePath: "", target: "folder" }, autoSyncEnabled: true, title: "Studium" });
  fs.writeFileSync(path.join(data, "graph.json"), JSON.stringify(g.toJSON()));
  fs.writeFileSync(path.join(data, "settings.json"), JSON.stringify({ ...defaultSettings(), reduceMotion: true, localAI: { ...defaultSettings().localAI, provider: "ollama", baseURL: `http://127.0.0.1:${server.address().port}`, model: "test:4b", notes: false } }));

  const errors = [];
  const launch = async () => {
    const app = await electron.launch({ executablePath: require(path.join(__dirname, "..", "node_modules", "electron")), args: ["--no-sandbox", path.join(__dirname, "..")], env: { ...process.env, UNISHEETS_DATA_DIR: data } });
    const win = await app.firstWindow();
    win.on("pageerror", (e) => errors.push(String(e))); win.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });
    await win.setViewportSize({ width: 1280, height: 820 }); await win.waitForSelector(".bubble");
    return { app, win };
  };
  // Erster Start: analysieren. Danach liegen die „nachts vorbereiteten“ Karten im Index.
  let { app, win } = await launch();
  await win.evaluate(async () => { const s = await window.unisheets.call("getState"); await window.unisheets.call("syncNode", Object.values(s.graph.nodes).find((n) => n.kind === "documents").id); await window.unisheets.call("setFlashcardsEnabled", true); });
  const ready = () => win.evaluate(async () => { const m = Object.values((await window.unisheets.call("getState")).graph.nodes).find((n) => n.kind === "module"); const x = m && await window.unisheets.call("getIndex", m.id); return x?.documents.length === 2 ? m.id : null; });
  let modID = null;
  for (let i = 0; i < 120 && !(modID = await ready()); i++) await win.waitForTimeout(250);
  assert(modID, "Modul wurde nicht analysiert");
  await win.waitForTimeout(800); await app.close();
  const file = fs.readdirSync(data, { recursive: true }).map((f) => path.join(data, String(f))).find((f) => f.endsWith(`${modID}.json`) && Array.isArray(JSON.parse(fs.readFileSync(f, "utf8")).documents));
  const index = JSON.parse(fs.readFileSync(file, "utf8"));
  index.documents.find((d) => d.relativePath.startsWith("VL1")).notes.aiCards = prepared;
  fs.writeFileSync(file, JSON.stringify(index));

  ({ app, win } = await launch());
  const cards = () => { try { return JSON.parse(fs.readFileSync(path.join(data, "flashcards.json"), "utf8")).cards; } catch { return []; } };
  const open = async () => { await win.click("button:has-text('Aus Unterlagen erzeugen')"); await win.click(".cards-modal .check:has-text('Elektrotechnik')"); };
  await win.click(".bubble:has-text('Lernkarten')"); await win.waitForSelector(".cards-head");
  chats = 0;
  await open(); await win.click("text=Vorbereitete ansehen"); await win.waitForSelector(".found-card");
  assert.equal(chats, 0, "Vorbereitete Karten dürfen das Modell nicht fragen");
  const texts = await win.$$eval(".found-card", (e) => e.map((x) => x.innerText));
  assert.equal(texts.length, 2); assert(texts[0].includes("U = R · I") && texts[0].includes("Seite 2"));
  assert(texts[1].includes("Der […] wird in Ohm") && texts[1].includes("Widerstand · Ohm"), texts[1]);
  await win.screenshot({ path: path.join(shots, "v1-ansehen.png") });
  await win.click("text=Verwerfen"); await win.screenshot({ path: path.join(shots, "v2-verwerfen.png") });
  await win.locator("button:has-text('Verwerfen')").last().click(); await win.waitForSelector(".found-card", { state: "detached" });
  await win.waitForTimeout(700); assert.equal(cards().length, 0, "Verwerfen darf nichts ablegen");
  await open(); await win.click(".cards-modal button.primary"); await win.waitForSelector(".found-card >> nth=2");
  assert(chats > 0); await win.screenshot({ path: path.join(shots, "v3-erzeugt.png") });
  await win.locator(".found-row").nth(0).locator("input").uncheck();
  await win.click("button:has-text('2 übernehmen')"); await win.waitForTimeout(1000);
  const fronts = [...new Set(cards().map((c) => c.front))];
  console.log("Übernommen:", fronts);
  assert.deepEqual(fronts.sort(), [prepared[1].front, fresh.cards[0].front].sort());
  console.log("Fehler:", errors.length ? errors.join("\n") : "keine");
  await app.close(); server.close();
  process.exit(errors.length ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
