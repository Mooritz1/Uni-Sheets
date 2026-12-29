// Ablauf-Logik der KI-Auswertung je Datei, rein funktional (Spiegel: UniSheets/LocalAI/LocalAIRefinement.swift).
import type { IndexedDocument, Topic } from "../types";
import { toDefinitions, toKeyPoints, type AICard, type AISection, type NotesResult } from "./prompts";
import { formulaKey } from "../studyguide";
import { aiGenKey } from "./cards";

/** Braucht die Datei (noch) eine KI-Auswertung? Fehlerhafte, leere und schon ausgewertete Dateien nicht. */
export function needsAIRefinement(doc: IndexedDocument): boolean {
  if (doc.failed || !doc.notes || (doc.notes.aiRefinedAt && matchesContent(doc))) return false;
  if (doc.kind === "organisational") return false;
  return doc.pageCount > 0;
}

/** Beruhen die KI-Felder auf dem aktuellen Dateiinhalt? Ältere Einträge ohne Hash gelten als passend. */
export const matchesContent = (doc: IndexedDocument): boolean => !doc.notes?.aiSourceHash || !doc.contentHash || doc.notes.aiSourceHash === doc.contentHash;

/**
 * In voller Tiefe ausgewertet und der Inhalt ist unverändert: kein KI-Lauf fasst die Datei noch an, egal von welchem
 * Modell die Fassung stammt. Verworfen wird sie nur über „Neu auswerten“ (`clearRefinement`).
 */
export const isFinal = (doc: IndexedDocument): boolean => !!doc.notes?.aiRefinedAt && doc.notes.aiDepth === "deep" && matchesContent(doc);

/** So oft versucht die KI eine Datei mit gleichem Inhalt von selbst; danach kostet jeder weitere Lauf nur Strom. */
export const MAX_FAILURES = 3;
export const hasGivenUp = (doc: IndexedDocument): boolean => (doc.notes?.aiFailures ?? 0) >= MAX_FAILURES;
/** Fehlversuche ändern (0 = vergessen). */
export function withFailures(doc: IndexedDocument, count: number): IndexedDocument {
  if (!doc.notes) return doc;
  const { aiFailures: _f, ...notes } = doc.notes;
  return { ...doc, notes: count > 0 ? { ...notes, aiFailures: count } : notes };
}

/** Vorhandene KI-Auswertung ohne Hash (ältere Indizes) an den aktuellen Inhalts-Hash binden. */
export const withSourceHash = (doc: IndexedDocument): IndexedDocument =>
  doc.notes?.aiRefinedAt && !doc.notes.aiSourceHash && doc.contentHash ? { ...doc, notes: { ...doc.notes, aiSourceHash: doc.contentHash } } : doc;

const flatTopics = (ts: Topic[]): Topic[] => ts.flatMap((t) => [t, ...flatTopics(t.subtopics)]);

/**
 * Übernimmt alle KI-Felder einer Datei mit gleichem Inhalt in ihre neue eingebaute Analyse („Modul neu analysieren“).
 * Themen bekommen dabei neue IDs, zugeordnet wird deshalb über Titel und Seite. Spiegel: `LocalAIRefinement.carryAI`.
 */
export function carryAI(old: IndexedDocument, fresh: IndexedDocument): IndexedDocument {
  const key = (x: { title: string; pageIndex: number }) => `${x.pageIndex}|${x.title}`;
  const explanations = new Map(flatTopics(old.topics).filter((t) => t.aiExplanation).map((t) => [key(t), t.aiExplanation!]));
  const explain = (ts: Topic[]): Topic[] => ts.map((t) => ({ ...t, ...(explanations.has(key(t)) ? { aiExplanation: explanations.get(key(t)) } : {}), subtopics: explain(t.subtopics) }));
  const doc = { ...fresh, topics: explain(fresh.topics) };
  if (!old.notes || !fresh.notes) return doc;
  const summaries = new Map(old.notes.digests.filter((d) => d.aiSummary).map((d) => [key(d), d.aiSummary!]));
  const ai = Object.fromEntries(Object.entries(old.notes).filter(([k]) => k.startsWith("ai")));
  const digests = fresh.notes.digests.map((d) => (summaries.has(key(d)) ? { ...d, aiSummary: summaries.get(key(d)) } : d));
  return withSourceHash({ ...doc, notes: { ...fresh.notes, ...ai, digests } });
}

/** Abschnitts-Gerüst einer Datei: Themen der obersten Ebene mit Seitenbereich, sonst Seitenblöcke. */
export interface SectionSpec { title: string; firstPage: number; lastPage: number; topicID?: string }

/** Lange Themen (z. B. ein einziges Thema über die ganze Vorlesung) zerfallen in ihre Unterthemen. */
function withSubtopics(t: Topic, first: number, end: number, maxPages: number): SectionSpec[] {
  const subs = end - first + 1 > maxPages ? t.subtopics.filter((x) => x.pageIndex >= first && x.pageIndex <= end).sort((a, b) => a.pageIndex - b.pageIndex)
    .filter((x, i, all) => i === 0 || x.pageIndex > all[i - 1].pageIndex) : [];
  if (!subs.length) return [{ title: t.title, firstPage: first, lastPage: end, topicID: t.id }];
  const head = subs[0].pageIndex > first ? [{ title: t.title, firstPage: first, lastPage: subs[0].pageIndex - 1, topicID: t.id }] : [];
  return [...head, ...subs.flatMap((x, i) => withSubtopics(x, x.pageIndex, i + 1 < subs.length ? subs[i + 1].pageIndex - 1 : end, maxPages))];
}

export function sectionSpecs(doc: IndexedDocument, pagesPerBlock = 4, maxSections = 40): SectionSpec[] {
  const last = Math.max(0, doc.pageCount - 1);
  const tops: Topic[] = [...doc.topics].sort((a, b) => a.pageIndex - b.pageIndex);
  const specs: SectionSpec[] = [];
  if (tops.length) {
    tops.forEach((t, i) => {
      const next = tops[i + 1]?.pageIndex;
      const end = Math.min(last, Math.max(t.pageIndex, t.endPageIndex ?? (next !== undefined ? Math.max(t.pageIndex, next - 1) : last)));
      specs.push(...withSubtopics(t, Math.min(t.pageIndex, last), end, pagesPerBlock * 2));
    });
    // Seiten vor dem ersten Thema (Einleitung) mitnehmen, wenn es mehr als die Titelseite ist.
    if (tops[0].pageIndex >= 2) specs.unshift({ title: "Einleitung", firstPage: 0, lastPage: tops[0].pageIndex - 1 });
  } else {
    for (let p = 0; p <= last; p += pagesPerBlock) {
      const e = Math.min(last, p + pagesPerBlock - 1);
      specs.push({ title: doc.pageCount > 1 ? `Seiten ${p + 1}–${e + 1}` : (doc.displayTitle ?? doc.title), firstPage: p, lastPage: e });
    }
  }
  if (specs.length <= maxSections) return specs;
  // Sehr viele Themen: benachbarte zusammenfassen, damit die Zahl der Aufrufe begrenzt bleibt.
  const per = Math.ceil(specs.length / maxSections);
  const merged: SectionSpec[] = [];
  for (let i = 0; i < specs.length; i += per) {
    const g = specs.slice(i, i + per);
    merged.push({ title: g.map((s) => s.title).join(" · ").slice(0, 120), firstPage: g[0].firstPage, lastPage: g[g.length - 1].lastPage, topicID: g[0].topicID });
  }
  return merged;
}

/**
 * Text der Abschnitte aus Seitentexten zusammensetzen. Was nicht in `maxChars` passt, wird an Seitengrenzen geteilt:
 * `planBatches` kürzt jeden Abschnitt auf dieses Maß, der Rest ginge sonst still verloren.
 */
export function fillSections(specs: SectionSpec[], pageTexts: string[], maxChars = Infinity): AISection[] {
  return specs.flatMap((s) => {
    const parts: AISection[] = [];
    for (let p = s.firstPage; p <= s.lastPage; p++) {
      const text = pageTexts[p] ?? "", cur = parts[parts.length - 1];
      if (cur && cur.text.length + text.length < maxChars) { cur.text += `\n${text}`; cur.lastPage = p; }
      else parts.push({ ...s, firstPage: p, lastPage: p, text });
    }
    return parts;
  });
}

export interface RefinementOutput {
  sections: AISection[];
  /** Ergebnisse je Aufruf, in Reihenfolge der Abschnitte. */
  results: NotesResult[];
  overview: string | null;
  examFocus: string[];
  model: string;
}

/**
 * Übernimmt die KI-Ergebnisse in die Notizen einer Datei. Die eingebaute Analyse bleibt vollständig erhalten;
 * die KI ergänzt Kurzfassungen (`aiSummary` je Thema), Überblick, Stichpunkte, Begriffe und Klausur-Schwerpunkte.
 */
export function applyRefinement(doc: IndexedDocument, out: RefinementOutput, now: Date, newID: () => string): IndexedDocument {
  if (!doc.notes) return doc;
  const summaries = out.results.flatMap((r) => r.summaries);
  const byTopic = new Map<string, string>();
  out.sections.forEach((s, i) => { const t = summaries[i]; if (s.topicID && t) byTopic.set(s.topicID, [byTopic.get(s.topicID), t].filter(Boolean).join("\n")); });
  const digests = doc.notes.digests.map((d) => (byTopic.has(d.topicID) ? { ...d, aiSummary: byTopic.get(d.topicID) } : d));
  const keyPoints = toKeyPoints(out.results.flatMap((r) => r.keyPoints), newID);
  const terms = toDefinitions(out.results.flatMap((r) => r.terms), newID);
  const seen = new Set<string>();
  const formulas = out.results.flatMap((r) => r.formulas ?? []).filter((f) => { const k = formulaKey(f.expression); if (seen.has(k)) return false; seen.add(k); return true; })
    .slice(0, 60).map((f) => ({ id: newID(), ...f }));
  return {
    ...doc,
    notes: {
      ...doc.notes,
      digests,
      ...(out.overview ? { aiOverview: out.overview } : {}),
      ...(keyPoints.length ? { aiKeyPoints: keyPoints } : {}),
      ...(terms.length ? { aiTerms: terms } : {}),
      ...(formulas.length ? { aiFormulas: formulas } : {}),
      ...(out.examFocus.length ? { aiExamFocus: out.examFocus } : {}),
      aiModel: out.model,
      aiRefinedAt: now.toISOString(),
      aiSourceHash: doc.contentHash,
    },
  };
}

/** Je Seite mit neuen Hinweisen ein eigener Abschnitt (Titel des Themas, zu dem sie gehört). */
export function supplementSpecs(doc: IndexedDocument, newKeys: string[]): SectionSpec[] {
  const sections = sectionSpecs(doc);
  return [...new Set(newKeys.map((k) => Number(k.split(":")[0])))].filter((p) => p >= 0 && p < doc.pageCount).sort((a, b) => a - b)
    .map((p) => ({ title: sections.filter((s) => s.firstPage <= p && p <= s.lastPage).pop()?.title ?? `Seite ${p + 1}`, firstPage: p, lastPage: p }));
}

const normKey = (s: string) => s.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();

/** Hängt Ergänzungen zu neuen Markierungen an. Vorhandene Fassung, Modell, Tiefe und Datum bleiben unverändert. */
export function applySupplement(doc: IndexedDocument, results: NotesResult[], cards: AICard[], annotationKeys: string[], newID: () => string): IndexedDocument {
  if (!doc.notes) return doc;
  const points = doc.notes.aiKeyPoints ?? [], terms = doc.notes.aiTerms ?? [], existing = doc.notes.aiCards;
  const knownPoints = new Set(points.map((k) => normKey(k.text))), knownTerms = new Set(terms.map((t) => normKey(t.term)));
  const newPoints = toKeyPoints(results.flatMap((r) => r.keyPoints), newID).filter((k) => !knownPoints.has(normKey(k.text)));
  const newTerms = toDefinitions(results.flatMap((r) => r.terms), newID).filter((t) => !knownTerms.has(normKey(t.term)));
  const seen = new Set((existing ?? []).map((c) => aiGenKey(c.front)));
  const newCards = cards.filter((c) => { const k = aiGenKey(c.front); if (seen.has(k)) return false; seen.add(k); return true; });
  return { ...doc, notes: { ...doc.notes,
    ...(newPoints.length ? { aiKeyPoints: [...points, ...newPoints] } : {}),
    ...(newTerms.length ? { aiTerms: [...terms, ...newTerms] } : {}),
    ...(existing ? { aiCards: [...existing, ...newCards] } : {}),
    aiAnnotationKeys: annotationKeys } };
}

/** KI-Ergebnisse einer Datei verwerfen (z. B. „Mit neuem Modell neu auswerten“). */
export function clearRefinement(doc: IndexedDocument): IndexedDocument {
  if (!doc.notes) return doc;
  const { aiOverview: _o, aiKeyPoints: _k, aiTerms: _t, aiExamFocus: _e, aiModel: _m, aiRefinedAt: _r, aiDepth: _d, aiCards: _c, aiCardsModel: _cm, aiFormulas: _f, aiSourceHash: _h, aiAnnotationKeys: _a, aiFailures: _x, ...rest } = doc.notes;
  return { ...doc, notes: { ...rest, digests: rest.digests.map(({ aiSummary: _s, ...d }) => d) } };
}

/** Fortschritt eines Moduls: (ausgewertet, auswertbar). */
export function refinementProgress(docs: IndexedDocument[]): { done: number; total: number } {
  const eligible = docs.filter((d) => !d.failed && d.notes && d.kind !== "organisational" && d.pageCount > 0);
  return { done: eligible.filter((d) => !needsAIRefinement(d)).length, total: eligible.length };
}
