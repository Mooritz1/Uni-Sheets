import { describe, expect, it } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { detectMode, isSemester, lectureNumber } from "../src/core/classifier";
import { BubbleGraph } from "../src/core/graph";
import { scanFolder } from "../src/core/scanner";
import { mergeScan } from "../src/core/sync";
import { buildDocument } from "../src/core/analysis/analyzer";
import type { ExtractedDocument, TextLine } from "../src/core/analysis/extracted";
import { makeGroups } from "../src/core/analysis/grouping";
import { candidates } from "../src/core/exam";
import { makeStudyGuide } from "../src/core/studyguide";
import { reviewed, newCard } from "../src/core/srs";
import { INDEX_SCHEMA_VERSION, type ModuleIndex } from "../src/core/types";

const L = (text: string, fontSize = 12, isBold = false): TextLine => ({ text, fontSize, isBold });

function slidesDoc(): ExtractedDocument {
  const page = (i: number, title: string, bullets: string[]) => ({ index: i, usedOCR: false, isLandscape: true,
    lines: [L(title, 28, true), ...bullets.map((b) => L("• " + b, 16))] });
  return { metadataTitle: null, pages: [
    page(0, "Sensorik Vorlesung", ["Prof. Müller"]),
    page(1, "Temperatursensoren", ["Ein Thermoelement ist ein Sensor, der Temperaturen über die Seebeck-Spannung misst.", "Temperatursensoren werden in der Industrie häufig eingesetzt.", "Die Kennlinie des Sensors ist nahezu linear im Messbereich."]),
    page(2, "Drucksensoren", ["Drucksensoren wandeln Druck in ein elektrisches Signal um.", "p = F / A", "Piezoresistive Sensoren nutzen die Widerstandsänderung des Siliziums."]),
    page(3, "Zusammenfassung Sensoren", ["Merke: Jeder Sensor besitzt eine Kennlinie und einen Messbereich.", "Sensoren liefern elektrische Signale für die Auswertung."]),
  ] };
}

describe("Klassifizierung", () => {
  it("erkennt Semester und Vorlesungsnummern", () => {
    expect(isSemester("3. Semester")).toBe(true);
    expect(isSemester("Praxissemester")).toBe(false);
    expect(lectureNumber("VL 02 Sensoren.pdf")).toBe(2);
    expect(lectureNumber("Vorlesung_7.pdf")).toBe(7);
  });
});

describe("Scan + Graph", () => {
  it("baut Referenzstruktur und behält IDs stabil", () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "us-"));
    const mk = (p: string) => { fs.mkdirSync(path.dirname(path.join(root, p)), { recursive: true }); fs.writeFileSync(path.join(root, p), "x"); };
    mk("Inhalt/1. Semester/Mathe/VL1.pdf"); mk("Inhalt/1. Semester/Mathe/VL2.pdf"); mk("Sonstiges/a.pdf"); mk("Bescheinigung.pdf");
    const g = BubbleGraph.createDefault();
    const docs = g.documentsNode!;
    docs.link = { rootPath: root, relativePath: "", target: "folder" };
    const rep = mergeScan(scanFolder(root), docs.id, root, "", g);
    const titles = g.children(docs.id).map((n) => n.title).sort();
    expect(titles).toEqual(["Bescheinigung.pdf", "Inhalt", "Sonstiges"]);
    expect(Object.values(rep.modules)).toContain("structured");
    const before = JSON.stringify(Object.keys(g.nodes).sort());
    mergeScan(scanFolder(root), docs.id, root, "", g);
    expect(JSON.stringify(Object.keys(g.nodes).sort())).toBe(before);
    fs.rmSync(path.join(root, "Sonstiges"), { recursive: true });
    const rep2 = mergeScan(scanFolder(root), docs.id, root, "", g);
    expect(rep2.missing.length).toBeGreaterThan(0);
    expect(detectMode(scanFolder(root).children)).toBe("unstructured");
  });
});

describe("Analyse", () => {
  const doc = buildDocument({ extracted: slidesDoc(), fileName: "VL3_Sensorik.pdf", relativePath: "VL3_Sensorik.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 } });
  it("findet Themen, Stichpunkte, Art und Nummer", () => {
    expect(doc.kind).toBe("lecture");
    expect(doc.sequenceNumber).toBe(3);
    const titles = doc.topics.map((t) => t.title);
    expect(titles).toContain("Temperatursensoren");
    expect(titles).toContain("Drucksensoren");
    const t = doc.topics.find((x) => x.title === "Temperatursensoren")!;
    expect(t.keyPoints.some((k) => k.kind === "definition")).toBe(true);
    expect(doc.keywords.length).toBeGreaterThan(0);
    expect(doc.notes?.formulas.some((f) => f.expression.includes("p = F / A"))).toBe(true);
  });
  it("Lernzettel + Lernkarten + Gruppen", () => {
    const groups = makeGroups([doc], "structured");
    expect(groups[0].number).toBe(3);
    const index: ModuleIndex = { schemaVersion: INDEX_SCHEMA_VERSION, moduleNodeID: "m", mode: "structured", modeIsUserDefined: false, documents: [doc], groups, examDate: null, lastAnalyzedAt: null };
    const g = makeStudyGuide(index, "Sensorik");
    expect(g.chapters).toHaveLength(1);
    expect(g.glossary.length).toBeGreaterThan(0);
    expect(g.overview).toContain("Sensorik");
  });
});

describe("Klausurtermin + Lernkarten", () => {
  it("extrahiert Datum", () => {
    const c = candidates(["Klausur Sensorik am 12.02.2027 um 10:00 Uhr, Raum A101"], "Sensorik", "extractedFromPDF", new Date(2026, 11, 7));
    expect(c[0].confidence).toBeGreaterThan(0.6);
    const d = new Date(c[0].exam.date);
    expect([d.getFullYear(), d.getMonth() + 1, d.getDate(), d.getHours()]).toEqual([2027, 2, 12, 10]);
    expect(c[0].exam.location).toBe("Raum A101");
  });
  it("Leitner", () => {
    let c = reviewed(newCard(), true, 0);
    expect(c.box).toBe(1);
    c = reviewed(c, false, 1000);
    expect(c.box).toBe(0);
    expect(c.due).toBe(1000 + 600000);
  });
});

import { initialTimer, start, tick, skip, pause, format } from "../src/renderer/lib/timer";
import { defaultSettings } from "../src/core/types";
describe("Timer", () => {
  const s = { ...defaultSettings().timer, focusMinutes: 1, pauseMinutes: 1, longPauseEvery: 2, longPauseMinutes: 3 };
  it("läuft Fokus → Pause und signalisiert", () => {
    let t = start(initialTimer(s), 0);
    t = tick(t, s, 30_000);
    expect(format(t.remainingMs)).toBe("00:30");
    t = tick(t, s, 60_000);
    expect(t.phase).toBe("pause");
    expect(t.signalToken).toBe(1);
    expect(t.running).toBe(true);
  });
  it("lange Pause nach n Lernphasen, Pause hält Restzeit", () => {
    let t = skip(initialTimer(s), s, 0);
    t = skip(t, s, 0);
    t = skip(t, s, 0);
    expect(t.phase).toBe("longPause");
    t = pause(start(t, 0), 10_000);
    expect(t.remainingMs).toBe(170_000);
  });
});
