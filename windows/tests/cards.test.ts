import { describe, expect, it } from "vitest";
import { DAY, MINUTE, answer, addNote, buildAIPrompt, clozeNumbers, counts, createDeck, defaultConfig, deleteNote, emptyStore, exportDelimitedText, importCards, isGoodExplanation, isGoodTerm, nextCard, parseAIResponse, parseDelimitedText,
  pendingReminders, previewLabels, queue, renderCard, review, search, suggestionsFromGuide, syncModuleDeck, undoReview, markNotified, normalizeStore, updateNote, deckTree, moveDeck, stats, type Card, type FlashStore } from "../src/core/cards";

const T0 = Date.UTC(2026, 11, 9, 10, 0, 0); // 09.12.2026 10:00 UTC
const TZ = 0;
let n = 0; const uid = () => `id${++n}`;
function base(): { s: FlashStore; deck: string } {
  let s = emptyStore();
  const r = createDeck(s, { title: "Mathe" }, T0, uid); s = r.store;
  return { s, deck: r.deck.id };
}
const cfg = defaultConfig();

describe("Scheduler (Anki-SM-2)", () => {
  const mk = (): Card => { const { s, deck } = base(); return addNote(s, { deckID: deck, type: "basic", front: "Frage", back: "Antwort" }, T0, uid).cards[0]; };
  it("neue Karte: Gut führt durch die Lernschritte und schließt mit 1 Tag ab", () => {
    let c = answer(mk(), 3, T0, cfg, TZ);
    expect(c.phase).toBe("learning"); expect(c.due).toBe(T0 + 10 * MINUTE);
    c = answer(c, 3, T0 + 10 * MINUTE, cfg, TZ);
    expect(c.phase).toBe("review"); expect(c.interval).toBe(1);
  });
  it("Leicht überspringt die Lernschritte (4 Tage)", () => { const c = answer(mk(), 4, T0, cfg, TZ); expect(c.phase).toBe("review"); expect(c.interval).toBe(4); });
  it("Nochmal setzt auf Schritt 1 zurück", () => { const c = answer(answer(mk(), 3, T0, cfg, TZ), 1, T0, cfg, TZ); expect(c.step).toBe(0); expect(c.due).toBe(T0 + MINUTE); });
  it("Wiederholung: Gut multipliziert mit Leichtigkeit, Nochmal führt zu Fehlversuch und senkt sie", () => {
    const c: Card = { ...mk(), phase: "review", interval: 10, ease: 2.5, due: T0, reps: 5 };
    const g = answer(c, 3, T0, cfg, TZ); expect(g.interval).toBe(25);
    const h = answer(c, 2, T0, cfg, TZ); expect(h.interval).toBe(12); expect(h.ease).toBeCloseTo(2.35);
    const e = answer(c, 4, T0, cfg, TZ); expect(e.interval).toBeGreaterThan(g.interval); expect(e.ease).toBeCloseTo(2.65);
    const a = answer(c, 1, T0, cfg, TZ); expect(a.phase).toBe("relearning"); expect(a.lapses).toBe(1); expect(a.ease).toBeCloseTo(2.3);
    const back = answer(a, 3, T0 + 10 * MINUTE, cfg, TZ); expect(back.phase).toBe("review"); expect(back.interval).toBe(1);
  });
  it("Leech: nach 8 Fehlversuchen pausiert die Karte und bekommt den Tag", () => {
    const c: Card = { ...mk(), phase: "review", interval: 5, lapses: 7, due: T0 };
    const a = answer(c, 1, T0, cfg, TZ); expect(a.suspended).toBe(true); expect(a.tags).toContain("leech");
  });
  it("Beschriftungen der Knöpfe", () => { expect(previewLabels(mk(), T0, cfg, TZ)).toEqual(["1 Min", "6 Min", "10 Min", "4 T"]); });
});

describe("Warteschlange und Limits", () => {
  it("Tageslimit für neue Karten, Rückgängig und Zählung", () => {
    let { s, deck } = base();
    s = { ...s, decks: s.decks.map((d) => ({ ...d, config: { ...d.config, newPerDay: 2 } })) };
    for (let i = 0; i < 5; i++) s = addNote(s, { deckID: deck, type: "basic", front: `F${i}`, back: `B${i}` }, T0 + i, uid).store;
    expect(counts(s, deck, T0, TZ).new).toBe(2);
    const c1 = nextCard(s, deck, T0, TZ)!; expect(c1.front).toBe("F0");
    const r = review(s, c1.id, 3, T0, TZ)!; s = r.store;
    expect(counts(s, deck, T0, TZ)).toMatchObject({ new: 1, learning: 1 });
    s = undoReview(s, r.undo); expect(counts(s, deck, T0, TZ).new).toBe(2); expect(s.log.length).toBe(0);
  });
  it("Lernkarten kommen vor Neuen, pausierte und vergrabene werden übersprungen", () => {
    let { s, deck } = base();
    const a = addNote(s, { deckID: deck, type: "basic", front: "A", back: "a" }, T0, uid); s = a.store;
    const b = addNote(s, { deckID: deck, type: "basic", front: "B", back: "b" }, T0 + 1, uid); s = b.store;
    s = review(s, a.cards[0].id, 1, T0, TZ)!.store;
    expect(nextCard(s, deck, T0 + 2 * MINUTE, TZ)!.front).toBe("A");
    s = { ...s, cards: s.cards.map((c) => (c.front === "A" ? { ...c, suspended: true } : c)) };
    expect(nextCard(s, deck, T0 + 2 * MINUTE, TZ)!.front).toBe("B");
  });
  it("Gruppen bündeln Unterstapel", () => {
    let s = emptyStore(); const g = createDeck(s, { title: "5. Semester", kind: "group" }, T0, uid); s = g.store;
    const d = createDeck(s, { title: "Mathe", parentID: g.deck.id }, T0, uid); s = d.store;
    s = addNote(s, { deckID: d.deck.id, type: "basic", front: "x", back: "y" }, T0, uid).store;
    expect(counts(s, g.deck.id, T0, TZ).new).toBe(1);
    expect(deckTree(s, T0, TZ)[0].children[0].deck.title).toBe("Mathe");
    expect(addNote(s, { deckID: g.deck.id, type: "basic", front: "x", back: "y" }, T0, uid).cards).toHaveLength(0);
    expect(moveDeck(s, g.deck.id, d.deck.id)).toBe(s); // Zyklus abgelehnt
    expect(queue(s, g.deck.id, T0, TZ).fresh).toHaveLength(1);
  });
});

describe("Lückentext, Notizen, Suche", () => {
  it("Lückentext erzeugt je Lücke eine Karte und rendert sie", () => {
    const { s, deck } = base();
    const r = addNote(s, { deckID: deck, type: "cloze", front: "Die {{c1::Lorentzkraft::Kraft}} wirkt auf {{c2::Ladungen}}.", back: "" }, T0, uid);
    expect(r.cards).toHaveLength(2); expect(clozeNumbers(r.cards[0].front)).toEqual([1, 2]);
    const q = renderCard(r.cards[0]);
    expect(q.question.map((x) => x.text).join("")).toBe("Die [Kraft] wirkt auf Ladungen.");
    expect(q.answer.find((x) => x.kind === "revealed")!.text).toBe("Lorentzkraft");
    expect(renderCard(r.cards[1]).question.map((x) => x.text).join("")).toBe("Die Lorentzkraft wirkt auf […].");
  });
  it("Beidseitig: zweite Karte dreht um; Bearbeiten passt Geschwister an", () => {
    let { s, deck } = base();
    const r = addNote(s, { deckID: deck, type: "reversed", front: "Hund", back: "dog", tags: ["a"] }, T0, uid); s = r.store;
    expect(renderCard(r.cards[1]).question[0].text).toBe("dog");
    s = updateNote(s, r.cards[0].noteID, { front: "Katze", back: "cat" }, T0, uid);
    expect(s.cards.map((c) => c.front)).toEqual(["Katze", "Katze"]);
    s = updateNote(s, r.cards[0].noteID, { type: "cloze", front: "{{c1::x}} {{c2::y}} {{c3::z}}" }, T0, uid);
    expect(s.cards).toHaveLength(3);
  });
  it("Suche mit deck:, tag:, is: und Verneinung", () => {
    let { s, deck } = base();
    s = addNote(s, { deckID: deck, type: "basic", front: "Integral", back: "Fläche", tags: ["analysis"] }, T0, uid).store;
    s = addNote(s, { deckID: deck, type: "basic", front: "Matrix", back: "Tabelle", tags: ["lineare"] }, T0, uid).store;
    expect(search(s, "integral", T0, TZ)).toHaveLength(1);
    expect(search(s, "tag:lineare", T0, TZ)).toHaveLength(1);
    expect(search(s, "deck:mathe is:new -tag:lineare", T0, TZ)).toHaveLength(1);
    expect(search(s, "is:due", T0, TZ)).toHaveLength(0);
  });
});

describe("Kartenqualität", () => {
  it("verwirft „Abb. 1“ und Satzfragmente als Begriff", () => {
    for (const bad of ["Abb. 1", "Abbildung 2:", "Tab. 3", "Aufgabe 4", "1.2", "Der", "Wir betrachten nun den folgenden Fall genauer hier", "ab"]) expect(isGoodTerm(bad), bad).toBe(false);
    for (const good of ["Lorentzkraft", "Hall-Sensor", "Spannungsteiler", "Operationsverstärker (OPV)"]) expect(isGoodTerm(good), good).toBe(true);
  });
  it("Erklärung muss vollständig sein", () => {
    expect(isGoodExplanation("Sensor", "Sensor")).toBe(false);
    expect(isGoodExplanation("Sensor", "Abb. 3 zeigt")).toBe(false);
    expect(isGoodExplanation("Sensor", "Ein Bauteil, das eine physikalische Größe in ein elektrisches Signal umwandelt.")).toBe(true);
  });
  const guide = { glossary: [
    { definition: { term: "Abb. 1", explanation: "Ein Bauteil, das eine Größe misst und weitergibt.", pageIndex: 1 }, document: { title: "VL1", relativePath: "VL1.pdf" } },
    { definition: { term: "Sensor", explanation: "Ein Bauteil, das eine physikalische Größe in ein elektrisches Signal umwandelt.", pageIndex: 2 }, document: { title: "VL1", relativePath: "VL1.pdf" } }],
    formulas: [{ formula: { label: "Ohmsches Gesetz", expression: "U = R · I", symbols: ["U: Spannung"], pageIndex: 3 }, document: { title: "VL1", relativePath: "VL1.pdf" } },
      { formula: { label: undefined, expression: "x = 5", symbols: [], pageIndex: 3 }, document: { title: "VL1", relativePath: "VL1.pdf" } }] };
  it("Vorschläge enthalten nur gute Karten; Synchronisation behält Lernstand und gelöschte bleiben weg", () => {
    const sg = suggestionsFromGuide(guide, "m1"); expect(sg.map((x) => x.front)).toEqual(["Sensor", "Formel: Ohmsches Gesetz"]);
    let r = syncModuleDeck(emptyStore(), "m1", "Sensorik", null, sg, T0, uid); expect(r.added).toBe(2);
    let s = r.store; const c = s.cards.find((x) => x.front === "Sensor")!;
    s = review(s, c.id, 3, T0, TZ)!.store;
    r = syncModuleDeck(s, "m1", "Sensorik", null, sg, T0, uid); expect(r.added).toBe(0); expect(r.store.cards.find((x) => x.id === c.id)!.reps).toBe(1);
    s = deleteNote(r.store, c.noteID);
    r = syncModuleDeck(s, "m1", "Sensorik", null, sg, T0, uid); expect(r.added).toBe(0);
    expect(r.store.cards.some((x) => x.front === "Sensor")).toBe(false);
  });
});

describe("Import und Export", () => {
  it("Anki-Text mit Kopfzeilen, Tags, HTML und Lückentext", () => {
    const txt = "#separator:tab\n#html:true\n#tags column:3\nWas ist <b>x</b>?\tEin Wert<br>mit Zeile\tmathe lernen\nDie {{c1::Sonne}} scheint\t\t\nleer\t\t";
    const c = parseDelimitedText(txt);
    expect(c).toHaveLength(2);
    expect(c[0]).toMatchObject({ type: "basic", front: "Was ist x?", back: "Ein Wert\nmit Zeile", tags: ["mathe", "lernen"] });
    expect(c[1].type).toBe("cloze");
  });
  it("CSV mit Semikolon und Anführungszeichen", () => { expect(parseDelimitedText('"A; B";"C ""D"""\nE;F')).toMatchObject([{ front: "A; B", back: 'C "D"' }, { front: "E", back: "F" }]); });
  it("Import überspringt Dubletten; Export ist wieder importierbar", () => {
    let { s, deck } = base();
    const cards = parseDelimitedText("A\tB\nC\tD\nA\tX");
    const r = importCards(s, deck, cards, "imported", T0, uid); expect(r.added).toBe(2); expect(r.duplicates).toBe(1); s = r.store;
    const back = parseDelimitedText(exportDelimitedText(s, deck)); expect(back.map((x) => x.front)).toEqual(["A", "C"]);
  });
  it("KI-Antwort wird tolerant gelesen (Zaun, Text drumherum, Schlüsselvarianten)", () => {
    const resp = 'Klar, hier:\n```json\n{"format":"unisheets-cards/1","deck":"Sensorik","cards":[{"type":"basic","front":"Was ist X?","back":"Y","tags":["a","b"],"source":"VL1, S. 4"},{"type":"cloze","text":"Der {{c1::Hall}}-Effekt"},{"question":"Q","answer":"A"},{"type":"basic","front":"nur vorn"}]}\n```\nViel Erfolg';
    const p = parseAIResponse(resp);
    expect(p.deckTitle).toBe("Sensorik"); expect(p.cards).toHaveLength(3); expect(p.skipped).toBe(1);
    expect(p.cards[0]).toMatchObject({ tags: ["a", "b"], sourceText: "VL1, S. 4" });
    expect(parseAIResponse("kein json").error).toBeTruthy();
    expect(parseAIResponse("[{\"front\":\"a\",\"back\":\"b\"}]").cards).toHaveLength(1);
  });
  it("Prompt nennt Dateien, Format und Aufgabe", () => {
    const p = buildAIPrompt({ title: "Sensorik", files: ["VL1.pdf", "VL2.pdf"], count: 40 });
    expect(p).toContain("- VL1.pdf"); expect(p).toContain("unisheets-cards/1"); expect(p).toContain("etwa 40");
  });
});

describe("Erinnerungen und Speicher", () => {
  it("Erinnerung nur zur Uhrzeit, nur mit fälligen Karten, einmal pro Tag", () => {
    let { s, deck } = base();
    s = { ...s, decks: s.decks.map((d) => ({ ...d, config: { ...d.config, notify: { enabled: true, hour: 18, minute: 0 } } })) };
    s = addNote(s, { deckID: deck, type: "basic", front: "a", back: "b" }, T0, uid).store;
    expect(pendingReminders(s, T0, TZ)).toHaveLength(0); // 10:00 < 18:00
    const evening = Date.UTC(2026, 11, 9, 18, 30);
    expect(pendingReminders(s, evening, TZ)).toMatchObject([{ title: "Mathe", due: 1 }]);
    s = markNotified(s, [deck], evening, TZ);
    expect(pendingReminders(s, evening + 60000, TZ)).toHaveLength(0);
    expect(pendingReminders(s, evening + DAY, TZ)).toHaveLength(1);
  });
  it("normalizeStore füllt fehlende Felder und verwirft Karten ohne Stapel", () => {
    const s = normalizeStore({ decks: [{ id: "d", title: "T" }], cards: [{ id: "c", deckID: "d", front: "f", back: "b" }, { id: "x", deckID: "weg", front: "f", back: "b" }] });
    expect(s.cards).toHaveLength(1); expect(s.decks[0].config.newPerDay).toBe(20); expect(stats(s, null, T0, TZ).total).toBe(1);
  });
});
