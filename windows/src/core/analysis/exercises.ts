import type { ExtractedPage, TextPosition } from "./extracted";

export interface DetectedPart { letter: string; text: string; position: TextPosition }
export interface DetectedTask { number: string; rawTitle: string; points?: number; position: TextPosition; parts: DetectedPart[] }

const taskRe = /^(?:aufgabe|aufg\.|übungsaufgabe|exercise|problem|task|frage|question)\s*(?:nr\.?\s*)?(\d{1,2}(?:\.\d{1,2})?)(?!\d)\s*(.*)$/i;
const numberFirstRe = /^(\d{1,2})\.?\s+(?:aufgabe|exercise|problem)\b\s*(.*)$/i;
const shortTaskRe = /^A\s?(\d{1,2})(?:\s*[.):]\s*|\s+)(.*)$/;
const partRe = /^\(?([a-hA-H])\)\s+(\S.*)$|^([a-h])[.)]\s+(\S.*)$/;
const pointsRe = /[(\[]\s*(\d{1,3}(?:[.,]\d)?)\s*(?:punkte|pkt\.?|p\.?|points?|pts\.?|bonuspunkte)\s*[)\]]|(\d{1,3}(?:[.,]\d)?)\s*(?:punkte|points)\b/i;

export function parseTask(text: string, position: TextPosition): DetectedTask | null {
  const m = taskRe.exec(text) ?? numberFirstRe.exec(text) ?? shortTaskRe.exec(text);
  if (!m) return null;
  let rest = m[2] ?? "";
  const tr = rest.trim();
  if (tr && /^\p{Ll}/u.test(tr) && !tr.startsWith("(")) return null;
  let points: number | undefined;
  const p = pointsRe.exec(rest);
  if (p) { points = parseFloat((p[1] ?? p[2]).replace(",", ".")); rest = rest.replace(p[0], ""); }
  rest = rest.replace(/^[\s:.)\-–—]+|[\s:\-–—]+$/g, "").replace(/\s+/g, " ");
  return { number: m[1], rawTitle: rest, points, position, parts: [] };
}

export function parsePart(text: string, position: TextPosition): DetectedPart | null {
  const m = partRe.exec(text);
  if (!m) return null;
  const letter = (m[1] ?? m[3])?.toLowerCase();
  const body = m[2] ?? m[4];
  return letter && body && body.length >= 3 ? { letter, text: body, position } : null;
}

export function detectTasks(pages: ExtractedPage[]): DetectedTask[] {
  const tasks: DetectedTask[] = [];
  const seen = new Set<string>();
  for (const page of pages) {
    page.lines.forEach((line, i) => {
      const text = line.text.trim();
      if (!text || text.length > 160) return;
      const position = { page: page.index, line: i };
      const t = parseTask(text, position);
      if (t) { if (seen.has(t.number)) return; seen.add(t.number); tasks.push(t); }
      else if (tasks.length) {
        const part = parsePart(text, position);
        const last = tasks[tasks.length - 1];
        if (part && !last.parts.some((p) => p.letter === part.letter)) last.parts.push(part);
      }
    });
  }
  return tasks;
}

export function isTaskTitle(raw: string): boolean {
  const w = raw.split(" ").filter(Boolean).length;
  if (w < 1 || w > 8 || [...raw].filter((c) => /\p{L}/u.test(c)).length < 3) return false;
  return !".?!".includes(raw[raw.length - 1]);
}
