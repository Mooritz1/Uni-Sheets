// Markierungen und Kommentare in der lokalen KI. Gegenstück: `UniSheetsTests/AnnotationHintsTests.swift`.
import { afterAll, afterEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { AIService, needsSupplement } from "../src/main/ai-service";
import { analyzeFile } from "../src/main/extraction-client";
import {
  ANNOTATION_RULE, annotationHints, annotationKeys, applySupplement, attachHints, cardsPrompt, chatUserPrompt, defaultLocalAI, explanationPrompt, hintText,
  imagePrompt, isFinal, newAnnotationKeys, notesPrompt, shortHash, supplementSpecs, type AIBatch,
} from "../src/core/localai";
import { emptyAnnotations, emptyDoc, type DocAnnotations } from "../src/core/annotations";
import type { IndexedDocument, ModuleIndex } from "../src/core/types";
import { makePDF } from "./helpers";

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-hints-"));
afterAll(() => fs.rmSync(tmp, { recursive: true, force: true }));
afterEach(() => { vi.unstubAllGlobals(); });

const at = "2026-01-01T00:00:00Z";
const marked: DocAnnotations = { ...emptyDoc(),
  marks: [{ id: "1", pageIndex: 1, kind: "highlight", color: "yellow", text: "Die Regelabweichung\n ist w − y", createdAt: at }, { id: "2", pageIndex: 1, kind: "pen", color: "red", createdAt: at }],
  comments: [{ id: "3", pageIndex: 1, x: 0, y: 0, text: "Warum negativ?", createdAt: at }],
  bookmarks: [{ id: "4", pageIndex: 4, title: "Klausurrelevant", note: "Herleitung üben", createdAt: at }],
  customTopics: [{ id: "5", title: "Eigener Abschnitt", pageIndex: 2 }],
  topicTitles: { "0|Einführung": "Grundlagen" },
};
const batch: AIBatch = { sections: [{ title: "A", firstPage: 0, lastPage: 2, text: "Text A" }, { title: "B", firstPage: 3, lastPage: 3, text: "Text B" }], imagePages: [] };

describe("Markierungen und Kommentare für die KI", () => {
  it("Hinweise: kompakt je Seite, mit stabilen Schlüsseln", () => {
    expect(shortHash("")).toBe("811c9dc5");
    expect(shortHash("comment|Für ä")).toBe("0601f972");
    expect(hintText(annotationHints(marked), { limit: 5000 }).split("\n")).toEqual([
      "- Thema umbenannt (S. 1): „Einführung“ heißt jetzt „Grundlagen“",
      "- Kommentar des Nutzers (S. 2): Warum negativ?",
      "- Markiert (S. 2): „Die Regelabweichung ist w − y“",
      "- Mit Stift markiert (S. 2)",
      "- Eigenes Thema (S. 3): Eigener Abschnitt",
      "- Lesezeichen (S. 5): Klausurrelevant – Herleitung üben",
    ]);
    expect(annotationKeys(marked)).toEqual([`1:${shortHash("comment|Warum negativ?")}`, `1:${shortHash("highlight|Die Regelabweichung ist w − y")}`, `4:${shortHash("bookmark|Klausurrelevant – Herleitung üben")}`].sort());
    // Platz knapp: Kommentare zuerst; im Chat zählt die Nähe zur angezeigten Seite.
    expect(hintText(annotationHints(marked), { limit: 50 })).toBe("- Kommentar des Nutzers (S. 2): Warum negativ?");
    expect(hintText(annotationHints(marked), { near: 4, limit: 60 })).toContain("Lesezeichen");
  });

  it("gehen in alle Prompts, aber nur wo es welche gibt", () => {
    const b = attachHints(marked, [batch])[0];
    expect(b.sections[0].hints).toContain("Warum negativ?");
    expect(b.sections[1].hints).toBe("");
    const notes = notesPrompt({ documentTitle: "D", kind: "lecture", batch: b, part: 1, parts: 1 });
    expect(notes).toContain("Text A\nHinweise des Nutzers:\n- Thema umbenannt");
    expect(notes).toContain(ANNOTATION_RULE);
    expect(cardsPrompt({ moduleTitle: "M", documentTitle: "D", batch: b, count: 4 })).toContain("Warum negativ?");
    expect(notesPrompt({ documentTitle: "D", kind: "lecture", batch, part: 1, parts: 1 })).not.toContain("Hinweise des Nutzers");
    expect(explanationPrompt({ topicTitle: "T", keyPoints: [], sourceText: "x", hints: "- Markiert (S. 1): „y“" })).toContain("- Markiert (S. 1)");
    expect(imagePrompt({ fileTitle: "T", ocrText: "", hints: "- Markiert (S. 1): „y“" })).toContain(ANNOTATION_RULE);
    expect(chatUserPrompt({ question: "?", sources: [], history: [], moduleOutline: "", annotations: "- Markiert (S. 1): „y“" })).toContain("in der geöffneten Datei");
  });

  it("Ergänzung hängt nur an und lässt Fassung, Modell und Tiefe stehen", () => {
    const doc = deep({ id: "d", relativePath: "a.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 }, contentHash: "aa", pageCount: 6, title: "T", usedOCR: false, keywords: [], topics: [], analyzedAt: "",
      notes: { overview: "", digests: [], importantPoints: [], definitions: [], formulas: [], tasks: [], examHints: [] } } as IndexedDocument);
    expect(needsSupplement(doc, emptyDoc())).toBe(false);
    expect(needsSupplement(doc, marked)).toBe(true);
    expect(supplementSpecs(doc, newAnnotationKeys(doc, marked)).map((s) => s.firstPage)).toEqual([1, 4]);
    let n = 0;
    const out = applySupplement(doc, [{ summaries: ["Neue Kurzfassung"], keyPoints: [{ text: "Vorhandener Punkt!", pageIndex: 1 }, { text: "Neuer Punkt", pageIndex: 1 }], terms: [{ term: "Regelabweichung", explanation: "Differenz aus w und y.", pageIndex: 1 }] }],
      [{ type: "basic", front: "Vorhandene Frage?", back: "x", tags: [], pageIndex: 1 }, { type: "basic", front: "Neue Frage?", back: "y", tags: [], pageIndex: 1 }], annotationKeys(marked), () => `n${n++}`);
    expect(out.notes!.aiKeyPoints!.map((k) => k.text)).toEqual(["Vorhandener Punkt", "Neuer Punkt"]);
    expect(out.notes!.aiCards!.map((c) => c.front)).toEqual(["Vorhandene Frage?", "Neue Frage?"]);
    expect(out.notes).toMatchObject({ aiOverview: "Sehr gute Fassung.", aiModel: "Claude (einmalige Tiefenanalyse)", aiDepth: "deep", aiRefinedAt: at });
    expect(needsSupplement(out, marked)).toBe(false);
    // Löschen löst nichts aus.
    expect(needsSupplement(out, emptyDoc())).toBe(false);
  });

  it("Nachtlauf: fertige Datei bleibt unangetastet, neue Markierungen werden nur ergänzt", async () => {
    const t = await setup("nacht");
    const before = structuredClone(t.index().documents[0]);
    await t.run();
    expect(t.prompts).toEqual([]);
    expect(t.index().documents[0]).toEqual(before);

    t.annotate({ ...emptyDoc(), comments: [{ id: "c", pageIndex: 1, x: 0, y: 0, text: "Was heißt das?", createdAt: at }] });
    await t.run();
    expect(t.prompts).toHaveLength(2);
    expect(t.prompts[0]).toContain("Sie ist schon ausgewertet");
    expect(t.prompts[0]).toContain("Was heißt das?");
    expect(t.prompts[0]).toContain("Maschenregel");
    expect(t.prompts[0]).not.toContain("Ohmsches Gesetz: Spannung");
    const after = t.index().documents[0].notes!;
    expect(after).toMatchObject({ aiOverview: "Sehr gute Fassung.", aiModel: "Claude (einmalige Tiefenanalyse)", aiDepth: "deep", aiRefinedAt: at });
    expect(after.aiKeyPoints!.map((k) => k.text)).toEqual(["Vorhandener Punkt", "Maschenregel: Die Summe aller Spannungen ist null."]);
    expect(after.aiCards).toHaveLength(2);
    // Beim nächsten Lauf ist nichts mehr zu tun.
    await t.run();
    expect(t.prompts).toHaveLength(2);
  }, 60_000);

  it("ganze Auswertung bekommt die Hinweise mit und merkt sich ihren Stand", async () => {
    const t = await setup("voll", false);
    t.annotate({ ...emptyDoc(), comments: [{ id: "c", pageIndex: 1, x: 0, y: 0, text: "Was heißt das?", createdAt: at }] });
    await t.run();
    expect(t.prompts[0]).toContain("- Kommentar des Nutzers (S. 2): Was heißt das?");
    const d = t.index().documents[0];
    expect(d.notes!.aiAnnotationKeys).toEqual([`1:${shortHash("comment|Was heißt das?")}`]);
    expect(isFinal(d)).toBe(true);
    const n = t.prompts.length;
    await t.run();
    expect(t.prompts).toHaveLength(n);
  }, 60_000);
});

/** Wie das Importskript: fertige Tiefenanalyse eines externen Modells. */
function deep(d: IndexedDocument): IndexedDocument {
  return { ...d, notes: { ...d.notes!, aiOverview: "Sehr gute Fassung.", aiModel: "Claude (einmalige Tiefenanalyse)", aiDepth: "deep", aiRefinedAt: at, aiSourceHash: d.contentHash,
    aiKeyPoints: [{ id: "k", text: "Vorhandener Punkt", kind: "keyPoint", pageIndex: 1, score: 1 }], aiCards: [{ type: "basic", front: "Vorhandene Frage?", back: "x", tags: [], pageIndex: 1 }] } };
}

/** Echtes PDF, echter `AIService`, nur der Server ist nachgestellt. */
async function setup(name: string, finished = true) {
  const dir = path.join(tmp, name); fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, "VL1.pdf"), makePDF([
    [{ text: "1 Ohmsches Gesetz", size: 20, bold: true }, { text: "Die Spannung U an einem Widerstand R ist proportional zum Strom I. Es gilt U = R * I.", size: 11 }],
    [{ text: "2 Kirchhoffsche Regeln", size: 20, bold: true }, { text: "Maschenregel: Die Summe aller Spannungen in einer Masche ist null.", size: 11 }],
  ]));
  const { document } = await analyzeFile({ filePath: path.join(dir, "VL1.pdf"), type: "pdf", build: { fileName: "VL1.pdf", relativePath: "VL1.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 }, moduleName: "ET" } });
  const doc = { ...document, contentHash: "aa" };
  let idx = { moduleID: "m1", documents: [finished ? deep(doc) : doc] } as unknown as ModuleIndex;
  let a = emptyAnnotations("m1");
  const prompts: string[] = [];
  vi.stubGlobal("fetch", async (url: string, init?: { body?: string }) => {
    const reply = (o: unknown) => ({ ok: true, status: 200, text: async () => JSON.stringify(o) });
    if (!String(url).endsWith("/api/chat")) return reply({ capabilities: ["completion"] });
    const prompt: string = JSON.parse(init!.body!).messages[1].content;
    prompts.push(prompt);
    const content = prompt.includes("hochwertige Lernkarten")
      ? { cards: [{ type: "basic", front: "Was besagt die Maschenregel?", back: "Die Summe aller Spannungen in einer Masche ist null.", tags: [], page: 2 }] }
      : { sections: [{ n: 1, summary: "", keyPoints: ["Maschenregel: Die Summe aller Spannungen ist null."] }], terms: [], overview: "Das Dokument behandelt das ohmsche Gesetz und die Maschenregel.", examFocus: [] };
    return reply({ message: { content: JSON.stringify(content) }, done: true });
  });
  const settings = { ...defaultLocalAI(), provider: "ollama" as const, model: "klein", vision: false, nightModel: "gross" };
  const ai = new AIService({
    settings: () => settings, resolveModule: () => ({ dir, name: "ET" }), loadIndex: () => structuredClone(idx), saveIndex: (i) => { idx = i; },
    emitIndex() {}, emitActivity() {}, analysisBusy: () => false, currentModule: () => null, log() {}, annotations: () => a,
  });
  ai.setScheduled(Date.now() + 3_600_000);
  return {
    prompts, index: () => idx, annotate: (d: DocAnnotations) => { a = { ...a, documents: { "VL1.pdf": d } }; },
    run: async () => { ai.schedule("m1"); while (ai.busy) await new Promise((r) => setTimeout(r, 10)); },
  };
}
