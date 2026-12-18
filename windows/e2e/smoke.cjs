// End-to-End-Rauchtest: startet die echte Electron-App (Xvfb), liest einen generierten Uni-Ordner ein und macht Screenshots.
const { _electron: electron } = require("playwright");
const fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { makePDF } = require("./pdf-helper.cjs");
const { BubbleGraph } = require("../dist/core/graph.js");

(async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-e2e-"));
  const uni = path.join(tmp, "Köln Studium"), data = path.join(tmp, "data"), shots = process.env.SHOTS || path.join(tmp, "shots");
  fs.mkdirSync(shots, { recursive: true });
  const mod = path.join(uni, "Inhalt", "1. Semester", "Regelungstechnik");
  fs.mkdirSync(mod, { recursive: true }); fs.mkdirSync(path.join(uni, "Sonstiges"), { recursive: true });
  const slide = (t, b) => [{ text: t, size: 28, bold: true }, ...b.map((x) => ({ text: "• " + x, size: 16 }))];
  for (let n = 1; n <= 3; n++) fs.writeFileSync(path.join(mod, `VL${n}_Thema.pdf`), makePDF([
    slide(`Vorlesung ${n}`, ["Prof. Beispiel"]),
    slide("Regelkreis", ["Ein Regelkreis ist ein geschlossener Wirkungskreis aus Strecke und Regler.", "Die Regelabweichung ergibt sich aus Sollwert und Istwert des Systems.", "Der Regler bestimmt die Stellgroesse aus der Regelabweichung."]),
    slide("PID-Regler", ["Der PID-Regler kombiniert Proportional-, Integral- und Differentialanteil.", "u = Kp * e", "Der Integralanteil beseitigt bleibende Regelabweichungen vollstaendig."]),
  ], true));
  fs.writeFileSync(path.join(mod, "Uebung1.pdf"), makePDF([[{ text: "Uebungsblatt 1", size: 20, bold: true }, { text: "Aufgabe 1 (5 Punkte): Regelkreis", size: 13 }, { text: "a) Skizzieren Sie den Regelkreis.", size: 12 }, { text: "Aufgabe 2 (8 Punkte): PID", size: 13 }, { text: "Pruefungsplan: Klausur Regelungstechnik am 12.02.2027 um 10:00 Uhr, Raum A101", size: 12 }]]));
  fs.writeFileSync(path.join(uni, "Sonstiges", "x.pdf"), makePDF([[{ text: "Sonstiges", size: 12 }]]));
  fs.writeFileSync(path.join(uni, "Bescheinigung.pdf"), makePDF([[{ text: "Bescheinigung", size: 12 }]]));
  const g = BubbleGraph.createDefault();
  const docs = g.documentsNode; docs.link = { rootPath: uni, relativePath: "", target: "folder" }; docs.autoSyncEnabled = true; docs.title = "Köln Studium";
  fs.mkdirSync(data, { recursive: true });
  fs.writeFileSync(path.join(data, "graph.json"), JSON.stringify(g.toJSON()));

  const app = await electron.launch({ executablePath: require(path.join(__dirname, "..", "node_modules", "electron")), args: ["--no-sandbox", path.join(__dirname, "..")], env: { ...process.env, UNISHEETS_DATA_DIR: data } });
  const win = await app.firstWindow();
  const errors = [];
  win.on("pageerror", (e) => errors.push(String(e)));
  win.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });
  await win.setViewportSize({ width: 1280, height: 820 });
  await win.waitForTimeout(3000); await win.screenshot({ path: path.join(shots, "0-start.png") }); console.log("DOM:", (await win.content()).slice(0, 600), errors.join("\n"));
  await win.waitForSelector(".bubble");
  await win.waitForTimeout(500);
  // Auto-Sync wird beim ersten Start nicht ausgelöst → über Rechtsklick-Sync-API
  await win.evaluate(async () => { const s = await window.unisheets.call("getState"); const d = Object.values(s.graph.nodes).find((n) => n.kind === "documents"); await window.unisheets.call("syncNode", d.id); });
  await win.waitForTimeout(2500);
  await win.screenshot({ path: path.join(shots, "1-canvas.png") });
  // Timer-Bubble ist frei beweglich und merkt sich die Position (normalisiert).
  { const t = win.locator(".bubble:has-text('Timer')").first(), box = await t.boundingBox();
    await win.mouse.move(box.x + box.width / 2, box.y + box.height / 2); await win.mouse.down(); await win.mouse.move(640, 300, { steps: 8 }); await win.mouse.up();
    await win.waitForTimeout(600);
    const pos = await win.evaluate(async () => { const s = await window.unisheets.call("getState"); return Object.values(s.graph.nodes).find((n) => n.kind === "timer").canvasPosition; });
    console.log("Timer-Position:", JSON.stringify(pos)); if (!pos || Math.abs(pos.x - 0.5) > 0.05) throw new Error("Timer-Bubble ließ sich nicht verschieben");
    await win.screenshot({ path: path.join(shots, "1b-timer-moved.png") }); await win.mouse.move(640, 300); }
  const titles = await win.$$eval(".bubble .label", (els) => els.map((e) => e.textContent));
  console.log("Bubbles:", titles.join(" | "));
  // Hauptbubble → Grid → Inhalt → 1. Semester → Modul
  const click = async (text) => { await win.locator(`.bubble:has-text("${text}"), .orb:has-text("${text}")`).first().click(); await win.waitForTimeout(700); };
  await click("Köln Studium"); await win.screenshot({ path: path.join(shots, "2-grid.png") });
  await click("Inhalt"); await click("1. Semester"); await click("Regelungstechnik");
  await win.waitForSelector(".sidebar .row-item, .sec-title", { timeout: 60000 });
  await win.waitForTimeout(1500);
  await win.screenshot({ path: path.join(shots, "3-module.png") });
  const rows = await win.$$eval(".sidebar .row-item, .sidebar .sec-title", (els) => els.map((e) => e.textContent.trim()));
  console.log("Seitenleiste:", rows.join(" | "));
  await win.locator(".row-item", { hasText: "PID" }).first().click();
  await win.waitForTimeout(1500);
  await win.getByRole("button", { name: "Stichpunkte" }).click();
  await win.waitForTimeout(800);
  await win.screenshot({ path: path.join(shots, "4-split.png") });
  console.log("Klausur-Pill:", await win.locator(".exam-pill").innerText());
  // ---- Viewer-Werkzeuge: Zoom, Pfeiltasten, Textmarker, Stift, Kommentar, Lesezeichen, Mitschrift ----
  const check = (ok, what) => { console.log(ok ? "OK " : "FEHLT", what); if (!ok) errors.push("E2E: " + what); };
  await win.getByRole("button", { name: "Stichpunkte" }).click(); await win.waitForTimeout(300); // Karte wieder aus
  await win.waitForSelector(".pg .textLayer span", { timeout: 20000 });
  check((await win.locator(".pg").count()) === 3, "3 Seiten gerendert");
  const pageNo = () => win.locator(".vtools .pageno").innerText();
  const zoomBefore = await win.locator('.vtools .tbtn[title^="Auf Seitenbreite"]').innerText();
  await win.locator('.vtools .tbtn[title^="Vergrößern"]').click(); await win.waitForTimeout(500);
  const zoomAfter = await win.locator('.vtools .tbtn[title^="Auf Seitenbreite"]').innerText();
  check(zoomBefore.includes("100") && zoomAfter.includes("115"), `Zoom ${zoomBefore} → ${zoomAfter}`);
  await win.locator('.vtools .tbtn[title^="Auf Seitenbreite"]').click(); await win.waitForTimeout(400);
  await win.locator(".viewer-head").click(); // Fokus weg von Eingabefeldern
  await win.locator(".pdf-scroll").evaluate((el) => el.scrollTo({ top: 0 })); await win.waitForTimeout(500);
  const p0 = await pageNo();
  await win.keyboard.press("ArrowRight"); await win.waitForTimeout(900);
  const p1 = await pageNo();
  check(p0 !== p1, `Pfeil rechts blättert (${p0} → ${p1})`);
  await win.keyboard.press("ArrowLeft"); await win.waitForTimeout(900);
  check((await pageNo()) === p0, "Pfeil links blättert zurück");
  // ---- Anzeigemodi: „Ganze Seite“ zeigt genau eine Seite vollständig, „Füllen“ die Breite ----
  const shownPages = () => win.locator(".pg").evaluateAll((els) => els.filter((e) => e.offsetParent !== null).length);
  await win.locator(".vtools .tbtn", { hasText: "Ganze Seite" }).click(); await win.waitForTimeout(900);
  check((await shownPages()) === 1, "Ganze Seite: genau eine Seite sichtbar");
  const fitBox = await win.evaluate(() => {
    const sc = document.querySelector(".pdf-scroll").getBoundingClientRect();
    const pg = [...document.querySelectorAll(".pg")].find((e) => e.offsetParent !== null).getBoundingClientRect();
    return { top: pg.top - sc.top, left: pg.left - sc.left, bottom: sc.bottom - pg.bottom, right: sc.right - pg.right };
  });
  check(fitBox.top >= -1 && fitBox.bottom >= -1 && fitBox.left >= -1 && fitBox.right >= -1, `Ganze Seite passt vollständig in den Rahmen (${JSON.stringify(fitBox)})`);
  await win.screenshot({ path: path.join(shots, "4b-ganze-seite.png") });
  const q0 = await pageNo();
  await win.locator(".viewer-head").click();
  await win.keyboard.press("ArrowRight"); await win.waitForTimeout(500);
  const q1 = await pageNo();
  check(q0 !== q1 && (await shownPages()) === 1, `Ganze Seite: Pfeil rechts blättert (${q0} → ${q1})`);
  await win.keyboard.press("ArrowLeft"); await win.waitForTimeout(500);
  check((await pageNo()) === q0, "Ganze Seite: Pfeil links blättert zurück");
  await win.locator(".vtools .tbtn", { hasText: "Füllen" }).click(); await win.waitForTimeout(900);
  check((await shownPages()) === 3, "Füllen: alle Seiten untereinander");
  check((await pageNo()) === q0, "Moduswechsel behält die Seite");
  await win.locator(".pdf-scroll").evaluate((el) => el.scrollTo({ top: 0 })); await win.waitForTimeout(400);
  // Textmarker: Text der ersten Seite auswählen und loslassen
  await win.locator(".vtools .tbtn", { hasText: "Textmarker" }).click();
  await win.evaluate(() => {
    const spans = [...document.querySelectorAll('.pg[data-page="0"] .textLayer span')].filter((s) => s.textContent.trim());
    const r = document.createRange(); r.setStartBefore(spans[0]); r.setEndAfter(spans[Math.min(1, spans.length - 1)]);
    const sel = getSelection(); sel.removeAllRanges(); sel.addRange(r);
    document.querySelector(".pdf-scroll").dispatchEvent(new MouseEvent("mouseup", { bubbles: true, button: 0 }));
  });
  await win.waitForTimeout(400);
  check((await win.locator(".pg-marks .hl rect").count()) >= 1, "Textmarker erzeugt Markierung");
  // Stift
  await win.locator(".vtools .tbtn", { hasText: "Stift" }).click();
  const box = await win.locator('.pg[data-page="0"]').boundingBox();
  await win.mouse.move(box.x + box.width * 0.2, box.y + box.height * 0.6); await win.mouse.down();
  for (let i = 1; i <= 8; i++) await win.mouse.move(box.x + box.width * (0.2 + i * 0.05), box.y + box.height * (0.6 + (i % 2) * 0.03));
  await win.mouse.up(); await win.waitForTimeout(300);
  check((await win.locator(".pg-marks path").count()) >= 1, "Stift zeichnet Strich");
  // Radierer löscht den Strich
  await win.locator(".vtools .tbtn", { hasText: "Radierer" }).click();
  await win.mouse.move(box.x + box.width * 0.3, box.y + box.height * 0.6 + 2); await win.mouse.down();
  await win.mouse.move(box.x + box.width * 0.45, box.y + box.height * 0.6 + 4, { steps: 6 }); await win.mouse.up(); await win.waitForTimeout(300);
  check((await win.locator(".pg-marks path").count()) === 0, "Radierer entfernt Strich");
  await win.keyboard.press("Control+z"); await win.waitForTimeout(300);
  check((await win.locator(".pg-marks path").count()) === 1, "Strg+Z stellt Strich wieder her");
  // Kommentar
  await win.locator(".vtools .tbtn", { hasText: "Kommentar" }).click();
  await win.mouse.click(box.x + box.width * 0.7, box.y + box.height * 0.3); await win.waitForTimeout(300);
  await win.locator(".cm-pop textarea").fill("Das nochmal nachlesen");
  await win.locator(".cm-pop .btn.primary").click(); await win.waitForTimeout(300);
  check((await win.locator(".pin.comment").count()) === 1, "Kommentar-Pin sichtbar");
  await win.locator(".vtools .tbtn", { hasText: "Kommentar" }).click(); // Werkzeug aus
  // Lesezeichen
  await win.locator(".vtools .tbtn", { hasText: "Lesezeichen" }).click(); await win.waitForTimeout(300);
  check((await win.locator(".pg-ribbon").count()) === 1, "Lesezeichen-Band sichtbar");
  // Mitschrift (Foto) per API importieren
  const png = path.join(tmp, "mitschrift.png");
  fs.writeFileSync(png, Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==", "base64"));
  const modID = await win.evaluate(async () => { const s = await window.unisheets.call("getState"); return Object.values(s.graph.nodes).find((n) => n.kind === "module" && n.title === "Regelungstechnik").id; });
  const notes = await win.evaluate(([m, f]) => window.unisheets.call("importHandnotes", m, 0, undefined, [f]), [modID, png]);
  check(notes.length === 1 && notes[0].kind === "image", "Mitschrift importiert");
  await win.waitForTimeout(800);
  await win.screenshot({ path: path.join(shots, "3c-werkzeuge.png") });
  // Lesezeichen-Tab
  await win.getByRole("button", { name: "Lesezeichen", exact: true }).first().click(); await win.waitForTimeout(600);
  const bm = await win.locator(".bm-item").count();
  check(bm >= 3, `Lesezeichen-Tab listet ${bm} Einträge`);
  await win.screenshot({ path: path.join(shots, "3d-lesezeichen.png") });
  await win.locator(".bm-item").first().click(); await win.waitForTimeout(800);
  check((await win.locator(".pg").count()) === 3, "Sprung zurück in die Unterlagen");
  // Abschnitt anlegen und umbenennen (Titel bearbeiten)
  await win.locator(".sidebar .icon-btn").click(); await win.getByRole("button", { name: /Abschnitt auf Seite/ }).click(); await win.waitForTimeout(300);
  await win.locator(".modal input").fill("Mein Abschnitt"); await win.locator(".modal .btn.primary").click(); await win.waitForTimeout(500);
  check((await win.locator(".sidebar .row-item", { hasText: "Mein Abschnitt" }).count()) === 1, "Eigener Abschnitt in der Seitenleiste");
  await win.locator(".sidebar .row-item", { hasText: "Mein Abschnitt" }).dblclick(); await win.waitForTimeout(300);
  await win.locator(".modal input").fill("Umbenannt"); await win.locator(".modal .btn.primary").click(); await win.waitForTimeout(500);
  check((await win.locator(".sidebar .row-item", { hasText: "Umbenannt" }).count()) === 1, "Abschnitt umbenannt");
  await win.waitForTimeout(800);
  const saved = await win.evaluate((m) => window.unisheets.call("getAnnotations", m), modID);
  const dd = Object.values(saved.documents)[0];
  check(!!dd && dd.marks.length >= 2 && dd.comments.length === 1 && dd.bookmarks.length === 1 && dd.customTopics.length === 1, "alles gespeichert (Markierungen, Kommentar, Lesezeichen, Abschnitt)");
  // ---- Anordnung der Seitenleiste: eigener Abschnitt, Ziehen, Umbenennen, Datei entfernen/wieder einblenden ----
  const newSec = async (name) => { await win.locator(".sidebar .icon-btn").click(); await win.getByRole("button", { name: /Neuen Abschnitt anlegen/ }).click(); await win.waitForTimeout(250);
    await win.locator(".modal input").fill(name); await win.locator(".modal .btn.primary").click(); await win.waitForTimeout(400); };
  await newSec("Praktikum"); await newSec("Altklausuren");
  check((await win.locator(".sidebar .sec-title", { hasText: "Praktikum" }).count()) === 1, "Eigener Abschnitt „Praktikum“ angelegt");
  const order = async () => win.$$eval(".sidebar .sec-title", (els) => els.map((e) => e.textContent.trim()));
  const before = await order();
  await win.locator(".sidebar .sec-title", { hasText: "Altklausuren" }).dragTo(win.locator(".sidebar .sec-title", { hasText: "Praktikum" }), { targetPosition: { x: 40, y: 2 } });
  await win.waitForTimeout(500);
  const after = await order();
  check(after.findIndex((t) => t.includes("Altklausuren")) < after.findIndex((t) => t.includes("Praktikum")) && before.findIndex((t) => t.includes("Altklausuren")) > before.findIndex((t) => t.includes("Praktikum")), "Abschnitt per Ziehen nach oben verschoben");
  await win.locator(".sidebar .sec-title", { hasText: "Praktikum" }).click({ button: "right" });
  await win.getByRole("button", { name: "Abschnitt umbenennen …" }).click(); await win.waitForTimeout(250);
  await win.locator(".modal input").fill("Praktikum V1"); await win.locator(".modal .btn.primary").click(); await win.waitForTimeout(400);
  check((await win.locator(".sidebar .sec-title", { hasText: "Praktikum V1" }).count()) === 1, "Abschnitt umbenannt");
  // Eigenen Abschnitt wieder löschen
  await win.locator(".sidebar .sec-title", { hasText: "Praktikum V1" }).click({ button: "right" });
  await win.getByRole("button", { name: "Abschnitt löschen" }).click(); await win.waitForTimeout(400);
  check((await win.locator(".sidebar .sec-title", { hasText: "Praktikum V1" }).count()) === 0, "Eigener Abschnitt gelöscht");
  await win.waitForTimeout(700);
  const lay = (await win.evaluate((m) => window.unisheets.call("getAnnotations", m), modID)).layout;
  check(!!lay && lay.customSections.length === 1 && lay.sectionOrder.length > 0, "Anordnung gespeichert (layout im Annotations-JSON)");
  await win.getByRole("button", { name: "Lernzettel" }).click(); await win.waitForTimeout(1200);
  await win.screenshot({ path: path.join(shots, "5-lernzettel.png") });
  await win.getByRole("button", { name: "Planung" }).click(); await win.waitForTimeout(600);
  await win.getByRole("button", { name: "Vorleistung" }).click(); await win.waitForTimeout(600);
  await win.screenshot({ path: path.join(shots, "6-planung.png") });
  console.log("Fehler:", errors.length ? errors.join("\n") : "keine");
  await app.close();
  console.log("Screenshots:", shots);
})().catch((e) => { console.error(e); process.exit(1); });
