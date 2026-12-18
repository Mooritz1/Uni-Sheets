import fs from "node:fs";
import path from "node:path";
import { randomUUID } from "node:crypto";
import { sha256File } from "./hash";
import { detectMode } from "../core/classifier";
import { detectFileType } from "../core/sniff";
import { makeGroups } from "../core/analysis/grouping";
import { type ExamCandidate, candidates, confidentCandidate, isExamPlanName } from "../core/exam";
import { INDEX_SCHEMA_VERSION, type AnalysisPhase, type DocumentFileType, type ExamDate, type IndexedDocument, type ModuleIndex, type ModuleMode, type ScannedItem } from "../core/types";
import { analyzeFile, extract } from "./extraction-client";
import { carryAI, withSourceHash, type ChatContextMove, type DocumentChatContext } from "../core/localai";
import { relocatedDocument, sameContent } from "../core/analysis/relocate";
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
      const type = detectFileType(abs, e.name);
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
      else { const t = detectFileType(path.join(dir, e.name), e.name); if (t) items.push({ name: e.name, relativePath: e.name, isDirectory: false, fileType: t, children: [] }); }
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
  /** Modul fertig analysiert (z. B. für die KI-Auswertung im Hintergrund). */
  onModuleDone?(moduleID: string): void;
  /** Seitentexte der neu gelesenen Dateien für den Modul-Chat speichern (Datenordner, nicht Modulordner). */
  saveChatContexts?(moduleID: string, contexts: Record<string, DocumentChatContext>, keep: Set<string>, moves: ChatContextMove[]): void;
  /** Dateien im Modul umbenannt/verschoben (alt → neu): Ergänzungen, Lernstand und Kartenquellen ziehen mit um. */
  renamePaths?(moduleID: string, renames: Record<string, string>): void;
}

export class AnalysisService {
  private queue: string[] = [];
  private running = false;
  private forceFull = new Set<string>();
  private modeHints = new Map<string, ModuleMode>();
  constructor(private store: JSONStore, private host: AnalysisHost) {}

  loadIndex(moduleID: string): ModuleIndex | null {
    const idx = this.store.read<ModuleIndex>(`Indexes/${moduleID}.json`);
    // Vom Mac geschriebene Indizes lassen leere Werte weg („undefined. Vorlesungen“).
    if (idx) idx.groups = idx.groups.map((g) => ({ ...g, number: g.number ?? null }));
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
  /** Läuft gerade eine Analyse oder wartet eine? */
  isBusy() { return this.running || this.queue.length > 0; }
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
        this.host.onModuleDone?.(id);
      }
    } finally { this.running = false; }
  }

  private planCache = new Map<string, string[]>();

  /**
   * Prüfungspläne liegen meist nicht im Modulordner, sondern daneben im Semesterordner (PDF, Screenshot, Foto).
   * Gesucht wird nur in den zwei Ordnern oberhalb des Moduls, nicht rekursiv: Dateien mit Prüfungsplan-Namen
   * und Bilder. Bereits gelesene (unveränderte) Dateien werden nicht erneut gelesen.
   */
  private async scanPlanFiles(mod: { dir: string; name: string }, prevScan: ModuleIndex["examScan"]): Promise<{ best: ExamCandidate | null; scanned: NonNullable<ModuleIndex["examScan"]> }> {
    const scanned = [...(prevScan ?? [])];
    let best: ExamCandidate | null = null;
    const dirs: string[] = [];
    for (let d = path.dirname(mod.dir), n = 0; n < 2 && d !== path.dirname(d); d = path.dirname(d), n++) dirs.push(d);
    for (const dir of dirs) {
      let entries: fs.Dirent[] = [];
      try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { continue; }
      const files: { abs: string; type: DocumentFileType; size: number; mtime: number }[] = [];
      for (const e of entries) {
        if (!e.isFile() || e.name.startsWith(".") || e.name.startsWith("~$")) continue;
        const type = detectFileType(path.join(dir, e.name), e.name);
        if (!type || !(type === "image" || isExamPlanName(e.name))) continue;
        const abs = path.join(dir, e.name);
        try { const st = fs.statSync(abs); if (st.size <= 40_000_000) files.push({ abs, type, size: st.size, mtime: Math.floor(st.mtimeMs) }); } catch { /* ignore */ }
      }
      for (const f of files.sort((a, b) => b.mtime - a.mtime).slice(0, 6)) {
        if (scanned.some((s) => s.path === f.abs && s.size === f.size && s.modifiedAt === f.mtime)) continue;
        const key = `${f.abs}|${f.size}|${f.mtime}`;
        try {
          let lines = this.planCache.get(key);
          if (!lines) {
            const ex = await extract(f.abs, f.type);
            lines = ex.pages.flatMap((pg) => pg.lines.map((l) => l.text));
            if (this.planCache.size >= 4) this.planCache.delete(this.planCache.keys().next().value!);
            this.planCache.set(key, lines);
          }
          const c = confidentCandidate(candidates(lines, mod.name, f.type === "image" ? "extractedFromImage" : "extractedFromPDF", new Date(), { planFile: true }), { planFile: true });
          if (c && (!best || c.confidence > best.confidence)) best = c;
        } catch (e: any) { this.host.log("warn", `Prüfungsplan nicht lesbar: ${e?.message ?? e}`); }
        const i = scanned.findIndex((s) => s.path === f.abs);
        const entry = { path: f.abs, size: f.size, modifiedAt: f.mtime };
        if (i >= 0) scanned[i] = entry; else scanned.push(entry);
      }
    }
    return { best, scanned: scanned.slice(-24) };
  }

  private async analyzeModule(moduleID: string) {
    const mod = this.host.resolveModule(moduleID);
    if (!mod || !fs.existsSync(mod.dir)) throw new Error("Modulordner nicht gefunden");
    let prev = this.loadIndex(moduleID);
    if (prev && prev.schemaVersion !== INDEX_SCHEMA_VERSION) prev = { ...prev, documents: [], groups: prev.groups };
    // „Modul neu analysieren“: alles neu lesen, KI-Felder von Dateien mit gleichem Inhalt aber behalten.
    const force = this.forceFull.delete(moduleID);
    const files = listDocuments(mod.dir);
    const mode: ModuleMode = prev?.modeIsUserDefined ? prev.mode : this.modeHints.get(moduleID) ?? detectMode(scanForMode(mod.dir));
    const byPath = new Map((prev?.documents ?? []).map((d) => [d.relativePath, d]));
    // Größe + Änderungsdatum sind die schnelle Vorprüfung; bei Abweichung entscheidet der Inhalts-Hash.
    const unchanged = (f: { rel: string; size: number; mtime: number }) => { const d = byPath.get(f.rel); return !force && !!d && d.fingerprint.size === f.size && d.fingerprint.modifiedAt === f.mtime; };
    const pending = files.filter((f) => !unchanged(f));
    const hashes = new Map<string, string | null>();
    // Auch unveränderte Dateien älterer Indizes: Hash einmalig nachrechnen (nur Hash, kein Neulesen des Inhalts).
    for (const f of files) if (!unchanged(f) || !byPath.get(f.rel)?.contentHash) hashes.set(f.rel, await sha256File(f.abs));
    // Gleicher Inhalt? Zuerst am selben Pfad; sonst unter den Einträgen, deren Pfad fehlt oder jetzt anderen Inhalt hat
    // (Datei umbenannt oder verschoben): Dokument-ID, Notizen und KI-Felder ziehen mit um.
    const previous = new Map<string, IndexedDocument>();
    for (const f of pending) { const d = byPath.get(f.rel); if (d && sameContent(d, hashes.get(f.rel), { size: f.size, modifiedAt: f.mtime })) previous.set(f.rel, d); }
    const currentPaths = new Set(files.map((f) => f.rel)), pendingPaths = new Set(pending.map((f) => f.rel));
    const homeless = (prev?.documents ?? []).filter((d) => d.contentHash && (!currentPaths.has(d.relativePath) || (pendingPaths.has(d.relativePath) && !previous.has(d.relativePath))));
    const movedIDs = new Set<string>();
    for (const f of pending) {
      const hash = hashes.get(f.rel);
      const i = previous.has(f.rel) || !hash ? -1 : homeless.findIndex((d) => d.contentHash === hash);
      if (i >= 0) { const [d] = homeless.splice(i, 1); previous.set(f.rel, d); movedIDs.add(d.id); }
    }
    const moves: ChatContextMove[] = [];
    const documents: IndexedDocument[] = [];
    const examLines: { lines: string[]; source: ExamDate["source"]; planFile: boolean }[] = [];
    const chatContexts: Record<string, DocumentChatContext> = {};
    let done = 0;
    for (const f of files) {
      this.host.emitPhase(moduleID, { state: "running", completed: done, total: files.length, currentFile: f.rel.split("/").pop() });
      const hash = hashes.get(f.rel) ?? undefined;
      const fingerprint = { size: f.size, modifiedAt: f.mtime };
      if (unchanged(f)) { const d = byPath.get(f.rel)!; documents.push(hash ? withSourceHash({ ...d, contentHash: hash }) : d); done++; continue; }
      const old = previous.get(f.rel);
      if (old && (old.relativePath !== f.rel || old.fingerprint.size !== f.size || old.fingerprint.modifiedAt !== f.mtime)) moves.push({ from: old.relativePath, to: f.rel, ...fingerprint });
      // Gleicher Inhalt: nicht neu lesen, alles behalten. Dateien mit Lesefehler bekommen einen neuen Versuch.
      if (old && !force && old.notes && !old.failed) {
        documents.push(withSourceHash(relocatedDocument(old, { relativePath: f.rel, fingerprint, contentHash: hash ?? old.contentHash, moduleName: mod.name })));
        done++; continue;
      }
      const atPath = byPath.get(f.rel);
      const documentID = old?.id ?? (atPath && !movedIDs.has(atPath.id) ? atPath.id : undefined);
      try {
        // Läuft im Analyse-Prozess (utilityProcess), damit der Hauptprozess frei bleibt.
        const r = await analyzeFile({ filePath: f.abs, type: f.type, build: { fileName: path.basename(f.rel), relativePath: f.rel, fileType: f.type, fingerprint, documentID, moduleName: mod.name } });
        const fresh: IndexedDocument = { ...r.document, ...(hash ? { contentHash: hash } : {}) };
        documents.push(old ? carryAI(old, fresh) : fresh);
        chatContexts[f.rel] = { size: f.size, modifiedAt: f.mtime, passages: r.chatPages ?? [], complete: true };
        examLines.push({ lines: r.lines, source: f.type === "image" ? "extractedFromImage" : "extractedFromPDF", planFile: isExamPlanName(path.basename(f.rel)) });
      } catch (e: any) {
        // Fehlerhafte Dateien erscheinen ohne Themen (kein Endlos-Retry).
        this.host.log("warn", `Datei nicht lesbar (${f.type}): ${e?.message ?? e}`);
        documents.push({ id: documentID ?? randomUUID(), relativePath: f.rel, fileType: f.type, fingerprint, ...(hash ? { contentHash: hash } : {}), pageCount: 0,
          title: path.basename(f.rel).replace(/\.[^.]+$/, ""), usedOCR: false, keywords: [], topics: [], analyzedAt: new Date().toISOString(), kind: "other", failed: String(e?.message ?? e) });
      }
      done++;
    }
    let exam = prev?.examDate ?? null;
    let examScan = prev?.examScan;
    if (!exam) {
      let best: ExamCandidate | null = null;
      const consider = (c: ExamCandidate | null) => { if (c && (!best || c.confidence > best.confidence)) best = c; };
      for (const e of examLines) consider(confidentCandidate(candidates(e.lines, mod.name, e.source, new Date(), { planFile: e.planFile }), { planFile: e.planFile }));
      if (!best) { const r = await this.scanPlanFiles(mod, examScan); examScan = r.scanned; consider(r.best); }
      if (best) exam = (best as ExamCandidate).exam;
    }
    const idx: ModuleIndex = { schemaVersion: INDEX_SCHEMA_VERSION, moduleNodeID: moduleID, mode, modeIsUserDefined: prev?.modeIsUserDefined ?? false,
      documents, groups: [], examDate: exam, lastAnalyzedAt: new Date().toISOString(), ...(examScan ? { examScan } : {}) };
    idx.groups = makeGroups(documents, mode, prev?.groups ?? []);
    const renames = Object.fromEntries(moves.filter((m) => m.from !== m.to).map((m) => [m.from, m.to]));
    if (Object.keys(renames).length) this.host.renamePaths?.(moduleID, renames);
    this.saveIndex(idx);
    this.host.saveChatContexts?.(moduleID, chatContexts, new Set(documents.map((d) => d.relativePath)), moves);
    this.host.emitIndex(moduleID);
  }
}
