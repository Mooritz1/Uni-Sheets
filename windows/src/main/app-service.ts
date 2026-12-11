import fs from "node:fs";
import path from "node:path";
import { randomUUID } from "node:crypto";
import { BubbleGraph, makeNode } from "../core/graph";
import { scanFolder } from "../core/scanner";
import { mergeScan } from "../core/sync";
import { detachFolder, rememberDetached, rootKey, type DetachedFolders } from "../core/detach";
import { candidates } from "../core/exam";
import { extract } from "./extraction-client";
import { collectionMarkdown, makeStudyGuide, studyGuideMarkdown } from "../core/studyguide";
import { LogBuffer, buildReport, issueURL } from "../core/bugreport";
import { emptyProgress } from "../core/srs";
import { handnoteKind, newID, nowISO, normalizeAnnotations, type Handnote, type ModuleAnnotations } from "../core/annotations";
import { mergeSettings, type AnalysisPhase, type AppSettings, type BubbleNode, type ExamDate, type ModulePlan, type StudyProgress } from "../core/types";
import type { Api, AppEvent, AppState, ExamCandidateDTO } from "../shared/api";
import { AnalysisService } from "./analysis-service";
import { JSONStore } from "./store";
import { FolderWatcher } from "./watcher";
import { addFilesToEvent, buildICS, createEventFolder, eventToIcs, renameEventFolder, undoMoves, type MoveRecord } from "./planner";

/** Systemnahe Dinge (Dialoge, Shell, Dateien speichern) – in Tests ersetzbar. */
export interface Platform {
  version: string; platform: string; osVersion: string; userName: string;
  pickFolder(title: string): Promise<string | null>;
  pickFile(title: string, filters?: { name: string; extensions: string[] }[], multi?: boolean): Promise<string[] | null>;
  saveFile(title: string, defaultName: string, content: string, filters?: { name: string; extensions: string[] }[]): Promise<boolean>;
  openPath(p: string): Promise<void>;
  reveal(p: string): Promise<void>;
  openExternal(url: string): Promise<void>;
  /** App beenden und neu starten (nach dem Zurücksetzen), ohne vorher zu speichern. */
  relaunch(): void;
  confirmReport(summary: string): Promise<"issue" | "file" | "no">;
  notify(title: string, message: string): void;
}

export class AppService implements Omit<Api, never> {
  graph: BubbleGraph;
  settings: AppSettings;
  phases: Record<string, AnalysisPhase> = {};
  scanning = new Set<string>();
  logs = new LogBuffer();
  analysis: AnalysisService;
  private watcher: FolderWatcher;
  private saveTimer: NodeJS.Timeout | null = null;
  private moves = new Map<string, MoveRecord[]>();
  private overall = { running: false, completed: 0, total: 0 };
  private pendingModules = new Set<string>();
  private pendingTimer: NodeJS.Timeout | null = null;
  private detached: DetachedFolders;
  private resetting = false;
  emit: (e: AppEvent) => void = () => {};

  constructor(public store: JSONStore, public platform: Platform) {
    this.settings = mergeSettings(store.read("settings.json"));
    this.graph = BubbleGraph.fromJSON(store.read("graph.json"));
    this.graph.adoptSoleLinkedRootIntoDocuments();
    this.detached = store.read<DetachedFolders>("Detached.json") ?? {};
    this.analysis = new AnalysisService(store, {
      resolveModule: (id) => { const d = this.dirOf(id); return d ? { dir: d, name: this.graph.get(id)!.title } : null; },
      emitPhase: (id, ph) => this.setPhase(id, ph),
      emitIndex: (id) => this.emit({ type: "index", moduleID: id }),
      log: (l, m) => this.logs.add(l, m),
      aiNotes: this.settings.aiNotesEnabled,
    });
    this.watcher = new FolderWatcher((root) => this.onFolderChanged(root));
    this.restartWatchers();
  }

  // ----- Hilfen -----
  dirOf(nodeID: string): string | null {
    const n = this.graph.get(nodeID);
    if (!n?.link) return null;
    return n.link.relativePath ? path.join(n.link.rootPath, ...n.link.relativePath.split("/")) : n.link.rootPath;
  }
  private saveSoon() {
    if (this.saveTimer) return;
    this.saveTimer = setTimeout(() => this.flush(), 600);
  }
  flush() {
    if (this.resetting) return;
    if (this.saveTimer) { clearTimeout(this.saveTimer); this.saveTimer = null; }
    this.store.write("graph.json", this.graph.toJSON());
    this.store.write("settings.json", this.settings);
  }
  private pushGraph() { this.emit({ type: "graph", graph: this.graph.toJSON() }); this.saveSoon(); }
  private setPhase(id: string, ph: AnalysisPhase | null) {
    if (ph) this.phases[id] = ph; else delete this.phases[id];
    if (this.overall.running) {
      const running = Object.values(this.phases);
      if (!running.length) { this.overall = { running: false, completed: this.overall.total, total: this.overall.total }; }
    }
    this.emit({ type: "phase", moduleID: id, phase: ph, overall: this.overall });
  }
  private restartWatchers() {
    const roots = this.settings.liveSyncEnabled ? this.graph.linkedRoots().filter((r) => this.graph.get(r.nodeID)?.autoSyncEnabled).map((r) => r.rootPath) : [];
    this.watcher.setRoots([...new Set(roots)]);
  }
  private onFolderChanged(root: string) {
    const nodes = Object.values(this.graph.nodes).filter((n) => n.autoSyncEnabled && n.link?.rootPath === root && n.link.relativePath === "");
    for (const n of nodes) void this.syncNode(n.id);
    // Betroffene Module neu analysieren (inkrementell)
    for (const m of Object.values(this.graph.nodes)) if (m.kind === "module" && m.link?.rootPath === root) this.queueModule(m.id);
  }
  private queueModule(id: string) {
    this.pendingModules.add(id);
    if (this.pendingTimer) clearTimeout(this.pendingTimer);
    this.pendingTimer = setTimeout(() => { for (const m of this.pendingModules) this.analysis.enqueue(m); this.pendingModules.clear(); }, 2000);
  }
  private alert(title: string, message: string) { this.emit({ type: "alert", title, message }); }
  private moduleNode(id: string): BubbleNode | undefined { const n = this.graph.get(id); return n?.kind === "module" ? n : undefined; }

  // ----- Api -----
  async getState(): Promise<AppState> {
    return { graph: this.graph.toJSON(), settings: this.settings, phases: this.phases, scanning: [...this.scanning], version: this.platform.version, platform: this.platform.platform, overall: this.overall };
  }

  async addBubble(parentID: string, title: string, kind: BubbleNode["kind"] = "folder") {
    if (!this.graph.get(parentID)) return null;
    const n = makeNode({ title: title.trim() || "Neue Bubble", kind });
    this.graph.insert(n, parentID);
    this.pushGraph();
    return n.id;
  }
  async renameBubble(id: string, title: string) { const t = title.trim(); if (!t || !this.graph.get(id)) return; this.graph.update(id, { title: t, isAutoGenerated: false }); this.pushGraph(); }
  async setBubbleKind(id: string, kind: BubbleNode["kind"]) {
    const n = this.graph.get(id);
    if (!n || ["root", "timer", "documents", "settings"].includes(n.kind) || ["root", "timer", "documents", "settings"].includes(kind)) return;
    this.graph.update(id, { kind });
    if (kind === "module") this.analysis.enqueue(id);
    this.pushGraph();
  }
  async removeBubble(id: string) {
    const removed = this.graph.remove(id);
    for (const r of removed) { this.analysis.deleteIndex(r); this.store.delete(`Plans/${r}.json`); this.store.delete(`Progress/${r}.json`); }
    this.restartWatchers();
    this.pushGraph();
  }
  async setCanvasPosition(id: string, pos: { x: number; y: number } | null) {
    if (id === "__looseFiles") { this.settings.canvasLooseFilesOffset = pos; this.emit({ type: "settings", settings: this.settings }); this.saveSoon(); return; }
    this.graph.update(id, { canvasPosition: pos }); this.saveSoon();
  }
  async setShowsOnCanvas(id: string, shows: boolean | null) { this.graph.update(id, { showsOnCanvas: shows }); this.pushGraph(); }

  async linkFolder(id: string, autoScan: boolean) {
    const n = this.graph.get(id);
    if (!n) return false;
    const dir = await this.platform.pickFolder("Ordner verknüpfen");
    if (!dir) return false;
    this.graph.update(id, { link: { rootPath: dir, relativePath: "", target: "folder" }, autoSyncEnabled: autoScan });
    if (n.kind === "documents") this.graph.update(id, { title: path.basename(dir) || dir });
    this.pushGraph();
    if (autoScan) await this.syncNode(id);
    this.restartWatchers();
    return true;
  }
  async linkFile(id: string) {
    const f = await this.platform.pickFile("Datei verknüpfen", [{ name: "Dokumente", extensions: ["pdf", "pptx", "docx", "png", "jpg", "jpeg"] }]);
    if (!f?.[0] || !this.graph.get(id)) return false;
    this.graph.update(id, { link: { rootPath: f[0], relativePath: "", target: "file" }, autoSyncEnabled: false });
    this.pushGraph();
    return true;
  }
  async addLinkedChild(parentID: string, kind: "folder" | "file") {
    if (!this.graph.get(parentID)) return null;
    if (kind === "folder") {
      const dir = await this.platform.pickFolder("Ordner für neue Bubble wählen");
      if (!dir) return null;
      const n = makeNode({ title: path.basename(dir), kind: "folder", link: { rootPath: dir, relativePath: "", target: "folder" }, autoSyncEnabled: true });
      this.graph.insert(n, parentID); this.pushGraph(); await this.syncNode(n.id); this.restartWatchers();
      return n.id;
    }
    const f = await this.platform.pickFile("Datei für neue Bubble wählen");
    if (!f?.[0]) return null;
    const n = makeNode({ title: path.basename(f[0]), kind: "file", link: { rootPath: f[0], relativePath: "", target: "file" } });
    this.graph.insert(n, parentID); this.pushGraph();
    return n.id;
  }
  async unlink(id: string) { this.graph.update(id, { link: null, autoSyncEnabled: false }); this.restartWatchers(); this.pushGraph(); }
  async detachFolder(id: string) {
    const res = detachFolder(this.graph, id);
    if (!res) return;
    // Analysen, Planung und Lernstand bleiben als Dateien liegen (je ID) und passen nach erneutem Verknüpfen wieder.
    for (const r of res.removed) delete this.phases[r];
    this.detached = rememberDetached(this.detached, res.remembered);
    this.store.write("Detached.json", this.detached);
    this.restartWatchers();
    this.pushGraph();
    this.flush();
    this.logs.add("info", `Uni-Ordner getrennt: ${res.removed.length} Bubbles entfernt, ${Object.values(res.remembered).reduce((s, m) => s + Object.keys(m).length, 0)} IDs gemerkt`);
  }
  async resetApp() {
    this.resetting = true;
    this.watcher.setRoots([]);
    if (this.saveTimer) { clearTimeout(this.saveTimer); this.saveTimer = null; }
    for (const entry of fs.readdirSync(this.store.root)) {
      try { fs.rmSync(path.join(this.store.root, entry), { recursive: true, force: true }); } catch (e: any) { this.logs.add("error", `Zurücksetzen: ${e?.message}`); }
    }
    this.platform.relaunch();
  }

  async syncNode(id: string) {
    const n = this.graph.get(id);
    if (!n?.link || n.link.target !== "folder" || this.scanning.has(id)) return;
    const dir = this.dirOf(id)!;
    if (!fs.existsSync(dir)) { this.alert("Ordner nicht gefunden", `„${n.title}“ ist nicht mehr erreichbar. Verknüpfung über Rechtsklick ändern.`); return; }
    this.scanning.add(id); this.emit({ type: "scanning", ids: [...this.scanning] });
    try {
      const scan = scanFolder(dir);
      const key = rootKey(n.link.rootPath);
      const reuse = this.detached[key] ?? {};
      const rep = mergeScan(scan, id, n.link.rootPath, n.link.relativePath, this.graph, reuse);
      const left = Object.fromEntries(Object.entries(reuse).filter(([, rid]) => !this.graph.get(rid)));
      if (Object.keys(left).length !== Object.keys(reuse).length) {
        if (Object.keys(left).length) this.detached[key] = left; else delete this.detached[key];
        this.store.write("Detached.json", this.detached);
      }
      for (const [mid, mode] of Object.entries(rep.modules)) this.analysis.enqueue(mid, { mode });
      // Wegen versteckter Einträge entfernte Bubbles: Analysen/Lernstand bleiben als Dateien liegen (wie beim Trennen).
      for (const r of rep.removed) delete this.phases[r];
      if (rep.added.length || rep.updated.length || rep.missing.length || rep.removed.length) this.pushGraph();
      this.logs.add("info", `Sync: +${rep.added.length} ~${rep.updated.length} -${rep.missing.length} x${rep.removed.length}`);
    } catch (e: any) {
      this.logs.add("error", `Sync fehlgeschlagen: ${e?.message ?? e}`);
      this.alert("Ordner konnte nicht gelesen werden", "Bitte Zugriffsrechte prüfen.");
    } finally { this.scanning.delete(id); this.emit({ type: "scanning", ids: [...this.scanning] }); }
  }
  async revealNode(id: string) { const d = this.dirOf(id); if (d) await this.platform.reveal(d); }

  async updateSettings(patch: Partial<AppSettings>) {
    this.settings = mergeSettings({ ...this.settings, ...patch, timer: { ...this.settings.timer, ...(patch.timer ?? {}) } });
    this.emit({ type: "settings", settings: this.settings });
    this.saveSoon();
    if ("liveSyncEnabled" in patch) this.restartWatchers();
    return this.settings;
  }

  async getIndex(moduleID: string) { this.analysis.prioritize(moduleID); return this.analysis.loadIndex(moduleID); }
  async analyze(moduleID: string, full: boolean) { if (this.moduleNode(moduleID)) this.analysis.enqueue(moduleID, { full }); }
  async analyzeEverything() {
    const mods = Object.values(this.graph.nodes).filter((n) => n.kind === "module" && n.link);
    this.overall = { running: true, completed: 0, total: mods.length };
    for (const m of mods) this.analysis.enqueue(m.id, { full: false });
  }
  async setMode(moduleID: string, mode: "structured" | "unstructured" | null) {
    const idx = this.analysis.loadIndex(moduleID);
    if (idx) { idx.modeIsUserDefined = mode !== null; if (mode) idx.mode = mode; this.analysis.saveIndex(idx); }
    this.analysis.enqueue(moduleID, { mode: mode ?? undefined });
  }
  async setExamDate(moduleID: string, exam: ExamDate | null) {
    const idx = this.analysis.loadIndex(moduleID);
    if (!idx) return;
    idx.examDate = exam;
    this.analysis.saveIndex(idx);
    this.emit({ type: "index", moduleID });
  }
  async examCandidatesFromFile(moduleID: string, p?: string): Promise<ExamCandidateDTO[] | null> {
    const file = p ?? (await this.platform.pickFile("Prüfungsplan wählen", [{ name: "PDF oder Bild", extensions: ["pdf", "png", "jpg", "jpeg", "tif", "tiff", "bmp", "webp", "docx", "pptx"] }]))?.[0];
    if (!file) return null;
    const ext = path.extname(file).slice(1).toLowerCase();
    const type = ext === "pdf" ? "pdf" : ext === "docx" ? "docx" : ext === "pptx" ? "pptx" : "image";
    try {
      const ex = await extract(file, type);
      const lines = ex.pages.flatMap((pg) => pg.lines.map((l) => l.text));
      return candidates(lines, this.graph.get(moduleID)?.title ?? "", type === "image" ? "extractedFromImage" : "extractedFromPDF").slice(0, 8);
    } catch (e: any) { this.logs.add("error", `Prüfungsplan nicht lesbar: ${e?.message ?? e}`); this.alert("Datei nicht lesbar", "Der Prüfungsplan konnte nicht gelesen werden."); return []; }
  }
  async exportExam(moduleID: string) {
    const idx = this.analysis.loadIndex(moduleID), n = this.graph.get(moduleID);
    if (!idx?.examDate || !n) return false;
    const e = idx.examDate;
    return this.platform.saveFile("Klausurtermin in Kalender exportieren", `Klausur ${n.title}.ics`, buildICS([{ uid: `exam-${moduleID}`, title: `Klausur ${n.title}`, date: new Date(e.date), hasTime: e.hasTime, durationMinutes: e.durationMinutes, location: e.location }]), [{ name: "Kalenderdatei", extensions: ["ics"] }]);
  }
  async fileURL(moduleID: string, rel: string) { return `unisheets-file://m/${encodeURIComponent(moduleID)}/${rel.split("/").map(encodeURIComponent).join("/")}`; }
  resolveFile(moduleID: string, rel: string): string | null {
    const dir = this.dirOf(moduleID);
    if (!dir) return null;
    const n = this.graph.get(moduleID);
    if (n?.link?.target === "file" && !rel) return fs.existsSync(dir) ? dir : null;
    const abs = path.resolve(dir, ...rel.split("/"));
    return abs.startsWith(path.resolve(dir) + path.sep) && fs.existsSync(abs) ? abs : null;
  }
  async openFile(moduleID: string, rel: string) { const f = this.resolveFile(moduleID, rel); if (f) await this.platform.openPath(f); }

  // ----- Eigene Ergänzungen im Viewer (Titel, Lesezeichen, Markierungen, Kommentare, Mitschriften) -----
  async getAnnotations(moduleID: string): Promise<ModuleAnnotations> {
    return normalizeAnnotations(this.store.read(`Annotations/${moduleID}.json`), moduleID);
  }
  async saveAnnotations(a: ModuleAnnotations) {
    if (!/^[\w-]+$/.test(a.moduleNodeID)) return;
    this.store.write(`Annotations/${a.moduleNodeID}.json`, a);
  }
  /** Mitschrift-Dateien (Fotos, Scans, PDF) in den App-Ordner kopieren. Ohne `paths` öffnet sich die Dateiauswahl. */
  async importHandnotes(moduleID: string, pageIndex: number | null, markID?: string, paths?: string[]): Promise<Handnote[]> {
    if (!/^[\w-]+$/.test(moduleID)) return [];
    const files = paths ?? (await this.platform.pickFile("Handschriftliche Mitschrift importieren", [{ name: "Fotos, Scans, PDF", extensions: ["png", "jpg", "jpeg", "heic", "tif", "tiff", "webp", "gif", "bmp", "pdf"] }], true)) ?? [];
    const out: Handnote[] = [];
    for (const f of files) {
      const kind = handnoteKind(f);
      if (!kind || !fs.existsSync(f)) continue;
      const id = newID();
      const fileName = `${id}${path.extname(f).toLowerCase()}`;
      fs.mkdirSync(this.store.file(`Handnotes/${moduleID}`), { recursive: true });
      fs.copyFileSync(f, this.store.file(`Handnotes/${moduleID}/${fileName}`));
      out.push({ id, title: path.basename(f, path.extname(f)), fileName, kind, pageIndex, markID, createdAt: nowISO() });
    }
    return out;
  }
  async deleteHandnoteFile(moduleID: string, fileName: string) {
    if (/^[\w-]+$/.test(moduleID) && /^[\w-]+\.\w+$/.test(fileName)) this.store.delete(`Handnotes/${moduleID}/${fileName}`);
  }
  async handnoteURL(moduleID: string, fileName: string) { return `unisheets-file://h/${encodeURIComponent(moduleID)}/${encodeURIComponent(fileName)}`; }
  resolveHandnote(moduleID: string, fileName: string): string | null {
    if (!/^[\w-]+$/.test(moduleID) || !/^[\w-]+\.\w+$/.test(fileName)) return null;
    const f = this.store.file(`Handnotes/${moduleID}/${fileName}`);
    return fs.existsSync(f) ? f : null;
  }

  async getStudyGuide(moduleID: string) {
    const idx = this.analysis.loadIndex(moduleID), n = this.graph.get(moduleID);
    return idx && n ? makeStudyGuide(idx, n.title) : null;
  }
  async exportGuide(moduleID: string, kind: "guide" | "collection") {
    const g = await this.getStudyGuide(moduleID);
    if (!g) return false;
    return this.platform.saveFile("Lernzettel exportieren", `${kind === "guide" ? "Lernzettel" : "Formeln und Inhalte"} ${g.moduleName}.md`, kind === "guide" ? studyGuideMarkdown(g) : collectionMarkdown(g), [{ name: "Markdown", extensions: ["md"] }]);
  }

  // ----- Planung -----
  async getPlan(moduleID: string): Promise<ModulePlan> {
    return this.store.read<ModulePlan>(`Plans/${moduleID}.json`) ?? { schemaVersion: 1, moduleNodeID: moduleID, notes: "", events: [] };
  }
  async savePlan(plan: ModulePlan) {
    if (!this.graph.get(plan.moduleNodeID)) return;
    const old = await this.getPlan(plan.moduleNodeID);
    const dir = this.dirOf(plan.moduleNodeID);
    // Titeländerung benennt den Ordner um.
    if (dir) for (const ev of plan.events) {
      const prev = old.events.find((e) => e.id === ev.id);
      if (prev && ev.folderName && prev.title !== ev.title) { try { ev.folderName = renameEventFolder(dir, ev.folderName, ev.title); } catch { /* Name belegt */ } }
    }
    this.store.write(`Plans/${plan.moduleNodeID}.json`, plan);
  }
  async ensureEventFolder(moduleID: string, eventID: string) {
    const dir = this.dirOf(moduleID);
    const plan = await this.getPlan(moduleID);
    const ev = plan.events.find((e) => e.id === eventID);
    if (!dir || !ev) return null;
    if (!ev.folderName) { ev.folderName = createEventFolder(dir, ev.title || "Termin"); await this.savePlan(plan); }
    return ev.folderName;
  }
  async addFilesToEvent(moduleID: string, eventID: string, paths?: string[]) {
    const dir = this.dirOf(moduleID);
    if (!dir) return null;
    const files = paths ?? (await this.platform.pickFile("Dateien dem Termin zuordnen", undefined, true)) ?? [];
    if (!files.length) return null;
    const folder = await this.ensureEventFolder(moduleID, eventID);
    if (!folder) return null;
    const records = addFilesToEvent(dir, folder, files);
    const token = randomUUID();
    this.moves.set(token, records);
    this.analysis.enqueue(moduleID);
    return { moved: records.length, undoToken: token };
  }
  async undoMove(token: string) {
    const r = this.moves.get(token);
    if (!r) return;
    undoMoves(r); this.moves.delete(token);
  }
  async openEventFolder(moduleID: string, eventID: string) {
    const dir = this.dirOf(moduleID), plan = await this.getPlan(moduleID);
    const ev = plan.events.find((e) => e.id === eventID);
    if (dir && ev?.folderName) await this.platform.openPath(path.join(dir, ev.folderName));
  }
  async exportEvent(moduleID: string, eventID: string) {
    const plan = await this.getPlan(moduleID), ev = plan.events.find((e) => e.id === eventID), n = this.graph.get(moduleID);
    const ics = ev && n ? eventToIcs(ev, n.title) : null;
    if (!ics) { this.alert("Kein Datum", "Für den Kalender-Export braucht der Termin ein Datum."); return false; }
    return this.platform.saveFile("Termin in Kalender exportieren", `${ev!.title}.ics`, buildICS([ics]), [{ name: "Kalenderdatei", extensions: ["ics"] }]);
  }

  async getProgress(moduleID: string): Promise<StudyProgress> { return this.store.read<StudyProgress>(`Progress/${moduleID}.json`) ?? emptyProgress(moduleID); }
  async saveProgress(p: StudyProgress) { this.store.write(`Progress/${p.moduleNodeID}.json`, p); }

  // ----- Fehlerberichte (nur nach Abfrage) -----
  async reportProblem(title: string, message: string, stack?: string) {
    this.logs.add("error", `${title}: ${message}`);
    if (!this.settings.askToReportErrors) return;
    const secrets = [this.platform.userName, ...this.graph.linkedRoots().map((r) => r.rootPath), ...Object.values(this.graph.nodes).map((n) => n.title).filter((t) => t.length >= 4)];
    const report = buildReport({ app: "Uni-Sheets (Windows)", version: this.platform.version, platform: this.platform.platform, osVersion: this.platform.osVersion, title, message, stack, logs: this.logs.all() }, secrets);
    const choice = await this.platform.confirmReport(report.title);
    if (choice === "issue") await this.platform.openExternal(issueURL(report));
    else if (choice === "file") await this.platform.saveFile("Fehlerbericht speichern", "Uni-Sheets-Fehlerbericht.md", `# ${report.title}\n\n${report.body}\n`, [{ name: "Markdown", extensions: ["md"] }]);
  }
  async openExternal(url: string) { if (/^https:\/\//.test(url)) await this.platform.openExternal(url); }
}
