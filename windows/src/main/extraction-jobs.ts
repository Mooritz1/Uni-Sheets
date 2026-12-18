import { buildDocument, type BuildInput } from "../core/analysis/analyzer";
import type { ExtractedDocument } from "../core/analysis/extracted";
import type { DocumentFileType, IndexedDocument } from "../core/types";
import { extract, renderForAI, type ExtractOptions } from "./extraction";
import { plainText } from "../core/analysis/extracted";
import { budgetFor, buildChatPassages, fillSections, planBatches, presetTuning, type AIBatch, type AITuning, type ChatPassage, type SectionSpec } from "../core/localai";

/**
 * Aufträge, die der Analyse-Prozess (`extraction-worker.ts`) ausführt. Dieselben Funktionen
 * laufen ohne Electron (Tests) direkt im aktuellen Prozess.
 */
export type ExtractionJob =
  | { op: "extract"; filePath: string; type: DocumentFileType; opts?: ExtractOptions }
  | { op: "analyzeFile"; filePath: string; type: DocumentFileType; build: Omit<BuildInput, "extracted"> }
  | { op: "aiSource"; filePath: string; type: DocumentFileType; sections: SectionSpec[]; vision: boolean; tuning?: AITuning }
  /** Seitentexte für den Modul-Chat nachholen (ohne Texterkennung, schnell). */
  | { op: "chatPages"; filePath: string; type: DocumentFileType };

/** Vorbereitete Aufrufe für die lokale KI: Abschnittstexte und (optional) Seitenbilder als Base64-JPEG. */
export interface AISource { batches: AIBatch[]; images: Record<number, string>; pageCount: number; ocrText: string }

export interface AnalyzedFile {
  document: IndexedDocument;
  /** Alle Textzeilen, für die Suche nach dem Klausurtermin. */
  lines: string[];
  /** Seitentexte für den Modul-Chat (gekürzt). */
  chatPages: ChatPassage[];
}

export type JobResult<J extends ExtractionJob> = J extends { op: "extract" } ? ExtractedDocument : J extends { op: "aiSource" } ? AISource : J extends { op: "chatPages" } ? ChatPassage[] : AnalyzedFile;

export async function runJob(job: ExtractionJob): Promise<ExtractedDocument | AnalyzedFile | AISource | ChatPassage[]> {
  if (job.op === "extract") return extract(job.filePath, job.type, job.opts);
  if (job.op === "aiSource") return aiSource(job);
  if (job.op === "chatPages") {
    const ex = await extract(job.filePath, job.type, { ocr: false });
    return buildChatPassages(ex.pages.map((p) => ({ index: p.index, text: plainText(p) })));
  }
  const ex = await extract(job.filePath, job.type);
  return {
    document: buildDocument({ ...job.build, extracted: ex }),
    lines: ex.pages.flatMap((p) => p.lines.map((l) => l.text)),
    chatPages: buildChatPassages(ex.pages.map((p) => ({ index: p.index, text: plainText(p) }))),
  };
}

/**
 * Text je Abschnitt und Seitenbilder für die lokale KI. Mit Bildverständnis wird ohne OCR gelesen
 * (gescannte und textarme Seiten gehen als Bild an das Modell, das ist genauer und schneller).
 */
async function aiSource(job: Extract<ExtractionJob, { op: "aiSource" }>): Promise<AISource> {
  const ex = await extract(job.filePath, job.type, { ocr: !job.vision });
  const texts = ex.pages.map(plainText);
  const pages = ex.pages.map((p, i) => ({ index: p.index, chars: texts[i].length, ocr: p.usedOCR || (job.type === "image"), imageArea: p.graphics?.imageArea, paths: p.graphics?.paths }));
  const tuning = job.tuning ?? presetTuning("balanced");
  const batches = planBatches(fillSections(job.sections, texts, budgetFor(tuning).charsPerSection), pages, { vision: job.vision, budget: budgetFor(tuning) });
  const images: Record<number, string> = {};
  if (job.vision) {
    const wanted = [...new Set(batches.flatMap((b) => b.imagePages))].sort((a, b) => a - b);
    for (const r of await renderForAI(job.filePath, job.type, wanted, tuning.imageMaxSide)) images[r.page] = r.data;
  }
  return { batches, images, pageCount: ex.pages.length, ocrText: texts.join("\n").slice(0, 4000) };
}
