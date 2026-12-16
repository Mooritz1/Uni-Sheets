// Modul-Chat und „Modelle je Aufgabe“ in der Electron-App, gegen einen nachgestellten Ollama-Server auf 127.0.0.1
// (kein echtes Modell nötig). Prüft: Chat-Symbol neben „Unterlagen | … | Planung“, schwebendes Fenster, gestreamte Antwort,
// Quelle springt zur Seite, Chat liegt im Datenordner. Dazu ein per „Terminal“ neu installiertes Modell, das ohne Neustart erscheint.
// Aufruf: npm run build && node e2e/chat.cjs
const { _electron: electron } = require("playwright");
const http = require("node:http");
const fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { makePDF } = require("./pdf-helper.cjs");
const { BubbleGraph } = require("../dist/core/graph.js");
const { defaultSettings } = require("../dist/core/types.js");

const models = [{ name: "qwen3.5:4b", size: 3_400_000_000, details: { parameter_size: "4.7B", quantization_level: "Q4_K_M", family: "qwen35" } }];
let chatBody = null;
const server = http.createServer((req, res) => {
  let body = "";
  req.on("data", (c) => (body += c));
  req.on("end", () => {
    const json = (o) => { res.writeHead(200, { "Content-Type": "application/json" }); res.end(JSON.stringify(o)); };
    if (req.url === "/api/version") return json({ version: "0.30.0" });
    if (req.url === "/api/tags") return json({ models });
    if (req.url === "/api/ps") return json({ models: [] });
    if (req.url === "/api/show") return json({ capabilities: ["completion", "vision"], model_info: {} });
    if (req.url === "/api/chat") {
      const b = JSON.parse(body);
      if (!b.stream) return json({ message: { content: "Bereit" }, done: true, eval_count: 2, eval_duration: 1e8 });
      chatBody = b;
      res.writeHead(200, { "Content-Type": "application/x-ndjson" });
      const parts = ["Das **Ohmsche Gesetz** besagt, dass die Spannung ", "proportional zum Strom ist: U = R · I [1].\n\n", "- Der Widerstand wird in Ohm angegeben [1]\n", "- Die Knotenregel steht in Vorlesung 1 [2]"];
      let i = 0;
      const tick = () => {
        if (i < parts.length) { res.write(JSON.stringify({ message: { content: parts[i++] } }) + "\n"); setTimeout(tick, 120); }
        else { res.end(JSON.stringify({ done: true, eval_count: 40, eval_duration: 1e9 }) + "\n"); }
      };
      return tick();
    }
    res.writeHead(404); res.end("{}");
  });
});

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const port = server.address().port;
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-chat-e2e-"));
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
  const settings = { ...defaultSettings(), reduceMotion: true, settingsTab: "ai", localAI: { ...defaultSettings().localAI, provider: "ollama", baseURL: `http://127.0.0.1:${port}`, model: "qwen3.5:4b", notes: false } };
  fs.writeFileSync(path.join(data, "settings.json"), JSON.stringify(settings));

  const app = await electron.launch({ executablePath: require(path.join(__dirname, "..", "node_modules", "electron")), args: ["--no-sandbox", path.join(__dirname, "..")], env: { ...process.env, UNISHEETS_DATA_DIR: data } });
  const win = await app.firstWindow();
  const errors = [];
  win.on("pageerror", (e) => errors.push(String(e)));
  win.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });
  await win.setViewportSize({ width: 1360, height: 880 });
  await win.waitForSelector(".bubble");
  await win.evaluate(async () => { const s = await window.unisheets.call("getState"); const d = Object.values(s.graph.nodes).find((n) => n.kind === "documents"); await window.unisheets.call("syncNode", d.id); });
  let modID = null;
  for (let i = 0; i < 60 && !modID; i++) {
    modID = await win.evaluate(async () => Object.values((await window.unisheets.call("getState")).graph.nodes).find((n) => n.kind === "module")?.id ?? null);
    if (!modID) await win.waitForTimeout(250);
  }
  for (let i = 0; i < 80; i++) { if (await win.evaluate((m) => window.unisheets.call("getIndex", m).then((x) => !!x), modID)) break; await win.waitForTimeout(250); }
  if (!fs.existsSync(path.join(data, "ChatContext", `${modID}.json`))) throw new Error("Chat-Kontext wurde bei der Analyse nicht angelegt");

  // Modul öffnen → Chat-Symbol → Frage
  const click = async (text) => { await win.locator(`.bubble:has-text("${text}"), .orb:has-text("${text}")`).first().click({ force: true }); await win.waitForTimeout(700); };
  await click("Studium"); await click("Inhalt"); await click("1. Semester"); await click("Elektrotechnik");
  await win.waitForSelector(".module-head", { timeout: 15000 });
  await win.waitForTimeout(1200);
  await win.waitForSelector(".chat-toggle", { timeout: 15000 });
  await win.screenshot({ path: path.join(shots, "chat-0-module.png") });
  await win.click(".chat-toggle");
  await win.waitForSelector(".chat-panel");
  await win.screenshot({ path: path.join(shots, "chat-1-open.png") });
  await win.fill(".chat-input textarea", "Was besagt das Ohmsche Gesetz?");
  await win.keyboard.press("Enter");
  await win.waitForTimeout(350);
  await win.screenshot({ path: path.join(shots, "chat-2-streaming.png") });
  await win.waitForSelector(".chat-source", { timeout: 15000 });
  await win.screenshot({ path: path.join(shots, "chat-3-answer.png") });
  if (!chatBody?.messages?.[1]?.content.includes("Ohmsches Gesetz")) throw new Error("Auszüge fehlen im Prompt");
  // „Merken“: Antwort als belegte Notiz ins Modul-Wissen (Kontext-Ordner im Datenordner).
  await win.locator(".chat-meta button", { hasText: "Merken" }).click();
  await win.waitForSelector(".chat-meta >> text=Gemerkt", { timeout: 5000 });
  const kontext = path.join(data, "Kontext");
  const files = fs.existsSync(kontext) ? fs.readdirSync(kontext, { recursive: true }).filter((f) => String(f).endsWith("Modul.md")) : [];
  if (files.length !== 1) throw new Error(`Modul.md fehlt (${files.length})`);
  const md = fs.readFileSync(path.join(kontext, String(files[0])), "utf8");
  if (!/<!-- keep:notizen -->[\s\S]*\n- .+\(.+; .+, \d{4}-\d{2}-\d{2}\)\n<!-- \/keep:notizen -->/.test(md)) throw new Error("Notiz nicht im keep-Block");
  console.log("Modul-Wissen:", String(files[0]));
  // Fenster verschieben
  const head = await win.locator(".chat-head").boundingBox();
  await win.mouse.move(head.x + 200, head.y + 15); await win.mouse.down(); await win.mouse.move(head.x - 300, head.y + 120, { steps: 8 }); await win.mouse.up();
  await win.waitForTimeout(200);
  await win.locator(".chat-source").first().click();
  await win.waitForTimeout(800);
  await win.screenshot({ path: path.join(shots, "chat-4-moved-and-jumped.png") });
  const chats = JSON.parse(fs.readFileSync(path.join(data, "Chats", `${modID}.json`), "utf8")).chats;
  console.log("Gespeicherter Chat:", chats[0].title, "·", chats[0].messages.length, "Nachrichten · Quellen", JSON.stringify(chats[0].messages[1].sources));
  console.log("Im Modulordner nur:", fs.readdirSync(mod).join(", "));

  // Neues Modell „per Terminal“ installieren: erscheint ohne Neustart in den Einstellungen.
  await win.keyboard.press("Escape");
  for (let i = 0; i < 6 && !(await win.locator(".bubble", { hasText: "Einstellungen" }).count()); i++) { await win.keyboard.press("Alt+ArrowLeft"); await win.waitForTimeout(500); }
  await win.locator(".bubble", { hasText: "Einstellungen" }).first().click({ force: true });
  await win.waitForSelector(".settings-tabs", { timeout: 15000 });
  await win.waitForSelector(".ai-status .dot.ok", { timeout: 20000 });
  models.push({ name: "gemma4:e4b", size: 5_100_000_000, details: { parameter_size: "8B", quantization_level: "Q4_K_M", family: "gemma4" } });
  await win.waitForSelector("text=Neu installiert: gemma4:e4b", { timeout: 15000 });
  const role = await win.locator("h3", { hasText: "Modelle je Aufgabe" }).first();
  await role.scrollIntoViewIfNeeded();
  await win.screenshot({ path: path.join(shots, "chat-5-new-model.png") });
  console.log("Fehler:", errors.length ? errors.join("\n") : "keine");
  await app.close();
  server.close();
  console.log("Screenshots:", shots);
})().catch((e) => { console.error(e); server.close(); process.exit(1); });
