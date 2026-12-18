// Nachprüfung der KI-Antworten gegen den Quelltext: Begriffe, Karten, Stichpunkte und Formeln, die offensichtlich nicht
// aus den Seiten stammen, fallen weg. Bewusst großzügig (umformuliert ist erlaubt). Spiegel: UniSheets/LocalAI/AIGrounding.swift.
// shortcut: Aufrufe mit Seitenbildern und sehr kurze Texte werden nur auf Organisatorisches geprüft (Bildinhalt ist hier
// nicht nachlesbar); bei Bedarf den erkannten Text der Bilder mitgeben.
import { isNoiseLine, isNoiseTerm } from "../analysis/noise";
import { aiGenKey } from "./cards";
import type { AIBatch, AICard, NotesResult } from "./prompts";

const MIN_SOURCE_CHARS = 200;
const wordsOf = (s: string): string[] => s.normalize("NFC").toLowerCase().replace(/ß/g, "ss").split(/[^\p{L}\p{N}]+/u).filter(Boolean);
/** Groß/Klein zählt hier: „e = …“ belegt nicht „E = …“. */
const formulaNorm = (s: string) => s.normalize("NFC").replace(/[\s_]+/g, "").replace(/[·⋅×]/g, "*").replace(/−/g, "-");
/** Wortstamm ohne Beugung: längere Wörter ohne die letzten zwei Zeichen. */
const stem = (w: string) => (w.length > 5 ? w.slice(0, -2) : w);

export class AIGrounding {
  private words: Set<string>;
  /** Ohne Leerzeichen, damit Trennungen und Bindestriche nicht stören. null: nicht prüfbar. */
  private compact: string | null;
  private formulaText: string;

  constructor(batch: AIBatch) {
    const text = batch.sections.map((s) => `${s.title}\n${s.text}\n${s.hints ?? ""}`).join("\n");
    const list = wordsOf(text), joined = list.join("");
    this.words = new Set(list);
    this.compact = !batch.imagePages.length && joined.length >= MIN_SOURCE_CHARS ? joined : null;
    this.formulaText = formulaNorm(text);
  }

  /** Kommt der Begriff (oder seine Abkürzung in Klammern) im Text vor? */
  hasTerm(term: string): boolean {
    const compact = this.compact;
    if (compact === null) return true;
    const core = wordsOf(term.replace(/\([^)]*\)/g, " "));
    if (core.length && (compact.includes(core.join("")) || core.every((w) => (w.length < 4 ? this.words.has(w) : compact.includes(stem(w)))))) return true;
    const abbreviation = wordsOf(/\(([^)]+)\)/.exec(term)?.[1] ?? "");
    return abbreviation.length > 0 && abbreviation.every((w) => this.words.has(w));
  }

  /** Mindestens ein Viertel der längeren Wörter steht (gebeugt) im Text; kurze Aussagen bleiben immer. */
  supports(text: string): boolean {
    const compact = this.compact;
    if (compact === null) return true;
    const long = [...new Set(wordsOf(text).filter((w) => w.length >= 5))];
    return long.length < 4 || long.filter((w) => compact.includes(stem(w))).length * 4 >= long.length;
  }

  /** Steht die Formel im Text oder wenigstens ihre linke Seite samt Gleichheitszeichen? */
  hasFormula(expression: string): boolean {
    if (this.compact === null) return true;
    const key = formulaNorm(expression), relation = key.search(/[=≈≤≥≠∝<>]/);
    return relation >= 0 && (this.formulaText.includes(key) || this.formulaText.includes(key.slice(0, relation + 1)));
  }

  notes(r: NotesResult): NotesResult {
    return { ...r,
      keyPoints: r.keyPoints.filter((k) => !isNoiseLine(k.text) && this.supports(k.text)),
      terms: r.terms.filter((t) => !isNoiseTerm(t.term) && this.hasTerm(t.term)),
      formulas: r.formulas?.filter((f) => this.hasFormula(f.expression)) };
  }

  cards(list: AICard[]): AICard[] {
    // Kleine Modelle geraten in Schleifen und liefern dieselbe Karte mehrfach.
    const seen = new Set<string>();
    return list.filter((c) => {
      const key = aiGenKey(c.front.replace(/\{\{c\d+::/g, ""));
      if (seen.has(key) || isNoiseLine(c.front) || isNoiseLine(c.back) || !this.supports(`${c.front} ${c.back}`)) return false;
      seen.add(key); return true;
    });
  }
}
