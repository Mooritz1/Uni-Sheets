import { describe, expect, it } from "vitest";
import {
  applyAnnotations, collect, countIn, emptyAnnotations, handnoteKind, hitMark, mergeRects, normalizeAnnotations, simplifyStroke,
  topicKey, updateDoc, type Mark,
} from "../src/core/annotations";
import type { IndexedDocument, ModuleIndex, Topic } from "../src/core/types";

const topic = (id: string, title: string, page: number, end: number, level = 0, subs: Topic[] = []): Topic =>
  ({ id, title, level, documentID: "d1", pageIndex: page, endPageIndex: end, keyPoints: [], subtopics: subs });
const doc = (topics: Topic[]): IndexedDocument => ({
  id: "d1", relativePath: "VL1.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 }, pageCount: 20, title: "VL1",
  usedOCR: false, keywords: [], topics, analyzedAt: "2026-01-01T00:00:00Z",
});
const index = (d: IndexedDocument): ModuleIndex => ({ schemaVersion: 2, moduleNodeID: "m", mode: "structured", modeIsUserDefined: false, documents: [d], groups: [], examDate: null, lastAnalyzedAt: null });

describe("Annotationen: Themen", () => {
  const base = () => index(doc([topic("t1", "Einleitung", 0, 4, 0, [topic("t2", "Motivation", 1, 2, 1)]), topic("t3", "Grundlagen", 5, 12)]));

  it("ohne Ergänzungen bleibt der Index unverändert", () => {
    const i = base();
    expect(applyAnnotations(i, emptyAnnotations("m"))).toBe(i);
  });

  it("benennt Themen um, ohne den Original-Index anzufassen", () => {
    const i = base();
    const a = updateDoc(emptyAnnotations("m"), "VL1.pdf", (d) => ({ ...d, topicTitles: { [topicKey({ pageIndex: 5, title: "Grundlagen" })]: "Physik-Grundlagen" } }));
    const out = applyAnnotations(i, a);
    expect(out.documents[0].topics[1].title).toBe("Physik-Grundlagen");
    expect(i.documents[0].topics[1].title).toBe("Grundlagen");
  });

  it("blendet Themen aus, Unterthemen rücken nach", () => {
    const a = updateDoc(emptyAnnotations("m"), "VL1.pdf", (d) => ({ ...d, hiddenTopics: ["0|Einleitung"] }));
    const t = applyAnnotations(base(), a).documents[0].topics;
    expect(t.map((x) => x.title)).toEqual(["Motivation", "Grundlagen"]);
  });

  it("ordnet eigene Abschnitte automatisch ins passende Thema ein", () => {
    const a = updateDoc(emptyAnnotations("m"), "VL1.pdf", (d) => ({ ...d, customTopics: [{ id: "c1", title: "Beispiel", pageIndex: 3 }] }));
    const t = applyAnnotations(base(), a).documents[0].topics;
    expect(t[0].subtopics.map((x) => x.title)).toEqual(["Motivation", "Beispiel"]);
    expect(t[0].subtopics[1].level).toBe(1);
    expect(t[0].subtopics[1].endPageIndex).toBe(4);
  });

  it("legt bewusst oberste Abschnitte an und sortiert nach Seite", () => {
    const a = updateDoc(emptyAnnotations("m"), "VL1.pdf", (d) => ({ ...d, customTopics: [{ id: "c1", title: "Anhang", pageIndex: 15, parentKey: null }, { id: "c2", title: "Mitte", pageIndex: 3, parentKey: null }] }));
    const t = applyAnnotations(base(), a).documents[0].topics;
    expect(t.map((x) => x.title)).toEqual(["Einleitung", "Mitte", "Grundlagen", "Anhang"]);
    expect(t[3].endPageIndex).toBe(19);
  });

  it("Dokument ohne erkannte Themen bekommt eigene", () => {
    const i = index(doc([]));
    const a = updateDoc(emptyAnnotations("m"), "VL1.pdf", (d) => ({ ...d, customTopics: [{ id: "c1", title: "Kapitel A", pageIndex: 0 }, { id: "c2", title: "Kapitel B", pageIndex: 7 }] }));
    const t = applyAnnotations(i, a).documents[0].topics;
    expect(t.map((x) => [x.title, x.pageIndex, x.endPageIndex])).toEqual([["Kapitel A", 0, 6], ["Kapitel B", 7, 19]]);
  });
});

describe("Annotationen: Lesen, Sammeln, Treffer", () => {
  it("liest beschädigte Daten tolerant", () => {
    expect(normalizeAnnotations(null, "m").documents).toEqual({});
    const a = normalizeAnnotations({ documents: { "a.pdf": { bookmarks: [{ id: "b", pageIndex: 1, title: "x", createdAt: "2026" }] } } }, "m");
    expect(a.documents["a.pdf"].marks).toEqual([]);
    expect(a.documents["a.pdf"].bookmarks).toHaveLength(1);
  });

  it("zählt und sammelt Einträge", () => {
    let a = emptyAnnotations("m");
    a = updateDoc(a, "a.pdf", (d) => ({ ...d,
      bookmarks: [{ id: "b1", pageIndex: 4, title: "Wichtig", createdAt: "2026-01-02" }],
      marks: [{ id: "m1", pageIndex: 2, kind: "highlight", color: "yellow", rects: [{ x: 0.1, y: 0.1, w: 0.3, h: 0.02 }], text: "Definition", createdAt: "2026-01-01" }, { id: "m2", pageIndex: 2, kind: "pen", color: "red", points: [[0, 0], [1, 1]], createdAt: "2026-01-01" }],
      comments: [{ id: "c1", pageIndex: 9, x: 0.5, y: 0.5, text: "Nachfragen", createdAt: "2026-01-03" }],
      handnotes: [{ id: "h1", title: "Mitschrift 1", fileName: "h.png", kind: "image", pageIndex: 4, createdAt: "2026-01-04" }],
    }));
    expect(countIn(a.documents["a.pdf"], 2, 4)).toEqual({ bookmarks: 1, marks: 2, comments: 0, handnotes: 1 });
    const items = collect(a);
    expect(items.map((i) => i.kind)).toEqual(["highlight", "bookmark", "handnote", "comment"]);
    expect(items[0].title).toBe("Definition");
  });

  it("leeres Dokument wird entfernt", () => {
    let a = updateDoc(emptyAnnotations("m"), "a.pdf", (d) => ({ ...d, hiddenTopics: ["x"] }));
    expect(Object.keys(a.documents)).toEqual(["a.pdf"]);
    a = updateDoc(a, "a.pdf", (d) => ({ ...d, hiddenTopics: [] }));
    expect(a.documents).toEqual({});
  });

  it("fasst Rechtecke einer Zeile zusammen", () => {
    const m = mergeRects([{ x: 0.1, y: 0.1, w: 0.1, h: 0.02 }, { x: 0.205, y: 0.101, w: 0.1, h: 0.02 }, { x: 0.1, y: 0.2, w: 0.2, h: 0.02 }]);
    expect(m).toHaveLength(2);
    expect(m[0].w).toBeCloseTo(0.205, 2);
  });

  it("trifft Markierungen und Stiftstriche", () => {
    const hl: Mark = { id: "a", pageIndex: 0, kind: "highlight", color: "yellow", rects: [{ x: 0.1, y: 0.1, w: 0.3, h: 0.02 }], createdAt: "" };
    expect(hitMark(hl, 0.2, 0.11)).toBe(true);
    expect(hitMark(hl, 0.2, 0.3)).toBe(false);
    const pen: Mark = { id: "b", pageIndex: 0, kind: "pen", color: "red", points: [[0.1, 0.1], [0.5, 0.1]], width: 0.004, createdAt: "" };
    expect(hitMark(pen, 0.3, 0.105)).toBe(true);
    expect(hitMark(pen, 0.3, 0.2)).toBe(false);
  });

  it("dünnt Striche aus und erkennt Mitschrift-Typen", () => {
    expect(simplifyStroke([[0, 0], [0.0001, 0], [0.5, 0.5]])).toEqual([[0, 0], [0.5, 0.5]]);
    expect(handnoteKind("Scan.JPG")).toBe("image");
    expect(handnoteKind("n.pdf")).toBe("pdf");
    expect(handnoteKind("n.docx")).toBeNull();
  });
});
