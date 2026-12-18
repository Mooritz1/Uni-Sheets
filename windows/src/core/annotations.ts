// Eigene Ergänzungen im Viewer: Themen umbenennen/anlegen, Lesezeichen, Markierungen, Kommentare, Mitschriften.
// Spiegel von UniSheets/ModuleViewer/Annotations.swift – gleiches JSON-Format (Annotations/<moduleID>.json),
// gleiche Regeln. Seitenkoordinaten sind normiert: 0…1 von der linken oberen Ecke der Seite aus.
import type { IndexedDocument, ModuleIndex, Topic } from "./types";
import { randomUUID } from "./uuid";
import { applyLayout, isEmptyLayout, normalizeLayout, type ModuleLayout } from "./layout";

/** Farbschlüssel (identisch auf macOS und Windows). */
export const MARK_COLORS = ["yellow", "green", "blue", "pink", "orange", "red", "black"] as const;
export type MarkColor = (typeof MARK_COLORS)[number];
/** Textmarker: gedeckte Töne mit Multiplikation, Stift: kräftige Töne. */
export const COLOR_HEX: Record<MarkColor, string> = {
  yellow: "#FFD93D", green: "#6BCB77", blue: "#4D96FF", pink: "#FF8FB1", orange: "#FF9F45", red: "#E5383B", black: "#1C1C1E",
};
export const COLOR_LABEL: Record<MarkColor, string> = {
  yellow: "Gelb", green: "Grün", blue: "Blau", pink: "Rosa", orange: "Orange", red: "Rot", black: "Schwarz",
};
export const HIGHLIGHT_COLORS: MarkColor[] = ["yellow", "green", "blue", "pink", "orange"];
export const PEN_COLORS: MarkColor[] = ["black", "blue", "red", "green", "orange"];

export interface NRect { x: number; y: number; w: number; h: number }
export type NPoint = [number, number];

export interface Mark {
  id: string; pageIndex: number; kind: "highlight" | "pen"; color: MarkColor;
  /** Textmarker: Rechtecke je Zeile. */
  rects?: NRect[];
  /** Stift: Linienzug. */
  points?: NPoint[];
  /** Stift: Strichstärke relativ zur Seitenbreite. */
  width?: number;
  /** Markierter Text (falls lesbar). */
  text?: string;
  createdAt: string;
}
export interface Bookmark { id: string; pageIndex: number; title: string; note?: string; color?: MarkColor; markID?: string; createdAt: string }
export interface Comment { id: string; pageIndex: number; x: number; y: number; text: string; rects?: NRect[]; markID?: string; createdAt: string }
export interface Handnote {
  id: string; title: string;
  /** Dateiname unter Handnotes/<moduleID>/ */
  fileName: string; kind: "image" | "pdf";
  /** Verknüpfte PDF-Seite (0-basiert) bzw. null, wenn nur lose abgelegt. */
  pageIndex: number | null;
  /** Optional: verknüpfte Markierung/Kommentar/Lesezeichen. */
  markID?: string;
  createdAt: string;
}
/** Selbst angelegter Abschnitt/Titel in der Seitenleiste. */
export interface CustomTopic {
  id: string; title: string; pageIndex: number; endPageIndex?: number;
  /** `topicKey` bzw. ID des Eltern-Themas; `null` = bewusst oberste Ebene; fehlt = automatisch einordnen. */
  parentKey?: string | null;
}

export interface DocAnnotations {
  /** `topicKey` → eigener Titel. */
  topicTitles: Record<string, string>;
  /** `topicKey`s ausgeblendeter erkannter Themen. */
  hiddenTopics: string[];
  customTopics: CustomTopic[];
  bookmarks: Bookmark[];
  marks: Mark[];
  comments: Comment[];
  handnotes: Handnote[];
}
export interface ModuleAnnotations {
  schemaVersion: number; moduleNodeID: string; documents: Record<string, DocAnnotations>;
  /** Eigene Anordnung der Seitenleiste (Dateien/Abschnitte verschieben, umbenennen, ausblenden). */
  layout?: ModuleLayout;
}
export const ANNOTATIONS_SCHEMA_VERSION = 1;

export const emptyDoc = (): DocAnnotations => ({ topicTitles: {}, hiddenTopics: [], customTopics: [], bookmarks: [], marks: [], comments: [], handnotes: [] });
export const emptyAnnotations = (moduleNodeID: string): ModuleAnnotations => ({ schemaVersion: ANNOTATIONS_SCHEMA_VERSION, moduleNodeID, documents: {} });

/** Tolerant lesen: fehlende Felder → leer. */
export function normalizeAnnotations(raw: unknown, moduleNodeID: string): ModuleAnnotations {
  const out = emptyAnnotations(moduleNodeID);
  if (!raw || typeof raw !== "object") return out;
  const docs = (raw as ModuleAnnotations).documents;
  if (docs && typeof docs === "object") {
    for (const [path, d] of Object.entries(docs)) out.documents[path] = { ...emptyDoc(), ...(d as Partial<DocAnnotations>) };
  }
  const layout = normalizeLayout((raw as ModuleAnnotations).layout);
  if (layout) out.layout = layout;
  return out;
}

export const docOf = (a: ModuleAnnotations, path: string): DocAnnotations => a.documents[path] ?? emptyDoc();
export const topicKey = (t: Pick<Topic, "pageIndex" | "title">): string => `${t.pageIndex}|${t.title}`;
export const newID = (): string => randomUUID();
export const nowISO = (): string => new Date().toISOString();

/** Kopie mit geändertem Dokumentteil. Leere Dokumente werden entfernt. */
export function updateDoc(a: ModuleAnnotations, path: string, change: (d: DocAnnotations) => DocAnnotations): ModuleAnnotations {
  const next = change(structuredClone(docOf(a, path)));
  const documents = { ...a.documents };
  if (isEmptyDoc(next)) delete documents[path]; else documents[path] = next;
  return { ...a, documents };
}

/** Kopie mit neuen Dateipfaden (alt → neu), nachdem Dateien im Modul umbenannt oder verschoben wurden. */
export function renameAnnotationPaths(a: ModuleAnnotations, renames: Record<string, string>): ModuleAnnotations {
  const moved = <V>(values: Record<string, V>): Record<string, V> => {
    const out = Object.fromEntries(Object.entries(values).filter(([k]) => !(k in renames)));
    for (const [old, next] of Object.entries(renames)) if (old in values) out[next] = values[old];
    return out;
  };
  const l = a.layout, name = (p: string) => renames[p] ?? p;
  return { ...a, documents: moved(a.documents), ...(l ? { layout: { ...l, docSection: moved(l.docSection), docTitles: moved(l.docTitles),
    docOrder: Object.fromEntries(Object.entries(l.docOrder).map(([k, v]) => [k, v.map(name)])), hiddenDocuments: l.hiddenDocuments.map(name) } } : {}) };
}

/** Kopie mit geänderter Anordnung der Seitenleiste. Eine leere Anordnung wird entfernt. */
export function updateLayout(a: ModuleAnnotations, next: ModuleLayout): ModuleAnnotations {
  const { layout: _old, ...rest } = a;
  void _old;
  return isEmptyLayout(next) ? rest : { ...rest, layout: next };
}
export const isEmptyDoc = (d: DocAnnotations): boolean =>
  !Object.keys(d.topicTitles).length && !d.hiddenTopics.length && !d.customTopics.length && !d.bookmarks.length && !d.marks.length && !d.comments.length && !d.handnotes.length;

// ----- Themen: Umbenennen, Ausblenden, Anlegen (nur Ansicht, der Analyse-Index bleibt unberührt) -----

const copyTopic = (t: Topic): Topic => ({ ...t, subtopics: t.subtopics.map(copyTopic) });

function applyToTopics(topics: Topic[], d: DocAnnotations): Topic[] {
  const out: Topic[] = [];
  for (const t of topics) {
    const key = topicKey(t);
    const subs = applyToTopics(t.subtopics, d);
    if (d.hiddenTopics.includes(key)) { out.push(...subs); continue; } // Kinder rücken nach
    out.push({ ...t, title: d.topicTitles[key]?.trim() || t.title, subtopics: subs });
  }
  return out;
}

const flat = (t: Topic): Topic[] => [t, ...t.subtopics.flatMap(flat)];
const covers = (t: Topic, page: number) => page >= t.pageIndex && page <= Math.max(t.pageIndex, t.endPageIndex ?? t.pageIndex);

function insertCustom(topics: Topic[], c: CustomTopic, doc: IndexedDocument, originalKeys: Map<string, string>, customIDs: Set<string>): Topic[] {
  // Automatisch nur in erkannte Themen einordnen, nie in andere eigene Abschnitte.
  const all = topics.flatMap(flat).filter((t) => !customIDs.has(t.id));
  let parent: Topic | undefined;
  if (c.parentKey) parent = all.find((t) => t.id === c.parentKey || originalKeys.get(t.id) === c.parentKey);
  else if (c.parentKey === undefined) {
    parent = all.filter((t) => t.pageIndex < c.pageIndex && covers(t, c.pageIndex))
      .reduce<Topic | undefined>((b, t) => (!b || t.level > b.level || (t.level === b.level && t.pageIndex > b.pageIndex) ? t : b), undefined);
  }
  const node: Topic = { id: c.id, title: c.title, level: parent ? parent.level + 1 : 0, documentID: doc.id, pageIndex: c.pageIndex, endPageIndex: c.endPageIndex, keyPoints: [], subtopics: [] };
  const list = parent ? parent.subtopics : topics;
  const at = list.findIndex((t) => t.pageIndex > c.pageIndex);
  if (at < 0) list.push(node); else list.splice(at, 0, node);
  return topics;
}

/** Ende selbst angelegter Abschnitte ohne festes Ende: bis zum nächsten Geschwister bzw. zum Ende des Eltern-Themas/Dokuments. */
function fixEnds(list: Topic[], fixed: Set<string>, customIDs: Set<string>, limit: number) {
  list.forEach((t, i) => {
    const next = list[i + 1];
    if (customIDs.has(t.id) && !fixed.has(t.id)) t.endPageIndex = Math.max(t.pageIndex, next ? next.pageIndex - 1 : limit);
    fixEnds(t.subtopics, fixed, customIDs, t.endPageIndex ?? limit);
  });
}

/** Index mit eigenen Titeln, ausgeblendeten und selbst angelegten Themen (nur zur Anzeige). */
export function applyAnnotations(index: ModuleIndex, ann: ModuleAnnotations): ModuleIndex {
  return applyLayout(applyTopics(index, ann), ann.layout);
}

function applyTopics(index: ModuleIndex, ann: ModuleAnnotations): ModuleIndex {
  if (!Object.keys(ann.documents).length) return index;
  return {
    ...index,
    documents: index.documents.map((doc) => {
      const d = ann.documents[doc.relativePath];
      if (!d || (!Object.keys(d.topicTitles).length && !d.hiddenTopics.length && !d.customTopics.length)) return doc;
      const originalKeys = new Map(doc.topics.flatMap(flat).map((t) => [t.id, topicKey(t)]));
      let topics = applyToTopics(doc.topics.map(copyTopic), d);
      const customIDs = new Set(d.customTopics.map((c) => c.id));
      for (const c of [...d.customTopics].sort((a, b) => a.pageIndex - b.pageIndex)) topics = insertCustom(topics, c, doc, originalKeys, customIDs);
      fixEnds(topics, new Set(d.customTopics.filter((c) => c.endPageIndex !== undefined).map((c) => c.id)), customIDs, doc.pageCount - 1);
      return { ...doc, topics };
    }),
  };
}

// ----- Lesezeichen & Co. -----

/** Seitenbereich eines Themas (inklusive). */
export const topicRange = (t: Topic): [number, number] => [t.pageIndex, Math.max(t.pageIndex, t.endPageIndex ?? t.pageIndex)];

/** Anzahl markierter Elemente (Lesezeichen, Markierungen, Kommentare, Mitschriften) im Seitenbereich. */
export function countIn(d: DocAnnotations | undefined, from: number, to: number): { bookmarks: number; marks: number; comments: number; handnotes: number } {
  const inR = (p: number) => p >= from && p <= to;
  return {
    bookmarks: d?.bookmarks.filter((b) => inR(b.pageIndex)).length ?? 0,
    marks: d?.marks.filter((m) => inR(m.pageIndex)).length ?? 0,
    comments: d?.comments.filter((c) => inR(c.pageIndex)).length ?? 0,
    handnotes: d?.handnotes.filter((h) => h.pageIndex !== null && inR(h.pageIndex)).length ?? 0,
  };
}

export type CollectionKind = "bookmark" | "highlight" | "comment" | "handnote";
export interface CollectionItem {
  kind: CollectionKind; id: string; documentPath: string; pageIndex: number; title: string; detail?: string; color?: MarkColor; createdAt: string;
}

/** Alle Einträge des Moduls für den Lesezeichen-Tab, sortiert nach Dokument, Seite, Zeit. */
export function collect(ann: ModuleAnnotations, order?: string[]): CollectionItem[] {
  const items: CollectionItem[] = [];
  for (const [path, d] of Object.entries(ann.documents)) {
    for (const b of d.bookmarks) items.push({ kind: "bookmark", id: b.id, documentPath: path, pageIndex: b.pageIndex, title: b.title, detail: b.note, color: b.color, createdAt: b.createdAt });
    for (const m of d.marks) if (m.kind === "highlight") items.push({ kind: "highlight", id: m.id, documentPath: path, pageIndex: m.pageIndex, title: m.text?.trim() || "Markierte Stelle", color: m.color, createdAt: m.createdAt });
    for (const c of d.comments) items.push({ kind: "comment", id: c.id, documentPath: path, pageIndex: c.pageIndex, title: c.text.trim() || "Kommentar", createdAt: c.createdAt });
    for (const h of d.handnotes) items.push({ kind: "handnote", id: h.id, documentPath: path, pageIndex: h.pageIndex ?? 0, title: h.title, createdAt: h.createdAt });
  }
  const rank = (p: string) => { const i = order?.indexOf(p) ?? -1; return i < 0 ? 1e9 : i; };
  return items.sort((a, b) => rank(a.documentPath) - rank(b.documentPath) || a.documentPath.localeCompare(b.documentPath) || a.pageIndex - b.pageIndex || a.createdAt.localeCompare(b.createdAt));
}

/** Rechtecke zeilenweise zusammenfassen (benachbarte Textstücke einer Zeile → ein Rechteck). */
export function mergeRects(rects: NRect[]): NRect[] {
  const sorted = rects.filter((r) => r.w > 0 && r.h > 0).sort((a, b) => a.y - b.y || a.x - b.x);
  const out: NRect[] = [];
  for (const r of sorted) {
    const last = out[out.length - 1];
    const sameLine = last && Math.abs(last.y + last.h / 2 - (r.y + r.h / 2)) < Math.min(last.h, r.h) * 0.5;
    if (last && sameLine && r.x <= last.x + last.w + 0.012) {
      const x2 = Math.max(last.x + last.w, r.x + r.w), y1 = Math.min(last.y, r.y), y2 = Math.max(last.y + last.h, r.y + r.h);
      last.x = Math.min(last.x, r.x); last.w = x2 - last.x; last.y = y1; last.h = y2 - y1;
    } else out.push({ ...r });
  }
  return out;
}

/** Trifft der Punkt (normiert) die Markierung? Toleranz in Seitenanteilen. */
export function hitMark(m: Mark, x: number, y: number, tol = 0.012): boolean {
  if (m.kind === "highlight") return !!m.rects?.some((r) => x >= r.x - tol / 2 && x <= r.x + r.w + tol / 2 && y >= r.y - tol / 2 && y <= r.y + r.h + tol / 2);
  const pts = m.points ?? [];
  const t = tol + (m.width ?? 0.004) / 2;
  for (let i = 0; i < pts.length; i++) {
    const [ax, ay] = pts[i]; const [bx, by] = pts[i + 1] ?? pts[i];
    const dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy;
    const u = len2 === 0 ? 0 : Math.max(0, Math.min(1, ((x - ax) * dx + (y - ay) * dy) / len2));
    if (Math.hypot(x - (ax + u * dx), y - (ay + u * dy)) <= t) return true;
  }
  return false;
}

/** Linienzug ausdünnen (Abstand < eps wird übersprungen), erster und letzter Punkt bleiben. */
export function simplifyStroke(points: NPoint[], eps = 0.0015): NPoint[] {
  if (points.length <= 2) return points;
  const out: NPoint[] = [points[0]];
  for (let i = 1; i < points.length - 1; i++) {
    const [lx, ly] = out[out.length - 1];
    if (Math.hypot(points[i][0] - lx, points[i][1] - ly) >= eps) out.push(points[i]);
  }
  out.push(points[points.length - 1]);
  return out;
}

/** Dateityp einer Mitschrift aus der Endung. */
export function handnoteKind(fileName: string): "image" | "pdf" | null {
  const ext = fileName.split(".").pop()?.toLowerCase() ?? "";
  if (ext === "pdf") return "pdf";
  if (["png", "jpg", "jpeg", "heic", "tif", "tiff", "webp", "gif", "bmp"].includes(ext)) return "image";
  return null;
}
