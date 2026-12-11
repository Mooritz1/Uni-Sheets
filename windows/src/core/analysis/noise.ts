// Filter für „Pseudo-Begriffe“: Abbildungs-/Tabellenverweise („Abb. 1“), Beschriftungen („Beispiel:“,
// „Hinweis“), Nummern und Füllwörter sollen weder als Schlüsselbegriff noch als Definition erscheinen.
// Gegenstück in Swift: `UniSheets/Analysis/Language/TermNoise.swift` (beide Listen synchron halten).
import { isStopWord } from "./language";

/** Präfixe von Verweisen/Beschriftungen, die auf eine Nummer folgen („Abb. 1“, „Tabelle 2.3“, „Folie 5“). */
const REF_WORDS = "abb(?:ildung(?:en)?)?|bild(?:er)?|fig(?:ure|ures)?|tab(?:elle(?:n)?)?|table|gl(?:eichung(?:en)?)?|eq(?:uation)?|formel|folie|slide|seite|page|kap(?:itel)?|chapter|abschnitt|anhang|appendix|aufgabe|beispiel|bsp|listing|skizze|diagramm|quelle|source|übung|uebung|lösung|loesung|vl|vorlesung|teil|part|schritt|step|punkt|nr|no";
const REF_ONLY = new RegExp(`^(?:${REF_WORDS})\\.?\\s*[(\\[]?\\s*\\d+(?:[.,\\-–/]\\d+)*[a-z]?\\s*[)\\]]?\\.?$`, "i");
const REF_PREFIX = new RegExp(`^(?:abb(?:ildung)?|bild|fig(?:ure)?|tab(?:elle)?|table|listing|skizze)\\.?\\s*[(\\[]?\\s*\\d`, "i");
/** Beschriftungs-Marken, die nur eine Rolle benennen, aber keinen Inhalt („Beispiel:“, „Hinweis:“). */
const LABELS = new Set(`hinweis hinweise beispiel beispiele merke achtung wichtig quelle quellen fazit zusammenfassung inhalt inhalte gliederung agenda übersicht überblick einleitung motivation ausblick lernziele lernziel ziele ziel fragen frage literatur anmerkung anmerkungen bemerkung bemerkungen definition definitionen satz lemma beweis lösung lösungen antwort antworten aufgabe aufgaben übung übungen vorteile nachteile eigenschaften voraussetzungen vorgehen schritte ergebnis ergebnisse anwendung anwendungen fortsetzung note notes example examples source sources summary outline contents overview introduction question questions answer answers solution exercise remark hint tip warning`.split(/\s+/));
const ROMAN = /^(?:i{1,3}|iv|v|vi{1,3}|ix|x{1,3})$/i;

/** `true` bei Bildunterschriften wie „Abb. 1: Schaltplan …“ oder „Tabelle 2 – Werte …“ (keine Definition!). */
export function isCaptionLine(text: string): boolean {
  return REF_PREFIX.test(text.trim());
}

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
