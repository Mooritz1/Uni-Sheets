import type { DocumentKind, IndexedDocument, ModuleIndex, Topic } from "./types";
import { normalize } from "./analysis/identity";

export interface OutlineRow {
  id: string; kind: "document" | "topic"; title: string; documentID: string; topicID?: string;
  pageIndex: number | null; level: number; children: OutlineRow[]; badge?: string; documentKind?: DocumentKind;
}
export interface OutlineSection { id: string; number: number | null; title: string; documentIDs: string[]; rows: OutlineRow[]; kind?: DocumentKind; custom?: boolean }
export { OTHER_SECTION_ID as OTHER_FILES_SECTION_ID, OTHER_SECTION_TITLE } from "./layout";
import { OTHER_SECTION_ID, OTHER_SECTION_TITLE } from "./layout";

export const flattenTopic = (t: Topic): Topic[] => [t, ...t.subtopics.flatMap(flattenTopic)];

export function numbered(title: string, number: number | null): string {
  if (number === null) return title;
  const t = title.trim();
  for (const p of [`${number}.`, `${number} `, `${number}-`, `${number}–`]) if (t.startsWith(p)) return t;
  return `${number}. ${t}`;
}

export function displayTitle(d: IndexedDocument): string {
  if (d.displayTitle?.trim()) return d.displayTitle.trim();
  if (d.title.trim()) return d.title.trim();
  return (d.relativePath.split("/").pop() ?? "").replace(/\.[^.]+$/, "");
}

export function badge(d: IndexedDocument): string | undefined {
  switch (d.kind) {
    case "exercise": return d.sequenceNumber != null ? `Ü ${d.sequenceNumber}` : "Übung";
    case "solution": return d.sequenceNumber != null ? `Lösung ${d.sequenceNumber}` : "Lösung";
    case "exam": return "Klausur";
    default: return undefined;
  }
}

export function labeledTitle(d: IndexedDocument): string {
  const t = displayTitle(d);
  if (d.kind === "exercise" || d.kind === "solution") return d.sequenceNumber != null ? `${d.kind === "solution" ? "Lösung" : "Übung"} ${d.sequenceNumber}: ${t}` : t;
  if (d.kind === "lecture") return d.sequenceNumber != null ? `VL ${d.sequenceNumber}: ${t}` : t;
  return t;
}

const topicRow = (t: Topic, documentID: string): OutlineRow => ({
  id: `topic-${t.id}`, kind: "topic", title: t.title, documentID, topicID: t.id, pageIndex: t.pageIndex, level: t.level,
  children: t.subtopics.map((s) => topicRow(s, documentID)),
});

function section(id: string, number: number | null, title: string, docs: IndexedDocument[], kind?: DocumentKind): OutlineSection {
  let rows: OutlineRow[];
  if (!kind && docs.length === 1 && docs[0].topics.length) rows = docs[0].topics.map((t) => topicRow(t, docs[0].id));
  else rows = docs.map((d) => ({
    id: `doc-${d.id}`, kind: "document" as const, documentID: d.id, pageIndex: null, level: 0, badge: badge(d), documentKind: d.kind,
    title: number === null && d.sequenceNumber != null && (d.kind === "lecture" || d.kind === "script") ? numbered(displayTitle(d), d.sequenceNumber) : displayTitle(d),
    children: d.topics.map((t) => topicRow(t, d.id)),
  }));
  return { id, number, title, documentIDs: docs.map((d) => d.id), rows, kind };
}

function prune(row: OutlineRow, q: string, kp: Map<string, string>): OutlineRow | null {
  const children = row.children.map((c) => prune(c, q, kp)).filter((c): c is OutlineRow => !!c);
  const match = normalize(row.title).includes(q) || (row.topicID ? (kp.get(row.topicID) ?? "").includes(q) : false);
  return match || children.length ? { ...row, children } : null;
}

export function sections(index: ModuleIndex, filter = ""): OutlineSection[] {
  const byID = new Map(index.documents.map((d) => [d.id, d]));
  const used = new Set<string>();
  const out: OutlineSection[] = [];
  for (const g of index.groups) {
    const docs = g.documentIDs.map((i) => byID.get(i)).filter((d): d is IndexedDocument => !!d && !used.has(d.id));
    docs.forEach((d) => used.add(d.id));
    if (docs.length || g.custom) out.push({ ...section(g.id, g.number, g.title, docs, g.kind), custom: !!g.custom });
  }
  const rest = index.documents.filter((d) => !used.has(d.id));
  if (rest.length) out.push(section(OTHER_SECTION_ID, null, OTHER_SECTION_TITLE, rest));
  const q = normalize(filter);
  if (!q) return out;
  const kp = new Map<string, string>();
  for (const t of index.documents.flatMap((d) => d.topics.flatMap(flattenTopic))) kp.set(t.id, normalize(t.keyPoints.map((k) => k.text).join(" ")));
  return out.flatMap((s) => {
    if (normalize(s.title).includes(q)) return [s];
    const rows = s.rows.map((r) => prune(r, q, kp)).filter((r): r is OutlineRow => !!r);
    return rows.length ? [{ ...s, rows }] : [];
  });
}

export function covers(t: Topic, page: number): boolean { return page >= t.pageIndex && page <= Math.max(t.pageIndex, t.endPageIndex ?? t.pageIndex); }

export function topicContaining(page: number, doc: IndexedDocument, keeping?: string): Topic | undefined {
  const all = doc.topics.flatMap(flattenTopic);
  const cur = keeping ? all.find((t) => t.id === keeping) : undefined;
  if (cur && covers(cur, page)) return cur;
  return all.filter((t) => covers(t, page)).reduce<Topic | undefined>((b, t) => (!b || t.level > b.level || (t.level === b.level && t.pageIndex > b.pageIndex) ? t : b), undefined);
}
