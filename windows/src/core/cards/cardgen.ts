import { addNote, createDeck, deckByID, deleteNote, type Uid } from "./store";
import { randomUUID } from "../uuid";
import type { Card, FlashStore } from "./model";

/** Vorschlag für eine automatisch erzeugte Karte (stabiler `genKey` über Neuanalysen hinweg). */
export interface CardSuggestion { genKey: string; front: string; back: string; extra?: string; tags: string[]; source: { moduleID?: string; documentPath?: string; title?: string; pageIndex: number } }

const STOP = new Set(["der", "die", "das", "ein", "eine", "wir", "man", "es", "hier", "dies", "dieser", "diese", "dieses", "und", "oder", "also", "dann", "wenn", "bei", "mit", "für", "von", "zu", "im", "in", "am", "an", "auf", "ist", "sind", "wird", "werden", "nicht", "sie", "er", "ich", "du", "ihr", "nur", "auch", "so", "wie", "was", "wo", "wer", "warum", "wozu"]);
const NOISE = /^(abb|abbildung|tab|tabelle|bild|fig|figure|folie|seite|s|kap|kapitel|aufgabe|beispiel|bsp|übung|quelle|gl|gleichung|formel|vorlesung|vl|skript|nr|nummer|anhang|lösung|teil|abschnitt|punkt|schritt|ziel|ziele|inhalt|agenda|gliederung|überblick|zusammenfassung|literatur|hinweis|hinweise|achtung|frage|fragen|fazit|motivation|einleitung|ausblick)\b\.?\s*[\d.:\-–)]*/i;

/** Ist der Begriff als Karten-Vorderseite sinnvoll? („Abb. 1“, „Aufgabe 3“, Satzfragmente usw. fallen raus.) */
export function isGoodTerm(term: string): boolean {
  const t = term.trim().replace(/[:：]\s*$/, "").trim();
  if (t.length < 3 || t.length > 60) return false;
  const letters = (t.match(/\p{L}/gu) ?? []).length;
  if (letters < 3 || letters < t.length * 0.55) return false;
  if (/^[\d\s.,;:()[\]\-–]+/.test(t) && !/^\d+\s*\p{L}{4,}/u.test(t)) return false;
  if (NOISE.test(t) && t.replace(NOISE, "").trim().length < 3) return false;
  if (/^(abb|tab|bild|fig|gl)\.?\s*\d/i.test(t)) return false;
  const words = t.split(/\s+/);
  if (words.length > 7) return false;
  if (words.every((w) => STOP.has(w.toLowerCase().replace(/[^\p{L}]/gu, "")))) return false;
  if (STOP.has(words[0].toLowerCase()) && words.length > 4) return false;
  if (/[.!?]$/.test(t) && words.length > 3) return false;
  return true;
}
export function isGoodExplanation(term: string, expl: string): boolean {
  const e = expl.trim();
  if (e.length < 20 || e.length > 360) return false;
  if (e.split(/\s+/).length < 4) return false;
  if ((e.match(/\p{L}/gu) ?? []).length < e.length * 0.5) return false;
  if (e.toLowerCase() === term.trim().toLowerCase()) return false;
  if (/^(abb|tab|bild|fig)\.?\s*\d+/i.test(e)) return false;
  return true;
}
export function isGoodFormula(label: string | undefined, expression: string): boolean {
  if (!label || !isGoodTerm(label)) return false;
  const x = expression.trim();
  return x.length >= 3 && x.length <= 90 && /[=≈∝]/.test(x);
}

const norm = (s: string) => s.toLowerCase().normalize("NFKD").replace(/[^\p{L}\p{N}]+/gu, " ").trim();
export const genKeyFor = (kind: "def" | "f", s: string) => `${kind}|${norm(s)}`;

export interface GuideLike {
  glossary: { definition: { term: string; explanation: string; pageIndex: number }; document: { title: string; relativePath: string } }[];
  formulas: { formula: { label?: string; expression: string; symbols: string[]; pageIndex: number }; document: { title: string; relativePath: string } }[];
}
/** Karten-Vorschläge aus dem Lernzettel eines Moduls – nur Qualitätsware (Begriff + vollständige Erklärung, benannte Formeln). */
export function suggestionsFromGuide(g: GuideLike, moduleID: string): CardSuggestion[] {
  const out: CardSuggestion[] = []; const seen = new Set<string>();
  for (const it of g.glossary) {
    const { term, explanation, pageIndex } = it.definition;
    if (!isGoodTerm(term) || !isGoodExplanation(term, explanation)) continue;
    const key = genKeyFor("def", term); if (seen.has(key)) continue; seen.add(key);
    out.push({ genKey: key, front: term.trim().replace(/[:：]\s*$/, ""), back: explanation.trim(), tags: ["Begriff"], source: { moduleID, documentPath: it.document.relativePath, title: it.document.title, pageIndex } });
  }
  for (const it of g.formulas) {
    const f = it.formula; if (!isGoodFormula(f.label, f.expression)) continue;
    const key = genKeyFor("f", f.expression); if (seen.has(key)) continue; seen.add(key);
    out.push({ genKey: key, front: `Formel: ${f.label!.trim()}`, back: f.expression.trim(), extra: f.symbols.length ? f.symbols.join("\n") : undefined, tags: ["Formel"], source: { moduleID, documentPath: it.document.relativePath, title: it.document.title, pageIndex: f.pageIndex } });
  }
  return out;
}

/** Modul-Stapel anlegen bzw. aktualisieren. Neue Vorschläge kommen dazu, vom Nutzer gelöschte nicht wieder, veraltete (nie gelernte) Karten verschwinden. */
export function syncModuleDeck(s: FlashStore, moduleID: string, moduleTitle: string, parentID: string | null, suggestions: CardSuggestion[], now: number, uid: Uid = randomUUID): { store: FlashStore; deckID: string; added: number; removed: number } {
  let store = s; let deck = store.decks.find((d) => d.moduleID === moduleID);
  if (!deck) { const r = createDeck(store, { title: moduleTitle, parentID, moduleID }, now, uid); store = r.store; deck = r.deck; }
  const deckID = deck.id; const suppressed = new Set(deckByID(store, deckID)?.suppressed ?? []);
  const have = new Map<string, Card>(); store.cards.filter((c) => c.deckID === deckID && c.genKey).forEach((c) => have.set(c.genKey!, c));
  const wanted = new Set(suggestions.map((x) => x.genKey));
  let added = 0, removed = 0;
  for (const sg of suggestions) {
    if (suppressed.has(sg.genKey)) continue;
    const ex = have.get(sg.genKey);
    if (ex) { store = { ...store, cards: store.cards.map((c) => (c.id === ex.id && c.origin === "generated" ? { ...c, source: sg.source, extra: sg.extra } : c)) }; continue; }
    const r = addNote(store, { deckID, type: "basic", front: sg.front, back: sg.back, extra: sg.extra, tags: sg.tags, origin: "generated", genKey: sg.genKey, source: sg.source }, now, uid);
    if (r.cards.length) { store = r.store; added++; }
  }
  for (const [key, c] of have) if (!wanted.has(key) && c.reps === 0 && c.origin === "generated") { store = deleteNote(store, c.noteID); removed++; }
  // deleteNote merkt Schlüssel als „unterdrückt“; bei veralteten Karten ist das unerwünscht.
  store = { ...store, decks: store.decks.map((d) => (d.id === deckID ? { ...d, suppressed: [...suppressed] } : d)) };
  return { store, deckID, added, removed };
}
