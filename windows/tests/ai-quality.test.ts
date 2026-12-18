// Filter für Bildunterschriften, Quellen und vergangene Termine, Nachprüfung der KI-Antworten, Prompts.
// Gegenstück: `UniSheetsTests/AIQualityTests.swift`.
import { describe, expect, it } from "vitest";
import { isNoiseLine, isPastDeadline } from "../src/core/analysis/noise";
import { buildDocument } from "../src/core/analysis/analyzer";
import { AIGrounding, SYSTEM_PROMPT, applyRefinement, cardsPrompt, explanationPrompt, imagePrompt, notesPrompt, overviewPrompt, parseNotes, shortHash, supplementPrompt, toKeyPoints, type AIBatch } from "../src/core/localai";
import type { IndexedDocument } from "../src/core/types";

const now = new Date(2026, 11, 18);
const source = `Ein Regelkreis ist ein geschlossener Wirkungsablauf mit Rückführung. Die Regelabweichung e = w - y ist die Differenz aus Sollwert und Istwert.
Ein PI-Regler beseitigt die bleibende Regelabweichung durch den Integralanteil. Die Pulsweiten-
modulation steuert den Motor. Die Verstärkung wird über die PWM eingestellt.`;
const batch: AIBatch = { sections: [{ title: "Regelkreis", firstPage: 0, lastPage: 1, text: source, hints: "- Markiert (S. 1): „x“" }], imagePages: [] };

describe("Nur Lernstoff", () => {
  it("erkennt Bildunterschriften, Quellen und vergangene Termine", () => {
    for (const t of ["Abb. 3: Aufbau des Regelkreises", "Quelle: Hagmann, 2019", "Bildquelle: pixabay.com", "© 2021 TH Köln", "Foto: M. Muster", "Copyright 2020 by Muster", "Alle Rechte vorbehalten",
      "Abgabe der Übung bis 12.11.2025", "Klausur am 03.02.26 um 9 Uhr", "Anmeldefrist: 2026-01-15", "Die Prüfung findet am 12. März 2026 statt", "Abgabetermin 17.12.2026"]) expect(isNoiseLine(t, now), t).toBe(true);
    for (const t of ["Abgabe bis 18.12.2026", "Klausur am 12.02.2027", "Anmeldung 01.10.2026 bis 15.01.2027", "Am 26.04.1986 explodierte der Reaktor in Tschernobyl", "Die Klausur dauert 90 Minuten", "Abb. 3 zeigt den Verlauf der Regelabweichung", "Abb. 3 und 4 zeigen den Verlauf",
      "Eine Spannungsquelle liefert eine konstante Spannung", "Die Überprüfung vom 01.02.2020 ergab 5 V", "Der Wert wird am 01.02.2020 determiniert"]) expect(isNoiseLine(t, now), t).toBe(false);
    expect(isPastDeadline("Abgabe bis 32.13.2020", now)).toBe(false);
  });

  it("eingebaute Analyse lässt sie aus Stichpunkten, Begriffen und Klausurhinweisen weg", () => {
    const lines = ["Regelkreis", "Ein Regelkreis ist ein geschlossener Wirkungsablauf mit Rückführung.", "Abb. 1: Blockschaltbild eines geschlossenen Regelkreises mit Rückführung", "Quelle: Hagmann, Grundlagen der Regelungstechnik, 2019",
      "Wichtig: Abgabe der ersten Übung spätestens am 12.11.2020 im Postfach", "Die Herleitung ist für die Klausur besonders wichtig und wird abgefragt."];
    const doc = buildDocument({ extracted: { pages: [{ index: 0, width: 600, height: 800, usedOCR: false, lines: lines.map((text, i) => ({ text, fontSize: i ? 12 : 24, isBold: i === 0, x: 50, y: 60 + i * 30, width: 400, height: 14 })) }] } as never,
      fileName: "VL1.pdf", relativePath: "VL1.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 } });
    const all = JSON.stringify([doc.topics.map((t) => t.keyPoints), doc.notes]);
    expect(all).toContain("geschlossener Wirkungsablauf");
    expect(doc.notes!.examHints).toHaveLength(1);
    for (const t of ["Abb. 1", "Hagmann", "12.11.2020"]) expect(all).not.toContain(t);
  });

  it("KI-Antworten: Erfundenes und Organisatorisches fällt weg, Umformuliertes bleibt", () => {
    const g = new AIGrounding(batch);
    for (const t of ["Regelkreis", "PI-Regler", "Pulsweitenmodulation (PWM)", "Regelabweichungen", "Pulsbreitensteuerung (PWM)"]) expect(g.hasTerm(t), t).toBe(true);
    for (const t of ["Kalman-Filter", "Photosynthese", "PID"]) expect(g.hasTerm(t), t).toBe(false);
    const r = g.notes(parseNotes(JSON.stringify({ sections: [{ n: 1, summary: "", keyPoints: ["Der Integralanteil sorgt dafür, dass keine bleibende Abweichung übrig bleibt.", "Chlorophyll absorbiert Sonnenlicht innerhalb grüner Pflanzenzellen.", "Quelle: Hagmann 2019"] }],
      terms: [{ term: "Regelabweichung", explanation: "Differenz aus Sollwert und Istwert.", page: 1 }, { term: "Photosynthese", explanation: "Umwandlung von Licht in Energie.", page: 1 }],
      formulas: [{ expression: "e = w − y", label: "Regelabweichung", symbols: ["w: Sollwert", "y: Istwert"], page: 2 }, { expression: "E = m · c²", label: "", symbols: [], page: 1 }, { expression: "kein Term", label: "", symbols: [], page: 1 }] }), batch));
    expect(r.keyPoints.map((k) => k.text)).toEqual(["Der Integralanteil sorgt dafür, dass keine bleibende Abweichung übrig bleibt."]);
    expect(r.terms.map((t) => t.term)).toEqual(["Regelabweichung"]);
    expect(r.formulas).toEqual([{ expression: "e = w − y", label: "Regelabweichung", symbols: ["w: Sollwert", "y: Istwert"], pageIndex: 1, topicTitle: "Regelkreis" }]);
    const card = (front: string, back: string) => ({ type: "basic" as const, front, back, tags: [], pageIndex: 0 });
    expect(g.cards([card("Erklären Sie die Regelabweichung.", "Differenz aus Sollwert und Istwert."), card("Wann ist Abgabe?", "Abgabe am 12.11.2020"),
      card("Welche Farbe absorbiert Chlorophyll hauptsächlich?", "Pflanzenzellen absorbieren bevorzugt rotes Sonnenlicht.")]).map((c) => c.front)).toEqual(["Erklären Sie die Regelabweichung."]);
    expect(g.cards([card("Die Regelabweichung ist die {{c1::Differenz}} aus Sollwert und Istwert.", ""), card("Die Regelabweichung ist die Differenz aus {{c2::Sollwert}} und Istwert.", "")])).toHaveLength(1);
    // Mit Seitenbild ist der Inhalt nicht nachlesbar: dann nur der Organisatorisches-Filter.
    expect(new AIGrounding({ ...batch, imagePages: [0] }).hasTerm("Kalman-Filter")).toBe(true);

    const doc = { id: "d", notes: { digests: [], formulas: [] } } as unknown as IndexedDocument;
    const out = applyRefinement(doc, { sections: batch.sections, results: [r, r], overview: null, examFocus: [], model: "m" }, now, () => "id");
    expect(out.notes!.aiFormulas).toEqual([{ id: "id", expression: "e = w − y", label: "Regelabweichung", symbols: ["w: Sollwert", "y: Istwert"], pageIndex: 1, topicTitle: "Regelkreis" }]);
  });

  it("Obergrenze kürzt reihum über alle Seiten, das Ende bleibt erhalten", () => {
    const points = toKeyPoints(Array.from({ length: 80 }, (_, i) => ({ text: `Punkt ${i}`, pageIndex: Math.floor(i / 8) })), () => "id");
    expect(points).toHaveLength(60);
    expect(new Set(points.map((p) => p.pageIndex)).size).toBe(10);
    expect(points.filter((p) => p.pageIndex === 9).map((p) => p.text)).toEqual(["Punkt 72", "Punkt 73", "Punkt 74", "Punkt 75", "Punkt 76", "Punkt 77"]);
  });

  it("Prompts: Datum und Regeln, wörtlich gleich auf beiden Plattformen", () => {
    const today = "2026-12-18", o = { documentTitle: "D", kind: "lecture" as const, batch, today };
    const cards = cardsPrompt({ moduleTitle: "M", documentTitle: "D", batch, count: 6, existingFronts: ["Alt?"], today });
    expect(cards).toContain("Heute ist der 2026-12-18");
    expect(cards).toContain("„Berechnen Sie …“");
    const prompts = [SYSTEM_PROMPT, notesPrompt({ ...o, part: 1, parts: 2 }), notesPrompt({ ...o, batch: { ...batch, imagePages: [0] }, part: 1, parts: 1, withOverview: true, depth: "deep" }), cards,
      cardsPrompt({ moduleTitle: "M", documentTitle: "D", batch, count: 6, focus: "F", depth: "deep", today }), overviewPrompt({ documentTitle: "D", kind: "script", summaries: [{ title: "A", summary: "B" }], today }),
      imagePrompt({ fileTitle: "T", ocrText: "O", hints: "H", today }), explanationPrompt({ topicTitle: "T", keyPoints: ["K"], sourceText: "S", imagePages: [1], hints: "H" }), supplementPrompt({ documentTitle: "D", kind: "lecture", batch, existing: ["E"] })];
    // Gleiche Werte wie im Swift-Test: wer einen Prompt ändert, ändert ihn auf beiden Seiten.
    expect(prompts.map(shortHash)).toEqual(PROMPT_HASHES);
  });
});
const PROMPT_HASHES = ["58bdc652", "4736f90f", "2fd5ac01", "b293d40e", "65bb9874", "0929f77d", "b98eae6c", "97aea212", "3e894176"];
