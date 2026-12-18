// Modul-Chat mit der lokalen KI: Datei-Kontext (bei der Analyse erzeugt), Auswahl passender Stellen,
// Prompt und gespeicherte Chats. Spiegel: UniSheets/LocalAI/ModuleChat.swift.
// Alles liegt im Datenordner der App (`ChatContext/`, `Chats/`), nie im Modulordner.
import type { FormulaEntry, IndexedDocument, ModuleIndex, Topic } from "../types";

// ----- Datei-Kontext -----

/** Text einer Seite (oder eines Teils einer langen Seite) für den Chat, ohne Leerzeilen. `page` 0-basiert. */
export interface ChatPassage { page: number; text: string }
/**
 * Kontext einer Datei: Seitentexte für die Suche nach passenden Stellen. `modifiedAt` in ms.
 * `complete`: lange Seiten in Teile zerlegt statt abgeschnitten; fehlt bei Kontexten älterer Versionen.
 */
export interface DocumentChatContext { size: number; modifiedAt: number; passages: ChatPassage[]; complete?: boolean }
/** Alle Datei-Kontexte eines Moduls, Schlüssel = relativer Pfad. Datei `ChatContext/<modul-id>.json`. */
export interface ModuleChatContext { version: 1; documents: Record<string, DocumentChatContext> }

export const CHAT_MAX_CHARS_PER_PASSAGE = 1400;
export const CHAT_MAX_CHARS = 400_000;

/** Zeilen zusammenfassen, Mehrfach-Leerzeichen entfernen. */
export function cleanChatText(text: string): string {
  return text.split(/\r?\n/).map((l) => l.split(/[ \t]+/).filter(Boolean).join(" ")).filter(Boolean).join("\n");
}

/** Teilt langen Text an Zeilen- oder Wortgrenzen in Teile. Spiegel: `DocumentChatContext.split`. */
export function splitPassage(text: string): string[] {
  const max = CHAT_MAX_CHARS_PER_PASSAGE, out: string[] = [];
  let rest = text;
  while (rest.length > max) {
    const head = rest.slice(0, max), half = max / 2;
    const line = head.lastIndexOf("\n"), word = head.lastIndexOf(" ");
    const cut = line >= half ? line : word >= half ? word : max;
    out.push(rest.slice(0, cut));
    rest = rest.slice(cut).replace(/^[\n ]+/, "");
  }
  if (rest) out.push(rest);
  return out;
}

/** Von einer älteren Version abgeschnitten (je Seite 1400, je Datei 90 000 Zeichen)? */
export const wasTruncated = (c: DocumentChatContext) =>
  !c.complete && (c.passages.some((p) => p.text.length >= CHAT_MAX_CHARS_PER_PASSAGE) || c.passages.reduce((n, p) => n + p.text.length, 0) >= 90_000);

export function buildChatPassages(pages: { index: number; text: string }[]): ChatPassage[] {
  let total = 0;
  const out: ChatPassage[] = [];
  for (const p of pages) {
    const cleaned = cleanChatText(p.text);
    if (cleaned.length < 12 || total >= CHAT_MAX_CHARS) continue;
    for (const text of splitPassage(cleaned)) {
      if (total >= CHAT_MAX_CHARS) break;
      total += text.length;
      out.push({ page: p.index, text });
    }
  }
  return out;
}

export const emptyChatContext = (): ModuleChatContext => ({ version: 1, documents: {} });

export function normalizeChatContext(raw: unknown): ModuleChatContext {
  const r = raw as Partial<ModuleChatContext> | null;
  return r && typeof r === "object" && r.documents && typeof r.documents === "object" ? { version: 1, documents: r.documents } : emptyChatContext();
}

export const contextMatches = (c: DocumentChatContext | undefined, fp: { size: number; modifiedAt: number }) =>
  !!c && c.size === fp.size && Math.abs(c.modifiedAt - fp.modifiedAt) < 1500;

/** Datei mit gleichem Inhalt unter neuem Pfad bzw. Fingerabdruck (aus der Analyse). Spiegel: `ChatContextMove` in Swift. */
export interface ChatContextMove { from: string; to: string; size: number; modifiedAt: number }

/** Neue Kontexte übernehmen, Kontexte entfernter Dateien löschen. `moves`: vorhandener Kontext zieht mit um statt neu gelesen zu werden. */
export function mergeChatContext(ctx: ModuleChatContext, fresh: Record<string, DocumentChatContext>, keep: Set<string>, moves: ChatContextMove[] = []): ModuleChatContext {
  const moved: Record<string, DocumentChatContext> = {};
  for (const m of moves) { const c = ctx.documents[m.from]; if (c) moved[m.to] = { ...c, size: m.size, modifiedAt: m.modifiedAt }; }
  const documents: Record<string, DocumentChatContext> = {};
  for (const [k, v] of Object.entries({ ...ctx.documents, ...moved, ...fresh })) if (keep.has(k)) documents[k] = v;
  return { version: 1, documents };
}

/** Dateien des Index ohne (aktuellen) Kontext. */
export const missingChatContext = (ctx: ModuleChatContext, idx: ModuleIndex): IndexedDocument[] =>
  idx.documents.filter((d) => {
    const c = ctx.documents[d.relativePath];
    return d.pageCount > 0 && !d.failed && (!contextMatches(c, d.fingerprint) || wasTruncated(c));
  });

// ----- Passende Stellen finden -----

/** Eine Fundstelle, die als nummerierte Quelle an das Modell geht. */
export interface ChatSource { n: number; documentPath: string; page: number; label: string }
export interface ChatSnippet { documentPath: string; documentTitle: string; page: number; text: string }

/** Häufige deutsche und englische Wörter, die nichts über den Inhalt sagen. */
const STOPWORDS = new Set([
  "aber", "alle", "allem", "allen", "aller", "alles", "also", "andere", "anderen", "auch", "auf", "aus", "bei", "beim",
  "bin", "bis", "bitte", "das", "dass", "dein", "deine", "dem", "den", "denn", "der", "des", "dessen", "die", "dies",
  "diese", "diesem", "diesen", "dieser", "dieses", "doch", "dort", "durch", "ein", "eine", "einem", "einen", "einer",
  "eines", "erkläre", "erklär", "erklären", "für", "gibt", "hat", "hier", "ich", "ihr", "ihre", "ist", "jede", "jeder",
  "kann", "kannst", "kein", "keine", "man", "mehr", "mein", "mich", "mir", "mit", "muss", "nach", "nicht", "noch", "nur",
  "oder", "ohne", "sehr", "sein", "seine", "sich", "sie", "sind", "so", "soll", "über", "um", "und", "uns", "unter",
  "vom", "von", "vor", "war", "was", "welche", "welcher", "welches", "wenn", "werden", "wie", "wieso", "warum", "wir",
  "wird", "wo", "zu", "zum", "zur", "zwischen", "the", "and", "for", "with", "what", "how", "why", "this", "that",
  "kurz", "einfach", "genau", "bedeutet", "heißt", "geht", "gehts", "mal", "fasse", "zusammen", "zusammenfassung",
]);

export function chatStem(word: string): string {
  if ([...word].length <= 5) return word;
  for (const suffix of ["ungen", "ung", "en", "er", "es", "em", "e", "n", "s"]) {
    if (word.endsWith(suffix) && [...word].length - suffix.length >= 4) return word.slice(0, -suffix.length);
  }
  return word;
}

/** Kleinbuchstaben, nur Buchstaben/Ziffern, ohne Füllwörter, grob auf den Wortstamm gekürzt. */
export function chatTerms(text: string): string[] {
  const out: string[] = [];
  for (const w of text.toLowerCase().split(/[^\p{L}\p{N}]+/u)) {
    if ([...w].length < 2 || STOPWORDS.has(w)) continue;
    out.push(chatStem(w));
  }
  return out;
}

const flat = (ts: Topic[]): Topic[] => ts.flatMap((t) => [t, ...flat(t.subtopics)]);
const titleOf = (d: IndexedDocument) => d.displayTitle || d.title;

/** Kontext-Stellen eines Moduls; Dateien ohne Kontext steuern Themen, Kurzfassungen und Stichpunkte aus dem Index bei. */
/** Seiten mit weniger Text gelten als dünn: Dort ergänzt der Index (Texterkennung, Themen, KI-Notizen). */
export const CHAT_THIN_PAGE = 200;

/** Formel als eine Zeile („Ohmsches Gesetz: U = R · I (U: Spannung [V])“). Spiegel: `ChatRetriever.formulaLine`. */
export const formulaLine = (f: FormulaEntry) => `${f.label ? `${f.label}: ` : ""}${f.expression}${f.symbols.length ? ` (${f.symbols.join("; ")})` : ""}`;

/**
 * Kontext-Stellen eines Moduls: Seitentexte aus `ChatContext`, dazu für Seiten ohne (genug) Text, etwa Scans, Themen,
 * Stichpunkte, Kurzfassungen und Begriffe aus der Analyse (inklusive Texterkennung und KI-Notizen) und je Datei ein
 * Überblick mit Klausur-Schwerpunkten. Spiegel: `ChatRetriever.snippets`.
 */
export function chatSnippets(idx: ModuleIndex, ctx: ModuleChatContext): ChatSnippet[] {
  const out: ChatSnippet[] = [];
  for (const d of idx.documents) {
    const title = titleOf(d);
    const passages = ctx.documents[d.relativePath]?.passages ?? [];
    for (const p of passages) out.push({ documentPath: d.relativePath, documentTitle: title, page: p.page, text: p.text });
    const covered = new Set(passages.filter((p) => p.text.length >= CHAT_THIN_PAGE).map((p) => p.page));
    const byPage = new Map<number, string[]>();
    const add = (page: number, ...lines: string[]) => byPage.set(page, [...(byPage.get(page) ?? []), ...lines]);
    for (const t of flat(d.topics)) add(t.pageIndex, t.title, ...t.keyPoints.slice(0, 6).map((k) => k.text));
    for (const g of d.notes?.digests ?? []) add(g.pageIndex, g.aiSummary ?? g.summary);
    for (const t of [...(d.notes?.aiTerms ?? []), ...(d.notes?.definitions ?? [])]) add(t.pageIndex, `${t.term}: ${t.explanation}`);
    for (const f of d.notes?.aiFormulas ?? []) add(f.pageIndex, formulaLine(f));
    for (const [page, lines] of [...byPage].sort((a, b) => a[0] - b[0])) {
      if (covered.has(page)) continue;
      const text = cleanChatText(lines.join("\n"));
      if (text) out.push({ documentPath: d.relativePath, documentTitle: title, page, text: text.slice(0, 1400) });
    }
    if (d.notes) {
      const overview = d.notes.aiOverview?.trim() ? d.notes.aiOverview : d.notes.overview;
      const lines = [overview ? `Überblick über die Datei: ${overview}` : "", d.notes.aiExamFocus?.length ? `Klausur-Schwerpunkte: ${d.notes.aiExamFocus.join("; ")}` : ""].filter(Boolean);
      const text = cleanChatText(lines.join("\n"));
      if (text) out.push({ documentPath: d.relativePath, documentTitle: title, page: d.topics[0]?.pageIndex ?? passages[0]?.page ?? 0, text: text.slice(0, 1400) });
    }
  }
  return out;
}

/**
 * Wählt die passendsten Stellen (BM25) bis zum Zeichenbudget. `focusPath` bevorzugt die geöffnete Datei,
 * `onlyFocus` beschränkt auf sie, `focusPage` nimmt die angezeigte Seite immer mit.
 */
export function selectChatSnippets(query: string, snippets: ChatSnippet[], o: { budget: number; focusPath?: string | null; onlyFocus?: boolean; focusPage?: number | null; maxSources?: number }): ChatSnippet[] {
  const focusPath = o.focusPath ?? null, focusPage = o.focusPage ?? null, maxSources = o.maxSources ?? 10;
  const pool = o.onlyFocus && focusPath ? snippets.filter((s) => s.documentPath === focusPath) : snippets;
  if (!pool.length) return [];
  const q = [...new Set(chatTerms(query))];
  const docs = pool.map((s) => chatTerms(`${s.text} ${s.documentTitle}`));
  const avg = docs.reduce((n, d) => n + d.length, 0) / Math.max(1, docs.length);
  const df = new Map<string, number>();
  for (const d of docs) for (const t of new Set(d)) if (q.includes(t)) df.set(t, (df.get(t) ?? 0) + 1);
  const n = pool.length;
  const scored = docs.map((d, i) => {
    const tf = new Map<string, number>();
    for (const t of d) if (df.has(t)) tf.set(t, (tf.get(t) ?? 0) + 1);
    let s = 0;
    for (const t of q) {
      const f = tf.get(t), dft = df.get(t);
      if (!f || !dft) continue;
      const idf = Math.log(1 + (n - dft + 0.5) / (dft + 0.5));
      s += idf * f * 2.2 / (f + 1.2 * (0.25 + 0.75 * d.length / Math.max(1, avg)));
    }
    if (focusPath && pool[i].documentPath === focusPath) s = s * 1.4 + 0.05;
    if (focusPage != null && pool[i].documentPath === focusPath && Math.abs(pool[i].page - focusPage) <= 1) s += 0.6;
    return { i, s };
  }).sort((a, b) => (b.s - a.s) || (a.i - b.i));
  const chosen: ChatSnippet[] = [];
  let used = 0;
  // Angezeigte Seite zuerst, wenn die Frage sich auf sie bezieht („Was bedeutet diese Formel?“) oder nur die Datei zählt.
  if (focusPage != null && focusPath && (o.onlyFocus || refersToPage(query))) {
    const here = pool.find((s) => s.documentPath === focusPath && s.page === focusPage);
    if (here) { chosen.push(here); used += here.text.length; }
  }
  const anyHit = scored.some((x) => x.s > 0.05);
  for (const { i, s } of scored) {
    if (chosen.length >= maxSources) break;
    if (anyHit && s <= 0.05) break;
    const sn = pool[i];
    if (chosen.includes(sn) || used + sn.text.length > o.budget) continue;
    chosen.push(sn); used += sn.text.length;
  }
  return chosen;
}

/** Bezieht sich die Frage auf die angezeigte Seite („diese Formel“, „hier“, „auf der Folie“)? */
export const refersToPage = (q: string) => /\b(diese[rsmn]?|hier|aktuelle[nr]?|seite|folie|abbildung|grafik|diagramm|tabelle|formel)\b/i.test(q);

export const chatSourceLabel = (title: string, page: number) => `${title} · S. ${page + 1}`;

// ----- Prompt -----

export function chatSystemPrompt(moduleTitle: string): string {
  return `Du bist der Lernassistent in Uni-Sheets für das Modul „${moduleTitle}“. Ein Student stellt dir Fragen zu seinen Unterlagen.
Antworte auf Deutsch, verständlich und lernfreundlich: kurze Absätze, Aufzählungen wo sinnvoll, Formeln exakt wie in den Unterlagen.
Stütze dich auf die nummerierten Auszüge. Belege jede inhaltliche Aussage mit der Nummer des Auszugs in eckigen Klammern, z. B. [2].
Steht die Antwort nicht in den Auszügen, sag das ehrlich in einem Satz. Allgemeines Wissen darfst du dann nur kurz ergänzen und musst es als „Allgemein:“ kennzeichnen.
Erfinde keine Seitenzahlen, Quellen oder Formeln.
Das Modul-Wissen (falls mitgeschickt) gibt dir den Überblick über das Modul; Einzelheiten belegst du mit den Auszügen.`;
}

export interface ChatTurn { fromUser: boolean; text: string }

export function chatUserPrompt(o: { question: string; sources: { n: number; label: string; text: string }[]; history: ChatTurn[]; moduleOutline: string; knowledge?: string; annotations?: string }): string {
  const parts: string[] = [];
  if (o.knowledge) parts.push(`Modul-Wissen (Zusammenfassung der Unterlagen):\n${o.knowledge}`);
  if (o.moduleOutline) parts.push(`Inhalt des Moduls (Dateien):\n${o.moduleOutline}`);
  parts.push(o.sources.length
    ? "Auszüge aus den Unterlagen:\n" + o.sources.map((s) => `[${s.n}] ${s.label}\n${s.text}`).join("\n\n")
    : "Auszüge: keine passenden Stellen gefunden.");
  if (o.annotations) parts.push(`Markierungen und Kommentare des Nutzers in der geöffneten Datei (ihm wichtig; als Beleg zählen nur die Auszüge):\n${o.annotations}`);
  const recent = o.history.slice(-6);
  if (recent.length) parts.push("Bisheriges Gespräch:\n" + recent.map((t) => `${t.fromUser ? "Student" : "Assistent"}: ${t.text.slice(0, 700)}`).join("\n"));
  parts.push(`Frage: ${o.question}`);
  return parts.join("\n\n");
}

/** Text einer Antwort als einzeilige Notiz: ohne Markdown und Quellennummern, an einer Satzgrenze gekürzt. Spiegel: `ChatPrompt.noteText`. */
export function chatNoteText(answer: string, limit = 500): string {
  const t = answer.replace(/^\s*([-*•]|\d+[.)]|#{1,4})\s+/gm, "").replace(/\*\*/g, "").replace(/`/g, "")
    .replace(/\s*\[\d+(?:[,;] ?\d+)*\]/g, "").replace(/\s+/g, " ").trim();
  if (t.length <= limit) return t;
  const cut = t.slice(0, limit);
  const end = Math.max(cut.lastIndexOf("."), cut.lastIndexOf("!"), cut.lastIndexOf("?"));
  return end + 1 > limit / 2 ? cut.slice(0, end + 1) : `${cut.trim()} …`;
}

/** Kurze Übersicht der Dateien (für Fragen nach dem Aufbau des Moduls). */
export function chatOutline(idx: ModuleIndex, limit = 40): string {
  return idx.documents.slice(0, limit).map((d) => {
    const topics = d.topics.slice(0, 5).map((t) => t.title).join(", ");
    return `- ${titleOf(d)}${topics ? `: ${topics}` : ""}`;
  }).join("\n");
}

/** Quellen-Nummern, auf die die Antwort verweist, in Reihenfolge des ersten Auftretens. */
export function citedNumbers(answer: string): number[] {
  const out: number[] = [];
  for (const m of answer.matchAll(/\[([^\]]*)\]/g)) {
    for (const part of m[1].split(/[,; ]+/)) {
      if (!/^\d+$/.test(part)) continue;
      const n = Number(part);
      if (!out.includes(n)) out.push(n);
    }
  }
  return out;
}

/** Titel eines neuen Chats aus der ersten Frage. */
export function chatTitleFrom(question: string): string {
  const line = (question.split(/\r?\n/)[0] ?? question).trim();
  return line.length > 48 ? `${line.slice(0, 46).trim()} …` : line;
}

// ----- Gespeicherte Chats -----

export interface ChatMessage {
  id: string; role: "user" | "assistant"; text: string;
  /** ms seit 1970. */
  createdAt: number;
  sources?: ChatSource[];
  /** Modell der Antwort. */
  model?: string;
  /** Antwort abgebrochen oder fehlgeschlagen. */
  error?: string;
  /** Mit „Merken“ als Notiz ins Modul-Wissen übernommen. */
  remembered?: boolean;
}
export interface ModuleChat { id: string; title: string; createdAt: number; updatedAt: number; messages: ChatMessage[] }
/** Datei `Chats/<modul-id>.json`. */
export interface ModuleChatFile { version: 1; chats: ModuleChat[] }

export function normalizeChatFile(raw: unknown): ModuleChatFile {
  const r = raw as Partial<ModuleChatFile> | null;
  return { version: 1, chats: Array.isArray(r?.chats) ? r!.chats.filter((c) => c && typeof c.id === "string" && Array.isArray(c.messages)) : [] };
}

/** Neueste zuerst. */
export const sortedChats = (f: ModuleChatFile) => [...f.chats].sort((a, b) => b.updatedAt - a.updatedAt);
