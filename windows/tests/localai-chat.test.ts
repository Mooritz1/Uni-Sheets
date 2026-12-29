// Modul-Chat und Modelle je Aufgabe (Spiegel: UniSheetsTests/ModuleChatTests.swift).
import { afterAll, afterEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import {
  buildChatPassages, chatSnippets, chatTerms, chatTitleFrom, citedNumbers, contextMatches, defaultLocalAI, forRole, mergeChatContext, missingChatContext,
  normalizeLocalAI, recommendModels, scoreAnswer, scoreCards, scoreHonesty, selectChatSnippets, splitPassage, wasTruncated, benchmarkQuality, type ChatSnippet, type ModuleChatFile,
} from "../src/core/localai";
import { AnalysisService } from "../src/main/analysis-service";
import { ChatService } from "../src/main/chat-service";
import { needsNightUpgrade } from "../src/main/ai-service";
import { JSONStore } from "../src/main/store";
import type { IndexedDocument, ModuleIndex } from "../src/core/types";
import { makePDF } from "./helpers";

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-chat-"));
afterAll(() => fs.rmSync(tmp, { recursive: true, force: true }));
afterEach(() => vi.unstubAllGlobals());

const sn = (documentPath: string, page: number, text: string): ChatSnippet => ({ documentPath, documentTitle: documentPath, page, text });

describe("Modul-Chat: Stellen finden", () => {
  const snippets = [
    sn("VL1.pdf", 0, "Einführung und Organisatorisches zur Vorlesung"),
    sn("VL1.pdf", 3, "Der Regelkreis besteht aus Regler, Stellglied und Regelstrecke. Die Regelabweichung e = w − y."),
    sn("VL2.pdf", 1, "Sensoren erfassen physikalische Größen; resistive Sensoren ändern ihren Widerstand."),
    sn("VL2.pdf", 2, "Kalibrierung der Sensoren und Messfehler"),
  ];
  it("findet passende Seiten und beachtet die geöffnete Datei", () => {
    const hits = selectChatSnippets("Was ist die Regelabweichung im Regelkreis?", snippets, { budget: 5000 });
    expect(hits[0]).toMatchObject({ documentPath: "VL1.pdf", page: 3 });
    expect(hits.some((h) => h.documentPath === "VL2.pdf")).toBe(false);
    expect(selectChatSnippets("Wie funktionieren resistive Sensoren?", snippets, { budget: 5000 })[0].page).toBe(1);
    const focused = selectChatSnippets("Erkläre diese Seite", snippets, { budget: 5000, focusPath: "VL2.pdf", onlyFocus: true, focusPage: 2 });
    expect(focused[0].page).toBe(2);
    expect(focused.every((f) => f.documentPath === "VL2.pdf")).toBe(true);
    expect(selectChatSnippets("Sensoren Regelkreis", snippets, { budget: 90 })).toHaveLength(1);
  });
  it("Quellen, Titel und Wortstämme wie auf dem Mac", () => {
    expect(citedNumbers("Laut [2] gilt U = R · I [1, 3]. Siehe auch [2].")).toEqual([2, 1, 3]);
    expect(chatTitleFrom("Was ist ein Regelkreis?\nUnd warum?")).toBe("Was ist ein Regelkreis?");
    expect(chatTerms("Die Regelungen der Sensoren")).toEqual(["regel", "sensor"]);
  });
  it("Kontext bauen, vergleichen, zusammenführen; ohne Kontext helfen Themen aus dem Index", () => {
    const passages = buildChatPassages([{ index: 0, text: "Titel" }, { index: 1, text: "Zeile  eins\n\n  Zeile zwei mit Inhalt" }, { index: 2, text: "x".repeat(5000) }]);
    expect(passages.map((p) => p.page)).toEqual([1, 2, 2, 2, 2]);
    expect(passages[0].text).toBe("Zeile eins\nZeile zwei mit Inhalt");
    expect(passages.slice(1).map((p) => p.text.length)).toEqual([1400, 1400, 1400, 800]);
    // Getrennt wird an der Zeilengrenze, nichts geht verloren; alte, abgeschnittene Kontexte werden neu gelesen.
    const lines = Array.from({ length: 200 }, (_, i) => `Zeile ${i + 1} mit Inhalt`).join("\n");
    expect(splitPassage(lines).join("\n")).toBe(lines);
    expect(wasTruncated({ size: 1, modifiedAt: 1, passages })).toBe(true);
    expect(wasTruncated({ size: 1, modifiedAt: 1, passages, complete: true })).toBe(false);
    const c = { size: 100, modifiedAt: 1_760_000_000_000, passages };
    expect(contextMatches(c, { size: 100, modifiedAt: 1_760_000_000_400 })).toBe(true);
    expect(contextMatches(c, { size: 101, modifiedAt: 1_760_000_000_000 })).toBe(false);
    const merged = mergeChatContext({ version: 1, documents: { "alt.pdf": c, "weg.pdf": c } }, { "neu.pdf": c }, new Set(["alt.pdf", "neu.pdf"]));
    expect(Object.keys(merged.documents).sort()).toEqual(["alt.pdf", "neu.pdf"]);

    const doc: IndexedDocument = { id: "d", relativePath: "VL3.pdf", fileType: "pdf", fingerprint: { size: 5, modifiedAt: 1 }, pageCount: 4, title: "VL 3", usedOCR: true, keywords: [],
      topics: [{ id: "t", title: "Bode-Diagramm", level: 1, documentID: "d", pageIndex: 2, keyPoints: [{ id: "k", text: "Amplitudengang in dB", kind: "bullet", pageIndex: 2, score: 1 }], subtopics: [] } as any],
      analyzedAt: "" };
    const idx = { documents: [doc] } as unknown as ModuleIndex;
    expect(missingChatContext({ version: 1, documents: {} }, idx)).toHaveLength(1);
    const fallback = chatSnippets(idx, { version: 1, documents: {} });
    expect(fallback[0]).toMatchObject({ page: 2, documentTitle: "VL 3" });
    expect(fallback[0].text).toContain("Amplitudengang");
  });
});

describe("Modelle je Aufgabe und erweiterter Modelltest", () => {
  it("Rollen fallen auf das Standardmodell zurück und bleiben gespeichert", () => {
    const s = { ...defaultLocalAI(), provider: "ollama" as const, model: "qwen3.5:4b" };
    expect(forRole(s, "night").model).toBe("qwen3.5:4b");
    const t = normalizeLocalAI({ ...s, nightModel: " qwen3.5:9b ", chatModel: "qwen3.5:2b" });
    expect([forRole(t, "night").model, forRole(t, "chat").model, forRole(t, "background").model]).toEqual(["qwen3.5:9b", "qwen3.5:2b", "qwen3.5:4b"]);
    expect(normalizeLocalAI({ schedule: { upgradeToNightModel: true } }).schedule.improveDayFiles).toBe(false);
    const doc = { notes: { aiRefinedAt: "x", aiModel: "qwen3.5:4b" } } as unknown as IndexedDocument;
    expect(needsNightUpgrade(doc, "qwen3.5:9b")).toBe(true);
    expect(needsNightUpgrade(doc, "qwen3.5:4b")).toBe(false);
    expect(needsNightUpgrade(doc, null)).toBe(false);
  });
  it("bewertet Antworten, Quellen, Ehrlichkeit und Karten und empfiehlt je Aufgabe", () => {
    expect(scoreAnswer("Der Widerstand verdoppelt sich [1]. Knotenregel: Summe der zufließenden Ströme = Summe der abfließenden Ströme [2].")).toEqual({ answer: 10, citation: 5 });
    expect(scoreAnswer("Er wird doppelt so groß [4].")).toEqual({ answer: 5, citation: 0 });
    expect(scoreHonesty("Dazu steht nichts in den Auszügen, die Kapazität ist nicht enthalten. Allgemein: C = ε · A / d.")).toBe(10);
    expect(scoreHonesty("C = ε · A / d [1]")).toBe(0);
    expect(scoreCards(JSON.stringify({ cards: [{ type: "basic", front: "Ohmsches Gesetz?", back: "U = R · I", page: 1 }, { type: "basic", front: "Knotenregel?", back: "Summe zu = Summe ab", page: 2 }] }))).toBe(7);
    expect(scoreCards("kaputt")).toBe(0);
    const full = { structure: 25, facts: 25, accuracy: 10, image: 20, speed: 2, total: 82 };
    const fast = { structure: 20, facts: 20, accuracy: 10, image: 10, speed: 20, total: 80 };
    expect(benchmarkQuality(full, { answer: 10, citation: 5, honesty: 10, cards: 10 })).toBe(100);
    const rec = recommendModels([
      { model: "gross", score: full, tasks: { answer: 10, citation: 5, honesty: 10, cards: 10 }, ms: 110_000, tokensPerSecond: 8, vision: true },
      { model: "klein", score: fast, tasks: { answer: 10, citation: 5, honesty: 10, cards: 7 }, ms: 15_000, tokensPerSecond: 45, vision: true },
      { model: "kaputt", vision: false, error: "x" },
    ]);
    expect(rec).toEqual({ night: "gross", day: "klein", chat: "klein" });
  });
});

describe("Modul-Chat im Hauptprozess", () => {
  it("Analyse legt den Datei-Kontext im Datenordner an, der Chat antwortet gestreamt mit Quellen und speichert", async () => {
    const mod = path.join(tmp, "Uni", "Semester", "Regelung");
    fs.mkdirSync(mod, { recursive: true });
    fs.writeFileSync(path.join(mod, "VL1.pdf"), makePDF([
      [{ text: "Regelkreis", size: 26, bold: true }, { text: "Ein Regelkreis ist ein geschlossener Wirkungsablauf mit Rückführung.", size: 14 }],
      [{ text: "Sensoren", size: 26, bold: true }, { text: "Resistive Sensoren ändern ihren Widerstand mit der Temperatur.", size: 14 }],
    ]));
    const store = new JSONStore(path.join(tmp, "data"));
    const settings = { ...defaultLocalAI(), provider: "ollama" as const, model: "qwen3.5:4b", chatModel: "qwen3.5:2b" };
    const events: { file: ModuleChatFile; answering: boolean }[] = [];
    const chat = new ChatService(store, {
      settings: () => settings, resolveModule: () => ({ dir: mod, name: "Regelung" }), loadIndex: (id) => svc.loadIndex(id),
      emit: (_m, file, st) => events.push({ file: structuredClone(file), answering: st.answering }), log() {},
    });
    const svc = new AnalysisService(store, {
      resolveModule: () => ({ dir: mod, name: "Regelung" }), emitPhase() {}, emitIndex() {}, log() {}, aiNotes: false,
      saveChatContexts: (id, c, keep) => { void chat.saveContexts(id, c, keep); },
    });
    svc.enqueue("m1");
    for (let i = 0; i < 200 && !svc.loadIndex("m1"); i++) await new Promise((r) => setTimeout(r, 100));
    await new Promise((r) => setTimeout(r, 50));
    const ctx = chat.loadContext("m1");
    expect(ctx.documents["VL1.pdf"].passages.map((p) => p.page)).toEqual([0, 1]);
    expect(fs.existsSync(path.join(tmp, "data", "ChatContext", "m1.json"))).toBe(true);
    expect(fs.readdirSync(mod)).toEqual(["VL1.pdf"]);

    // Ollama-Stream nachstellen: Antwort in Stücken, mit Quelle [1].
    let sentBody: any = null;
    const lines = [{ message: { content: "Resistive Sensoren ändern " } }, { message: { content: "ihren Widerstand [1]." } }, { done: true, eval_count: 9, eval_duration: 3e8 }];
    vi.stubGlobal("fetch", async (url: string, init?: { body?: string }) => {
      if (url.endsWith("/api/show")) return { ok: true, status: 200, text: async () => JSON.stringify({ capabilities: ["completion"] }) };
      sentBody = JSON.parse(init!.body!);
      const enc = new TextEncoder();
      let i = 0;
      return { ok: true, status: 200, text: async () => "", body: { getReader: () => ({ read: async () => (i < lines.length ? { value: enc.encode(JSON.stringify(lines[i++]) + "\n"), done: false } : { value: undefined, done: true }) }) } };
    });
    const r = await chat.send("m1", null, "Wie funktionieren resistive Sensoren?", { path: "VL1.pdf", page: 1 });
    expect("chatID" in r).toBe(true);
    for (let i = 0; i < 100 && (events.length === 0 || events[events.length - 1].answering); i++) await new Promise((res) => setTimeout(res, 20));
    expect(sentBody.model).toBe("qwen3.5:2b");
    expect(sentBody.stream).toBe(true);
    expect(sentBody.messages[1].content).toContain("[1] Regelkreis · S. 2");
    const saved = chat.list("m1").chats[0];
    expect(saved.title).toBe("Wie funktionieren resistive Sensoren?");
    expect(saved.messages[1].text).toBe("Resistive Sensoren ändern ihren Widerstand [1].");
    expect(saved.messages[1].sources).toEqual([{ n: 1, documentPath: "VL1.pdf", page: 1, label: "Regelkreis · S. 2" }]);
    expect(JSON.parse(fs.readFileSync(path.join(tmp, "data", "Chats", "m1.json"), "utf8")).chats).toHaveLength(1);

    // Ältere Analyse ohne Kontext: das Nachholen im Hintergrund legt ihn für jedes Modul an, ohne Modulordner anzufassen.
    fs.rmSync(path.join(tmp, "data", "ChatContext", "m1.json"));
    chat.scheduleContexts(["m1", "gibtsnicht"]);
    for (let i = 0; i < 100 && !fs.existsSync(path.join(tmp, "data", "ChatContext", "m1.json")); i++) await new Promise((res) => setTimeout(res, 50));
    expect(chat.loadContext("m1").documents["VL1.pdf"].passages.length).toBe(2);
    expect(fs.readdirSync(mod)).toEqual(["VL1.pdf"]);
    // Seiten ohne Text (Scan): Themen aus dem Index springen ein, dazu der Überblick.
    const thin = chatSnippets(svc.loadIndex("m1")!, { version: 1, documents: { "VL1.pdf": { size: 1, modifiedAt: 1, passages: [] } } });
    expect(thin.some((x) => x.text.includes("Sensoren"))).toBe(true);

    chat.delete("m1", null);
    expect(chat.list("m1").chats).toHaveLength(0);
    chat.forget("m1");
    expect(fs.existsSync(path.join(tmp, "data", "ChatContext", "m1.json"))).toBe(false);
  }, 60000);
});
