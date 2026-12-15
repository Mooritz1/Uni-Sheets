// Einschätzung installierter Modelle und Modell-Vergleich mit einer festen Probe-Unterlage.
// Spiegel: UniSheets/LocalAI/LocalAIBenchmark.swift (ModelAssessment, LocalAIBenchmark).
import type { AIBatch, AISection } from "./prompts";
import { parseNotes, parseOverview } from "./prompts";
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
];
export const benchmarkBatch = (vision: boolean): AIBatch => ({ sections: BENCHMARK_SECTIONS, imagePages: vision ? [2] : [] });

export interface BenchmarkScore { structure: number; facts: number; accuracy: number; image: number; speed: number; total: number }
export interface BenchmarkResult { model: string; score?: BenchmarkScore; ms?: number; loadMs?: number; tokensPerSecond?: number; vision: boolean; error?: string }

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
