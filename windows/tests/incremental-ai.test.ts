// Inhalts-Hash, Wiedererkennung umbenannter Dateien und Schutz fertiger KI-Auswertungen.
// Gegenstück: `UniSheetsTests/IncrementalAITests.swift`.
import { afterAll, describe, expect, it } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { sha256File } from "../src/main/hash";
import { AnalysisService } from "../src/main/analysis-service";
import { needsNightUpgrade, needsNightWork } from "../src/main/ai-service";
import { JSONStore } from "../src/main/store";
import { clearRefinement, isFinal, mergeChatContext, needsAIRefinement, type ChatContextMove } from "../src/core/localai";
import { makeStudyGuide, mergedFormulas, renameProgressPaths } from "../src/core/studyguide";
import { renameAnnotationPaths, emptyAnnotations, emptyDoc } from "../src/core/annotations";
import { emptyLayout } from "../src/core/layout";
import { addNote, createDeck, emptyStore, renameCardPaths } from "../src/core/cards";
import type { IndexedDocument, ModuleIndex } from "../src/core/types";
import { makePDF } from "./helpers";

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-incr-"));
afterAll(() => fs.rmSync(tmp, { recursive: true, force: true }));

const lecture = (topic = "Regelkreis") => makePDF([[{ text: topic, size: 26, bold: true },
  { text: `Ein ${topic} ist ein geschlossener Wirkungsablauf mit Rückführung.`, size: 14 },
  { text: "Die Regelabweichung ist die Differenz aus Sollwert und Istwert.", size: 14 }]]);

/** Wie das Importskript: KI-Felder eines externen Modells mit voller Tiefe. */
const imported = (d: IndexedDocument): IndexedDocument => ({ ...d,
  topics: d.topics.map((t, i) => (i === 0 ? { ...t, aiExplanation: "Erklärung der KI." } : t)),
  notes: { ...d.notes!, aiOverview: "Sehr gute Fassung.", aiModel: "Claude (einmalige Tiefenanalyse)", aiDepth: "deep", aiRefinedAt: "2026-09-21T00:00:00Z", aiSourceHash: d.contentHash,
    aiFormulas: [{ id: "f", expression: "e = w - y", label: "Regelabweichung", symbols: ["w: Sollwert"], pageIndex: 0 }],
    digests: d.notes!.digests.map((g, i) => (i === 0 ? { ...g, aiSummary: "Kurzfassung der KI." } : g)) } });

function setup(name: string) {
  const mod = path.join(tmp, name, "Semester", "Modul");
  fs.mkdirSync(mod, { recursive: true });
  const store = new JSONStore(path.join(tmp, name, "data"));
  const moves: ChatContextMove[] = []; const renames: Record<string, string>[] = []; const read: string[] = [];
  let done: (() => void) | null = null;
  const svc = new AnalysisService(store, {
    resolveModule: () => ({ dir: mod, name: "RT" }), emitPhase() {}, emitIndex() {}, log() {}, aiNotes: false,
    onModuleDone: () => done?.(), renamePaths: (_id, r) => renames.push(r),
    saveChatContexts: (_id, contexts, _keep, m) => { read.push(...Object.keys(contexts)); moves.push(...m); },
  });
  const run = async (full = false) => {
    read.length = 0; moves.length = 0; renames.length = 0;
    await new Promise<void>((r) => { done = r; svc.enqueue("m1", { full }); });
    return svc.loadIndex("m1") as ModuleIndex;
  };
  return { mod, svc, run, read, moves, renames, file: (n: string) => path.join(mod, n) };
}
const touch = (f: string, s = 120) => { const t = new Date(Date.now() + s * 1000); fs.utimesSync(f, t, t); };

describe("Inkrementelle Analyse über den Inhalts-Hash", () => {
  it("Hash: SHA-256 aller Bytes, hexadezimal und klein", async () => {
    const f = path.join(tmp, "a.bin");
    fs.writeFileSync(f, "abc");
    expect(await sha256File(f)).toBe("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    expect(await sha256File(path.join(tmp, "fehlt"))).toBeNull();
  });

  it("gleicher Inhalt: nicht neu gelesen, KI-Felder bleiben; umbenannt: ID, Notizen und Titel ziehen mit", async () => {
    const t = setup("gleich");
    fs.writeFileSync(t.file("VL1 Regelkreis.pdf"), lecture());
    const idx = await t.run();
    expect(idx.documents[0].contentHash).toBe(await sha256File(t.file("VL1 Regelkreis.pdf")));
    idx.documents = idx.documents.map(imported); t.svc.saveIndex(idx);

    touch(t.file("VL1 Regelkreis.pdf"));
    const touched = await t.run();
    expect(t.read).toEqual([]);
    expect(touched.documents[0].notes).toEqual(idx.documents[0].notes);
    expect(touched.documents[0].fingerprint).not.toEqual(idx.documents[0].fingerprint);
    expect(t.moves.map((m) => m.to)).toEqual(["VL1 Regelkreis.pdf"]);
    expect(t.renames).toEqual([]);

    fs.mkdirSync(t.file("Alt"));
    fs.renameSync(t.file("VL1 Regelkreis.pdf"), t.file("Alt/VL7 Rückkopplung.pdf"));
    const moved = await t.run();
    expect(t.read).toEqual([]);
    expect(moved.documents).toHaveLength(1);
    expect(moved.documents[0]).toMatchObject({ id: idx.documents[0].id, relativePath: "Alt/VL7 Rückkopplung.pdf", sequenceNumber: 7, displayTitle: "Rückkopplung" });
    expect(moved.documents[0].notes).toEqual(idx.documents[0].notes);
    expect(t.renames).toEqual([{ "VL1 Regelkreis.pdf": "Alt/VL7 Rückkopplung.pdf" }]);

    fs.writeFileSync(t.file("Alt/VL7 Rückkopplung.pdf"), lecture("Sensor")); touch(t.file("Alt/VL7 Rückkopplung.pdf"), 300);
    const edited = await t.run();
    expect(t.read).toEqual(["Alt/VL7 Rückkopplung.pdf"]);
    expect(edited.documents[0].notes?.aiRefinedAt).toBeUndefined();
    expect(edited.documents[0].id).toBe(idx.documents[0].id);
  }, 60_000);

  it("alter Name neu belegt: keine doppelten IDs", async () => {
    const t = setup("ersetzt");
    fs.writeFileSync(t.file("VL1.pdf"), lecture());
    const first = await t.run();
    fs.renameSync(t.file("VL1.pdf"), t.file("VL1 alt.pdf"));
    fs.writeFileSync(t.file("VL1.pdf"), lecture("Sensor")); touch(t.file("VL1.pdf"));
    const second = await t.run();
    expect(t.read).toEqual(["VL1.pdf"]);
    expect(second.documents.find((d) => d.relativePath === "VL1 alt.pdf")?.id).toBe(first.documents[0].id);
    expect(new Set(second.documents.map((d) => d.id)).size).toBe(2);
  }, 60_000);

  it("„Modul neu analysieren“ liest neu und behält die KI-Felder", async () => {
    const t = setup("neu");
    fs.writeFileSync(t.file("VL1 Regelkreis.pdf"), lecture());
    const idx = await t.run();
    idx.documents = idx.documents.map(imported); t.svc.saveIndex(idx);
    const d = (await t.run(true)).documents[0];
    expect(t.read).toEqual(["VL1 Regelkreis.pdf"]);
    expect(d.id).toBe(idx.documents[0].id);
    expect(d.topics[0].id).not.toBe(idx.documents[0].topics[0].id);
    expect(d.topics[0].aiExplanation).toBe("Erklärung der KI.");
    expect(d.notes?.digests[0].aiSummary).toBe("Kurzfassung der KI.");
    expect(d.notes).toMatchObject({ aiOverview: "Sehr gute Fassung.", aiSourceHash: d.contentHash });
    expect(isFinal(d)).toBe(true);
  }, 60_000);

  it("ältere Indizes: Hash wird einmal nachgerechnet, KI-Felder bleiben", async () => {
    const t = setup("alt");
    fs.writeFileSync(t.file("VL1.pdf"), lecture());
    const idx = await t.run();
    idx.documents = idx.documents.map(imported);
    delete idx.documents[0].contentHash; delete idx.documents[0].notes!.aiSourceHash;
    t.svc.saveIndex(idx);
    expect(isFinal(t.svc.loadIndex("m1")!.documents[0])).toBe(true);
    const d = (await t.run()).documents[0];
    expect(t.read).toEqual([]);
    expect(d.contentHash).toHaveLength(64);
    expect(d.notes).toMatchObject({ aiSourceHash: d.contentHash, aiOverview: "Sehr gute Fassung." });
  }, 60_000);

  it("fertige Tiefenanalysen (auch importierte) überspringt jeder Lauf", () => {
    const base = { id: "d", relativePath: "VL1.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 }, pageCount: 3, title: "T", usedOCR: false, keywords: [], topics: [], analyzedAt: "", contentHash: "aa",
      notes: { overview: "", digests: [], importantPoints: [], definitions: [], formulas: [], tasks: [], examHints: [] } } as IndexedDocument;
    const doc = imported(base), plan = { model: "qwen3.5:9b", deep: true, cards: true, upgrade: true };
    expect(needsNightWork(doc, plan)).toBe(false);
    expect(needsNightUpgrade(doc, plan.model)).toBe(false);
    expect(needsAIRefinement(doc)).toBe(false);
    expect(needsNightWork({ ...doc, notes: { ...doc.notes!, aiDepth: undefined } }, plan)).toBe(true);
    const stale = { ...doc, contentHash: "bb" };
    expect(isFinal(stale)).toBe(false);
    expect(needsAIRefinement(stale)).toBe(true);
    const cleared = clearRefinement(doc);
    expect(needsAIRefinement(cleared)).toBe(true);
    expect(Object.keys(cleared.notes!).filter((k) => k.startsWith("ai"))).toEqual([]);
  });

  it("KI-Formeln zuerst, ohne Dubletten", () => {
    const f = (expression: string) => ({ id: expression, expression, symbols: [], pageIndex: 0 });
    expect(mergedFormulas([f("U = R · I")], [f("U=R*I"), f("P = U · I")]).map((x) => x.expression)).toEqual(["U = R · I", "P = U · I"]);
    expect(mergedFormulas(undefined, [f("a")])).toHaveLength(1);
  });

  it("vollständig ausgewertete Dateien: Lernzettel zeigt nur die KI-Fassung, „Original“ alles", () => {
    const topic = (title: string, aiExplanation?: string) => ({ id: title, title, level: 0, documentID: "d", pageIndex: 0, keyPoints: [], subtopics: [], aiExplanation });
    const term = (t: string, explanation: string) => ({ id: t, term: t, explanation, pageIndex: 0 });
    const f = (expression: string) => ({ id: expression, expression, symbols: [], pageIndex: 0 });
    const point = { id: "k", text: "Feldschwächung senkt das Moment.", kind: "keyPoint", pageIndex: 0, score: 1 };
    const d = { id: "d", relativePath: "VL_1.pdf", fileType: "pdf", kind: "lecture", title: "Antrieb", pageCount: 1, keywords: ["Elektrische", "Pause"],
      topics: [topic("Kurze Pause"), topic("Feldschwächung", "Über der Eckdrehzahl sinkt der Fluss.")],
      notes: { overview: "", digests: [], importantPoints: [], tasks: [], examHints: [], definitions: [term("Anmeldeschluss", "Anmeldeschluss ist der 14.11.")], formulas: [f("Kosten = 18")],
        aiTerms: [term("Feldschwächung", "Betrieb oberhalb der Eckdrehzahl.")], aiFormulas: [f("P = M · ω")], aiKeyPoints: [point], aiExamFocus: ["Feldschwächung erklären können"], aiRefinedAt: "x", aiDepth: "deep" } } as unknown as IndexedDocument;
    const source = { ...d, id: "q", relativePath: "Quelle.pdf", topics: [topic("Impressum")], notes: { ...d.notes!, aiKeyPoints: [], aiTerms: [], aiFormulas: [] } };
    const index = (documents: IndexedDocument[]) => ({ schemaVersion: 3, moduleNodeID: "m", mode: "unstructured", modeIsUserDefined: false, documents, groups: [], examDate: null, lastAnalyzedAt: null }) as ModuleIndex;
    const topics = (g: ReturnType<typeof makeStudyGuide>) => g.chapters.flatMap((c) => c.documents).flatMap((x) => x.topics).map((t) => t.title);
    const g = makeStudyGuide(index([d, source]), "EM");
    expect(g.glossary.map((x) => x.definition.term)).toEqual(["Feldschwächung"]);
    expect(g.formulas.map((x) => x.formula.expression)).toEqual(["P = M · ω"]);
    expect(topics(g)).toEqual(["Feldschwächung"]);
    expect(g.focus.map((x) => x.term)).toEqual(["Feldschwächung"]);
    const original = makeStudyGuide(index([d, source]), "EM", false);
    expect(original.glossary.map((x) => x.definition.term)).toEqual(["Anmeldeschluss"]);
    expect(topics(original)).toHaveLength(3);
    expect(makeStudyGuide(index([{ ...d, notes: { ...d.notes!, aiDepth: undefined } }, source]), "EM").glossary).toHaveLength(2);
  });

  it("Chat-Kontext, Ergänzungen, Lernstand und Karten ziehen mit um", () => {
    const ctx = mergeChatContext({ version: 1, documents: { "a.pdf": { size: 5, modifiedAt: 1000, passages: [{ page: 0, text: "Text" }] } } }, {}, new Set(["b.pdf"]), [{ from: "a.pdf", to: "b.pdf", size: 5, modifiedAt: 9000 }]);
    expect(ctx.documents).toEqual({ "b.pdf": { size: 5, modifiedAt: 9000, passages: [{ page: 0, text: "Text" }] } });

    const r = { "a.pdf": "neu/b.pdf" };
    const a = renameAnnotationPaths({ ...emptyAnnotations("m"), documents: { "a.pdf": { ...emptyDoc(), hiddenTopics: ["x"] }, "c.pdf": { ...emptyDoc(), hiddenTopics: ["y"] } },
      layout: { ...emptyLayout(), docTitles: { "a.pdf": "Mein Titel" }, docOrder: { s: ["c.pdf", "a.pdf"] }, hiddenDocuments: ["a.pdf"] } }, r);
    expect(Object.keys(a.documents).sort()).toEqual(["c.pdf", "neu/b.pdf"]);
    expect(a.layout).toMatchObject({ docTitles: { "neu/b.pdf": "Mein Titel" }, docOrder: { s: ["c.pdf", "neu/b.pdf"] }, hiddenDocuments: ["neu/b.pdf"] });

    const p = renameProgressPaths({ moduleNodeID: "m", topics: { "a.pdf#regelkreis": "understood", "c.pdf#x": "review" }, cards: {}, doneTasks: ["a.pdf#aufgabe-1"] }, r);
    expect(p.topics).toEqual({ "neu/b.pdf#regelkreis": "understood", "c.pdf#x": "review" });
    expect(p.doneTasks).toEqual(["neu/b.pdf#aufgabe-1"]);

    const { store, deck } = createDeck(emptyStore(), { title: "RT", moduleID: "m" }, 0);
    const s = renameCardPaths(addNote(store, { deckID: deck.id, type: "basic", front: "Frage?", back: "Antwort", source: { moduleID: "M", documentPath: "a.pdf" } }, 0).store, "m", r);
    expect(s.cards[0].source?.documentPath).toBe("neu/b.pdf");
  });
});
