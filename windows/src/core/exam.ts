import type { ExamDate } from "./types";
import { isStopWord } from "./analysis/language";

const MONTHS: Record<string, number> = { januar: 1, jan: 1, january: 1, februar: 2, feb: 2, february: 2, märz: 3, maerz: 3, mär: 3, mar: 3, march: 3, april: 4, apr: 4, mai: 5, may: 5, juni: 6, jun: 6, june: 6, juli: 7, jul: 7, july: 7, august: 8, aug: 8, september: 9, sep: 9, sept: 9, oktober: 10, okt: 10, oct: 10, october: 10, november: 11, nov: 11, dezember: 12, dez: 12, december: 12, dec: 12 };
const MON_ALT = Object.keys(MONTHS).sort((a, b) => b.length - a.length).join("|");

export interface ExamCandidate { exam: ExamDate; confidence: number; context: string; moduleMatch: boolean; examKeyword: boolean; /** Vergangene Termine stammen meist aus Altklausuren: nie automatisch übernehmen. */ past: boolean }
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
const retakeKw = (t: string) => /(wiederhol|nachklausur|nachprüfung|nachpruefung|zweittermin|zweitversuch|retake|re-?exam|resit|nachholtermin)/i.test(t);
const STOP_NAME = new Set(["und", "and", "modul", "module", "grundlagen", "der", "die", "das", "für", "von", "des", "the", "of", "für"]);
const sigTokens = (n: string) => n.toLowerCase().split(/[^\p{L}]+/u).filter((w) => w.length >= 3 && !STOP_NAME.has(w) && !isStopWord(w));
const compact = (t: string) => t.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");

/** Dateinamen, die auf einen Prüfungsplan hindeuten („Klausurplan“, „Prüfungstermine“, „Exam schedule“ …). */
export function isExamPlanName(fileName: string): boolean {
  return /(klausur|pr[üu]e?fung|exam|termin|schedule|stundenplan|semesterplan|pr[üu]fplan|\bplan\b)/i.test(fileName);
}

/** Abgleich von Modulname und Textstelle: Tokens, Wortteile (auch über Trennstriche) und Initialen („FEE“). */
function moduleMatcher(moduleName: string) {
  const tokens = sigTokens(moduleName);
  const words = moduleName.split(/[^\p{L}]+/u).filter((w) => w.length >= 2 && !STOP_NAME.has(w.toLowerCase()));
  const initials = words.length >= 2 ? words.map((w) => w[0]).join("").toUpperCase() : "";
  const need = Math.min(tokens.length, 2);
  return {
    has: tokens.length > 0,
    /** Anteil (0…1) des Modulnamens, der im Text vorkommt. */
    fraction(text: string): number {
      if (!tokens.length || !text) return 0;
      const lower = text.toLowerCase(), c = compact(text);
      if (initials.length >= 2 && new RegExp(`(?<![\\p{L}])${initials}(?![\\p{L}])`, "u").test(text)) return 1;
      const hits = tokens.filter((t) => lower.includes(t) || (t.length >= 5 && c.includes(compact(t)))).length;
      return Math.min(1, hits / need);
    },
  };
}

export interface CandidateOptions { /** Datei sieht wie ein Prüfungsplan aus (Name enthält „Klausur“, „Plan“ …): Zeilen müssen kein Schlüsselwort tragen, dafür muss der Modulname passen. */ planFile?: boolean }

export function candidates(lines: string[], moduleName: string, source: ExamDate["source"], ref = new Date(), opts: CandidateOptions = {}): ExamCandidate[] {
  const match = moduleMatcher(moduleName);
  const dated = lines.map((l) => findDates(l, ref));
  const dateIdx = dated.flatMap((d, i) => (d.length ? [i] : []));
  // Tabellenzeilen zerfallen in PDF-Text/OCR oft in Zellen (eine Zeile je Zelle): Nicht-Datums-Zeilen gehören
  // zum nächstgelegenen Datum (höchstens 3 Zeilen weit; bei Gleichstand zu beiden).
  const owned = new Map<number, number[]>(dateIdx.map((i) => [i, []]));
  lines.forEach((_, j) => {
    if (dated[j].length) return;
    let best = 4; let winners: number[] = [];
    for (const i of dateIdx) { const d = Math.abs(i - j); if (d < best) { best = d; winners = [i]; } else if (d === best && best < 4) winners.push(i); }
    if (best <= 3) for (const i of winners) owned.get(i)!.push(j);
  });
  const best = new Map<string, ExamCandidate>();
  for (const i of dateIdx) {
    const line = lines[i];
    const mine = owned.get(i)!.sort((a, b) => a - b);
    const nearIdx = mine.filter((j) => Math.abs(j - i) <= 2);
    const near = nearIdx.map((j) => lines[j]);
    const adjacent = nearIdx.filter((j) => Math.abs(j - i) <= 1).map((j) => lines[j]).join(" ");
    const nearText = near.join(" ");
    const blank = (t: string, ds: Found[]) => { let r = t; for (const x of [...ds].reverse()) r = r.slice(0, x.start) + " ".repeat(x.end - x.start) + r.slice(x.end); return r; };
    for (const f of dated[i]) {
      const ownKw = examKw(line), nearKw = !ownKw && examKw(nearText);
      let score = 0.2;
      if (ownKw) score += 0.35; else if (nearKw) score += 0.2; else if (opts.planFile) score += 0.3;
      if (deadlineKw(line) || deadlineKw(adjacent)) score -= 0.6;
      if (retakeKw(line) || retakeKw(adjacent)) score -= 0.15;
      const lineFrac = match.fraction(line), nearFrac = lineFrac > 0 ? 0 : match.fraction(nearText);
      score += lineFrac > 0 ? 0.45 * lineFrac : 0.35 * nearFrac;
      const moduleMatch = lineFrac > 0 || nearFrac > 0;
      if (opts.planFile && match.has && !moduleMatch) score -= 0.3; // Termin eines anderen Moduls im Plan
      const time = findTime(blank(line, dated[i])) ?? near.map((t) => findTime(blank(t, findDates(t, ref)))).find(Boolean) ?? null;
      if (time) score += 0.1;
      if (dated[i].length > 1 && !time) score -= 0.05;
      const days = (f.date.getTime() - ref.getTime()) / 86400000;
      if (days >= -1 && days <= 400) score += 0.1; else if (days < -180 || days > 730) score -= 0.3;
      const date = new Date(f.date);
      if (time) date.setHours(time.hour, time.minute, 0, 0);
      const exam: ExamDate = { date: date.toISOString(), hasTime: !!time, durationMinutes: time?.duration ?? findDuration(line) ?? near.map(findDuration).find((x) => x !== undefined), location: findLocation(line) ?? near.map(findLocation).find(Boolean), source };
      const cand: ExamCandidate = { exam, confidence: Math.min(1, Math.max(0, score)), context: line.trim().slice(0, 140), moduleMatch, examKeyword: ownKw || nearKw || !!opts.planFile, past: date.getTime() <= ref.getTime() - 86400000 };
      const key = `${date.getTime()}-${exam.hasTime}`;
      const prev = best.get(key);
      if (!prev || prev.confidence < cand.confidence) best.set(key, cand);
    }
  }
  return [...best.values()].sort((a, b) => b.confidence - a.confidence || a.exam.date.localeCompare(b.exam.date));
}

/** Bester Kandidat, der sicher genug ist, um ihn automatisch zu übernehmen (Pläne: Modulname muss passen). */
export function confidentCandidate(list: ExamCandidate[], opts: CandidateOptions = {}, threshold = 0.6): ExamCandidate | null {
  return list.find((c) => c.confidence >= threshold && c.examKeyword && !c.past && (!opts.planFile || c.moduleMatch)) ?? null;
}
