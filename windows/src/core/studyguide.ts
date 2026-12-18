import type { ModuleSummary } from "./module-summary";
import type { DefinitionEntry, DocumentKind, ExerciseTask, FormulaEntry, IndexedDocument, KeyPoint, ModuleIndex, StudyProgress, Topic, TopicDigest } from "./types";
import { isNoiseTerm } from "./analysis/noise";
import { normalize } from "./analysis/identity";
import { keywordVectors } from "./analysis/grouping";
import { cosine } from "./analysis/ranking";
import { OTHER_SECTION_TITLE, flattenTopic, labeledTitle, numbered, sections } from "./outline";
import { isDue, newCard } from "./srs";

export interface DocumentRef { id: string; relativePath: string; title: string; kind: DocumentKind; fileType: string }
export interface Chapter { id: string; number: number | null; title: string; kind?: DocumentKind; documents: ChapterDocument[] }
export interface ChapterDocument { ref: DocumentRef; overview: string; digests: TopicDigest[]; importantPoints: KeyPoint[]; topics: Topic[]; pageCount: number }
export interface FormulaItem { formula: FormulaEntry; document: DocumentRef; chapterTitle: string }
export interface GlossaryItem { definition: DefinitionEntry; document: DocumentRef; alsoIn: number }
export interface FocusTopic { key: string; term: string; score: number; lectureCount: number; practiceCount: number; examCount: number; hinted: boolean; documentIDs: string[] }
export interface PracticeSheet { document: DocumentRef; number: number | null; tasks: ExerciseTask[]; relatedChapter?: string; relatedDocumentID?: string }
export interface Hint { point: KeyPoint; document: DocumentRef }
export interface Flashcard { id: string; kind: "definition" | "formula"; front: string; back: string; detail?: string; documentID: string; pageIndex: number; source: string }
export interface StudyGuide {
  moduleName: string; overview: string; lectureCount: number; practiceCount: number; examCount: number;
  chapters: Chapter[]; formulas: FormulaItem[]; glossary: GlossaryItem[]; focus: FocusTopic[]; practice: PracticeSheet[]; hints: Hint[]; flashcards: Flashcard[];
  /** Zusammenfassung aus dem Modul-Wissen (`Modul.md`); ergänzt der Main-Prozess. */
  summary?: ModuleSummary | null;
}

/** KI-Formeln zuerst, danach Formeln der eingebauten Analyse mit anderem Ausdruck. Spiegel: `DocumentNotes.mergedFormulas`. */
export function mergedFormulas(ai: FormulaEntry[] | undefined, base: FormulaEntry[]): FormulaEntry[] {
  if (!ai?.length) return base;
  const known = new Set(ai.map((f) => formulaKey(f.expression)));
  return [...ai, ...base.filter((f) => !known.has(formulaKey(f.expression)))];
}

export const formulaKey = (s: string) => s.toLowerCase().replace(/\s+/g, "").replace(/·/g, "*").replace(/×/g, "*").replace(/−/g, "-");
/**
 * Anzeige einer vollständig ausgewerteten Datei (`aiDepth === "deep"`): Rohfunde der eingebauten Analyse, die die KI
 * geprüft und weggelassen hat (Termine, „Kurze Pause“, Zahlenbeispiele als Formel), fallen aus Begriffen, Formeln und Themen.
 * Der Index bleibt unverändert, „Original“ zeigt weiter alles. Spiegel: `IndexedDocument.withoutRawFindings`.
 */
export function withoutRawFindings(d: IndexedDocument): IndexedDocument {
  const n = d.notes;
  if (!n?.aiRefinedAt || n.aiDepth !== "deep") return d;
  const summarized = new Set(n.digests.filter((g) => g.aiSummary).map((g) => g.topicID));
  const worked = (ts: Topic[]): Topic[] => ts.flatMap((t) => {
    const subtopics = worked(t.subtopics);
    return t.aiExplanation || summarized.has(t.id) || subtopics.length ? [{ ...t, subtopics }] : [];
  });
  const topics = worked(d.topics);
  // Ohne erklärtes Thema: hat die KI auch keine Stichpunkte, ist die Datei kein Lernstoff (Quelle, Dublette, Orga).
  const keepAll = !topics.length && !!n.aiKeyPoints?.length;
  const shown = new Set(topics.flatMap(flattenTopic).map((t) => t.id));
  return { ...d, topics: keepAll ? d.topics : topics, notes: { ...n,
    digests: keepAll ? n.digests : n.digests.filter((g) => g.aiSummary || shown.has(g.topicID)),
    definitions: n.aiTerms ? [] : n.definitions, formulas: n.aiFormulas ? [] : n.formulas } };
}

const list = (items: string[]) => (items.length <= 1 ? items[0] ?? "" : items.slice(0, -1).join(", ") + " und " + items[items.length - 1]);
const isLectureLike = (k: DocumentKind | undefined) => k === "lecture" || k === "script" || k === "other" || k === undefined;
const words = (s: string) => normalize(s).split(/[^\p{L}\p{N}]+/u).filter(Boolean).join(" ");
const nat = (a: string, b: string) => a.localeCompare(b, "de", { numeric: true, sensitivity: "base" });

/** `useAI`: KI-Fassung (Überblick, Kurzfassungen, Stichpunkte, Begriffe, Schwerpunkte) statt Original, wo vorhanden. Spiegel: `StudyGuide.make(from:moduleName:useAI:)`. */
export function makeStudyGuide(rawIndex: ModuleIndex, moduleName: string, useAI = true): StudyGuide {
  const index = useAI ? { ...rawIndex, documents: rawIndex.documents.map(withoutRawFindings) } : rawIndex;
  const ai = (d: IndexedDocument) => useAI && !!d.notes?.aiRefinedAt;
  const secs = sections(index);
  const byID = new Map(index.documents.map((d) => [d.id, d]));
  const ref = (d: IndexedDocument): DocumentRef => ({ id: d.id, relativePath: d.relativePath, title: labeledTitle(d), kind: d.kind ?? "other", fileType: d.fileType });
  const chapters: Chapter[] = [];
  const chapterOf = new Map<string, string>();
  for (const s of secs) {
    const docs = s.documentIDs.map((i) => byID.get(i)).filter((d): d is IndexedDocument => !!d);
    docs.forEach((d) => chapterOf.set(d.id, s.number !== null ? `VL ${s.number}: ${s.title}` : s.title));
    chapters.push({ id: s.id, number: s.number, title: s.title, kind: s.kind, documents: docs.map((d) => ({
      ref: ref(d), overview: (ai(d) ? d.notes?.aiOverview : undefined) || d.notes?.overview || "",
      digests: (d.notes?.digests ?? []).map((g) => (ai(d) || !g.aiSummary ? g : { ...g, aiSummary: undefined })),
      importantPoints: (ai(d) && d.notes?.aiKeyPoints?.length ? d.notes.aiKeyPoints : d.notes?.importantPoints) ?? [], topics: d.topics, pageCount: d.pageCount })) });
  }
  const ordered = secs.flatMap((s) => s.documentIDs.map((i) => byID.get(i)).filter((d): d is IndexedDocument => !!d));
  const formulas: FormulaItem[] = [];
  const seenF = new Set<string>();
  for (const d of ordered) for (const f of mergedFormulas(useAI ? d.notes?.aiFormulas : undefined, d.notes?.formulas ?? [])) { const k = formulaKey(f.expression); if (!seenF.has(k)) { seenF.add(k); formulas.push({ formula: f, document: ref(d), chapterTitle: chapterOf.get(d.id) ?? "" }); } }
  const gl = new Map<string, GlossaryItem>();
  for (const d of ordered) for (const def of [...(ai(d) ? d.notes?.aiTerms ?? [] : []), ...(d.notes?.definitions ?? [])]) {
    if (isNoiseTerm(def.term)) continue; // alte Indizes können „Abb. 1“ & Co. noch enthalten
    const k = normalize(def.term), ex = gl.get(k);
    if (ex) ex.alsoIn += 1; else gl.set(k, { definition: def, document: ref(d), alsoIn: 0 });
  }
  const glossary = [...gl.values()].sort((a, b) => nat(a.definition.term, b.definition.term));
  const hints = ordered.flatMap((d) => [
    ...(ai(d) ? (d.notes?.aiExamFocus ?? []).map((text, i): KeyPoint => ({ id: `${d.id}-ai-${i}`, text, kind: "keyPoint", pageIndex: 0, score: 1 })) : []),
    ...(d.notes?.examHints ?? []),
  ].map((p) => ({ point: p, document: ref(d) })));
  const focus = focusTopics(ordered, hints.map((h) => h.point.text), 12, useAI);
  const practice = practiceSheets(ordered, chapterOf, ref);
  const flashcards = makeFlashcards(glossary, formulas);
  const lectures = ordered.filter((d) => isLectureLike(d.kind)).length;
  const practiceCount = ordered.filter((d) => d.kind === "exercise").length;
  const exams = ordered.filter((d) => d.kind === "exam").length;
  return { moduleName, overview: moduleOverview(moduleName, chapters, lectures, practiceCount, exams, focus, formulas.length, glossary.length),
    lectureCount: lectures, practiceCount, examCount: exams, chapters, formulas, glossary, focus, practice, hints, flashcards };
}

export function focusTopics(docs: IndexedDocument[], hints: string[], limit = 12, useAI = false): FocusTopic[] {
  // Hat die KI Begriffe bestimmt, zählen nur diese (Fachbegriffe statt Einzelwörter wie „Elektrische“ oder „Back“).
  const vocabulary = new Map<string, string>();
  if (useAI) for (const d of docs) for (const t of d.notes?.aiRefinedAt ? d.notes.aiTerms ?? [] : []) { const k = normalize(t.term); if (k.length >= 3 && !isNoiseTerm(t.term) && !vocabulary.has(k)) vocabulary.set(k, t.term); }
  const aiTermsIn = (d: IndexedDocument): [string, number][] => {
    const n = d.notes;
    const text = ` ${words([...d.keywords, n?.aiOverview ?? "", ...(n?.aiKeyPoints ?? []).map((p) => p.text), ...(n?.aiTerms ?? []).flatMap((t) => [t.term, t.explanation]), ...(n?.aiExamFocus ?? []), ...(n?.tasks ?? []).flatMap((t) => [t.title, ...t.keywords])].join(" "))} `;
    return [...vocabulary].filter(([k]) => text.includes(` ${words(k)} `)).map(([, term]) => [term, 1]);
  };
  const acc = new Map<string, { surface: string; score: number; lecture: number; practice: number; exam: number; docs: string[] }>();
  for (const d of docs) {
    const kind = d.kind ?? "other";
    const weight = kind === "exam" ? 3 : kind === "exercise" || kind === "solution" ? 2 : kind === "organisational" ? 0 : 1;
    if (!weight) continue;
    const terms: [string, number][] = vocabulary.size ? aiTermsIn(d) : d.keywords.map((k, i) => [k, 1 / Math.sqrt(i + 1)]);
    if (!vocabulary.size) {
      for (const def of d.notes?.definitions ?? []) terms.push([def.term, 0.6]);
      for (const t of d.notes?.tasks ?? []) for (const k of t.keywords) terms.push([k, 0.5]);
    }
    for (let i = terms.length - 1; i >= 0; i--) if (isNoiseTerm(terms[i][0])) terms.splice(i, 1);
    const seen = new Set<string>();
    for (const [term, w] of terms) {
      const key = normalize(term);
      if (key.length < 3 || seen.has(key)) continue;
      seen.add(key);
      const e = acc.get(key) ?? { surface: term, score: 0, lecture: 0, practice: 0, exam: 0, docs: [] };
      e.score += weight * w;
      if (kind === "exam") e.exam++; else if (kind === "exercise" || kind === "solution") e.practice++; else e.lecture++;
      e.docs.push(d.id);
      acc.set(key, e);
    }
  }
  const hintText = hints.map(normalize).join(" ");
  const result: FocusTopic[] = [];
  for (const [key, e] of acc) {
    const hinted = !!hintText && hintText.includes(key);
    if (!(e.docs.length >= 2 || e.exam > 0 || hinted)) continue;
    const kinds = [e.lecture, e.practice, e.exam].filter((x) => x > 0).length;
    result.push({ key, term: e.surface.charAt(0).toUpperCase() + e.surface.slice(1), score: e.score * (1 + 0.35 * (kinds - 1)) + (hinted ? 2 : 0),
      lectureCount: e.lecture, practiceCount: e.practice, examCount: e.exam, hinted, documentIDs: e.docs });
  }
  result.sort((a, b) => b.score - a.score || (a.term < b.term ? -1 : 1));
  const chosen: FocusTopic[] = [];
  for (const t of result) { if (chosen.length >= limit) break; if (chosen.some((c) => c.key.split(" ").includes(t.key))) continue; chosen.push(t); }
  return chosen;
}

function practiceSheets(docs: IndexedDocument[], chapterOf: Map<string, string>, ref: (d: IndexedDocument) => DocumentRef): PracticeSheet[] {
  const vecs = keywordVectors(docs);
  const lecIdx = docs.map((_, i) => i).filter((i) => isLectureLike(docs[i].kind));
  const out: PracticeSheet[] = [];
  docs.forEach((d, i) => {
    if (!(d.kind === "exercise" || d.kind === "solution" || d.kind === "exam")) return;
    let best = -1, bs = 0.08;
    for (const j of lecIdx) { const s = cosine(vecs[i], vecs[j]); if (s > bs) { bs = s; best = j; } }
    const related = best >= 0 ? docs[best] : undefined;
    out.push({ document: ref(d), number: d.sequenceNumber ?? null, tasks: d.notes?.tasks ?? [], relatedChapter: related ? chapterOf.get(related.id) : undefined, relatedDocumentID: related?.id });
  });
  return out;
}

export function makeFlashcards(glossary: GlossaryItem[], formulas: FormulaItem[]): Flashcard[] {
  const cards: Flashcard[] = glossary.map((g) => ({ id: "def|" + normalize(g.definition.term), kind: "definition", front: g.definition.term, back: g.definition.explanation, documentID: g.document.id, pageIndex: g.definition.pageIndex, source: g.document.title }));
  for (const f of formulas) if (f.formula.label) cards.push({ id: "f|" + formulaKey(f.formula.expression), kind: "formula", front: f.formula.label, back: f.formula.expression, detail: f.formula.symbols.length ? f.formula.symbols.join("\n") : undefined, documentID: f.document.id, pageIndex: f.formula.pageIndex, source: f.document.title });
  return cards;
}

export function dueCards(cards: Flashcard[], progress: StudyProgress, at: number): Flashcard[] {
  return cards.filter((c) => isDue(progress.cards[c.id] ?? newCard(), at)).sort((a, b) => (progress.cards[a.id]?.due ?? 0) - (progress.cards[b.id]?.due ?? 0));
}

export function topicKey(documentPath: string, topicTitle: string) { return `${documentPath}#${normalize(topicTitle)}`; }
/** Lernstand mit neuen Dateipfaden (alt → neu) in den Schlüsseln. Spiegel: `StudyProgress.renamingPaths`. */
export function renameProgressPaths(p: StudyProgress, renames: Record<string, string>): StudyProgress {
  const moved = (key: string) => {
    // Längster passender Pfad, falls ein Dateiname selbst „#“ enthält.
    const old = Object.keys(renames).filter((r) => key.startsWith(r + "#")).sort((a, b) => b.length - a.length)[0];
    return old === undefined ? key : renames[old] + key.slice(old.length);
  };
  // Umbenannte zuletzt, damit sie einen liegengebliebenen Stand am Zielpfad ersetzen.
  const entries = Object.entries(p.topics);
  return { ...p, topics: Object.fromEntries([...entries.filter(([k]) => moved(k) === k), ...entries.filter(([k]) => moved(k) !== k).map(([k, v]) => [moved(k), v] as const)]),
    doneTasks: [...new Set(p.doneTasks.map(moved))] };
}
export function taskKey(documentPath: string, number: string) { return `${documentPath}#aufgabe-${number}`; }

export function topicProgress(g: StudyGuide, p: StudyProgress) {
  let understood = 0, review = 0, total = 0;
  for (const c of g.chapters) for (const d of c.documents) for (const t of d.topics) {
    total++;
    const s = p.topics[topicKey(d.ref.relativePath, t.title)] ?? "new";
    if (s === "understood") understood++; else if (s === "review") review++;
  }
  return { understood, review, total };
}

function moduleOverview(name: string, chapters: Chapter[], lectures: number, practice: number, exams: number, focus: FocusTopic[], formulas: number, terms: number): string {
  const parts: string[] = [], counts: string[] = [];
  if (lectures) counts.push(lectures === 1 ? "1 Vorlesungsunterlage" : `${lectures} Vorlesungsunterlagen`);
  if (practice) counts.push(practice === 1 ? "1 Übungsblatt" : `${practice} Übungsblätter`);
  if (exams) counts.push(exams === 1 ? "1 Altklausur" : `${exams} Altklausuren`);
  if (counts.length) parts.push(`${name} umfasst ${list(counts)}.`);
  const titles = chapters.filter((c) => !c.kind && c.title !== OTHER_SECTION_TITLE && c.title !== "Weitere Unterlagen").map((c) => numbered(c.title, c.number));
  if (titles.length) parts.push(`Inhalte: ${list(titles.slice(0, 8))}${titles.length > 8 ? " u. a." : "."}`);
  if (focus.length) parts.push(`Klausur-Schwerpunkte: ${list(focus.slice(0, 5).map((f) => f.term))}.`);
  const col: string[] = [];
  if (formulas) col.push(formulas === 1 ? "1 Formel" : `${formulas} Formeln`);
  if (terms) col.push(terms === 1 ? "1 Begriff" : `${terms} Begriffe`);
  if (col.length) parts.push(`Gesammelt: ${list(col)}.`);
  return parts.join(" ");
}

export function studyGuideMarkdown(g: StudyGuide): string {
  const out: string[] = [`# Lernzettel – ${g.moduleName}`, "", g.overview, ""];
  if (g.focus.length) { out.push("## Klausur-Schwerpunkte", ...g.focus.map((f) => `- **${f.term}**`), ""); }
  for (const c of g.chapters) {
    out.push(`## ${numbered(c.title, c.number)}`);
    for (const d of c.documents) {
      out.push(`### ${d.ref.title}`);
      if (d.overview) out.push(d.overview);
      for (const p of d.importantPoints) out.push(`- ${p.text} _(S. ${p.pageIndex + 1})_`);
      out.push("");
    }
  }
  if (g.formulas.length) { out.push("## Formelsammlung"); for (const f of g.formulas) out.push(`- ${f.formula.label ? `**${f.formula.label}:** ` : ""}\`${f.formula.expression}\`${f.formula.symbols.length ? ` – ${f.formula.symbols.join("; ")}` : ""}`); out.push(""); }
  if (g.glossary.length) { out.push("## Begriffe"); for (const x of g.glossary) out.push(`- **${x.definition.term}:** ${x.definition.explanation}`); out.push(""); }
  return out.join("\n");
}

/** Sammlung „Formeln & Inhalte“ (Inhaltsverzeichnis + Formelsammlung). */
export function collectionMarkdown(g: StudyGuide): string {
  const out: string[] = [`# ${g.moduleName} – Formeln & Inhalte`, "", "## Inhaltsverzeichnis"];
  for (const c of g.chapters) {
    out.push(`- **${numbered(c.title, c.number)}**`);
    for (const d of c.documents) { out.push(`  - ${d.ref.title}`); for (const t of d.topics.flatMap(flattenTopic)) out.push(`${"  ".repeat(2 + t.level)}- ${t.title} (S. ${t.pageIndex + 1})`); }
  }
  out.push("", "## Formelsammlung");
  for (const f of g.formulas) out.push(`- ${f.formula.label ? `**${f.formula.label}:** ` : ""}\`${f.formula.expression}\``);
  return out.join("\n");
}
