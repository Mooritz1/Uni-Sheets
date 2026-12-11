import { randomUUID } from "../uuid";
import type { DocumentFileType, DocumentNotes, ExerciseTask, FileFingerprint, IndexedDocument, KeyPoint, Topic } from "../types";
import { type ExtractedDocument, type TextPosition, looksLikeSlides, plainText, posLess, usedOCR } from "./extracted";
import { isNoiseTerm } from "./noise";
import { type FoundFormula, definitionEntry, extractFormulas } from "./formulas";
import { classifyKind, contentCandidates, isPractice, normalize, resolveTitle, sequenceNumber } from "./identity";
import { detectTasks, isTaskTitle } from "./exercises";
import * as KP from "./keypoints";
import { type Lang, dominantLanguage, tokenize, type WordToken } from "./language";
import { cosine, inverseDocumentFrequency, keywordTextRank, sentenceTextRank, tfidf, type TermVector } from "./ranking";
import { type ContentUnit, type DetectedHeading, type StructuredDocument, boilerplateKeys, structure, usableMetadataTitle } from "./structurer";

const MAX_KEYWORDS = 15, MAX_KP_LEN = 280;

export function truncate(text: string, len: number): string {
  if (text.length <= len) return text;
  const cut = text.slice(0, len);
  const b = cut.lastIndexOf(" ");
  return (b > 0 ? cut.slice(0, b) : cut) + " …";
}
const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

export class RankingContext {
  constructor(public units: ContentUnit[], public tokens: WordToken[][], public vectors: TermVector[],
              public keywordScore: Map<string, number>, public surfaces: Map<string, string>, public documentID: string) {}

  coverage(id: number): number {
    const terms = this.tokens[id].filter((t) => t.isCandidate).map((t) => t.term);
    if (!terms.length) return 0;
    let sum = 0;
    for (const t of new Set(terms)) sum += this.keywordScore.get(t) ?? 0;
    return sum / Math.sqrt(terms.length);
  }

  selectKeyPoints(unitIDs: number[]): { points: KeyPoint[]; summary: KeyPoint | null } {
    if (!unitIDs.length) return { points: [], summary: null };
    let pool = unitIDs;
    if (pool.length > 80) pool = [...pool].sort((a, b) => this.coverage(b) - this.coverage(a)).slice(0, 80).sort((a, b) => a - b);
    const ranks = sentenceTextRank(pool.map((i) => this.vectors[i]));
    const maxCov = Math.max(...pool.map((i) => this.coverage(i)), 0.0001);
    let scored = pool.map((id, k) => {
      const text = this.units[id].text;
      const w = text.split(" ").length;
      let score = ranks[k] * 0.65 + (this.coverage(id) / maxCov) * 0.35 + KP.bonus(text);
      if (w < 5) score *= 0.6;
      if (w > 45) score *= 0.75;
      return { id, score };
    }).sort((a, b) => b.score - a.score || a.id - b.id);
    const n = unitIDs.length;
    const target = n <= 4 ? n : Math.min(8, Math.max(3, Math.round(Math.sqrt(n) * 1.6)));
    let summary: KeyPoint | null = null;
    if (n >= 6) {
      const cand = scored.filter((s) => { const t = this.units[s.id].text; return t.split(" ").length >= 8 && KP.kindOf(t) === "keyPoint"; }).slice(0, 2);
      if (cand.length) {
        const ordered = [...cand].sort((a, b) => a.id - b.id);
        summary = { id: randomUUID(), text: truncate(ordered.map((o) => this.units[o.id].text).join(" "), MAX_KP_LEN * 2), kind: "summary", pageIndex: this.units[ordered[0].id].position.page, score: 1 };
        const used = new Set(ordered.map((o) => o.id));
        scored = scored.filter((s) => !used.has(s.id));
      }
    }
    const chosen: { id: number; score: number }[] = [];
    const dup = (id: number) => chosen.some((c) => cosine(this.vectors[c.id], this.vectors[id]) > 0.85 || this.units[c.id].text === this.units[id].text);
    for (const e of scored) if (chosen.length < 2 && KP.isDefinition(this.units[e.id].text) && !dup(e.id)) chosen.push(e);
    for (const e of scored) if (chosen.length < target && !chosen.some((c) => c.id === e.id) && !dup(e.id)) chosen.push(e);
    const top = Math.max(...chosen.map((c) => c.score), 0.0001);
    const points = chosen.sort((a, b) => (posLess(this.units[a.id].position, this.units[b.id].position) ? -1 : 1)).map((e) => {
      const text = this.units[e.id].text;
      return { id: randomUUID(), text: truncate(text, MAX_KP_LEN), kind: KP.kindOf(text), pageIndex: this.units[e.id].position.page, score: Math.min(1, e.score / top) } as KeyPoint;
    });
    return { points, summary };
  }

  topTerms(ids: number[], limit: number): string[] {
    const score = new Map<string, number>();
    for (const id of ids) for (const t of this.tokens[id]) if (t.isCandidate && t.isNoun) score.set(t.term, (score.get(t.term) ?? 0) + (this.keywordScore.get(t.term) ?? 0) + 0.01);
    return [...score].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1)).slice(0, limit).map(([t]) => this.surfaces.get(t)).filter((s): s is string => !!s).map(cap);
  }
}

function surfaceForms(tokens: WordToken[][]): Map<string, string> {
  const counts = new Map<string, Map<string, number>>();
  for (const unit of tokens) for (const t of unit) if (t.isCandidate) {
    const m = counts.get(t.term) ?? new Map(); m.set(t.surface, (m.get(t.surface) ?? 0) + 1); counts.set(t.term, m);
  }
  const out = new Map<string, string>();
  for (const [term, forms] of counts) {
    let best = "", bc = -1;
    for (const [f, c] of forms) if (c > bc || (c === bc && /^\p{Ll}/u.test(best) && /^\p{Lu}/u.test(f))) { best = f; bc = c; }
    out.set(term, best);
  }
  return out;
}

function keywordsOf(ranking: { term: string; score: number }[], tokens: WordToken[][], surfaces: Map<string, string>, limit: number): string[] {
  const top = new Map(ranking.slice(0, 40).map((r) => [r.term, r.score]));
  const phrases = new Map<string, { count: number; score: number; surface: string; parts: string[] }>();
  for (const unit of tokens) for (let i = 0; i + 1 < unit.length; i++) {
    const a = unit[i], b = unit[i + 1];
    if (!a.isCandidate || !b.isCandidate || !b.isNoun) continue;
    const sa = top.get(a.term), sb = top.get(b.term);
    if (sa === undefined || sb === undefined) continue;
    const key = `${a.term} ${b.term}`;
    const ex = phrases.get(key);
    phrases.set(key, { count: (ex?.count ?? 0) + 1, score: ((sa + sb) / 2) * 1.1, surface: ex?.surface ?? `${a.surface} ${b.surface}`, parts: [a.term, b.term] });
  }
  const entries: { text: string; score: number; covers: string[] }[] = [...phrases.values()].filter((p) => p.count >= 2).map((p) => ({ text: p.surface, score: p.score, covers: p.parts }));
  for (const r of ranking.slice(0, 40)) { const s = surfaces.get(r.term); if (s) entries.push({ text: s, score: r.score, covers: [r.term] }); }
  entries.sort((a, b) => b.score - a.score || (a.text < b.text ? -1 : 1));
  const result: string[] = [], seen = new Set<string>();
  for (const e of entries) {
    if (result.length >= limit) break;
    const key = e.text.toLowerCase();
    if (seen.has(key) || isNoiseTerm(e.text)) continue;
    if (e.covers.length === 1 && result.some((r) => r.toLowerCase().split(" ").includes(key))) continue;
    seen.add(key); result.push(e.text);
  }
  return result;
}

interface HNode { heading: DetectedHeading; unitIDs: number[]; children: HNode[] }

function buildTopics(sd: StructuredDocument, ctx: RankingContext, pageCount: number): Topic[] {
  const headings = [...sd.headings];
  if (!headings.length) return [];
  const units = sd.units;
  const leading = units.map((_, i) => i).filter((i) => posLess(units[i].position, headings[0].position));
  if (leading.length >= 3) headings.unshift({ title: "Einleitung", level: Math.min(...headings.map((h) => h.level)), position: units[leading[0]].position, isIgnored: false });
  const spans: number[][] = headings.map(() => []);
  let h = 0;
  units.forEach((u, i) => {
    while (h + 1 < headings.length && !posLess(u.position, headings[h + 1].position)) h++;
    if (!posLess(u.position, headings[h].position)) spans[h].push(i);
  });
  const roots: HNode[] = [], stack: HNode[] = [];
  const popTo = (level: number) => {
    while (stack.length && stack[stack.length - 1].heading.level >= level) {
      const top = stack.pop()!;
      if (!stack.length) roots.push(top); else stack[stack.length - 1].children.push(top);
    }
  };
  headings.forEach((hd, i) => { if (hd.isIgnored) return; popTo(hd.level); stack.push({ heading: hd, unitIDs: spans[i], children: [] }); });
  popTo(-Infinity);
  const topic = (n: HNode): Topic => {
    const children = n.children.map(topic);
    const { points, summary } = ctx.selectKeyPoints(n.unitIDs);
    const kp = summary ? [summary, ...points] : points;
    const lastUnitPage = n.unitIDs.length ? units[n.unitIDs[n.unitIDs.length - 1]].position.page : n.heading.position.page;
    const end = Math.max(lastUnitPage, ...children.map((c) => c.endPageIndex ?? 0), n.heading.position.page);
    return { id: randomUUID(), title: n.heading.title, level: n.heading.level, documentID: ctx.documentID, pageIndex: n.heading.position.page,
      keyPoints: kp, subtopics: children, endPageIndex: Math.min(end, Math.max(0, pageCount - 1)) };
  };
  return roots.map(topic);
}

function fallbackTopics(ctx: RankingContext, pageCount: number, title: string): Topic[] {
  const units = ctx.units;
  const mk = (title: string, first: number, last: number, ids: number[]): Topic => {
    const { points, summary } = ctx.selectKeyPoints(ids);
    return { id: randomUUID(), title, level: 0, documentID: ctx.documentID, pageIndex: first, keyPoints: summary ? [summary, ...points] : points, subtopics: [], endPageIndex: last };
  };
  if (pageCount <= 2) return [mk(title, 0, Math.max(0, pageCount - 1), units.map((_, i) => i))];
  const chunk = Math.max(1, Math.ceil(pageCount / 10));
  const groups = new Map<number, number[]>();
  units.forEach((u, i) => { const c = Math.floor(u.position.page / chunk); groups.set(c, [...(groups.get(c) ?? []), i]); });
  return [...groups.keys()].sort((a, b) => a - b).map((c) => {
    const ids = groups.get(c)!;
    const first = c * chunk, last = Math.min(pageCount - 1, first + chunk - 1);
    const terms = ctx.topTerms(ids, 2);
    const pages = first === last ? `Seite ${first + 1}` : `Seiten ${first + 1}–${last + 1}`;
    return mk(terms.length ? terms.join(" · ") : pages, first, last, ids);
  });
}

const shortened = (t: string, words: number) => { const p = t.split(" "); return p.length > words ? p.slice(0, words).join(" ") + " …" : t; };

function taskStructure(detected: ReturnType<typeof detectTasks>, ctx: RankingContext, pageCount: number) {
  const units = ctx.units, lastPage = Math.max(0, pageCount - 1);
  const topics: Topic[] = [], tasks: ExerciseTask[] = [];
  const inRange = (p: TextPosition, a: TextPosition, b: TextPosition | null) => !posLess(p, a) && (b === null || posLess(p, b));
  detected.forEach((task, k) => {
    const end = k + 1 < detected.length ? detected[k + 1].position : null;
    const ids = units.map((_, i) => i).filter((i) => inRange(units[i].position, task.position, end));
    const title = isTaskTitle(task.rawTitle) ? task.rawTitle : ctx.topTerms(ids, 2).join(" · ");
    const subtopics: Topic[] = task.parts.map((part, p) => {
      const partEnd = p + 1 < task.parts.length ? task.parts[p + 1].position : end;
      const partIDs = ids.filter((i) => inRange(units[i].position, part.position, partEnd));
      const { points } = ctx.selectKeyPoints(partIDs);
      const partLast = partIDs.length ? units[partIDs[partIDs.length - 1]].position.page : part.position.page;
      return { id: randomUUID(), title: `${part.letter}) ` + shortened(part.text, 9), level: 1, documentID: ctx.documentID, pageIndex: part.position.page,
        keyPoints: points, subtopics: [], endPageIndex: Math.min(Math.max(partLast, part.position.page), lastPage) };
    });
    const own = task.parts.length ? ids.filter((i) => posLess(units[i].position, task.parts[0].position)) : ids;
    const { points, summary } = ctx.selectKeyPoints(own);
    const kp = summary ? [summary, ...points] : points;
    const lastUnitPage = ids.length ? units[ids[ids.length - 1]].position.page : task.position.page;
    const endPage = Math.min(Math.max(lastUnitPage, task.position.page, ...subtopics.map((s) => s.endPageIndex ?? 0)), lastPage);
    topics.push({ id: randomUUID(), title: title ? `Aufgabe ${task.number}: ${title}` : `Aufgabe ${task.number}`, level: 0, documentID: ctx.documentID,
      pageIndex: task.position.page, keyPoints: kp, subtopics, endPageIndex: endPage });
    tasks.push({ id: randomUUID(), number: task.number, title, pageIndex: task.position.page, endPageIndex: endPage, parts: task.parts.map((p) => p.letter), points: task.points, keywords: ctx.topTerms(ids, 4) });
  });
  return { topics, tasks };
}

const flatten = (t: Topic): Topic[] => [t, ...t.subtopics.flatMap(flatten)];
const list = (items: string[]) => items.length <= 1 ? (items[0] ?? "") : items.slice(0, -1).join(", ") + " und " + items[items.length - 1];
const fmt = (v: number) => (v === Math.round(v) ? String(v) : v.toFixed(1).replace(".", ","));

export function overviewTopicTitles(topics: Topic[]): string[] {
  let level = topics;
  if (level.length === 1 && level[0].subtopics.length >= 2) level = level[0].subtopics;
  return level.map((t) => t.title).filter((t) => t !== "Einleitung");
}

function summaryText(topic: Topic): string | null {
  const s = topic.keyPoints.find((k) => k.kind === "summary");
  if (s) return s.text;
  const best = topic.keyPoints.filter((k) => k.kind !== "formula").sort((a, b) => b.score - a.score).slice(0, 2);
  if (!best.length) { const c = topic.subtopics.slice(0, 4).map((t) => t.title); return c.length ? `Unterthemen: ${list(c)}.` : null; }
  return best.sort((a, b) => a.pageIndex - b.pageIndex).map((p) => (/[.!?]$/.test(p.text) || p.text.endsWith("…") ? p.text : p.text + ".")).join(" ");
}

const markerRe = /^(merke|wichtig|achtung|beachte|merksatz|kernaussage|fazit|zusammenfassung|zusammenfassend|take-?away|key point|important|note)\b|\b(klausurrelevant|prüfungsrelevant)/i;
const examHintRe = /(klausur|prüfung|pruefung|exam)\w*[^.]{0,60}\b(relevant|wichtig|dran|abgefragt|vorkommen|kommt|gefragt|drankommen|können|beherrschen)|\b(relevant|wichtig)\b[^.]{0,40}(klausur|prüfung|exam)/i;
const examHintExcl = /(anmeld|termin|raum|hörsaal|uhr\b|\d{1,2}\.\d{1,2}\.|frist|ort:|datum)/i;

function deepestTopic(page: number, topics: Topic[]): Topic | undefined {
  return topics.flatMap(flatten).filter((t) => page >= t.pageIndex && page <= Math.max(t.pageIndex, t.endPageIndex ?? t.pageIndex))
    .reduce<Topic | undefined>((best, t) => (!best || t.level > best.level || (t.level === best.level && t.pageIndex > best.pageIndex) ? t : best), undefined);
}

function buildNotes(i: { title: string; kind: IndexedDocument["kind"] & string; keywords: string[]; topics: Topic[]; units: ContentUnit[]; ctx: RankingContext; formulas: FoundFormula[]; tasks: ExerciseTask[] }): DocumentNotes {
  const all = i.topics.flatMap(flatten);
  // Begriffe
  const definitions: DocumentNotes["definitions"] = [];
  const seenD = new Set<string>();
  for (const u of i.units) {
    if (!KP.isDefinition(u.text)) continue;
    const e = definitionEntry(u.text);
    if (!e) continue;
    const key = normalize(e.term);
    if (seenD.has(key)) continue;
    seenD.add(key);
    definitions.push({ id: randomUUID(), term: e.term, explanation: truncate(e.explanation, 400), pageIndex: u.position.page });
    if (definitions.length >= 60) break;
  }
  const formulas = i.formulas.map((f) => ({ id: randomUUID(), expression: f.expression, label: f.label, symbols: f.symbols, pageIndex: f.position.page, topicTitle: deepestTopic(f.position.page, i.topics)?.title }));
  // Wichtige Punkte
  const chosen: KeyPoint[] = [], seen = new Set<string>();
  const add = (p: KeyPoint) => { const k = normalize(p.text); if (!k || seen.has(k)) return; seen.add(k); chosen.push(p); };
  for (const u of i.units) {
    if (chosen.length >= 9) break;
    if (markerRe.test(u.text) && u.text.split(" ").length >= 4) add({ id: randomUUID(), text: truncate(u.text, 280), kind: "keyPoint", pageIndex: u.position.page, score: 1 });
  }
  const per = all.map((t) => t.keyPoints.filter((k) => k.kind === "keyPoint" || k.kind === "definition").sort((a, b) => b.score - a.score));
  const target = Math.min(18, Math.max(5, all.length * 2));
  for (let round = 0; chosen.length < target && per.some((p) => p.length > round); round++)
    for (const p of per) if (p.length > round && chosen.length < target && (p[round].score >= 0.35 || round === 0)) add(p[round]);
  chosen.sort((a, b) => a.pageIndex - b.pageIndex || b.score - a.score);
  // Klausurhinweise
  const hints: KeyPoint[] = [], seenH = new Set<string>();
  for (const u of i.units) {
    if (!examHintRe.test(u.text) || examHintExcl.test(u.text) || seenH.has(u.text)) continue;
    seenH.add(u.text);
    hints.push({ id: randomUUID(), text: truncate(u.text, 280), kind: "keyPoint", pageIndex: u.position.page, score: 1 });
    if (hints.length >= 10) break;
  }
  // Kurzfassungen
  const digests: DocumentNotes["digests"] = [];
  const visit = (t: Topic, depth: number) => {
    if (digests.length >= 40) return;
    const s = summaryText(t);
    if (s) digests.push({ topicID: t.id, title: t.title, pageIndex: t.pageIndex, summary: s });
    if (depth < 1) t.subtopics.forEach((c) => visit(c, depth + 1));
  };
  i.topics.forEach((t) => visit(t, 0));
  // Überblick
  const sentences: string[] = [];
  const titles = overviewTopicTitles(i.topics);
  if (isPractice(i.kind)) {
    const noun = i.kind === "exam" ? "Altklausur" : i.kind === "solution" ? "Lösung" : "Übungsblatt";
    if (!i.tasks.length) sentences.push(`${noun} „${i.title}“.`);
    else {
      const pts = i.tasks.reduce((s, t) => s + (t.points ?? 0), 0);
      sentences.push(`${noun} mit ${i.tasks.length === 1 ? "einer Aufgabe" : `${i.tasks.length} Aufgaben`}${pts > 0 ? ` (insgesamt ${fmt(pts)} Punkte)` : ""}.`);
      const named = i.tasks.map((t) => t.title.trim()).filter(Boolean);
      if (named.length) sentences.push(`Themen: ${list(named.slice(0, 6))}${named.length > 6 ? " u. a." : "."}`);
    }
  } else if (i.kind === "organisational") sentences.push(`Organisatorische Unterlage „${i.title}“.`);
  else if (titles.length) {
    const shown = titles.slice(0, 5);
    sentences.push(`Behandelt ${list(shown)}${titles.length > shown.length ? ` sowie ${titles.length - shown.length} weitere Themen` : ""}.`);
  }
  const { summary } = i.ctx.selectKeyPoints(i.units.map((_, k) => k));
  if (summary && i.kind !== "exam") sentences.push(summary.text);
  if (i.keywords.length) sentences.push(`Zentrale Begriffe: ${i.keywords.slice(0, 6).join(", ")}.`);
  const extras: string[] = [];
  if (definitions.length) extras.push(definitions.length === 1 ? "1 Definition" : `${definitions.length} Definitionen`);
  if (formulas.length) extras.push(formulas.length === 1 ? "1 Formel" : `${formulas.length} Formeln`);
  if (extras.length) sentences.push(`Enthält ${list(extras)}.`);
  return { overview: sentences.join(" "), digests, importantPoints: chosen, definitions, formulas, tasks: i.tasks, examHints: hints };
}

export interface BuildInput {
  extracted: ExtractedDocument; fileName: string; relativePath: string; fileType: DocumentFileType;
  fingerprint: FileFingerprint; documentID?: string; moduleName?: string | null;
}

/** Reiner Kern der Analyse-Pipeline (Port von DocumentAnalyzer.build). */
export function buildDocument(input: BuildInput): IndexedDocument {
  const { extracted, fileName, relativePath, fileType, fingerprint } = input;
  const documentID = input.documentID ?? randomUUID();
  const sd = structure(extracted, fileName);
  const units = sd.units;
  const sample = units.slice(0, 400).map((u) => u.text).join(" ");
  const lang: Lang = dominantLanguage(sample || sd.title);
  const headingTexts = sd.headings.filter((h) => !h.isIgnored).map((h) => h.title);
  const allTokens = tokenize([...units.map((u) => u.text), ...headingTexts], lang);
  const unitTokens = allTokens.slice(0, units.length);
  const ranking = keywordTextRank(allTokens);
  const keywordScore = new Map(ranking.slice(0, 60).map((r) => [r.term, r.score]));
  const surfaces = surfaceForms(allTokens);
  const keywords = keywordsOf(ranking, allTokens, surfaces, MAX_KEYWORDS);
  const candTerms = unitTokens.map((u) => u.filter((t) => t.isCandidate).map((t) => t.term));
  const idf = inverseDocumentFrequency(candTerms.map((c) => new Set(c)));
  const vectors = candTerms.map((c) => tfidf(c, idf));
  const ctx = new RankingContext(units, unitTokens, vectors, keywordScore, surfaces, documentID);
  const pageCount = extracted.pages.length;
  let topics = buildTopics(sd, ctx, pageCount);
  if (!topics.length && units.length) topics = fallbackTopics(ctx, pageCount, sd.title);
  const slides = looksLikeSlides(extracted);
  const detected = detectTasks(extracted.pages);
  const first = extracted.pages.slice(0, 2).map(plainText).join("\n");
  const kind = classifyKind(relativePath, first, detected.length, slides, pageCount);
  let tasks: ExerciseTask[] = [];
  if (detected.length && (isPractice(kind) || (detected.length >= 2 && !slides && kind !== "lecture" && kind !== "script"))) {
    const ts = taskStructure(detected, ctx, pageCount);
    topics = ts.topics; tasks = ts.tasks;
  }
  const formulas = extractFormulas(extracted.pages, boilerplateKeys(extracted.pages));
  const res = resolveTitle({ fileName, moduleName: input.moduleName ?? null, kind, metadataTitle: usableMetadataTitle(extracted.metadataTitle),
    contentCandidates: [sd.title, ...contentCandidates(extracted.pages)], taskTitles: tasks.map((t) => t.title), topicTitles: overviewTopicTitles(topics), keywords });
  let notes = buildNotes({ title: sd.title, kind, keywords, topics, units, ctx, formulas, tasks });
  if (res.title !== sd.title && (isPractice(kind) || kind === "organisational"))
    notes = buildNotes({ title: res.title, kind, keywords, topics, units, ctx, formulas, tasks });
  return {
    id: documentID, relativePath, fileType, fingerprint, pageCount, title: sd.title, usedOCR: usedOCR(extracted), keywords, topics,
    analyzedAt: new Date().toISOString(), displayTitle: res.title, titleSource: res.source, kind,
    sequenceNumber: sequenceNumber(fileName, kind), notes,
  };
}
