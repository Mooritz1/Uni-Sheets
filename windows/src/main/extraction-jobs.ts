import { buildDocument, type BuildInput } from "../core/analysis/analyzer";
import type { ExtractedDocument } from "../core/analysis/extracted";
import type { DocumentFileType, IndexedDocument } from "../core/types";
import { extract, type ExtractOptions } from "./extraction";

/**
 * Aufträge, die der Analyse-Prozess (`extraction-worker.ts`) ausführt. Dieselben Funktionen
 * laufen ohne Electron (Tests) direkt im aktuellen Prozess.
 */
export type ExtractionJob =
  | { op: "extract"; filePath: string; type: DocumentFileType; opts?: ExtractOptions }
  | { op: "analyzeFile"; filePath: string; type: DocumentFileType; build: Omit<BuildInput, "extracted"> };

export interface AnalyzedFile {
  document: IndexedDocument;
  /** Alle Textzeilen, für die Suche nach dem Klausurtermin. */
  lines: string[];
}

export type JobResult<J extends ExtractionJob> = J extends { op: "extract" } ? ExtractedDocument : AnalyzedFile;

export async function runJob(job: ExtractionJob): Promise<ExtractedDocument | AnalyzedFile> {
  if (job.op === "extract") return extract(job.filePath, job.type, job.opts);
  const ex = await extract(job.filePath, job.type);
  return {
    document: buildDocument({ ...job.build, extracted: ex }),
    lines: ex.pages.flatMap((p) => p.lines.map((l) => l.text)),
  };
}
