import fs from "node:fs";
import path from "node:path";
import { randomUUID } from "node:crypto";
import { detectMode, fileTypeFor } from "../core/classifier";
import { buildDocument } from "../core/analysis/analyzer";
import { makeGroups } from "../core/analysis/grouping";
import { candidates } from "../core/exam";
import type { ExtractedDocument } from "../core/analysis/extracted";
import { INDEX_SCHEMA_VERSION, type AnalysisPhase, type DocumentFileType, type ExamDate, type IndexedDocument, type ModuleIndex, type ModuleMode, type ScannedItem } from "../core/types";
import { extract } from "./extraction";
import type { JSONStore } from "./store";

const IGNORED = new Set([".git", "node_modules", "__MACOSX", "$RECYCLE.BIN", "System Volume Information"]);

export function listDocuments(dir: string): { rel: string; abs: string; type: DocumentFileType; size: number; mtime: number }[] {
  const out: { rel: string; abs: string; type: DocumentFileType; size: number; mtime: number }[] = [];
  const walk = (d: string, rel: string, depth: number) => {
    let entries: fs.Dirent[] = [];
    try { entries = fs.readdirSync(d, { withFileTypes: true }); } catch { return; }
    for (const e of entries) {
      if (e.name.startsWith(".") || e.name.startsWith("~$") || IGNORED.has(e.name)) continue;
      const abs = path.join(d, e.name), r = rel ? `${rel}/${e.name}` : e.name;
      if (e.isDirectory()) { if (depth < 8) walk(abs, r, depth + 1); continue; }
      const type = fileTypeFor(e.name);
      if (!type) continue;
      try { const st = fs.statSync(abs); out.push({ rel: r, abs, type, size: st.size, mtime: Math.floor(st.mtimeMs) }); } catch { /* ignore */ }
    }
  };
  walk(dir, "", 0);
  return out.sort((a, b) => a.rel.localeCompare(b.rel, "de", { numeric: true }));
}

function scanForMode(dir: string): ScannedItem[] {
  const items: ScannedItem[] = [];
  try {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      if (e.name.startsWith(".")) continue;
      if (e.isDirectory()) items.push({ name: e.name, relativePath: e.name, isDirectory: true, fileType: null, children: [] });
      else { const t = fileTypeFor(e.name); if (t) items.push({ name: e.name, relativePath: e.name, isDirectory: false, fileType: t, children: [] }); }
    }
  } catch { /* ignore */ }
  return items;
}

export interface AnalysisHost {
  resolveModule(moduleID: string): { dir: string; name: string } | null;
  emitPhase(moduleID: string, phase: AnalysisPhase | null): void;
  emitIndex(moduleID: string): void;
  log(level: "info" | "warn" | "error", msg: string): void;
  aiNotes: boolean;
}

export class AnalysisService {
  private queue: string[] = [];
  private running = false;
  private forceFull = new Set<string>();
  private modeHints = new Map<string, ModuleMode>();
  constructor(private store: JSONStore, private host: AnalysisHost) {}

  loadIndex(moduleID: string): ModuleIndex | null {
    const idx = this.store.read<ModuleIndex>(`Indexes/${moduleID}.json`);
    return idx;
  }
  saveIndex(idx: ModuleIndex) { this.store.write(`Indexes/${idx.moduleNodeID}.json`, idx); }
  deleteIndex(moduleID: string) { this.store.delete(`Indexes/${moduleID}.json`); }

  enqueue(moduleID: string, opts: { full?: boolean; mode?: ModuleMode } = {}) {
    if (opts.full) this.forceFull.add(moduleID);
    if (opts.mode) this.modeHints.set(moduleID, opts.mode);
    if (!this.queue.includes(moduleID)) { this.queue.push(moduleID); this.host.emitPhase(moduleID, { state: "queued" }); }
    void this.drain();
  }
  /** Geöffnetes Modul zuerst. */
  prioritize(moduleID: string) { const i = this.queue.indexOf(moduleID); if (i > 0) { this.queue.splice(i, 1); this.queue.unshift(moduleID); } }

  private async drain() {
    if (this.running) return;
    this.running = true;
    try {
      while (this.queue.length) {
        const id = this.queue.shift()!;
        try { await this.analyzeModule(id); }
        catch (e: any) { this.host.log("error", `Analyse fehlgeschlagen: ${e?.message ?? e}`); this.host.emitPhase(id, { state: "failed", message: String(e?.message ?? e) }); continue; }
        this.host.emitPhase(id, null);
      }
    } finally { this.running = false; }
  }

  private async analyzeModule(moduleID: string) {
    const mod = this.host.resolveModule(moduleID);
    if (!mod || !fs.existsSync(mod.dir)) throw new Error("Modulordner nicht gefunden");
    let prev = this.loadIndex(moduleID);
    if (prev && (prev.schemaVersion !== INDEX_SCHEMA_VERSION || this.forceFull.has(moduleID))) prev = prev ? { ...prev, documents: [], groups: prev.groups } : null;
    this.forceFull.delete(moduleID);
    const files = listDocuments(mod.dir);
    const mode: ModuleMode = prev?.modeIsUserDefined ? prev.mode : this.modeHints.get(moduleID) ?? detectMode(scanForMode(mod.dir));
    const byPath = new Map((prev?.documents ?? []).map((d) => [d.relativePath, d]));
    const documents: IndexedDocument[] = [];
    const examLines: { lines: string[]; source: ExamDate["source"] }[] = [];
    let done = 0;
    for (const f of files) {
      this.host.emitPhase(moduleID, { state: "running", completed: done, total: files.length, currentFile: f.rel.split("/").pop() });
      const old = byPath.get(f.rel);
      if (old && !old.failed && old.fingerprint.size === f.size && old.fingerprint.modifiedAt === f.mtime) { documents.push(old); done++; continue; }
      let ex: ExtractedDocument | null = null;
      try {
        ex = await extract(f.abs, f.type);
        documents.push(buildDocument({ extracted: ex, fileName: path.basename(f.rel), relativePath: f.rel, fileType: f.type, fingerprint: { size: f.size, modifiedAt: f.mtime }, documentID: old?.id, moduleName: mod.name }));
        examLines.push({ lines: ex.pages.flatMap((p) => p.lines.map((l) => l.text)), source: f.type === "image" ? "extractedFromImage" : "extractedFromPDF" });
      } catch (e: any) {
        // Fehlerhafte Dateien erscheinen ohne Themen (kein Endlos-Retry).
        this.host.log("warn", `Datei nicht lesbar (${f.type}): ${e?.message ?? e}`);
        documents.push({ id: old?.id ?? randomUUID(), relativePath: f.rel, fileType: f.type, fingerprint: { size: f.size, modifiedAt: f.mtime }, pageCount: 0,
          title: path.basename(f.rel).replace(/\.[^.]+$/, ""), usedOCR: false, keywords: [], topics: [], analyzedAt: new Date().toISOString(), kind: "other", failed: String(e?.message ?? e) });
      }
      done++;
    }
    let exam = prev?.examDate ?? null;
    if (!exam) {
      let best: { exam: ExamDate; confidence: number } | null = null;
      for (const e of examLines) for (const c of candidates(e.lines, mod.name, e.source).slice(0, 3)) if (!best || c.confidence > best.confidence) best = c;
      if (best && best.confidence >= 0.6) exam = best.exam;
    }
    const idx: ModuleIndex = { schemaVersion: INDEX_SCHEMA_VERSION, moduleNodeID: moduleID, mode, modeIsUserDefined: prev?.modeIsUserDefined ?? false,
      documents, groups: [], examDate: exam, lastAnalyzedAt: new Date().toISOString() };
    idx.groups = makeGroups(documents, mode, prev?.groups ?? []);
    this.saveIndex(idx);
    this.host.emitIndex(moduleID);
  }
}
