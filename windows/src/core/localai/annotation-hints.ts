// Markierungen, Kommentare, Lesezeichen und eigene Themen einer Datei als kurze Hinweise für die KI.
// Spiegel: UniSheets/LocalAI/AnnotationHints.swift (gleiche Texte, gleiche Schlüssel).
import type { DocAnnotations } from "../annotations";
import type { IndexedDocument } from "../types";
import type { AIBatch } from "./prompts";

export interface AnnotationHint {
  page: number;
  /** Reihenfolge, wenn nicht alles in den Prompt passt: Kommentar, Lesezeichen, Markierung, Mitschrift, Thema, Stift. */
  rank: number;
  line: string;
  /** Erkennungsschlüssel „Seite:Kurz-Hash“ (nur Kommentar, Lesezeichen, Markierung; sie lösen eine Ergänzung aus). */
  key?: string;
}

/** Steht im Prompt, sobald ein Abschnitt Hinweise hat. */
export const ANNOTATION_RULE = "Der Nutzer hat Stellen markiert, kommentiert oder mit Lesezeichen versehen (siehe „Hinweise des Nutzers“). Sie sind ihm wichtig: nimm diese Stellen bevorzugt auf, beantworte Fragen aus Kommentaren anhand der Unterlagen und berücksichtige Korrekturen. Was die Unterlagen nicht hergeben, erfindest du nicht dazu; Farben haben keine feste Bedeutung.";

const oneLine = (s: string | undefined) => (s ?? "").replace(/\s+/g, " ").trim();

/** FNV-1a (32 Bit) über die UTF-8-Bytes: klein und auf beiden Plattformen gleich; muss nur Änderungen erkennen. */
export function shortHash(s: string): string {
  let h = 2166136261;
  for (const b of new TextEncoder().encode(s)) h = Math.imul(h ^ b, 16777619) >>> 0;
  return h.toString(16).padStart(8, "0");
}

export function annotationHints(a: DocAnnotations): AnnotationHint[] {
  const out: AnnotationHint[] = [];
  const add = (page: number, rank: number, label: string, text: string | undefined, max: number, kind?: string, quoted = false) => {
    const t = oneLine(text);
    if (!t) return;
    const short = t.length > max ? `${t.slice(0, max)} …` : t;
    out.push({ page, rank, line: `- ${label} (S. ${page + 1}): ${quoted ? `„${short}“` : short}`, ...(kind ? { key: `${page}:${shortHash(`${kind}|${t}`)}` } : {}) });
  };
  for (const c of a.comments) add(c.pageIndex, 0, "Kommentar des Nutzers", c.text, 400, "comment");
  for (const b of a.bookmarks) { const note = oneLine(b.note); add(b.pageIndex, 1, "Lesezeichen", note ? `${oneLine(b.title)} – ${note}` : b.title, 300, "bookmark"); }
  for (const m of a.marks) if (m.kind === "highlight") add(m.pageIndex, 2, "Markiert", m.text, 300, "highlight", true);
  for (const n of a.handnotes) if (n.pageIndex !== null && n.pageIndex !== undefined) add(n.pageIndex, 3, "Eigene Mitschrift", n.title, 120);
  for (const t of a.customTopics) add(t.pageIndex, 4, "Eigenes Thema", t.title, 120);
  for (const [key, title] of Object.entries(a.topicTitles).sort(([x], [y]) => (x < y ? -1 : 1))) {
    const m = /^(\d+)\|([\s\S]+)$/.exec(key);
    if (m) add(Number(m[1]), 4, "Thema umbenannt", `„${m[2]}“ heißt jetzt „${oneLine(title)}“`, 200);
  }
  for (const page of [...new Set(a.marks.filter((m) => m.kind === "pen").map((m) => m.pageIndex))].sort((x, y) => x - y)) out.push({ page, rank: 5, line: `- Mit Stift markiert (S. ${page + 1})` });
  return out;
}

export const annotationKeys = (a: DocAnnotations): string[] => [...new Set(annotationHints(a).flatMap((h) => (h.key ? [h.key] : [])))].sort();

/** Schlüssel, die die vorhandene KI-Auswertung noch nicht kennt. Gelöschte Markierungen lösen nichts aus. */
export function newAnnotationKeys(doc: IndexedDocument, a: DocAnnotations): string[] {
  const known = new Set(doc.notes?.aiAnnotationKeys ?? []);
  return annotationKeys(a).filter((k) => !known.has(k));
}

/** Hinweise als Liste, höchstens `limit` Zeichen. `near`: Seiten in der Nähe zuerst (Chat). */
export function hintText(hints: AnnotationHint[], o: { first?: number; last?: number; near?: number; limit?: number } = {}): string {
  const limit = o.limit ?? 700, distance = (h: AnnotationHint) => (o.near === undefined ? 0 : Math.abs(o.near - h.page));
  const order = hints.filter((h) => h.page >= (o.first ?? 0) && h.page <= (o.last ?? Infinity))
    .sort((a, b) => distance(a) - distance(b) || a.rank - b.rank || a.page - b.page);
  const picked: AnnotationHint[] = []; let chars = 0;
  for (const h of order) if (chars + h.line.length <= limit) { picked.push(h); chars += h.line.length + 1; }
  return picked.sort((a, b) => a.page - b.page || a.rank - b.rank || hints.indexOf(a) - hints.indexOf(b)).map((h) => h.line).join("\n");
}

/** Hängt jedem Abschnitt die Hinweise seiner Seiten an. */
export function attachHints(a: DocAnnotations, batches: AIBatch[]): AIBatch[] {
  const all = annotationHints(a);
  return all.length ? batches.map((b) => ({ ...b, sections: b.sections.map((s) => ({ ...s, hints: hintText(all, { first: s.firstPage, last: s.lastPage }) })) })) : batches;
}
