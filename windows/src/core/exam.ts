import type { ExamDate } from "./types";

const MONTHS: Record<string, number> = { januar: 1, jan: 1, january: 1, februar: 2, feb: 2, february: 2, märz: 3, maerz: 3, mär: 3, mar: 3, march: 3, april: 4, apr: 4, mai: 5, may: 5, juni: 6, jun: 6, june: 6, juli: 7, jul: 7, july: 7, august: 8, aug: 8, september: 9, sep: 9, sept: 9, oktober: 10, okt: 10, oct: 10, october: 10, november: 11, nov: 11, dezember: 12, dez: 12, december: 12, dec: 12 };
const MON_ALT = Object.keys(MONTHS).sort((a, b) => b.length - a.length).join("|");

export interface ExamCandidate { exam: ExamDate; confidence: number; context: string }
interface Found { date: Date; start: number; end: number }

function makeDate(day: number, month: number, year: number | undefined, ref: Date): Date | null {
  let y = year === undefined ? ref.getFullYear() : year < 100 ? 2000 + year : year;
  let d = new Date(y, month - 1, day);
  if (year === undefined && d.getTime() < ref.getTime() - 30 * 86400000) d = new Date(y + 1, month - 1, day);
  return d.getDate() === day && d.getMonth() === month - 1 ? d : null;
}

export function findDates(line: string, ref: Date): Found[] {
  const res: Found[] = [];
  const overlaps = (s: number, e: number) => res.some((r) => s < r.end && e > r.start);
  const add = (day: number, month: number, year: number | undefined, s: number, e: number) => {
    if (overlaps(s, e) || day < 1 || day > 31 || month < 1 || month > 12) return;
    const d = makeDate(day, month, year, ref);
    if (d) res.push({ date: d, start: s, end: e });
  };
  for (const m of line.matchAll(/(?<!\d)(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)/g)) add(+m[3], +m[2], +m[1], m.index!, m.index! + m[0].length);
  for (const m of line.matchAll(/(?<![\d.])(\d{1,2})\.\s?(\d{1,2})\.(?:\s?(\d{4}|\d{2})(?![\d:.]))?/g)) add(+m[1], +m[2], m[3] ? +m[3] : undefined, m.index!, m.index! + m[0].length);
  for (const m of line.matchAll(new RegExp(`(?<!\\d)(\\d{1,2})\\.?\\s*(${MON_ALT})\\.?(?:\\s*,?\\s*(\\d{4}))?(?![a-zäöü])`, "gi")))
    add(+m[1], MONTHS[m[2].toLowerCase()], m[3] ? +m[3] : undefined, m.index!, m.index! + m[0].length);
  for (const m of line.matchAll(new RegExp(`(?<![a-zäöü])(${MON_ALT})\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?(?:,?\\s*(\\d{4}))?(?!\\d)`, "gi")))
    add(+m[2], MONTHS[m[1].toLowerCase()], m[3] ? +m[3] : undefined, m.index!, m.index! + m[0].length);
  return res.sort((a, b) => a.start - b.start);
}

export function findTime(text: string): { hour: number; minute: number; duration?: number } | null {
  let m = /(?<![\p{L}\d.:])([01]?\d|2[0-3])[:.]([0-5]\d)(?:\s*(?:Uhr|h))?(?:\s*(?:-|–|—|bis|to)\s*([01]?\d|2[0-3])[:.]([0-5]\d))?(?!\d)/u.exec(text);
  if (m) {
    const h = +m[1], mi = +m[2];
    let duration: number | undefined;
    if (m[3] !== undefined) { const span = +m[3] * 60 + +m[4] - (h * 60 + mi); if (span > 0) duration = span; }
    return { hour: h, minute: mi, duration };
  }
  m = /(?<!\d)([01]?\d|2[0-3])\s*(?:uhr|h)\b/i.exec(text);
  if (m) return { hour: +m[1], minute: 0 };
  m = /(?<!\d)(1[0-2]|0?[1-9])(?::([0-5]\d))?\s*(am|pm)\b/i.exec(text);
  if (m) return { hour: (+m[1] % 12) + (m[3].toLowerCase() === "pm" ? 12 : 0), minute: m[2] ? +m[2] : 0 };
  return null;
}

export function findDuration(text: string): number | undefined {
  const m = /(\d{2,3})\s*(?:min\.?|minuten|minutes|mins)\b/i.exec(text);
  if (m) return +m[1];
  const h = /(?<![\d:.])(\d(?:[.,]\d)?)\s*(?:std\.?|stunden|hours|h)\b(?!\s*\d)/i.exec(text);
  if (h && /dauer|duration/i.test(text) && parseFloat(h[1].replace(",", ".")) <= 5) return Math.round(parseFloat(h[1].replace(",", ".")) * 60);
  return undefined;
}

export function findLocation(text: string): string | undefined {
  const m = /\b(raum|hörsaal|hoersaal|hs|room|ort|gebäude|geb\.|audimax)(?![\p{L}])(?:\s*[:.]?\s*([\p{L}\d][\p{L}\d.\-/ ]{0,24}))?/iu.exec(text);
  if (!m) return undefined;
  let value = m[2] ?? "";
  const cut = /\s{2,}|\||\s\d{1,2}[:.]\d{2}/.exec(value);
  if (cut) value = value.slice(0, cut.index);
  value = value.replace(/^[ .\-/]+|[ .\-/]+$/g, "");
  const label = m[1].toLowerCase();
  if (!value) return label === "audimax" ? "Audimax" : undefined;
  const prefix = label === "hs" ? "HS " : label === "ort" ? "" : label === "audimax" ? "Audimax " : label.charAt(0).toUpperCase() + label.slice(1) + " ";
  return prefix + value;
}

const examKw = (t: string) => /(klausur|prüfung|pruefung|examen|\bexam\b|examination|\bfinal\b|midterm|testat)/i.test(t);
const deadlineKw = (t: string) => /(anmeld|abmeld|rücktritt|ruecktritt|frist|deadline|registration|einsicht|abgabe|bekanntgabe|ergebnis)/i.test(t);
const sigTokens = (n: string) => n.toLowerCase().split(/[^\p{L}]+/u).filter((w) => w.length >= 3 && !["und", "and", "modul", "module", "grundlagen"].includes(w));

export function candidates(lines: string[], moduleName: string, source: ExamDate["source"], ref = new Date()): ExamCandidate[] {
  const tokens = sigTokens(moduleName);
  const out: ExamCandidate[] = [];
  lines.forEach((line, i) => {
    const dates = findDates(line, ref);
    if (!dates.length) return;
    const near = [lines[i - 1], lines[i + 1]].filter(Boolean).join(" ");
    for (const f of dates) {
      let score = 0.2;
      if (examKw(line)) score += 0.35; else if (examKw(near)) score += 0.2;
      if (deadlineKw(line)) score -= 0.45;
      const frac = (n: number) => (tokens.length ? Math.min(1, n / Math.min(tokens.length, 2)) : 0);
      const lineHits = tokens.filter((t) => line.toLowerCase().includes(t)).length;
      const nearHits = tokens.filter((t) => near.toLowerCase().includes(t)).length;
      score += lineHits > 0 ? 0.45 * frac(lineHits) : 0.15 * frac(nearHits);
      const blank = (t: string) => { let r = t; for (const x of findDates(t, ref).reverse()) r = r.slice(0, x.start) + " ".repeat(x.end - x.start) + r.slice(x.end); return r; };
      const time = findTime(blank(line)) ?? findTime(blank(near));
      if (time) score += 0.1;
      if (dates.length > 1 && !time) score -= 0.05;
      const days = (f.date.getTime() - ref.getTime()) / 86400000;
      if (days >= -1 && days <= 400) score += 0.1; else if (days < -180 || days > 730) score -= 0.3;
      const date = new Date(f.date);
      if (time) date.setHours(time.hour, time.minute, 0, 0);
      out.push({ exam: { date: date.toISOString(), hasTime: !!time, durationMinutes: time?.duration ?? findDuration(line) ?? findDuration(near), location: findLocation(line) ?? findLocation(near), source }, confidence: Math.min(1, Math.max(0, score)), context: line.trim().slice(0, 140) });
    }
  });
  return out.sort((a, b) => b.confidence - a.confidence);
}
