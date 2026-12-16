import path from "node:path";
import type { ExtractedDocument } from "../core/analysis/extracted";
import type { DocumentFileType } from "../core/types";
import type { ExtractOptions } from "./extraction";
import type { ChatPassage } from "../core/localai";
import { runJob, type AISource, type AnalyzedFile, type ExtractionJob } from "./extraction-jobs";

/**
 * Schickt Extraktion und Datei-Analyse in einen eigenen Electron-`utilityProcess`
 * (`extraction-worker.js`). Ohne Electron (vitest) laufen die Aufträge direkt im Prozess.
 *
 * - Der Prozess startet beim ersten Auftrag und beendet sich nach `IDLE_MS` ohne Arbeit,
 *   damit pdf.js/tesseract ihren Speicher nicht dauerhaft belegen.
 * - Stürzt er ab, scheitern nur die offenen Aufträge; der nächste Auftrag startet ihn neu.
 * - Hängt ein Auftrag länger als `JOB_TIMEOUT_MS`, wird der Prozess beendet.
 */
const IDLE_MS = 60_000;
const JOB_TIMEOUT_MS = 15 * 60_000;

interface UtilityProcessLike {
  postMessage(message: unknown): void;
  on(event: "message", listener: (message: any) => void): this;
  on(event: "exit", listener: (code: number) => void): this;
  kill(): boolean;
}
interface Pending { resolve(v: any): void; reject(e: Error): void; timer: NodeJS.Timeout; owner: UtilityProcessLike }

let ocrDir: string | null = null;
let proc: UtilityProcessLike | null = null;
let nextID = 1;
const pending = new Map<number, Pending>();
let idleTimer: NodeJS.Timeout | null = null;

export function setWorkerOcrDir(dir: string) { ocrDir = dir; }

function electronUtilityProcess(): { fork(modulePath: string, args?: string[], options?: any): UtilityProcessLike } | null {
  if (!process.versions.electron || (process as { type?: string }).type !== "browser") return null;
  try { return require("electron").utilityProcess ?? null; } catch { return null; }
}

function failAll(owner: UtilityProcessLike, reason: string) {
  for (const [id, p] of pending) if (p.owner === owner) { clearTimeout(p.timer); p.reject(new Error(reason)); pending.delete(id); }
}

function spawn(): UtilityProcessLike | null {
  const up = electronUtilityProcess();
  if (!up) return null;
  const child = up.fork(path.join(__dirname, "extraction-worker.js"), [], {
    serviceName: "Uni-Sheets Analyse",
    env: { ...process.env, ...(ocrDir ? { UNISHEETS_OCR_DIR: ocrDir } : {}) },
  });
  child.on("message", (m: { id: number; ok: boolean; result?: unknown; error?: string }) => {
    const p = pending.get(m.id);
    if (!p) return;
    pending.delete(m.id);
    clearTimeout(p.timer);
    if (m.ok) p.resolve(m.result); else p.reject(new Error(m.error ?? "Analyse fehlgeschlagen"));
    scheduleIdle();
  });
  child.on("exit", (code: number) => {
    if (proc === child) proc = null;
    failAll(child, `Analyse-Prozess beendet (Code ${code})`);
  });
  return child;
}

function scheduleIdle() {
  if (idleTimer) clearTimeout(idleTimer);
  idleTimer = null;
  if (pending.size || !proc) return;
  idleTimer = setTimeout(() => { if (!pending.size) void shutdownExtraction(); }, IDLE_MS);
  idleTimer.unref?.();
}

function send<T>(job: ExtractionJob): Promise<T> {
  proc ??= spawn();
  if (!proc) return runJob(job) as Promise<T>;
  if (idleTimer) { clearTimeout(idleTimer); idleTimer = null; }
  const child = proc;
  const id = nextID++;
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => {
      // Hängender Auftrag: Prozess beenden. Das exit-Ereignis lässt alle offenen Aufträge scheitern.
      if (proc === child) proc = null;
      child.kill();
    }, JOB_TIMEOUT_MS);
    pending.set(id, { resolve, reject, timer, owner: child });
    child.postMessage({ id, job });
  });
}

/** Wie `extract` aus `extraction.ts`, aber außerhalb des Hauptprozesses. */
export function extract(filePath: string, type: DocumentFileType, opts?: ExtractOptions): Promise<ExtractedDocument> {
  return send<ExtractedDocument>({ op: "extract", filePath, type, opts });
}

/** Extraktion plus `buildDocument` in einem Schritt; zurück kommt nur das kleine Ergebnis. */
export function analyzeFile(job: Omit<Extract<ExtractionJob, { op: "analyzeFile" }>, "op">): Promise<AnalyzedFile> {
  return send<AnalyzedFile>({ op: "analyzeFile", ...job });
}

/** Abschnittstexte und Seitenbilder für die lokale KI (läuft im Analyse-Prozess). */
export function aiSource(job: Omit<Extract<ExtractionJob, { op: "aiSource" }>, "op">): Promise<AISource> {
  return send<AISource>({ op: "aiSource", ...job });
}

/** Seitentexte für den Modul-Chat nachholen (ohne Texterkennung). */
export function chatPages(filePath: string, type: DocumentFileType): Promise<ChatPassage[]> {
  return send<ChatPassage[]>({ op: "chatPages", filePath, type });
}

export async function shutdownExtraction() {
  if (idleTimer) { clearTimeout(idleTimer); idleTimer = null; }
  const child = proc;
  proc = null;
  if (!child) return;
  if ([...pending.values()].some((p) => p.owner === child)) { child.kill(); return; }
  try { child.postMessage({ shutdown: true }); } catch { /* bereits beendet */ }
  // Falls der Prozess nicht von selbst endet.
  setTimeout(() => { try { child.kill(); } catch { /* ignore */ } }, 3000).unref?.();
}
