// Filter für „Pseudo-Begriffe“: Abbildungs-/Tabellenverweise („Abb. 1“), Beschriftungen („Beispiel:“,
// „Hinweis“), Nummern und Füllwörter sollen weder als Schlüsselbegriff noch als Definition erscheinen.
// Gegenstück in Swift: `UniSheets/Analysis/Language/TermNoise.swift` (beide Listen synchron halten).
import { isStopWord } from "./language";

/** Präfixe von Verweisen/Beschriftungen, die auf eine Nummer folgen („Abb. 1“, „Tabelle 2.3“, „Folie 5“). */
const REF_WORDS = "abb(?:ildung(?:en)?)?|bild(?:er)?|fig(?:ure|ures)?|tab(?:elle(?:n)?)?|table|gl(?:eichung(?:en)?)?|eq(?:uation)?|formel|folie|slide|seite|page|kap(?:itel)?|chapter|abschnitt|anhang|appendix|aufgabe|beispiel|bsp|listing|skizze|diagramm|quelle|source|übung|uebung|lösung|loesung|vl|vorlesung|teil|part|schritt|step|punkt|nr|no";
const REF_ONLY = new RegExp(`^(?:${REF_WORDS})\\.?\\s*[(\\[]?\\s*\\d+(?:[.,\\-–/]\\d+)*[a-z]?\\s*[)\\]]?\\.?$`, "i");
const REF_PREFIX = new RegExp(`^(?:abb(?:ildung)?|bild|fig(?:ure)?|tab(?:elle)?|table|listing|skizze)\\.?\\s*[(\\[]?\\s*\\d`, "i");
/** Beschriftungs-Marken, die nur eine Rolle benennen, aber keinen Inhalt („Beispiel:“, „Hinweis:“). */
const LABELS = new Set(`hinweis hinweise beispiel beispiele merke achtung wichtig quelle quellen fazit zusammenfassung inhalt inhalte gliederung agenda übersicht überblick einleitung motivation ausblick lernziele lernziel ziele ziel fragen frage literatur anmerkung anmerkungen bemerkung bemerkungen satz lemma beweis lösung lösungen antwort antworten aufgabe aufgaben übung übungen vorteile nachteile eigenschaften voraussetzungen vorgehen schritte ergebnis ergebnisse anwendung anwendungen fortsetzung note notes example examples source sources summary outline contents overview introduction question questions answer answers solution exercise remark hint tip warning`.split(/\s+/));
const ROMAN = /^(?:i{1,3}|iv|v|vi{1,3}|ix|x{1,3})$/i;

/** `true` bei Bildunterschriften wie „Abb. 1: Schaltplan …“ oder „Tabelle 2 – Werte …“ (keine Definition!). */
export function isCaptionLine(text: string): boolean {
  return REF_PREFIX.test(text.trim());
}

/** Bild-/Quellennachweise und Urheberhinweise („Quelle: …“, „© 2021 …“). */
const CREDIT = /^(?:(?:bild|foto|abbildungs|grafik)?(?:quellen?|nachweis)|foto|photo|image|picture|credits?|sources?)\s*:|^(?:abbildung|bild|foto|grafik)\s*(?:©|\(c\))|©|\(c\)\s*(?:19|20)\d\d|^\W*copyright\b|\bcopyright\s*(?:\(c\)|\d{4}|by\b)|alle rechte vorbehalten|all rights reserved/i;
/** Wörter, die ein Datum zu einem Termin machen. Historische Jahreszahlen im Lernstoff bleiben so unberührt. */
const ORGANISATIONAL = /\babgabe|abzugeben|einreich|frist(?:en)?\b|deadline|(?<!de)termin(?:e|en|s)?\b|anmeld|einschreib|sprechstunde|klausur|(?<!über)prüfung|pruefung|testat|hörsaal|hoersaal|vorlesungsbeginn|vorlesungsfrei|tutorium|exkursion|\buhr\b|\braum\s+[a-z]{0,2}\s?\d/i;
const MONTHS = ["jan", "feb", "mär", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "dez"];

/** Quellen-, Bild- oder Urheberzeile ohne Lernstoff. */
export const isCreditLine = (text: string): boolean => CREDIT.test(text.trim());

/** Datumsangaben mit Jahr als JJJJMMTT. */
function datesIn(text: string): number[] {
  const out: number[] = [];
  const add = (y: number, m: number, d: number) => { if (m >= 1 && m <= 12 && d >= 1 && d <= 31) out.push((y < 100 ? y + 2000 : y) * 10000 + m * 100 + d); };
  for (const m of text.matchAll(/\b(\d{1,2})\.\s?(\d{1,2})\.\s?(\d{4}|\d{2})\b/g)) add(+m[3], +m[2], +m[1]);
  for (const m of text.matchAll(/\b(\d{4})-(\d{2})-(\d{2})\b/g)) add(+m[1], +m[2], +m[3]);
  for (const m of text.matchAll(/\b(\d{1,2})\.\s?(jan(?:uar)?|feb(?:ruar)?|mär(?:z)?|maerz|apr(?:il)?|mai|jun(?:i)?|jul(?:i)?|aug(?:ust)?|sep(?:t(?:ember)?)?|okt(?:ober)?|nov(?:ember)?|dez(?:ember)?)\.?\s+(\d{4})\b/gi)) add(+m[3], MONTHS.indexOf(m[2].toLowerCase().replace("ae", "ä").slice(0, 3)) + 1, +m[1]);
  return out;
}

/** Organisatorische Zeile, deren Termine alle vor `now` liegen („Abgabe bis 12.11.2025“). Künftige Termine bleiben. */
export function isPastDeadline(text: string, now = new Date()): boolean {
  if (!ORGANISATIONAL.test(text)) return false;
  const dates = datesIn(text), today = now.getFullYear() * 10000 + (now.getMonth() + 1) * 100 + now.getDate();
  return dates.length > 0 && dates.every((d) => d < today);
}

/** „Abb. 3 zeigt den Verlauf …“ ist ein Satz mit Aussage, keine Bildunterschrift. */
const FIGURE_SENTENCE = /^\p{L}+\.?\s*[(\[]?\s*\d[\d.,\-–/]*[a-z]?[)\]]?\s+(?:zeigt|zeigen|stellt|veranschaulicht|verdeutlicht|beschreibt|illustriert|ist|sind|wird|werden|gibt|dargestellt|gezeigt|zu|und|shows?|illustrates)(?!\p{L})/iu;

/** Zeile, die in Stichpunkten, Klausurhinweisen und Karten nichts zu suchen hat. */
export const isNoiseLine = (text: string, now = new Date()): boolean => (isCaptionLine(text) && !FIGURE_SENTENCE.test(text.trim())) || isCreditLine(text) || isPastDeadline(text, now);

/** `true`, wenn `term` kein sinnvoller Begriff ist (Verweis, Beschriftung, Nummer, Füllwort, Link). */
export function isNoiseTerm(term: string): boolean {
  const t = term.trim().replace(/^[\s„“"'»«(\[]+|[\s„“"'»«:;,.)\]]+$/g, "");
  if (!t) return true;
  const letters = (t.match(/\p{L}/gu) ?? []).length;
  if (letters < 2) return true;
  if (letters < (t.replace(/\s+/g, "").length) * 0.5) return true; // überwiegend Ziffern/Symbole
  if (REF_ONLY.test(t) || REF_PREFIX.test(t)) return true;
  if (/(?:https?:|www\.|@)/i.test(t)) return true;
  const lower = t.toLowerCase();
  if (LABELS.has(lower) || ROMAN.test(t)) return true;
  const words = lower.split(/\s+/);
  if (words.length === 1 && isStopWord(lower)) return true;
  if (words.every((w) => isStopWord(w) || LABELS.has(w))) return true;
  return false;
}
