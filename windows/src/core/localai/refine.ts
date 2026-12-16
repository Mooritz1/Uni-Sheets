// Ablauf-Logik der KI-Auswertung je Datei, rein funktional (Spiegel: UniSheets/LocalAI/LocalAIRefinement.swift).
import type { IndexedDocument, Topic } from "../types";
import { toDefinitions, toKeyPoints, type AISection, type NotesResult } from "./prompts";

/** Braucht die Datei (noch) eine KI-Auswertung? Fehlerhafte, leere und schon ausgewertete Dateien nicht. */
export function needsAIRefinement(doc: IndexedDocument): boolean {
  if (doc.failed || !doc.notes || doc.notes.aiRefinedAt) return false;
  if (doc.kind === "organisational") return false;
  return doc.pageCount > 0;
}

/** Abschnitts-Gerüst einer Datei: Themen der obersten Ebene mit Seitenbereich, sonst Seitenblöcke. */
export interface SectionSpec { title: string; firstPage: number; lastPage: number; topicID?: string }

export function sectionSpecs(doc: IndexedDocument, pagesPerBlock = 4, maxSections = 40): SectionSpec[] {
  const last = Math.max(0, doc.pageCount - 1);
  const tops: Topic[] = [...doc.topics].sort((a, b) => a.pageIndex - b.pageIndex);
  const specs: SectionSpec[] = [];
  if (tops.length) {
    tops.forEach((t, i) => {
      const next = tops[i + 1]?.pageIndex;
      const end = Math.min(last, Math.max(t.pageIndex, t.endPageIndex ?? (next !== undefined ? Math.max(t.pageIndex, next - 1) : last)));
      specs.push({ title: t.title, firstPage: Math.min(t.pageIndex, last), lastPage: end, topicID: t.id });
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

/** Text der Abschnitte aus Seitentexten zusammensetzen. */
export function fillSections(specs: SectionSpec[], pageTexts: string[]): AISection[] {
  return specs.map((s) => ({ ...s, text: pageTexts.slice(s.firstPage, s.lastPage + 1).join("\n") }));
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
  out.sections.forEach((s, i) => { const t = summaries[i]; if (s.topicID && t) byTopic.set(s.topicID, t); });
  const digests = doc.notes.digests.map((d) => (byTopic.has(d.topicID) ? { ...d, aiSummary: byTopic.get(d.topicID) } : d));
  const keyPoints = toKeyPoints(out.results.flatMap((r) => r.keyPoints), newID);
  const terms = toDefinitions(out.results.flatMap((r) => r.terms), newID);
  return {
    ...doc,
    notes: {
      ...doc.notes,
      digests,
      ...(out.overview ? { aiOverview: out.overview } : {}),
      ...(keyPoints.length ? { aiKeyPoints: keyPoints } : {}),
      ...(terms.length ? { aiTerms: terms } : {}),
      ...(out.examFocus.length ? { aiExamFocus: out.examFocus } : {}),
      aiModel: out.model,
      aiRefinedAt: now.toISOString(),
    },
  };
}

/** KI-Ergebnisse einer Datei verwerfen (z. B. „Mit neuem Modell neu auswerten“). */
export function clearRefinement(doc: IndexedDocument): IndexedDocument {
  if (!doc.notes) return doc;
  const { aiOverview: _o, aiKeyPoints: _k, aiTerms: _t, aiExamFocus: _e, aiModel: _m, aiRefinedAt: _r, aiDepth: _d, aiCards: _c, aiCardsModel: _cm, ...rest } = doc.notes;
  return { ...doc, notes: { ...rest, digests: rest.digests.map(({ aiSummary: _s, ...d }) => d) } };
}

/** Fortschritt eines Moduls: (ausgewertet, auswertbar). */
export function refinementProgress(docs: IndexedDocument[]): { done: number; total: number } {
  const eligible = docs.filter((d) => !d.failed && d.notes && d.kind !== "organisational" && d.pageCount > 0);
  return { done: eligible.filter((d) => d.notes?.aiRefinedAt).length, total: eligible.length };
}
