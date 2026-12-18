import { describe, expect, it } from "vitest";
import { candidates, confidentCandidate, isExamPlanName } from "../src/core/exam";
import { isCaptionLine, isNoiseTerm } from "../src/core/analysis/noise";
import { definitionEntry } from "../src/core/analysis/formulas";
import { isDefinition } from "../src/core/analysis/keypoints";
import { tokenize } from "../src/core/analysis/language";

const REF = new Date(2026, 11, 9);
const ymd = (iso: string) => { const d = new Date(iso); return [d.getFullYear(), d.getMonth() + 1, d.getDate(), d.getHours(), d.getMinutes()]; };

describe("Klausurplan (synthetisch, 5. Semester)", () => {
  const rowPlan = [
    "Klausurplan Wintersemester 2026/27",
    "Modul  Datum  Zeit  Raum",
    "Regelungstechnik  09.02.2027  09:00 - 11:00  HS 1",
    "Fahrzeugelektrik und Elektronik  12.02.2027  14:00 - 16:00  Raum A101",
    "Thermodynamik  15.02.2027  10:00  HS 2",
  ];
  it("findet die Zeile des richtigen Moduls ohne Schlüsselwort in der Zeile", () => {
    const c = candidates(rowPlan, "Fahrzeugelektrik und Elektronik", "extractedFromPDF", REF, { planFile: true });
    const best = confidentCandidate(c, { planFile: true });
    expect(best).not.toBeNull();
    expect(ymd(best!.exam.date)).toEqual([2027, 2, 12, 14, 0]);
    expect(best!.exam.durationMinutes).toBe(120);
    expect(best!.exam.location).toBe("Raum A101");
  });
  it("übernimmt keinen Termin eines anderen Moduls", () => {
    const c = candidates(rowPlan, "Maschinenelemente", "extractedFromPDF", REF, { planFile: true });
    expect(confidentCandidate(c, { planFile: true })).toBeNull();
  });
  it("setzt zerfallene Tabellenzellen (eine Zeile je Zelle) wieder zusammen", () => {
    const cells = ["Regelungstechnik", "09.02.2027", "09:00", "HS 1", "Fahrzeugelektrik/-elektronik", "12.02.2027", "14:00", "Raum A101", "Thermodynamik", "15.02.2027", "10:00", "HS 2"];
    const best = confidentCandidate(candidates(cells, "Fahrzeugelektrik und Elektronik", "extractedFromImage", REF, { planFile: true }), { planFile: true });
    expect(best && ymd(best.exam.date)).toEqual([2027, 2, 12, 14, 0]);
  });
  it("erkennt Modul über Initialen und Trennstriche", () => {
    const best = confidentCandidate(candidates(["FE  12.02.2027  14:00"], "Fahrzeugelektrik und Elektronik", "extractedFromPDF", REF, { planFile: true }), { planFile: true });
    expect(best).not.toBeNull();
    const hy = confidentCandidate(candidates(["Fahrzeug-elektrik  12.02.2027  14:00"], "Fahrzeugelektrik", "extractedFromPDF", REF, { planFile: true }), { planFile: true });
    expect(hy).not.toBeNull();
  });
  it("bevorzugt den Erstversuch vor der Wiederholungsklausur", () => {
    const c = candidates(["Regelungstechnik Klausur 09.02.2027 09:00", "Regelungstechnik Wiederholungsklausur 20.03.2027 09:00"], "Regelungstechnik", "extractedFromPDF", REF, { planFile: true });
    expect(ymd(c[0].exam.date).slice(0, 3)).toEqual([2027, 2, 9]);
  });
  it("Anmeldefristen sind keine Klausurtermine", () => {
    const c = candidates(["Anmeldefrist Klausur Regelungstechnik 15.01.2027"], "Regelungstechnik", "extractedFromPDF", REF);
    expect(c[0].confidence).toBeLessThan(0.6);
  });
  it("erkennt Plan-Dateinamen", () => {
    expect(isExamPlanName("Klausurplan WS26.pdf")).toBe(true);
    expect(isExamPlanName("Prüfungstermine.png")).toBe(true);
    expect(isExamPlanName("Vorlesung 3.pdf")).toBe(false);
  });
});

describe("Begriffserkennung", () => {
  it("Abbildungs- und Tabellenverweise sind keine Begriffe", () => {
    for (const t of ["Abb.1", "Abb. 1", "Abbildung 2.3", "Tab. 4", "Tabelle 2", "Folie 5", "Beispiel 3", "Aufgabe 2", "Hinweis", "Quelle", "1.2", "II", "www.uni.de"]) expect(isNoiseTerm(t), t).toBe(true);
    for (const t of ["Drehmoment", "PID-Regler", "Kalman-Filter", "CAN-Bus", "Zweitakt-Motor"]) expect(isNoiseTerm(t), t).toBe(false);
  });
  it("Bildunterschriften sind keine Definitionen", () => {
    const cap = "Abb. 1: Schaltplan der Zündanlage mit Hochspannungsverteiler";
    expect(isCaptionLine(cap)).toBe(true);
    expect(isDefinition(cap)).toBe(false);
    expect(definitionEntry(cap)).toBeNull();
    expect(isDefinition("Beispiel 3: Berechnung des Drehmoments bei Volllast")).toBe(false);
    expect(definitionEntry("Hinweis: Dieser Wert gilt nur bei Nennbetrieb des Motors")).toBeNull();
  });
  it("vergangene Klausuren werden nicht übernommen", () => {
    expect(confidentCandidate(candidates(["Klausur Alternative Kraftstoffe 05.02.2025, 10:00 Uhr"], "Alternative Kraftstoffe", "extractedFromPDF", REF))).toBeNull();
  });
  it("echte Definitionen bleiben erhalten", () => {
    expect(isDefinition("Definition: Eine Regelstrecke ist der zu regelnde Teil der Anlage.")).toBe(true);
    expect(definitionEntry("Drehmoment: Produkt aus Kraft und Hebelarm bei der Rotation")?.term).toBe("Drehmoment");
    expect(definitionEntry("Unter einem Sensor versteht man ein Bauteil, das Größen erfasst")?.term).toBe("Sensor");
  });
  it("Füllwörter werden keine Schlüsselbegriffe", () => {
    const toks = tokenize(["Abb. 1 Quelle Hinweis Tabelle Sensor Drehmoment"], "de")[0];
    const cand = toks.filter((t) => t.isCandidate).map((t) => t.surface);
    expect(cand).toEqual(["Sensor", "Drehmoment"]);
  });
});
