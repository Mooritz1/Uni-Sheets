import { sentences } from "./language";
import { isNoiseLine } from "./noise";
import { type ExtractedDocument, type ExtractedPage, type TextLine, type TextPosition, looksLikeSlides, posEq, posKey, posLess, posLE } from "./extracted";

export interface DetectedHeading { title: string; level: number; position: TextPosition; isIgnored: boolean }
export interface ContentUnit { text: string; position: TextPosition }
export interface StructuredDocument { title: string; headings: DetectedHeading[]; units: ContentUnit[]; bodyFontSize: number }
type Entry = { position: TextPosition; line: TextLine };

const BULLET = /^\s*([•●○◦▪▫■□‣⁃∙·\-–—*➢➤►▶→✓✔]|\d{1,2}[).]|\(?[a-z]\))\s+/;
const ORGANISATIONAL = ["agenda", "inhalt", "inhaltsverzeichnis", "gliederung", "überblick", "outline", "contents", "table of contents",
  "literatur", "literaturverzeichnis", "quellen", "quellenverzeichnis", "references", "bibliography",
  "vielen dank", "danke", "fragen", "questions", "thank you", "kontakt", "organisatorisches", "impressum"];

export const words = (s: string) => s.split(" ").filter(Boolean).length;
export const bulletPrefix = (t: string) => BULLET.exec(t)?.[0] ?? null;
export const stripBullet = (t: string) => t.replace(BULLET, "").replace(/\s+/g, " ").trim();
export function numberedDepth(text: string): number | null {
  const m = /^(\d{1,2}(?:\.\d{1,2}){0,3})\.?\s+\p{Lu}/u.exec(text);
  return m ? m[1].split(".").length : null;
}
export const boilerplateKey = (t: string) => t.toLowerCase().replace(/\d+/g, "#").replace(/\s+/g, " ").trim();
export const isPageArtifact = (t: string) => /^(seite|page|folie|slide)?\s*\d{1,4}(\s*(\/|von|of)\s*\d{1,4})?$/i.test(t);
export function isOrganisational(title: string): boolean {
  const key = title.toLowerCase().replace(/^[^\p{L}]+|[^\p{L}]+$/gu, "");
  return ORGANISATIONAL.some((o) => key === o || (key.startsWith(o + " ") && key.length <= o.length + 25));
}
export function cleanHeading(t: string): string {
  let s = t.trim();
  if (s.endsWith(":")) s = s.slice(0, -1);
  return s.replace(/\s+/g, " ");
}
export function continuationKey(title: string): string {
  return title.toLowerCase()
    .replace(/\((forts\.?|fortsetzung|cont\.?|continued|\d+\s*(\/\s*\d+)?|[ivx]+)\)/g, "")
    .replace(/[\s\-–—:]+(teil\s*\d+|part\s*\d+|[ivx]+|\d+)$/g, "")
    .replace(/[^\p{L}\p{N}]+/gu, " ").trim();
}
export function usableMetadataTitle(title?: string | null): string | null {
  const t = title?.trim();
  if (!t || t.length < 3) return null;
  const l = t.toLowerCase();
  return ["microsoft", ".ppt", ".doc", ".pdf", "untitled", "unbenannt", "powerpoint", "folie 1", "präsentation", "slide 1"].some((b) => l.includes(b)) ? null : t;
}
export function titleFromFileName(name: string): string {
  return name.replace(/\.[^./\\]+$/, "").replace(/_+/g, " ").replace(/\s+/g, " ").trim();
}
export function bodyFontSize(lines: TextLine[]): number {
  const w = new Map<number, number>();
  for (const l of lines) { const k = Math.round(l.fontSize * 2) / 2; w.set(k, (w.get(k) ?? 0) + l.text.length); }
  let best = 12, bw = -1;
  for (const [k, v] of w) if (v > bw || (v === bw && k > best)) { best = k; bw = v; }
  return best;
}
export function boilerplateKeys(pages: ExtractedPage[]): Set<string> {
  if (pages.length < 4) return new Set();
  const counts = new Map<string, number>();
  for (const p of pages) for (const k of new Set(p.lines.map((l) => boilerplateKey(l.text.trim())))) if (k) counts.set(k, (counts.get(k) ?? 0) + 1);
  const threshold = Math.max(3, Math.ceil(pages.length * 0.3));
  return new Set([...counts].filter(([, c]) => c >= threshold).map(([k]) => k));
}
export function isMeaningful(text: string): boolean {
  const w = words(text);
  if (!(w >= 3 || (w >= 1 && text.includes("=")))) return false;
  const letters = [...text].filter((c) => /\p{L}/u.test(c)).length;
  return letters >= 8 && letters / Math.max(1, text.length) >= 0.35;
}
export function isHeadingCandidate(line: TextLine, body: number, slides: boolean): boolean {
  const text = line.text;
  const w = words(text);
  if (w < 1 || w > 14 || text.length < 2 || text.length > 120) return false;
  const letters = [...text].filter((c) => /\p{L}/u.test(c)).length;
  if (letters < 2 || letters / text.length < 0.5) return false;
  if (",;".includes(text[text.length - 1])) return false;
  const numbered = numberedDepth(text) !== null;
  if (!numbered && bulletPrefix(text)) return false;
  if (line.isMarkedTitle || line.outlineLevel !== undefined) return true;
  if (text.endsWith(".") && !numbered) return false;
  const ratio = line.fontSize / Math.max(body, 1);
  if (ratio >= 1.15) return true;
  if (numbered && w <= 12 && (line.isBold || ratio >= 1.04)) return true;
  if (!slides && line.isBold && ratio >= 0.97 && w <= 8 && !text.endsWith(":")) return true;
  return false;
}
function continues(prev: string, next: string, slides: boolean): boolean {
  const last = prev[prev.length - 1];
  if (!last) return false;
  if (".!?:;".includes(last)) return false;
  if (last === "-" || last === ",") return true;
  if (/^\p{Ll}/u.test(next)) return true;
  // Bildunterschriften, Quellen und Fristen nicht mit dem Lernstoff daneben verschmelzen (sie fallen unten weg).
  if (isNoiseLine(prev) || isNoiseLine(next)) return false;
  return !slides && words(prev) >= 6;
}

export function structure(doc: ExtractedDocument, fileName: string): StructuredDocument {
  const boiler = boilerplateKeys(doc.pages);
  const lines: Entry[] = [];
  for (const page of doc.pages) {
    page.lines.forEach((line, i) => {
      const text = line.text.trim();
      if (!text || isPageArtifact(text) || boiler.has(boilerplateKey(text))) return;
      lines.push({ position: { page: page.index, line: i }, line: { ...line, text } });
    });
  }
  const body = bodyFontSize(lines.map((l) => l.line));
  const slides = looksLikeSlides(doc);
  const res = slides ? slideHeadings(lines, doc.pages, body) : documentHeadings(lines, body);
  let headings = res.headings;
  const consumed = res.consumed;
  let title = usableMetadataTitle(doc.metadataTitle);
  if (headings.length && headings[0].position.page === 0) {
    const first = headings[0];
    if (!title) title = headings.find((h) => h.position.page === 0)?.title ?? null;
    if (slides || (first.title === title && headings.length > 1)) headings = headings.filter((h) => !(h.position.page === 0 && posEq(h.position, first.position)));
  }
  const resolved = title ?? titleFromFileName(fileName);
  for (const h of headings) consumed.add(posKey(h.position));
  const content = lines.filter((l) => !consumed.has(posKey(l.position)));
  let units = buildUnits(content, slides);
  if (slides && doc.pages.length > 2) units = units.filter((u) => u.position.page !== 0);
  return { title: resolved, headings, units, bodyFontSize: body };
}

function slideHeadings(lines: Entry[], pages: ExtractedPage[], body: number) {
  const byPage = new Map<number, Entry[]>();
  for (const l of lines) { const a = byPage.get(l.position.page) ?? []; a.push(l); byPage.set(l.position.page, a); }
  const consumed = new Set<string>();
  const raw: { heading: DetectedHeading; isDivider: boolean }[] = [];
  for (const page of pages) {
    const pl = byPage.get(page.index);
    if (!pl?.length) continue;
    const cands = pl.slice(0, 4).filter((e) => isHeadingCandidate(e.line, body, true));
    if (!cands.length) continue;
    const score = (e: Entry) => [e.line.isMarkedTitle ? 1 : 0, e.line.fontSize, -e.position.line];
    const best = cands.reduce((a, b) => { const sa = score(a), sb = score(b); for (let i = 0; i < 3; i++) { if (sa[i] !== sb[i]) return sa[i] > sb[i] ? a : b; } return a; });
    let title = best.line.text;
    consumed.add(posKey(best.position));
    const next = pl.find((e) => e.position.line > best.position.line);
    if (next && next.position.line === best.position.line + 1 && Math.abs(next.line.fontSize - best.line.fontSize) < 0.6 &&
        isHeadingCandidate(next.line, body, true) && words(title + " " + next.line.text) <= 14) {
      title += " " + next.line.text; consumed.add(posKey(next.position));
    }
    const contentLines = pl.length - 1;
    const isDivider = page.index > 0 && contentLines <= 2 && best.line.fontSize >= body * 1.3 && !isOrganisational(title);
    raw.push({ heading: { title: cleanHeading(title), level: 1, position: best.position, isIgnored: isOrganisational(title) }, isDivider });
  }
  const hasDividers = raw.some((r) => r.isDivider);
  const result: DetectedHeading[] = [];
  for (const e of raw) {
    const h = { ...e.heading, level: hasDividers ? (e.isDivider ? 0 : 1) : 0 };
    const last = result[result.length - 1];
    if (last && continuationKey(last.title) === continuationKey(h.title)) continue;
    result.push(h);
  }
  return { headings: result, consumed };
}

function documentHeadings(lines: Entry[], body: number) {
  const consumed = new Set<string>();
  const cands: Entry[] = [];
  lines.forEach((entry, k) => {
    if (!isHeadingCandidate(entry.line, body, false)) return;
    if (entry.line.fontSize < body * 1.12 && !entry.line.isMarkedTitle && entry.line.outlineLevel === undefined && numberedDepth(entry.line.text) === null) {
      const next = k + 1 < lines.length ? lines[k + 1].line.text : "";
      if (/^\p{Ll}/u.test(next)) return;
    }
    cands.push(entry);
  });
  const merged: Entry[] = [];
  for (const e of cands) {
    const last = merged[merged.length - 1];
    if (last && last.position.page === e.position.page && e.position.line === last.position.line + 1 &&
        Math.abs(last.line.fontSize - e.line.fontSize) < 0.6 && numberedDepth(e.line.text) === null &&
        words(last.line.text + " " + e.line.text) <= 14) {
      last.line = { ...last.line, text: last.line.text + " " + e.line.text };
      consumed.add(posKey(e.position));
    } else merged.push({ position: e.position, line: { ...e.line } });
  }
  const sizes = merged.filter((e) => e.line.fontSize >= body * 1.12).map((e) => e.line.fontSize).sort((a, b) => b - a);
  const clusters: number[] = [];
  for (const s of sizes) if (!clusters.some((c) => Math.abs(c - s) < 0.75)) clusters.push(s);
  const headings = merged.map((e): DetectedHeading => {
    let level: number;
    const depth = numberedDepth(e.line.text);
    const ci = clusters.findIndex((c) => Math.abs(c - e.line.fontSize) < 0.75);
    if (e.line.outlineLevel !== undefined) level = e.line.outlineLevel;
    else if (depth !== null) level = depth - 1;
    else if (ci >= 0) level = ci;
    else level = clusters.length;
    return { title: cleanHeading(e.line.text), level: Math.min(2, Math.max(0, level)), position: e.position, isIgnored: isOrganisational(e.line.text) };
  });
  return { headings, consumed };
}

function buildUnits(lines: Entry[], slides: boolean): ContentUnit[] {
  const paras: ContentUnit[] = [];
  for (const e of lines) {
    const raw = e.line.text;
    const startsBullet = bulletPrefix(raw) !== null;
    const text = stripBullet(raw);
    if (!text) continue;
    const last = paras[paras.length - 1];
    if (last && last.position.page === e.position.page && !startsBullet && continues(last.text, text, slides)) {
      last.text = last.text.endsWith("-") && /^\p{Ll}/u.test(text) ? last.text.slice(0, -1) + text : last.text + " " + text;
    } else paras.push({ text, position: e.position });
  }
  const units: ContentUnit[] = [];
  for (const p of paras) {
    if (words(p.text) > 40) for (const s of sentences(p.text)) units.push({ text: s, position: p.position });
    else units.push(p);
  }
  return units.filter((u) => isMeaningful(u.text) && !isNoiseLine(u.text));
}

export { posLess, posLE };
