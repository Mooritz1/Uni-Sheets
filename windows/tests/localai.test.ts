import { describe, expect, it } from "vitest";
import {
  LocalAIClient, LocalAIError, applyRefinement, cardsPrompt, clearRefinement, defaultLocalAI, extractJSON, isConfigured, isLoopbackURL, needsAIRefinement,
  normalizeLocalAI, notesPrompt, ollamaBase, openAIBase, parseCards, parseImage, parseNotes, parseOverview, planBatches, recommendModel, refinementProgress,
  sectionSpecs, fillSections, sameModel, autoModelChoice, ensureModuleDeck, addAICards, aiGenKey, type AIBatch, type FetchLike,
} from "../src/core/localai";
import { normalizeStore } from "../src/core/cards";
import { mergeSettings, type IndexedDocument } from "../src/core/types";

let n = 0; const uid = () => `id${++n}`;

function fakeFetch(routes: Record<string, (body: any) => { status?: number; json?: unknown; text?: string }>) {
  const calls: { url: string; body: any }[] = [];
  const f: FetchLike = async (url, init) => {
    const body = init?.body ? JSON.parse(init.body) : undefined;
    calls.push({ url, body });
    const key = Object.keys(routes).find((k) => url.endsWith(k));
    if (!key) throw Object.assign(new Error("fetch failed"), { cause: { code: "ECONNREFUSED" } });
    const r = routes[key](body);
    const text = r.text ?? JSON.stringify(r.json ?? {});
    return { ok: (r.status ?? 200) < 400, status: r.status ?? 200, text: async () => text };
  };
  return { f, calls };
}

const doc = (over: Partial<IndexedDocument> = {}): IndexedDocument => ({
  id: "d1", relativePath: "VL1.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 }, pageCount: 10, title: "VL1", usedOCR: false, keywords: [],
  topics: [
    { id: "t1", title: "Ohmsches Gesetz", level: 0, documentID: "d1", pageIndex: 2, keyPoints: [], subtopics: [] },
    { id: "t2", title: "Kirchhoff", level: 0, documentID: "d1", pageIndex: 6, keyPoints: [], subtopics: [] },
  ],
  analyzedAt: "2026-12-15T00:00:00Z", kind: "lecture",
  notes: { overview: "Alt", digests: [{ topicID: "t1", title: "Ohmsches Gesetz", pageIndex: 2, summary: "s1" }, { topicID: "t2", title: "Kirchhoff", pageIndex: 6, summary: "s2" }], importantPoints: [], definitions: [], formulas: [], tasks: [], examHints: [] },
  ...over,
});

describe("Lokale KI – Einstellungen", () => {
  it("normalisiert tolerant und ist standardmäßig aus", () => {
    expect(normalizeLocalAI(undefined)).toEqual(defaultLocalAI());
    const s = normalizeLocalAI({ provider: "openai", baseURL: "", model: " qwen3.5:4b ", vision: false, keepAliveMinutes: 999 });
    expect(s.provider).toBe("openai"); expect(s.baseURL).toBe("http://127.0.0.1:1234/v1"); expect(s.model).toBe("qwen3.5:4b");
    expect(s.vision).toBe(false); expect(s.notes).toBe(true); expect(s.keepAliveMinutes).toBe(60);
    expect(normalizeLocalAI({ provider: "cloud" }).provider).toBe("off");
    expect(isConfigured(defaultLocalAI())).toBe(false);
    expect(isConfigured({ ...defaultLocalAI(), provider: "ollama", model: "qwen3.5:4b" })).toBe(true);
  });
  it("alte settings.json ohne localAI bekommt Standardwerte", () => {
    expect(mergeSettings({ appearance: "dark" }).localAI.provider).toBe("off");
  });
  it("erkennt lokale Adressen", () => {
    expect(isLoopbackURL("http://127.0.0.1:11434")).toBe(true);
    expect(isLoopbackURL("http://localhost:1234/v1")).toBe(true);
    expect(isLoopbackURL("http://[::1]:11434")).toBe(true);
    expect(isLoopbackURL("http://192.168.0.5:11434")).toBe(false);
    expect(isLoopbackURL("kaputt")).toBe(false);
  });
  it("empfiehlt Modelle nach Arbeitsspeicher", () => {
    expect(recommendModel(8).id).toBe("qwen3.5:2b");
    expect(recommendModel(16).id).toBe("qwen3.5:4b");
    expect(recommendModel(24).id).toBe("qwen3.5:4b");
    expect(recommendModel(64).id).toBe("qwen3.5:9b");
  });
  it("Basis-URLs werden korrigiert", () => {
    expect(ollamaBase("http://127.0.0.1:11434/v1/")).toBe("http://127.0.0.1:11434");
    expect(openAIBase("http://127.0.0.1:1234")).toBe("http://127.0.0.1:1234/v1");
    expect(openAIBase("http://127.0.0.1:1234/v1")).toBe("http://127.0.0.1:1234/v1");
  });
});

describe("Lokale KI – Client", () => {
  const ollama = { ...defaultLocalAI(), provider: "ollama" as const, model: "qwen3.5:4b" };
  it("Ollama-Status liefert Version und Modelle", async () => {
    const { f } = fakeFetch({ "/api/version": () => ({ json: { version: "0.30.1" } }), "/api/tags": () => ({ json: { models: [{ name: "qwen3.5:4b", size: 3.4e9, details: { parameter_size: "4B" } }] } }) });
    const st = await new LocalAIClient(ollama, f).status();
    expect(st.reachable).toBe(true); expect(st.version).toBe("0.30.1"); expect(st.models[0]).toMatchObject({ name: "qwen3.5:4b", parameterSize: "4B" });
  });
  it("nicht erreichbarer Server wird sauber gemeldet", async () => {
    const st = await new LocalAIClient(ollama, fakeFetch({}).f).status();
    expect(st.reachable).toBe(false); expect(st.error).toMatch(/nicht erreichbar/);
  });
  it("Chat mit Bild, Schema und abgeschaltetem Nachdenken", async () => {
    const { f, calls } = fakeFetch({ "/api/show": () => ({ json: { capabilities: ["completion", "vision", "thinking"] } }), "/api/chat": () => ({ json: { message: { content: "{\"ok\":true}" } } }) });
    const out = await new LocalAIClient(ollama, f).chat({ system: "S", prompt: "P", images: ["AAA"], schema: { type: "object" } });
    expect(out).toBe("{\"ok\":true}");
    const body = calls.find((c) => c.url.endsWith("/api/chat"))!.body;
    expect(body.think).toBe(false); expect(body.format).toEqual({ type: "object" }); expect(body.messages[1].images).toEqual(["AAA"]); expect(body.keep_alive).toBe("2m");
  });
  it("Modell ohne Denkmodus bekommt kein think-Feld", async () => {
    const { f, calls } = fakeFetch({ "/api/show": () => ({ json: { capabilities: ["completion"] } }), "/api/chat": () => ({ json: { message: { content: "x" } } }) });
    await new LocalAIClient(ollama, f).chat({ system: "S", prompt: "P" });
    expect("think" in calls.find((c) => c.url.endsWith("/api/chat"))!.body).toBe(false);
  });
  it("fehlendes Modell → Fehlerart model", async () => {
    const { f } = fakeFetch({ "/api/show": () => ({ status: 404, json: { error: "model not found" } }), "/api/chat": () => ({ status: 404, json: { error: "model 'x' not found" } }) });
    await expect(new LocalAIClient(ollama, f).chat({ system: "S", prompt: "P" })).rejects.toMatchObject({ kind: "model" });
  });
  it("OpenAI-kompatibel: Bilder als data-URL, Rückfall ohne Schema", async () => {
    let first = true;
    const { f, calls } = fakeFetch({ "/v1/chat/completions": () => { if (first) { first = false; return { status: 400, json: { error: { message: "response_format not supported" } } }; } return { json: { choices: [{ message: { content: "{}" } }] } }; } });
    const c = new LocalAIClient({ ...defaultLocalAI(), provider: "openai", baseURL: "http://127.0.0.1:1234", model: "m" }, f);
    expect(await c.chat({ system: "S", prompt: "P", images: ["QQ"], schema: { type: "object" } })).toBe("{}");
    expect(calls[0].body.response_format.type).toBe("json_schema");
    expect(calls[1].body.response_format).toBeUndefined();
    expect(calls[1].body.messages[1].content[1].image_url.url).toBe("data:image/jpeg;base64,QQ");
  });
  it("Download meldet Fortschritt aus NDJSON", async () => {
    const lines = [{ status: "pulling manifest" }, { status: "downloading", total: 100, completed: 50 }, { status: "success" }].map((x) => JSON.stringify(x)).join("\n");
    const { f } = fakeFetch({ "/api/pull": () => ({ text: lines }) });
    const seen: (number | undefined)[] = [];
    await new LocalAIClient(ollama, f).pull("qwen3.5:4b", (p) => seen.push(p.fraction));
    expect(seen).toEqual([undefined, 0.5, undefined]);
    const bad = fakeFetch({ "/api/pull": () => ({ text: JSON.stringify({ error: "pull model manifest: file does not exist" }) }) });
    await expect(new LocalAIClient(ollama, bad.f).pull("gibtsnicht", () => {})).rejects.toBeInstanceOf(LocalAIError);
  });
});

describe("Lokale KI – Planung und Auswertung", () => {
  it("Abschnitte aus Themen, Einleitung und Seitenbereiche", () => {
    const specs = sectionSpecs(doc());
    expect(specs.map((s) => [s.title, s.firstPage, s.lastPage])).toEqual([["Einleitung", 0, 1], ["Ohmsches Gesetz", 2, 5], ["Kirchhoff", 6, 9]]);
    expect(sectionSpecs(doc({ topics: [] })).length).toBe(3);
  });
  it("lange Themen: Unterthemen und Teilung an Seitengrenzen, kein Text geht verloren", () => {
    const sub = (id: string, p: number) => ({ id, title: id, pageIndex: p, keyPoints: [], subtopics: [] });
    const d = doc({ pageCount: 50, topics: [{ ...sub("Alles", 0), subtopics: [sub("A", 2), sub("B", 20), sub("C", 20)] }] as never });
    expect(sectionSpecs(d).map((s) => [s.title, s.firstPage, s.lastPage])).toEqual([["Alles", 0, 1], ["A", 2, 19], ["B", 20, 49]]);
    const texts = Array.from({ length: 50 }, (_, i) => `S${i};`.padEnd(900, "x"));
    const batches = planBatches(fillSections(sectionSpecs(d), texts, 3200), texts.map((t, i) => ({ index: i, chars: t.length, ocr: false })), { vision: false });
    const all = batches.flatMap((b) => b.sections.map((s) => s.text)).join("");
    expect(texts.every((_, i) => all.includes(`S${i};`))).toBe(true);
  });
  it("teilt nach Budget und wählt textarme bzw. gescannte Seiten als Bild", () => {
    const texts = Array.from({ length: 10 }, (_, i) => (i === 3 ? "" : "x".repeat(i === 7 ? 100 : 2000)));
    const sections = fillSections(sectionSpecs(doc()), texts);
    const pages = texts.map((t, i) => ({ index: i, chars: t.length, ocr: i === 8 }));
    const batches = planBatches(sections, pages, { vision: true, budget: { charsPerCall: 6500, charsPerSection: 3200, sectionsPerCall: 6, imagesPerCall: 2 } });
    expect(batches.length).toBe(2);
    expect(batches[0].sections.every((s) => s.text.length <= 3200)).toBe(true);
    expect(batches[1].imagePages).toEqual([7, 8]);
    expect(planBatches(sections, pages, { vision: false }).every((b) => b.imagePages.length === 0)).toBe(true);
  });
  it("liest JSON auch mit Zaun, Text drumherum oder abgeschnitten", () => {
    expect(extractJSON("Hier:\n```json\n{\"a\":1}\n```")).toEqual({ a: 1 });
    expect(extractJSON("{\"sections\":[{\"n\":1,\"summary\":\"Hallo Welt\"},{\"n\":2,\"summ")).toEqual({ sections: [{ n: 1, summary: "Hallo Welt" }, { n: 2 }] });
    expect(extractJSON("gar nichts")).toBeNull();
  });
  const batch: AIBatch = { sections: [{ title: "A", firstPage: 2, lastPage: 5, text: "…", topicID: "t1" }, { title: "B", firstPage: 6, lastPage: 9, text: "…", topicID: "t2" }], imagePages: [] };
  it("Notizen: Kurzfassungen, Stichpunkte, Begriffe mit Seiten", () => {
    const r = parseNotes(JSON.stringify({ sections: [{ n: 2, summary: "**Kirchhoff** sagt, die Summe der Ströme ist null.", keyPoints: ["- Knotenregel: Σ I = 0", "kurz"] }, { n: 1, summary: "Das ohmsche Gesetz verknüpft U, R und I.", keyPoints: ["U = R · I"] }], terms: [{ term: "Widerstand:", explanation: "Maß für die Behinderung des Stromflusses.", page: 3 }, { term: "X", explanation: "zu kurz" }, { term: "Knoten", explanation: "Verbindungspunkt mehrerer Leiter.", page: 99 }] }), batch);
    expect(r.summaries).toEqual(["Das ohmsche Gesetz verknüpft U, R und I.", "Kirchhoff sagt, die Summe der Ströme ist null."]);
    expect(r.keyPoints).toEqual([{ text: "Knotenregel: Σ I = 0", pageIndex: 6 }, { text: "U = R · I", pageIndex: 2 }]);
    expect(r.terms).toEqual([{ term: "Widerstand", explanation: "Maß für die Behinderung des Stromflusses.", pageIndex: 2 }, { term: "Knoten", explanation: "Verbindungspunkt mehrerer Leiter.", pageIndex: 2 }]);
    expect(parseNotes("kaputt", batch).summaries).toEqual([null, null]);
  });
  it("Überblick und Bild", () => {
    expect(parseOverview("{\"overview\":\"Die Vorlesung behandelt Gleichstromnetze und ihre Analyse mit Kirchhoff.\",\"examFocus\":[\"Knotenregel anwenden\",\"x\"]}")).toEqual({ overview: "Die Vorlesung behandelt Gleichstromnetze und ihre Analyse mit Kirchhoff.", examFocus: ["Knotenregel anwenden"] });
    const im = parseImage("{\"title\":\"Tafelbild RC-Glied\",\"overview\":\"Zeigt die Ladekurve eines Kondensators.\",\"keyPoints\":[\"τ = R · C bestimmt die Zeitkonstante\"],\"terms\":[]}");
    expect(im.title).toBe("Tafelbild RC-Glied"); expect(im.keyPoints.length).toBe(1);
  });
  it("Karten: Frage/Antwort, Lückentext, Seiten im Bereich, Unbrauchbares raus", () => {
    const cards = parseCards(JSON.stringify({ cards: [
      { type: "basic", front: "Was besagt das ohmsche Gesetz?", back: "U = R · I", page: 4, tags: ["Ohm"] },
      { type: "cloze", text: "Die {{c1::Knotenregel}} besagt Σ I = 0.", page: 50 },
      { type: "cloze", text: "ohne Lücke" },
      { type: "basic", front: "Kurz", back: "" },
    ] }), batch);
    expect(cards.map((c) => [c.type, c.pageIndex])).toEqual([["basic", 3], ["cloze", 2]]);
    expect(cards[0].tags).toEqual(["Ohm"]);
  });
  it("Prompts enthalten Abschnitte, Seiten und Format", () => {
    const p = notesPrompt({ documentTitle: "VL1", kind: "lecture", batch: { ...batch, imagePages: [3] }, part: 1, parts: 2 });
    expect(p).toContain("[2] B (Seite 7–10)"); expect(p).toContain("Seiten 4"); expect(p).toContain("Teil 1 von 2");
    expect(cardsPrompt({ moduleTitle: "ET", documentTitle: "VL1", batch, count: 8, existingFronts: ["Alt?"] })).toContain("- Alt?");
  });
  it("Übernahme in die Notizen und Zurücksetzen", () => {
    const d = doc();
    expect(needsAIRefinement(d)).toBe(true);
    const sections = fillSections(sectionSpecs(d), Array(10).fill("t"));
    const out = applyRefinement(d, { sections, results: [{ summaries: [null, "KI eins", "KI zwei"], keyPoints: [{ text: "Punkt A", pageIndex: 2 }, { text: "punkt a", pageIndex: 3 }], terms: [{ term: "R", explanation: "Widerstand in Ohm.", pageIndex: 2 }] }], overview: "Neuer Überblick über alles.", examFocus: ["Knotenregel"], model: "qwen3.5:4b" }, new Date("2026-12-15T10:00:00Z"), uid);
    expect(out.notes!.digests.map((x) => x.aiSummary)).toEqual(["KI eins", "KI zwei"]);
    expect(out.notes!.aiKeyPoints!.map((k) => k.text)).toEqual(["Punkt A"]);
    expect(out.notes!.aiTerms![0].term).toBe("R");
    expect(out.notes!.aiOverview).toBe("Neuer Überblick über alles.");
    expect(out.notes!.overview).toBe("Alt");
    expect(needsAIRefinement(out)).toBe(false);
    expect(refinementProgress([out, d])).toEqual({ done: 1, total: 2 });
    const cleared = clearRefinement(out);
    expect(cleared.notes!.aiOverview).toBeUndefined(); expect(cleared.notes!.digests[0].aiSummary).toBeUndefined(); expect(needsAIRefinement(cleared)).toBe(true);
    expect(needsAIRefinement(doc({ kind: "organisational" }))).toBe(false);
    expect(needsAIRefinement(doc({ failed: "x" }))).toBe(false);
  });
});

describe("Lokale KI – Modellverwaltung und Karten", () => {
  const ollama = { ...defaultLocalAI(), provider: "ollama" as const, model: "qwen3.5:4b" };
  it("löscht Modelle per DELETE und liest geladene Modelle", async () => {
    const { f, calls } = fakeFetch({ "/api/delete": () => ({ json: {} }), "/api/ps": () => ({ json: { models: [{ name: "qwen3.5:4b", size: 4.2e9 }] } }) });
    const c = new LocalAIClient(ollama, f);
    await c.delete("gemma4:e4b");
    expect(calls[0].body).toEqual({ model: "gemma4:e4b" });
    expect(await c.loaded()).toEqual({ "qwen3.5:4b": 4.2e9 });
    await expect(new LocalAIClient({ ...ollama, provider: "openai" }, f).delete("x")).rejects.toBeInstanceOf(LocalAIError);
  });
  it("vergleicht Modellnamen mit :latest", () => {
    expect(sameModel("gemma4", "gemma4:latest")).toBe(true);
    expect(sameModel("Qwen3.5:4B", "qwen3.5:4b")).toBe(true);
    expect(sameModel("qwen3.5:4b", "qwen3.5:9b")).toBe(false);
  });
  it("KI-Karten landen im Modul-Stapel ohne Dubletten", () => {
    let s = normalizeStore({});
    const m = "mod-1";
    const d = ensureModuleDeck(s, m, "Elektrotechnik", "1. Semester", 1, uid);
    s = d.store;
    expect(ensureModuleDeck(s, m, "Elektrotechnik", "1. Semester", 2, uid).deckID).toBe(d.deckID);
    expect(s.decks.some((x) => x.kind === "group" && x.title === "1. Semester")).toBe(true);
    const card = { type: "basic" as const, front: "Was besagt das ohmsche Gesetz?", back: "U = R · I", tags: [], pageIndex: 3, documentPath: "VL1.pdf", documentTitle: "VL1" };
    const a = addAICards(s, [card], d.deckID, m, 3, uid);
    expect(a.added).toBe(1);
    const b = addAICards(a.store, [card], d.deckID, m, 4, uid);
    expect([b.added, b.duplicates]).toEqual([0, 1]);
    const made = b.store.cards.filter((c) => c.deckID === d.deckID);
    expect(made.length).toBe(1); expect(made[0].origin).toBe("ai"); expect(made[0].source?.pageIndex).toBe(3); expect(made[0].tags).toEqual(["KI"]);
    expect(aiGenKey("Was besagt das ohmsche Gesetz?")).toBe("ai|was besagt das ohmsche gesetz");
  });
  it("wählt nach dem Umschalten ein installiertes Modell von selbst", () => {
    expect(autoModelChoice(["llava:7b", "qwen3.5:4b"], "qwen3.5:4b")).toBe("qwen3.5:4b");
    expect(autoModelChoice(["llava:7b", "qwen3.5:2b"], "qwen3.5:4b")).toBe("qwen3.5:2b");
    expect(autoModelChoice(["llava:7b"], "qwen3.5:4b")).toBe("llava:7b");
    expect(autoModelChoice([], "qwen3.5:4b")).toBeNull();
  });
});
