import { randomUUID } from "../uuid";
import { lectureNumber } from "../classifier";
import type { IndexedDocument, LectureGroup, ModuleMode } from "../types";
import { normalize } from "./identity";
import { cosine, inverseDocumentFrequency, type TermVector } from "./ranking";

export const OTHER_FILES_TITLE = "Weitere Unterlagen";
export const EXERCISES_TITLE = "Übungen";
export const EXAMS_TITLE = "Altklausuren";
export const ORGANISATIONAL_TITLE = "Organisatorisches";
const nat = (a: string, b: string) => a.localeCompare(b, "de", { numeric: true, sensitivity: "base" });
const sortedNaturally = (d: IndexedDocument[]) => [...d].sort((a, b) => nat(a.relativePath, b.relativePath));
const kindOf = (d: IndexedDocument) => d.kind ?? "other";

function sortedPractice(docs: IndexedDocument[]) {
  return [...docs].sort((a, b) => {
    const na = a.sequenceNumber ?? Infinity, nb = b.sequenceNumber ?? Infinity;
    if (na !== nb) return na < nb ? -1 : 1;
    const ka = a.kind === "solution" ? 1 : 0, kb = b.kind === "solution" ? 1 : 0;
    return ka - kb || nat(a.relativePath, b.relativePath);
  });
}

export function descriptivePart(name: string): string | null {
  let base = name.replace(/\.[^.]+$/, "");
  for (const p of [/(?<![a-z])(?:vl|vorlesung|lecture|lec|kapitel|kap|chapter|woche|week|einheit|session|termin|teil)[\s_\-.]*0*\d{1,3}(?!\d)/gi, /^l[\s_-]?0*\d{1,3}(?!\d)/gi, /^0*\d{1,3}(?=[\s_\-.]+\D)/g])
    base = base.replace(p, " ");
  const cleaned = base.replace(/_+/g, " ").replace(/^[\s\-–—:.,]+|[\s\-–—:.,]+$/g, "").replace(/\s+/g, " ");
  if ([...cleaned].filter((c) => /\p{L}/u.test(c)).length < 3) return null;
  if (["folien", "skript", "slides", "handout", "präsentation", "praesentation", "vorlesungsfolien", "script"].includes(cleaned.toLowerCase())) return null;
  return cleaned;
}

function lectureTitle(number: number, folder: string | undefined, docs: IndexedDocument[]): string {
  if (folder) { const d = descriptivePart(folder); if (d) return d; }
  const main = docs.reduce<IndexedDocument | undefined>((m, d) => (!m || d.pageCount > m.pageCount ? d : m), undefined);
  if (main) {
    if (main.displayTitle) return main.displayTitle;
    const d = descriptivePart(main.relativePath.split("/").pop() ?? "");
    if (d) return main.title.length > d.length && lectureNumber(main.title) === null && main.title.split(" ").length <= 10 ? main.title : d;
    if (lectureNumber(main.title) === null && main.title.split(" ").length <= 10) return main.title;
  }
  return `Vorlesung ${number}`;
}

export function keywordVectors(docs: IndexedDocument[]): TermVector[] {
  const idf = inverseDocumentFrequency(docs.map((d) => new Set(d.keywords.map((k) => k.toLowerCase()))));
  return docs.map((d) => {
    const v: TermVector = new Map();
    d.keywords.forEach((kw, rank) => {
      const term = kw.toLowerCase();
      v.set(term, Math.max(v.get(term) ?? 0, (1 / Math.sqrt(rank + 1)) * (idf.get(term) ?? 1)));
      if (term.includes(" ")) for (const part of term.split(" ")) if (part.length >= 3) v.set(part, (v.get(part) ?? 0) + 0.5 / Math.sqrt(rank + 1));
    });
    return v;
  });
}

function cluster(docs: IndexedDocument[], threshold: number): IndexedDocument[][] {
  if (docs.length <= 1) return docs.map((d) => [d]);
  const vecs = keywordVectors(docs);
  let clusters = docs.map((_, i) => [i]);
  const sim = docs.map((_, i) => docs.map((_, j) => (i === j ? 0 : cosine(vecs[i], vecs[j]))));
  const link = (a: number[], b: number[]) => { let s = 0; for (const i of a) for (const j of b) s += sim[i][j]; return s / (a.length * b.length); };
  for (;;) {
    let best = { i: -1, j: -1, score: threshold };
    for (let i = 0; i < clusters.length; i++) for (let j = i + 1; j < clusters.length; j++) {
      const s = link(clusters[i], clusters[j]);
      if (s > best.score) best = { i, j, score: s };
    }
    if (best.i < 0) break;
    clusters[best.i] = clusters[best.i].concat(clusters[best.j]);
    clusters = clusters.filter((_, k) => k !== best.j);
  }
  return clusters.map((c) => c.map((i) => docs[i]));
}

function clusterTitle(members: IndexedDocument[]): string {
  const w = new Map<string, { score: number; surface: string; count: number }>();
  for (const d of members) d.keywords.forEach((kw, rank) => {
    const k = kw.toLowerCase(), cur = w.get(k);
    w.set(k, { score: (cur?.score ?? 0) + 1 / Math.sqrt(rank + 1), surface: cur?.surface ?? kw, count: (cur?.count ?? 0) + 1 });
  });
  const all = [...w.values()];
  const shared = all.filter((x) => x.count >= 2);
  const top = (shared.length ? shared : all).sort((a, b) => b.score - a.score || (a.surface < b.surface ? -1 : 1)).slice(0, 2);
  if (!top.length) return members[0]?.displayTitle ?? members[0]?.title ?? OTHER_FILES_TITLE;
  return top.map((t) => t.surface.charAt(0).toUpperCase() + t.surface.slice(1)).join(" & ");
}

function structuredGroups(docs: IndexedDocument[]): LectureGroup[] {
  const numbered = new Map<number, IndexedDocument[]>();
  const folderNames = new Map<number, string>();
  const rest: IndexedDocument[] = [];
  for (const d of docs) {
    const comps = d.relativePath.split("/");
    const fn = comps.length > 1 ? lectureNumber(comps[0]) : null;
    const nn = lectureNumber(comps[comps.length - 1]);
    if (fn !== null) { numbered.set(fn, [...(numbered.get(fn) ?? []), d]); if (!folderNames.has(fn)) folderNames.set(fn, comps[0]); }
    else if (nn !== null) numbered.set(nn, [...(numbered.get(nn) ?? []), d]);
    else rest.push(d);
  }
  const groups: LectureGroup[] = [...numbered.keys()].sort((a, b) => a - b).map((n) => {
    const ds = sortedNaturally(numbered.get(n)!);
    return { id: randomUUID(), number: n, title: lectureTitle(n, folderNames.get(n), ds), documentIDs: ds.map((d) => d.id) };
  });
  if (rest.length) groups.push({ id: randomUUID(), number: null, title: OTHER_FILES_TITLE, documentIDs: sortedNaturally(rest).map((d) => d.id) });
  return groups;
}

function unstructuredGroups(docs: IndexedDocument[], threshold: number): LectureGroup[] {
  const byFolder = new Map<string, IndexedDocument[]>();
  const loose: IndexedDocument[] = [];
  for (const d of docs) {
    const comps = d.relativePath.split("/");
    if (comps.length > 1) byFolder.set(comps[0], [...(byFolder.get(comps[0]) ?? []), d]); else loose.push(d);
  }
  const groups: LectureGroup[] = [...byFolder.keys()].sort(nat).map((f) => ({ id: randomUUID(), number: null, title: f, documentIDs: sortedNaturally(byFolder.get(f)!).map((d) => d.id) }));
  const singles: IndexedDocument[] = [], cg: LectureGroup[] = [];
  for (const m of cluster(loose, threshold)) {
    if (m.length === 1) singles.push(m[0]);
    else cg.push({ id: randomUUID(), number: null, title: clusterTitle(m), documentIDs: sortedNaturally(m).map((d) => d.id) });
  }
  cg.sort((a, b) => b.documentIDs.length - a.documentIDs.length || (a.title < b.title ? -1 : 1));
  groups.push(...cg);
  if (singles.length <= 3 && groups.length + singles.length <= 8)
    groups.push(...sortedNaturally(singles).map((d) => ({ id: randomUUID(), number: null, title: d.displayTitle ?? d.title, documentIDs: [d.id] })));
  else if (singles.length) groups.push({ id: randomUUID(), number: null, title: OTHER_FILES_TITLE, documentIDs: sortedNaturally(singles).map((d) => d.id) });
  return groups;
}

export function makeGroups(documents: IndexedDocument[], mode: ModuleMode, previous: LectureGroup[] = [], threshold = 0.12): LectureGroup[] {
  const main: IndexedDocument[] = [], practice: IndexedDocument[] = [], exams: IndexedDocument[] = [], orga: IndexedDocument[] = [];
  for (const d of documents) {
    const comps = d.relativePath.split("/");
    const inLectureFolder = mode === "structured" && comps.length > 1 && lectureNumber(comps[0]) !== null;
    const k = kindOf(d);
    if (inLectureFolder) main.push(d);
    else if (k === "exercise" || k === "solution") practice.push(d);
    else if (k === "exam") exams.push(d);
    else if (k === "organisational") orga.push(d);
    else main.push(d);
  }
  const raw = mode === "structured" ? structuredGroups(main) : unstructuredGroups(main, threshold);
  if (practice.length) raw.push({ id: randomUUID(), number: null, title: EXERCISES_TITLE, documentIDs: sortedPractice(practice).map((d) => d.id), kind: "exercise" });
  if (exams.length) raw.push({ id: randomUUID(), number: null, title: EXAMS_TITLE, documentIDs: sortedNaturally(exams).map((d) => d.id), kind: "exam" });
  if (orga.length) raw.push({ id: randomUUID(), number: null, title: ORGANISATIONAL_TITLE, documentIDs: sortedNaturally(orga).map((d) => d.id), kind: "organisational" });
  return preservingIDs(raw, previous);
}

function preservingIDs(groups: LectureGroup[], previous: LectureGroup[]): LectureGroup[] {
  if (!previous.length) return groups;
  const avail = [...previous];
  const overlap = (a: LectureGroup, b: LectureGroup) => a.documentIDs.filter((x) => b.documentIDs.includes(x)).length;
  return groups.map((g) => {
    let m = avail.findIndex((o) => (g.number !== null ? o.number === g.number : o.number === null && o.title === g.title));
    if (m < 0) {
      let bi = -1, bo = 0;
      avail.forEach((o, i) => { const ov = overlap(o, g); if (ov > bo) { bo = ov; bi = i; } });
      if (bi >= 0 && bo * 2 > g.documentIDs.length) m = bi;
    }
    if (m >= 0) { g = { ...g, id: avail[m].id }; avail.splice(m, 1); }
    return g;
  });
}
export { normalize };
