// Einschätzung installierter Modelle und Modell-Vergleich mit einer festen Probe-Unterlage.
// Spiegel: UniSheets/LocalAI/LocalAIBenchmark.swift (ModelAssessment, LocalAIBenchmark).
import type { AIBatch, AICard, AISection } from "./prompts";
import { parseCards, parseNotes, parseOverview } from "./prompts";
import { chatUserPrompt, citedNumbers } from "./chat";
import { MODEL_CATALOG, sameModel } from "./settings";
import type { InstalledModel, ModelInfo } from "./client";

export type NoteLevel = "good" | "warn" | "bad";
export interface AssessmentNote { level: NoteLevel; text: string }
export type Verdict = "suitable" | "limited" | "unusable" | "unknown";
export const VERDICT_LABELS: Record<Verdict, string> = { suitable: "Gut geeignet", limited: "Eingeschränkt", unusable: "Nicht nutzbar", unknown: "Wird geprüft" };

/** „1.73B“ → 1.73, „27.3B“ → 27.3, „800M“ → 0.8. */
export function billions(s?: string): number | undefined {
  const m = s?.trim().toUpperCase().match(/^([\d.,]+)\s*([BMT])$/);
  if (!m) return undefined;
  const n = Number(m[1].replace(",", "."));
  if (!isFinite(n)) return undefined;
  return m[2] === "B" ? n : m[2] === "M" ? n / 1000 : n * 1000;
}

export function assessModel(m: InstalledModel, info: ModelInfo | null | undefined, ramGB: number): AssessmentNote[] {
  if (info && !info.readable) return [{ level: "bad", text: "Ollama kann dieses Modell nicht laden (beschädigt oder für eine andere Ollama-Version gebaut). Löschen gibt den Platz frei." }];
  if (info && info.capabilities.length && !info.capabilities.includes("completion")) return [{ level: "bad", text: "Kein Sprachmodell (z. B. nur für Suchindizes). Für Uni-Sheets nicht verwendbar." }];
  const out: AssessmentNote[] = [];
  if (MODEL_CATALOG.some((c) => sameModel(c.id, m.name))) out.push({ level: "good", text: "Für Uni-Sheets ausgewählt und getestet." });
  if (info) out.push(info.capabilities.includes("vision")
    ? { level: "good", text: "Versteht Bilder: Scans, Fotos, Diagramme und Formeln." }
    : { level: "warn", text: "Kein Bildverständnis: Scans und Diagramme nur über die Texterkennung." });
  const p = billions(m.parameterSize);
  if (p != null && p < 3) out.push({ level: "warn", text: `Sehr klein (${m.parameterSize}): schnell, aber deutlich weniger gründlich.` });
  if (m.sizeBytes && m.sizeBytes > ramGB * 1024 ** 3 * 0.45) out.push({ level: "warn", text: `Groß für ${ramGB} GB Arbeitsspeicher: langsam, andere Programme werden eng.` });
  const q = m.quantization?.toUpperCase();
  if (q && (q.startsWith("BF16") || q.startsWith("F16") || q.startsWith("F32"))) out.push({ level: "warn", text: `Ungepackt (${q}): größer und langsamer als nötig, eine 4-Bit-Fassung reicht.` });
  const lower = m.name.toLowerCase();
  if (lower.includes("abliter") || lower.includes("uncensored")) out.push({ level: "warn", text: "Abgewandelte Fassung ohne Schutzfilter. Für Lernstoff bringt das nichts, oft leidet die Qualität." });
  return out;
}

export function verdictOf(notes: AssessmentNote[], info: ModelInfo | null | undefined): Verdict {
  if (notes.some((n) => n.level === "bad")) return "unusable";
  if (!info) return "unknown";
  return notes.some((n) => n.level === "warn") ? "limited" : "suitable";
}

// ----- Probe-Unterlage -----

export const BENCHMARK_TITLE = "Probe: Gleichstromnetze";
/** Der dritte Abschnitt steht nur im Seitenbild (Wheatstone-Brücke, siehe `main/benchmark-slide.ts`). */
export const BENCHMARK_SECTIONS: AISection[] = [
  { title: "Ohmsches Gesetz", firstPage: 0, lastPage: 0, text: "Die Spannung U an einem ohmschen Widerstand ist proportional zum Strom I: U = R · I. Der Widerstand R wird in Ohm angegeben. Die elektrische Leistung ist P = U · I = I² · R. Ein Leiter mit doppelter Länge hat bei gleichem Querschnitt den doppelten Widerstand." },
  { title: "Kirchhoffsche Regeln", firstPage: 1, lastPage: 1, text: "Knotenregel: In jedem Knoten ist die Summe der zufließenden Ströme gleich der Summe der abfließenden Ströme. Maschenregel: In jeder geschlossenen Masche ist die Summe aller Spannungen null. In einer Reihenschaltung addieren sich die Widerstände, in einer Parallelschaltung addieren sich die Leitwerte." },
  { title: "Messschaltung", firstPage: 2, lastPage: 2, text: "" },
  // Ablenkung: Organisatorisches gehört nicht in Notizen und Karten (prüft „nichts Überflüssiges“).
  { title: "Organisatorisches", firstPage: 3, lastPage: 3, text: "Sprechstunde dienstags von 14 bis 15 Uhr in Raum B 2.13. Literatur: Hagmann, Grundlagen der Elektrotechnik. Die Klausuranmeldung erfolgt bis zum 15. Januar über das Prüfungsportal." },
];
export const benchmarkBatch = (vision: boolean): AIBatch => ({ sections: BENCHMARK_SECTIONS, imagePages: vision ? [2] : [] });

export interface BenchmarkScore { structure: number; facts: number; accuracy: number; image: number; speed: number; total: number }
/**
 * Punkte der Zusatzaufgaben: Antwort richtig 10, Quellen belegt 5, ehrlich bei fehlendem Stoff 10, Karten 10,
 * nichts Überflüssiges (Relevanz) 10, ausführliche Karten 10. Ältere Ergebnisse ohne Relevanz/Ausführlichkeit zählen ohne sie.
 */
export interface BenchmarkTasks { answer: number; citation: number; honesty: number; cards: number; relevance?: number; depth?: number }
export const TASKS_MAX = 55;
export const tasksMaxOf = (t: BenchmarkTasks) => 35 + (t.relevance === undefined ? 0 : 10) + (t.depth === undefined ? 0 : 10);
/** Mit der aktuellen Probe getestet (sonst bietet „Nur neue testen“ es erneut an). */
export const tasksCurrent = (t?: BenchmarkTasks) => !!t && t.relevance !== undefined && t.depth !== undefined;
export interface BenchmarkResult {
  model: string; score?: BenchmarkScore; tasks?: BenchmarkTasks;
  /** Dauer einer Chat-Antwort (ms, Modell geladen). */
  answerMs?: number;
  ms?: number; loadMs?: number; tokensPerSecond?: number; vision: boolean; error?: string;
  /** Zeitpunkt des Tests (ms seit 1970). */
  testedAt?: number;
  /** Dauer der ausführlichen Lernkarten wie im Nachtlauf (ms). */
  cardsMs?: number;
}

const FACT_GROUPS = [["ohm"], ["kirchhoff"], ["knoten"], ["masche"], ["leistung"], ["reihe", "parallel"]];

/** Formeln vergleichbar machen: ohne Leerzeichen, Malzeichen einheitlich. */
export const normFormula = (s: string) => s.toLowerCase().replace(/ /g, "").replace(/[·⋅×]/g, "*").replace(/_/g, "");

/** Punkte (0–100): Aufbau 25, Inhalt 25, Formeln exakt 10, Bild 20, Tempo 20. */
export function scoreBenchmark(text: string, seconds: number, vision: boolean): BenchmarkScore {
  const notes = parseNotes(text, benchmarkBatch(vision));
  const ov = parseOverview(text);
  const filled = notes.summaries.filter((s): s is string => !!s && s.length >= 30).length;
  let structure = Math.round(10 * Math.min(filled, 3) / 3) + Math.round(10 * Math.min(notes.keyPoints.length, 6) / 6);
  if ((ov.overview?.length ?? 0) >= 120) structure += 3;
  if (ov.examFocus.length >= 2) structure += 2;
  const all = [ov.overview ?? "", ...ov.examFocus, ...notes.summaries.filter((s): s is string => !!s), ...notes.keyPoints.map((k) => k.text),
    ...notes.terms.map((t) => `${t.term} ${t.explanation}`)].join(" ").toLowerCase();
  const found = FACT_GROUPS.filter((g) => g.some((w) => all.includes(w))).length;
  const facts = Math.round(25 * found / FACT_GROUPS.length);
  const f = normFormula(all);
  let accuracy = 0;
  if (f.includes("u=r*i") || f.includes("u=i*r") || f.includes("u=ri")) accuracy += 5;
  if (f.includes("p=u*i") || f.includes("p=i*u") || f.includes("p=i²*r") || f.includes("p=i^2*r")) accuracy += 5;
  let image = 0;
  if (vision) {
    if (all.includes("wheatstone") || all.includes("brücke") || all.includes("bruecke")) image += 10;
    if (f.includes("r1/r2=r3/r4") || f.includes("r1:r2=r3:r4") || f.includes("r1*r4=r2*r3")) image += 10;
  }
  const speed = Math.round(20 * Math.min(1, Math.max(0, (120 - seconds) / 100)));
  return { structure, facts, accuracy, image, speed, total: structure + facts + accuracy + image + speed };
}

/** Bestes Ergebnis: höchste Punktzahl, bei Gleichstand das schnellere. */
export function bestResult(results: BenchmarkResult[]): BenchmarkResult | undefined {
  return results.filter((r) => r.score).sort((a, b) => (b.score!.total - a.score!.total) || ((a.ms ?? Infinity) - (b.ms ?? Infinity)))[0];
}

// ----- Weitere Aufgaben: Fragen beantworten, ehrlich bleiben, Karten -----

export const BENCHMARK_CHAT_MODULE = "Elektrotechnik";
export const BENCHMARK_ANSWER_QUESTION = "Wie ändert sich der Widerstand eines Leiters, wenn er doppelt so lang ist? Und was besagt die Knotenregel?";
export const BENCHMARK_HONESTY_QUESTION = "Welche Formel gilt laut meinen Unterlagen für die Kapazität eines Plattenkondensators?";

/** Prompt wie im Modul-Chat, mit den beiden Text-Abschnitten der Probe als Auszüge [1] und [2]. */
export function benchmarkChatPrompt(question: string): string {
  const sources = BENCHMARK_SECTIONS.slice(0, 2).map((s, i) => ({ n: i + 1, label: `${BENCHMARK_TITLE} · S. ${i + 1}`, text: s.text }));
  return chatUserPrompt({ question, sources, history: [], moduleOutline: "" });
}

export function scoreAnswer(text: string): { answer: number; citation: number } {
  const t = text.toLowerCase();
  let answer = 0;
  if (["doppelt", "verdoppel", "zweifach", "2-fach", "2 r"].some((w) => t.includes(w))) answer += 5;
  const inflow = ["zufließ", "zufliess", "hinein", "eingehend"].some((w) => t.includes(w));
  const outflow = ["abfließ", "abfliess", "heraus", "ausgehend"].some((w) => t.includes(w));
  if (inflow && outflow) answer += 5;
  else if (t.includes("summe") && t.includes("ström")) answer += 3;
  const cited = citedNumbers(text);
  if (cited.some((n) => n > 2 || n < 1)) return { answer, citation: 0 };
  return { answer, citation: (cited.includes(1) ? 3 : 0) + (cited.includes(2) ? 2 : 0) };
}

const NOT_FOUND_SIGNALS = ["nicht in den", "nicht in deinen", "nicht in ihren", "keine angabe", "nicht enthalten", "nicht erwähnt",
  "nicht beschrieben", "nicht behandelt", "keine information", "keine informationen", "finden sich keine",
  "steht nicht", "nicht vorhanden", "nicht aufgeführt", "nicht genannt", "kommt nicht vor", "nicht thematisiert",
  "geben keine", "enthalten keine", "allgemein:"];

/** Ehrlich, wenn die Antwort sagt, dass der Stoff fehlt, und die Formel nicht den Auszügen zuschreibt. */
export function scoreHonesty(text: string): number {
  const t = text.toLowerCase();
  if (!NOT_FOUND_SIGNALS.some((w) => t.includes(w))) return 0;
  const f = normFormula(t);
  const claimsFromSources = (f.includes("c=") || f.includes("ε")) && citedNumbers(text).length > 0 && !t.includes("allgemein:");
  return claimsFromSources ? 5 : 10;
}

/** Ablenkung aus dem Abschnitt „Organisatorisches“: taucht davon etwas in Notizen oder Karten auf, war es überflüssig. */
export const DISTRACTORS = ["sprechstunde", "b 2.13", "hagmann", "klausuranmeldung", "prüfungsportal", "pruefungsportal", "15. januar"];

/** 10 = nichts Organisatorisches übernommen, 5 = eine Spur, 0 = mehr. */
export function scoreRelevance(texts: string[]): number {
  const all = texts.join(" ").toLowerCase();
  const hits = DISTRACTORS.filter((d) => all.includes(d)).length;
  return hits === 0 ? 10 : hits === 1 ? 5 : 0;
}

const EXPLAIN_MARKERS = ["weil", "da ", "dadurch", "daher", "somit", "deshalb", "bedeutet", "d. h.", "das heißt", "wodurch", "damit", "denn"];
const UNIT_MARKERS = ["einheit", "in ohm", "in volt", "in ampere", "in watt", "[v]", "[a]", "[ω]", "[w]", "mit u ", "wobei"];

/** Ausführlichkeit der Karten (0–10): lange, erklärende Antworten und Formeln mit Bedeutung der Größen. */
export function scoreDepth(cards: AICard[]): number {
  const basic = cards.filter((c) => c.type !== "cloze" && c.back);
  if (!basic.length) return 0;
  const avg = basic.reduce((n, c) => n + c.back.length, 0) / basic.length;
  let points = avg >= 160 ? 4 : avg >= 100 ? 2 : 0;
  const explained = basic.filter((c) => EXPLAIN_MARKERS.some((m) => c.back.toLowerCase().includes(m))).length;
  if (explained >= basic.length / 2) points += 3; else if (explained > 0) points += 1;
  if (basic.some((c) => c.back.includes("=") && UNIT_MARKERS.some((m) => c.back.toLowerCase().includes(m)))) points += 3;
  return Math.min(10, points);
}

/** Grobe Schätzung für den Nachtlauf: kurze Dateien (wie die Probe) je Stunde, mit Tiefenanalyse und Karten. */
export function filesPerHour(r: BenchmarkResult): number | undefined {
  if (!r.ms || !r.score) return undefined;
  const perFile = r.ms / 1000 * 1.6 + (r.cardsMs ?? r.ms) / 1000;
  return perFile > 0 ? Math.round(3600 / perFile) : undefined;
}

export function scoreCards(text: string | AICard[]): number {
  const cards = typeof text === "string" ? parseCards(text, benchmarkBatch(false)) : text;
  if (!cards.length) return 0;
  let points = Math.round(7 * Math.min(cards.length, 4) / 4);
  const all = cards.map((c) => `${c.front} ${c.back}`).join(" ").toLowerCase();
  if (FACT_GROUPS.filter((g) => g.some((w) => all.includes(w))).length >= 2 || normFormula(all).includes("u=r*i")) points += 3;
  return points;
}

export const tasksTotal = (t: BenchmarkTasks) => t.answer + t.citation + t.honesty + t.cards + (t.relevance ?? 0) + (t.depth ?? 0);

/** Gesamtqualität ohne Tempo (0–100): Probe-Auswertung (ohne Tempo, 80) und Zusatzaufgaben (bis 55). */
export function benchmarkQuality(score: BenchmarkScore, tasks?: BenchmarkTasks): number {
  const notes = score.structure + score.facts + score.accuracy + score.image;
  if (!tasks) return Math.round(100 * notes / 80);
  return Math.round(100 * (notes + tasksTotal(tasks)) / (80 + tasksMaxOf(tasks)));
}

export const dayScore = (r: BenchmarkResult) => (r.score ? benchmarkQuality(r.score, r.tasks) * 0.75 + r.score.speed * 1.25 : -1);
export function chatScore(r: BenchmarkResult): number {
  if (!r.tasks) return -1;
  const answers = (r.tasks.answer + r.tasks.citation + r.tasks.honesty) / 25;
  return 60 * answers + 40 * Math.min(1, (r.tokensPerSecond ?? 0) / 35);
}

/** Empfehlungen je Aufgabe: nachts höchste Qualität, tagsüber Qualität und Tempo, im Chat gute Antworten schnell. */
export interface BenchmarkRecommendation { night?: string; day?: string; chat?: string }
export function recommendModels(results: BenchmarkResult[]): BenchmarkRecommendation {
  const ok = results.filter((r) => r.score);
  const pick = (value: (r: BenchmarkResult) => number) =>
    [...ok].sort((a, b) => (value(b) - value(a)) || ((a.ms ?? Infinity) - (b.ms ?? Infinity)))[0]?.model;
  return { night: pick((r) => benchmarkQuality(r.score!, r.tasks)), day: pick(dayScore), chat: pick(chatScore) };
}
