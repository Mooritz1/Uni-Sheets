// Eigene Anordnung der Modul-Seitenleiste: Dateien und Abschnitte verschieben, umbenennen, ausblenden,
// eigene Abschnitte anlegen. Reine Anzeige-Ebene: der Analyse-Index bleibt unverändert, die Anordnung steht im
// Annotations-JSON (`layout`) und überlebt jede Neuanalyse. Spiegel von UniSheets/ModuleViewer/ModuleLayout.swift.
import type { IndexedDocument, LectureGroup, ModuleIndex } from "./types";
import { randomUUID } from "./uuid";
import { isSemester } from "./classifier";

/** ID des Sammelabschnitts „Weitere Dateien“ (Dateien ohne Gruppe), kleingeschrieben wie alle Schlüssel. */
export const OTHER_SECTION_ID = "00000000-0000-0000-0000-0000000000ff";
export const OTHER_SECTION_TITLE = "Weitere Dateien";

export interface CustomSection { id: string; title: string }

export interface ModuleLayout {
  /** Selbst angelegte Abschnitte (dürfen leer sein). */
  customSections: CustomSection[];
  /** Vollständige Reihenfolge der Abschnitts-IDs; nicht genannte Abschnitte folgen in Originalreihenfolge. */
  sectionOrder: string[];
  /** Abschnitts-ID → eigener Titel. */
  sectionTitles: Record<string, string>;
  /** Ausgeblendete Abschnitte (samt Dateien) – nur aus der Zusammenfassung, nie von der Festplatte. */
  hiddenSections: string[];
  /** Dateipfad → Abschnitts-ID, in den die Datei verschoben wurde. */
  docSection: Record<string, string>;
  /** Abschnitts-ID → Reihenfolge der Dateipfade; nicht genannte Dateien folgen in Originalreihenfolge. */
  docOrder: Record<string, string[]>;
  /** Dateipfad → eigener Titel. */
  docTitles: Record<string, string>;
  /** Aus der Zusammenfassung entfernte Dateien. */
  hiddenDocuments: string[];
  /** false = automatische Trennung nach Semester-Ordnern ausschalten (Standard: an, greift ab 2 Semestern). */
  splitSemesters?: boolean;
}

export const emptyLayout = (): ModuleLayout => ({ customSections: [], sectionOrder: [], sectionTitles: {}, hiddenSections: [], docSection: {}, docOrder: {}, docTitles: {}, hiddenDocuments: [] });

export const isEmptyLayout = (l: ModuleLayout | undefined): boolean =>
  !l || (l.splitSemesters !== false && !l.customSections.length && !l.sectionOrder.length && !Object.keys(l.sectionTitles).length && !l.hiddenSections.length
    && !Object.keys(l.docSection).length && !Object.keys(l.docOrder).length && !Object.keys(l.docTitles).length && !l.hiddenDocuments.length);

const sid = (id: string) => id.toLowerCase();
const strRecord = (v: unknown): Record<string, string> => {
  const out: Record<string, string> = {};
  if (v && typeof v === "object") for (const [k, x] of Object.entries(v)) if (typeof x === "string") out[k] = x;
  return out;
};
const strList = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string") : []);

/** Tolerant lesen: fehlende oder falsche Felder → leer. */
export function normalizeLayout(raw: unknown): ModuleLayout | undefined {
  if (!raw || typeof raw !== "object") return undefined;
  const r = raw as Record<string, unknown>;
  const order: Record<string, string[]> = {};
  if (r.docOrder && typeof r.docOrder === "object") for (const [k, v] of Object.entries(r.docOrder)) order[sid(k)] = strList(v);
  const sections = Array.isArray(r.customSections) ? (r.customSections as unknown[]).flatMap((c) => {
    const o = c as Partial<CustomSection>;
    return o && typeof o.id === "string" && typeof o.title === "string" ? [{ id: sid(o.id), title: o.title }] : [];
  }) : [];
  const lower = (rec: Record<string, string>) => Object.fromEntries(Object.entries(rec).map(([k, v]) => [sid(k), v]));
  const layout: ModuleLayout = {
    customSections: sections,
    sectionOrder: strList(r.sectionOrder).map(sid),
    sectionTitles: lower(strRecord(r.sectionTitles)),
    hiddenSections: strList(r.hiddenSections).map(sid),
    docSection: Object.fromEntries(Object.entries(strRecord(r.docSection)).map(([k, v]) => [k, sid(v)])),
    docOrder: order,
    docTitles: strRecord(r.docTitles),
    hiddenDocuments: strList(r.hiddenDocuments),
  };
  if (r.splitSemesters === false) layout.splitSemesters = false;
  return isEmptyLayout(layout) ? undefined : layout;
}

/** Was die Seitenleiste für einen Abschnitt braucht (nach Anwenden der Anordnung). */
export interface ResolvedSection { id: string; title: string; number: number | null; kind?: LectureGroup["kind"]; custom: boolean; paths: string[] }

/** Anordnung anwenden: Dateien entfernen/umbenennen/verschieben, Abschnitte ordnen/umbenennen/ausblenden. */
/** Semester-Ordner im Pfad (erster passender Ordnername, nicht der Dateiname) oder null. */
export function semesterOf(relativePath: string): string | null {
  const parts = relativePath.split(/[\\/]/);
  parts.pop();
  const hit = parts.find((p) => isSemester(p));
  return hit ? hit.trim() : null;
}

const hex2 = (k: number) => (k & 0xff).toString(16).padStart(2, "0");

/**
 * Trennt Abschnitte nach Semester, sobald Dateien aus mindestens zwei Semester-Ordnern stammen
 * (z. B. Modul mit Unterlagen mehrerer Semester). Abschnitt-IDs werden deterministisch aus der Original-ID
 * und dem Semester-Rang abgeleitet (letzte zwei Hex-Stellen), damit Anordnung und Titel stabil bleiben.
 */
export function splitBySemester(index: ModuleIndex): ModuleIndex {
  const semOf = new Map(index.documents.map((d) => [d.id, semesterOf(d.relativePath)]));
  const names = [...new Set([...semOf.values()].filter((x): x is string => !!x))];
  if (names.length < 2) return index;
  const num = (n: string) => { const m = /\d+/.exec(n); return m ? Number(m[0]) : 99; };
  names.sort((a, b) => num(a) - num(b) || a.localeCompare(b, "de"));
  const rank = new Map(names.map((n, i) => [n, i + 1]));
  const assigned = new Set(index.groups.flatMap((g) => g.documentIDs));
  const loose = index.documents.map((d) => d.id).filter((i) => !assigned.has(i));
  const base = [...index.groups, { id: OTHER_SECTION_ID, number: null, title: OTHER_SECTION_TITLE, documentIDs: loose } as LectureGroup];
  const out: { r: number; i: number; g: LectureGroup }[] = [];
  base.forEach((g, i) => {
    const parts = new Map<number, string[]>();
    for (const id of g.documentIDs) {
      const sem = semOf.get(id);
      const r = sem ? rank.get(sem)! : 0;
      parts.set(r, [...(parts.get(r) ?? []), id]);
    }
    for (const [r, ids] of parts) {
      if (r === 0) { if (g.id !== OTHER_SECTION_ID) out.push({ r: 0, i, g: { ...g, documentIDs: ids } }); continue; }
      out.push({ r, i, g: { ...g, id: sid(g.id).slice(0, -2) + hex2(r), title: `${names[r - 1]} · ${g.title}`, documentIDs: ids } });
    }
  });
  out.sort((a, b) => (a.r === 0 ? 0 : 1) - (b.r === 0 ? 0 : 1) || a.r - b.r || a.i - b.i);
  return { ...index, groups: out.map((x) => x.g) };
}

export function applyLayout(rawIndex: ModuleIndex, layout: ModuleLayout | undefined): ModuleIndex {
  const index = layout?.splitSemesters === false ? rawIndex : splitBySemester(rawIndex);
  if (isEmptyLayout(layout)) return index;
  const l = layout!;
  const hiddenSections = new Set(l.hiddenSections);
  const hiddenDocs = new Set(l.hiddenDocuments);
  const byID = new Map(index.documents.map((d) => [d.id, d]));
  const knownPaths = new Set(index.documents.map((d) => d.relativePath));

  // Abschnitte: erkannte (Originalreihenfolge) + Sammelabschnitt + eigene.
  type Slot = { group: LectureGroup; paths: string[]; baseIndex: number };
  const slots = new Map<string, Slot>();
  let n = 0;
  for (const g of index.groups) {
    const id = sid(g.id);
    const paths = g.documentIDs.map((x) => byID.get(x)?.relativePath).filter((p): p is string => !!p);
    slots.set(id, { group: { ...g, id }, paths: [...new Set(paths)], baseIndex: n++ });
  }
  const assigned = new Set([...slots.values()].flatMap((s) => s.paths));
  const unassigned = index.documents.map((d) => d.relativePath).filter((p) => !assigned.has(p));
  slots.set(OTHER_SECTION_ID, { group: { id: OTHER_SECTION_ID, number: null, title: OTHER_SECTION_TITLE, documentIDs: [] }, paths: unassigned, baseIndex: n++ });
  for (const c of l.customSections) if (!slots.has(c.id)) slots.set(c.id, { group: { id: c.id, number: null, title: c.title, documentIDs: [], custom: true }, paths: [], baseIndex: n++ });

  // Dateien verschieben.
  for (const [path, target] of Object.entries(l.docSection)) {
    const to = slots.get(target);
    if (!to || !knownPaths.has(path)) continue;
    for (const s of slots.values()) s.paths = s.paths.filter((p) => p !== path);
    to.paths.push(path);
  }
  // Reihenfolge der Dateien je Abschnitt.
  for (const [id, s] of slots) {
    const order = l.docOrder[id];
    if (!order?.length) continue;
    const rank = (p: string) => { const i = order.indexOf(p); return i < 0 ? Number.MAX_SAFE_INTEGER : i; };
    s.paths = s.paths.map((p, i) => ({ p, i })).sort((a, b) => rank(a.p) - rank(b.p) || a.i - b.i).map((x) => x.p);
  }

  // Sichtbare Dateien, Titel.
  const hiddenViaSection = new Set<string>();
  for (const id of hiddenSections) slots.get(id)?.paths.forEach((p) => hiddenViaSection.add(p));
  const visiblePaths = (s: Slot) => s.paths.filter((p) => !hiddenDocs.has(p) && !hiddenViaSection.has(p));
  const documents: IndexedDocument[] = index.documents
    .filter((d) => !hiddenDocs.has(d.relativePath) && !hiddenViaSection.has(d.relativePath))
    .map((d) => {
      const t = l.docTitles[d.relativePath]?.trim();
      return t ? { ...d, displayTitle: t } : d;
    });
  const idByPath = new Map(documents.map((d) => [d.relativePath, d.id]));

  const orderRank = (id: string, base: number) => { const i = l.sectionOrder.indexOf(id); return i < 0 ? 1e6 + base : i; };
  const groups: LectureGroup[] = [...slots.entries()]
    .filter(([id]) => !hiddenSections.has(id))
    .sort((a, b) => orderRank(a[0], a[1].baseIndex) - orderRank(b[0], b[1].baseIndex))
    .map(([id, s]) => ({ ...s.group, title: l.sectionTitles[id]?.trim() || s.group.title, documentIDs: visiblePaths(s).map((p) => idByPath.get(p)!).filter(Boolean) }))
    .filter((g) => g.documentIDs.length > 0 || g.custom);
  return { ...index, documents, groups };
}

/** Abschnitte mit Dateipfaden, wie die Seitenleiste sie zeigt (für Verschiebe-Operationen und Menüs). */
export function resolvedSections(applied: ModuleIndex): ResolvedSection[] {
  const byID = new Map(applied.documents.map((d) => [d.id, d]));
  const used = new Set<string>();
  const out: ResolvedSection[] = [];
  for (const g of applied.groups) {
    const paths = g.documentIDs.map((i) => byID.get(i)?.relativePath).filter((p): p is string => !!p && !used.has(p));
    paths.forEach((p) => used.add(p));
    out.push({ id: sid(g.id), title: g.title, number: g.number, kind: g.kind, custom: !!g.custom, paths });
  }
  const rest = applied.documents.map((d) => d.relativePath).filter((p) => !used.has(p));
  if (rest.length) out.push({ id: OTHER_SECTION_ID, title: OTHER_SECTION_TITLE, number: null, custom: false, paths: rest });
  return out;
}

// ----- Änderungen (rein, geben ein neues Layout zurück) -----

const clone = (l: ModuleLayout | undefined): ModuleLayout => structuredClone(l ?? emptyLayout());
const insertBefore = (list: string[], item: string, before: string | null): string[] => {
  const rest = list.filter((x) => x !== item);
  const at = before === null ? -1 : rest.indexOf(before);
  if (at < 0) rest.push(item); else rest.splice(at, 0, item);
  return rest;
};

/** Datei in einen Abschnitt verschieben, vor `beforePath` (null = ans Ende). `applied` = aktuell angezeigter Index. */
export function moveDocument(layout: ModuleLayout | undefined, applied: ModuleIndex, path: string, toSection: string, beforePath: string | null): ModuleLayout {
  const l = clone(layout), to = sid(toSection);
  const sections = resolvedSections(applied);
  const from = sections.find((s) => s.paths.includes(path));
  if (!from) return l;
  l.docSection[path] = to;
  for (const s of sections) {
    if (s.id === to) l.docOrder[s.id] = insertBefore(s.paths, path, beforePath);
    else if (s.id === from.id) l.docOrder[s.id] = s.paths.filter((p) => p !== path);
  }
  if (to !== from.id && !sections.some((s) => s.id === to)) l.docOrder[to] = [path];
  return l;
}

/** Abschnitt vor `beforeID` setzen (null = ans Ende). */
export function moveSection(layout: ModuleLayout | undefined, applied: ModuleIndex, id: string, beforeID: string | null): ModuleLayout {
  const l = clone(layout);
  const ids = resolvedSections(applied).map((s) => s.id);
  l.sectionOrder = insertBefore(ids, sid(id), beforeID ? sid(beforeID) : null);
  return l;
}

/** Abschnitt eine Position nach oben/unten. */
export function shiftSection(layout: ModuleLayout | undefined, applied: ModuleIndex, id: string, delta: -1 | 1): ModuleLayout {
  const ids = resolvedSections(applied).map((s) => s.id);
  const i = ids.indexOf(sid(id)), j = i + delta;
  if (i < 0 || j < 0 || j >= ids.length) return clone(layout);
  const next = [...ids]; [next[i], next[j]] = [next[j], next[i]];
  const l = clone(layout); l.sectionOrder = next; return l;
}

/** Datei innerhalb ihres Abschnitts eine Position nach oben/unten. */
export function shiftDocument(layout: ModuleLayout | undefined, applied: ModuleIndex, path: string, delta: -1 | 1): ModuleLayout {
  const l = clone(layout);
  const s = resolvedSections(applied).find((x) => x.paths.includes(path));
  if (!s) return l;
  const i = s.paths.indexOf(path), j = i + delta;
  if (j < 0 || j >= s.paths.length) return l;
  const next = [...s.paths]; [next[i], next[j]] = [next[j], next[i]];
  l.docOrder[s.id] = next; return l;
}

export function renameSection(layout: ModuleLayout | undefined, id: string, title: string): ModuleLayout {
  const l = clone(layout), key = sid(id), t = title.trim();
  const custom = l.customSections.find((c) => c.id === key);
  if (custom) { if (t) custom.title = t; return l; }
  if (t) l.sectionTitles[key] = t; else delete l.sectionTitles[key];
  return l;
}

export function renameDocument(layout: ModuleLayout | undefined, path: string, title: string): ModuleLayout {
  const l = clone(layout), t = title.trim();
  if (t) l.docTitles[path] = t; else delete l.docTitles[path];
  return l;
}

export function addCustomSection(layout: ModuleLayout | undefined, applied: ModuleIndex, title: string, beforeID: string | null = null): { layout: ModuleLayout; id: string } {
  const l = clone(layout), id = sid(randomUUID());
  l.customSections.push({ id, title: title.trim() });
  l.sectionOrder = insertBefore([...resolvedSections(applied).map((s) => s.id), id], id, beforeID ? sid(beforeID) : null);
  return { layout: l, id };
}

/** Eigener Abschnitt: löschen (Dateien kehren in ihren ursprünglichen Abschnitt zurück). Erkannter: ausblenden. */
export function removeSection(layout: ModuleLayout | undefined, id: string): ModuleLayout {
  const l = clone(layout), key = sid(id);
  if (l.customSections.some((c) => c.id === key)) {
    l.customSections = l.customSections.filter((c) => c.id !== key);
    for (const [p, to] of Object.entries(l.docSection)) if (to === key) delete l.docSection[p];
    delete l.docOrder[key]; delete l.sectionTitles[key];
    l.sectionOrder = l.sectionOrder.filter((x) => x !== key);
  } else if (!l.hiddenSections.includes(key)) l.hiddenSections.push(key);
  return l;
}

export const hideDocument = (layout: ModuleLayout | undefined, path: string): ModuleLayout => {
  const l = clone(layout);
  if (!l.hiddenDocuments.includes(path)) l.hiddenDocuments.push(path);
  return l;
};
export const restoreDocument = (layout: ModuleLayout | undefined, path: string): ModuleLayout => {
  const l = clone(layout); l.hiddenDocuments = l.hiddenDocuments.filter((p) => p !== path); return l;
};
export const restoreSection = (layout: ModuleLayout | undefined, id: string): ModuleLayout => {
  const l = clone(layout), key = sid(id); l.hiddenSections = l.hiddenSections.filter((x) => x !== key); return l;
};
/** Reihenfolge zurück auf automatisch (Titel, Verschiebungen und Ausblendungen bleiben). */
export const resetOrder = (layout: ModuleLayout | undefined): ModuleLayout => { const l = clone(layout); l.sectionOrder = []; l.docOrder = {}; return l; };
/** Alles zurücksetzen. */
export const resetLayout = (): ModuleLayout => emptyLayout();

/** Automatische Trennung nach Semester ein-/ausschalten. */
export function setSplitSemesters(layout: ModuleLayout | undefined, on: boolean): ModuleLayout {
  const l = clone(layout);
  if (on) delete l.splitSemesters; else l.splitSemesters = false;
  return l;
}

/** Ausgeblendete Dateien/Abschnitte des Index (für „Wieder einblenden“). */
export function hiddenItems(index: ModuleIndex, layout: ModuleLayout | undefined): { documents: { path: string; title: string }[]; sections: { id: string; title: string }[] } {
  if (!layout) return { documents: [], sections: [] };
  const known = new Map(index.documents.map((d) => [d.relativePath, d]));
  const documents = layout.hiddenDocuments.filter((p) => known.has(p)).map((p) => ({ path: p, title: layout.docTitles[p]?.trim() || known.get(p)!.displayTitle || known.get(p)!.title || p }));
  const titles = new Map(index.groups.map((g) => [sid(g.id), g.title]));
  const sections = layout.hiddenSections.map((id) => ({ id, title: layout.sectionTitles[id] || titles.get(id) || OTHER_SECTION_TITLE }));
  return { documents, sections };
}
