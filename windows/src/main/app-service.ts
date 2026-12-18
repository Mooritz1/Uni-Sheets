import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { randomUUID } from "node:crypto";
import { BubbleGraph, makeNode } from "../core/graph";
import { scanFolder } from "../core/scanner";
import { readApkg } from "./apkg";
import { applyExtensionVisibility, mergeScan, syncOptions } from "../core/sync";
import { detachFolder, rememberDetached, rootKey, type DetachedFolders } from "../core/detach";
import { candidates } from "../core/exam";
import { extract } from "./extraction-client";
import { collectionMarkdown, makeStudyGuide, renameProgressPaths, studyGuideMarkdown } from "../core/studyguide";
import { LogBuffer, buildReport, issueURL } from "../core/bugreport";
import { TRANSFER_EXTENSION, TransferError, buildTransfer, decodeTransfer, encodeTransfer, transferPlan, transferProgress, transferSettings, transferToNodes } from "../core/transfer";
import { emptyProgress } from "../core/srs";
import { markNotified, normalizeStore, pendingReminders, renameCardPaths, type FlashStore } from "../core/cards";
import { INDEX_SCHEMA_VERSION } from "../core/types";
import { parseOutline, sanitizeFolderName, uniqueName, type PlanKind } from "../core/structure";
import { applyAnnotations, handnoteKind, newID, nowISO, normalizeAnnotations, renameAnnotationPaths, type Handnote, type ModuleAnnotations } from "../core/annotations";
import { mergeSettings, type ChildSortMode, type AnalysisPhase, type AppSettings, type BubbleNode, type ExamDate, type ModuleIndex, type ModulePlan, type StudyProgress } from "../core/types";
import type { Api, AppEvent, AppState, ExamCandidateDTO } from "../shared/api";
import { AnalysisService } from "./analysis-service";
import { AIService } from "./ai-service";
import { parseModuleSummary } from "../core/module-summary";
import { KnowledgeStore } from "./knowledge-store";
import { ChatService, type ChatFocus } from "./chat-service";
import { NIGHT_BEGIN_MARKER, allowsRefinement, beginMinutes, checkNightModel, isActive, isConfigured, isLoopbackURL, lastNightRun, modelFor, nextStart, nightLaunchDecision, offerable, sameModel, scheduleTransition, windowEnd, LocalAIClient, LocalAIError, type LocalAISettings, type ModelInfo, type NightWakeStatus, type RunningApp, type ClosedApp } from "../core/localai";
import { NightWake } from "./night-wake";
import { FileReliefStore, MemoryReliefRunner, WindowsReliefSystem, ollamaReliefModels, type ReliefSystem } from "./memory-relief";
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
  saveBinary(title: string, defaultName: string, data: Buffer, filters?: { name: string; extensions: string[] }[]): Promise<boolean>;
  /** Frage mit Schaltflächen; liefert den Index der gewählten Schaltfläche (letzte = Abbrechen). */
  confirm(title: string, message: string, detail: string, buttons: string[]): Promise<number>;
  /** App beenden und neu starten (nach dem Zurücksetzen), ohne vorher zu speichern. */
  relaunch(): void;
  confirmReport(summary: string): Promise<"issue" | "file" | "no">;
  notify(title: string, message: string): void;
  /** Rechner wach halten (geplanter KI-Durchlauf) bzw. wieder freigeben. */
  keepAwake?(on: boolean): void;
  /** Systembenachrichtigung (nicht blockierend). */
  desktopNotification(title: string, body: string): void;
  /** Sekunden seit der letzten Eingabe (Nachtlauf: Speicher nur freimachen, wenn der Nutzer nichts bedient). */
  idleSeconds?(): number;
  /** Ersatz für den Windows-Zugriff auf Programme (Tests). */
  reliefSystem?: ReliefSystem;
  /** Läuft der Rechner gerade im Akkubetrieb? */
  onBattery?(): boolean;
  /** App beenden (nach einem Nachtlauf, für den sie eigens gestartet wurde). */
  quit?(): void;
  /** Ersatz für Aufgabenplanung und Energieoptionen (Tests). */
  nightWake?: NightWake;
}

export class AppService implements Omit<Api, never> {
  graph: BubbleGraph;
  settings: AppSettings;
  phases: Record<string, AnalysisPhase> = {};
  scanning = new Set<string>();
  logs = new LogBuffer();
  analysis: AnalysisService;
  ai: AIService;
  chat: ChatService;
  private currentModuleID: string | null = null;
  private watcher: FolderWatcher;
  private saveTimer: NodeJS.Timeout | null = null;
  private moves = new Map<string, MoveRecord[]>();
  private overall = { running: false, completed: 0, total: 0 };
  private pendingModules = new Set<string>();
  private pendingTimer: NodeJS.Timeout | null = null;
  private detached: DetachedFolders;
  private resetting = false;
  private scheduleTimer: NodeJS.Timeout | null = null;
  /** Beginn des Zeitraums, für den der geplante Durchlauf schon gestartet wurde (ms) bzw. null. */
  private scheduledWindow: number | null = null;
  private awake = false;
  /** Speicher freimachen vor und Apps zurückholen nach dem Nachtlauf (nur mit eingeschalteter Option aktiv). */
  relief: MemoryReliefRunner;
  private reliefStore: FileReliefStore;
  private runStarted = false;
  private redoThisRun = false;
  private preparing = false;
  private idleTicks = 0;
  /** Wecken, Deckel, Ollama-Start und Protokoll des Nachtlaufs. */
  nightWake: NightWake;
  private nightFinished = false;
  /** Neue Anläufe nach einem Fehler, der den Lauf angehalten hat (Ollama abgestürzt, Speicher inzwischen knapp). */
  private nightRetries = 0;
  /** Von der Aufgabenplanung geweckt: bis zum Ende des Laufs wach halten. */
  private nightHold = false;
  /** Nur für den Nachtlauf gestartet: danach beenden. Öffnet der Nutzer das Fenster, bleibt die App offen. */
  quitWhenDone = false;
  emit: (e: AppEvent) => void = () => {};

  constructor(public store: JSONStore, public platform: Platform) {
    this.settings = mergeSettings(store.read("settings.json"));
    this.graph = BubbleGraph.fromJSON(store.read("graph.json"));
    this.graph.adoptSoleLinkedRootIntoDocuments();
    syncOptions.hideExtensions = this.settings.hideFileExtensions !== false;
    applyExtensionVisibility(this.graph, syncOptions.hideExtensions);
    this.detached = store.read<DetachedFolders>("Detached.json") ?? {};
    this.analysis = new AnalysisService(store, {
      resolveModule: (id) => { const d = this.dirOf(id); return d ? { dir: d, name: this.graph.get(id)!.title } : null; },
      emitPhase: (id, ph) => this.setPhase(id, ph),
      emitIndex: (id) => this.emit({ type: "index", moduleID: id }),
      log: (l, m) => this.logs.add(l, m),
      aiNotes: this.settings.aiNotesEnabled,
      onModuleDone: (id) => { this.ai.schedule(id); this.chat.scheduleContexts([id]); },
      saveChatContexts: (id, contexts, keep, moves) => { void this.chat.saveContexts(id, contexts, keep, moves); },
      renamePaths: (id, renames) => this.renamePaths(id, renames),
    });
    const knowledge = this.knowledge = new KnowledgeStore(store.root, () => this.graph.nodes);
    this.chat = new ChatService(store, {
      knowledge,
      annotations: (id) => normalizeAnnotations(this.store.read(`Annotations/${id}.json`), id),
      settings: () => this.settings.localAI,
      resolveModule: (id) => { const d = this.dirOf(id); return d ? { dir: d, name: this.graph.get(id)?.title ?? "" } : null; },
      loadIndex: (id) => this.analysis.loadIndex(id),
      emit: (moduleID, file, st) => this.emit({ type: "aiChat", moduleID, file, ...st }),
      log: (l, m) => this.logs.add(l, m),
      analysisBusy: () => this.analysis.isBusy(),
      currentModule: () => this.currentModuleID,
    });
    this.ai = new AIService({
      settings: () => this.settings.localAI,
      resolveModule: (id) => { const d = this.dirOf(id); return d ? { dir: d, name: this.graph.get(id)?.title ?? "" } : null; },
      loadIndex: (id) => this.analysis.loadIndex(id),
      saveIndex: (idx) => this.analysis.saveIndex(idx),
      emitIndex: (id) => this.emit({ type: "index", moduleID: id }),
      emitActivity: (activity) => this.emit({ type: "ai", activity }),
      analysisBusy: () => this.analysis.isBusy(),
      currentModule: () => this.currentModuleID,
      log: (l, m) => this.logs.add(l, m),
      knowledge,
      annotations: (id) => normalizeAnnotations(this.store.read(`Annotations/${id}.json`), id),
      saveBenchmark: (results) => this.store.write("Cache/model-benchmark.json", results),
      loadBenchmark: () => this.store.read("Cache/model-benchmark.json"),
    });
    this.nightWake = platform.nightWake ?? new NightWake(store.root);
    // Wurde die App im Nachtlauf hart beendet, gilt noch die geänderte Deckel-Einstellung.
    void this.nightWake.releaseLid().catch(() => {});
    this.reliefStore = new FileReliefStore(store.root);
    this.relief = new MemoryReliefRunner(
      platform.reliefSystem ?? new WindowsReliefSystem(() => platform.idleSeconds?.() ?? 0),
      ollamaReliefModels(() => new LocalAIClient(this.settings.localAI)),
      this.reliefStore,
    );
    // Wurde die App im Nachtlauf beendet, sind eventuell Apps noch zu: außerhalb des Zeitraums zurückholen.
    setTimeout(() => { if (this.relief.closed.length && this.scheduledWindow === null) void this.relief.restore(this.settings.localAI, "Nach Neustart von Uni-Sheets"); }, 12_000).unref?.();
    // Bereits analysierte Module beim Start nachträglich auswerten (nur wenn die KI eingerichtet ist).
    // Dazu: jedes Modul bekommt seinen Chat-Kontext (Dateien, die vor dieser Version analysiert wurden, werden nachgeholt).
    setTimeout(() => { this.ai.scheduleAll(this.linkedModuleIDs()); this.chat.scheduleContexts(this.linkedModuleIDs()); }, 8000).unref?.();
    // Geplanter Durchlauf: alle 30 Sekunden prüfen, ob ein Zeitraum beginnt oder endet.
    this.scheduleTimer = setInterval(() => this.scheduleTick(), 30_000);
    this.scheduleTimer.unref?.();
    setTimeout(() => this.scheduleTick(), 9000).unref?.();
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
    this.emit({ type: "phase", moduleID: id, phase: ph, overall: { ...this.overall, memoryMB: Math.round(process.memoryUsage().rss / 1048576) } });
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
    return { graph: this.graph.toJSON(), settings: this.settings, phases: this.phases, scanning: [...this.scanning], version: this.platform.version, platform: this.platform.platform, overall: this.overall, ai: this.ai.activity };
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
    if (!n || ["root", "timer", "documents", "settings", "flashcards"].includes(n.kind) || ["root", "timer", "documents", "settings", "flashcards"].includes(kind)) return;
    this.graph.update(id, { kind });
    if (kind === "module") this.analysis.enqueue(id);
    this.pushGraph();
  }
  async removeBubble(id: string) {
    const removed = this.graph.remove(id);
    for (const r of removed) { this.analysis.deleteIndex(r); this.store.delete(`Plans/${r}.json`); this.store.delete(`Progress/${r}.json`); this.chat.forget(r); }
    this.restartWatchers();
    this.pushGraph();
  }
  async hideBubble(id: string) { this.graph.setHidden(id, true); this.pushGraph(); }
  async showOnlyBubble(id: string) { const ids = this.graph.showOnly(id); this.pushGraph(); return ids; }
  async restoreBubble(id: string) { this.graph.setHidden(id, false); this.pushGraph(); }
  async setSortMode(id: string, mode: ChildSortMode) { const n = this.graph.get(id); if (!n) return; n.sortMode = mode; this.pushGraph(); }
  async reorderBubble(id: string, targetID: string, after: boolean) { this.graph.reorder(id, targetID, after); this.pushGraph(); }
  async moveBubble(id: string, newParentID: string) {
    if (!this.graph.canDropInto(id, newParentID)) return false;
    this.graph.move(id, newParentID);
        this.pushGraph();
    return true;
  }
  async setBubbleTag(id: string, tag: string | undefined) {
    const n = this.graph.get(id);
    if (!n) return;
    if (tag === undefined) delete n.tag; else n.tag = tag.trim();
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
  // ----- Struktur von null: echte Ordner anlegen, Dateien einspielen -----
  private nodeByLink(rootPath: string, rel: string): BubbleNode | undefined {
    return Object.values(this.graph.nodes).find((x) => x.link && x.link.rootPath === rootPath && x.link.relativePath === rel && x.kind !== "documents");
  }
  /** Neuer, echter Ordner im verknüpften Ordner von `parentID` (+ Bubble). Gibt die Bubble-ID zurück. */
  async createFolder(parentID: string, name: string, kind: PlanKind): Promise<string | null> {
    const r = await this.createStructure(parentID, kind === "folder" ? name : `${name} (${kind === "module" ? "Modul" : "Semester"})`);
    return r?.firstID ?? null;
  }
  /** Entwurf (eingerückte Liste) in echte Ordner + Bubbles verwandeln. Vorhandene Ordner bleiben unberührt. */
  async createStructure(parentID: string, text: string): Promise<{ created: number; existing: number; skipped: number; firstID: string | null } | null> {
    const parent = this.graph.get(parentID), dir = this.dirOf(parentID);
    if (!parent?.link || parent.link.target !== "folder" || !dir || !fs.existsSync(dir)) {
      this.alert("Kein Ordner verknüpft", "Neue Ordner lassen sich nur in einer Bubble anlegen, die mit einem Ordner verknüpft ist (Rechtsklick › „Mit Ordner verknüpfen …“)."); return null;
    }
    const { nodes, skipped } = parseOutline(text);
    let created = 0, existing = 0;
    for (const n of nodes) {
      const abs = path.join(dir, ...n.path);
      if (fs.existsSync(abs)) { existing++; continue; }
      try { fs.mkdirSync(abs, { recursive: true }); created++; } catch (e: any) { this.logs.add("error", `Ordner nicht angelegt: ${e?.message ?? e}`); }
    }
    if (parent.autoSyncEnabled === false) this.graph.update(parentID, { autoSyncEnabled: true });
    await this.syncNode(parentID);
    // Ausdrücklich gewählte Arten setzen und die Reihenfolge des Entwurfs übernehmen.
    const base = parent.link.relativePath;
    const idOf = (n: { path: string[] }) => this.nodeByLink(parent.link!.rootPath, [base, ...n.path].filter(Boolean).join("/"))?.id;
    nodes.forEach((n) => {
      const id = idOf(n); if (!id) return;
      const cur = this.graph.get(id)!;
      if (n.explicit && cur.kind !== n.explicit && ["folder", "semester", "module"].includes(cur.kind)) { this.graph.update(id, { kind: n.explicit }); if (n.explicit === "module") this.analysis.enqueue(id); }
    });
    const groups = new Map<string, string[]>();
    for (const n of nodes) { const id = idOf(n); if (id) { const key = n.path.slice(0, -1).join("/"); groups.set(key, [...(groups.get(key) ?? []), id]); } }
    for (const [key, ids] of groups) {
      if (ids.length < 2) continue;
      const pid = key ? idOf({ path: key.split("/") }) : parentID;
      if (pid) this.graph.update(pid, { sortMode: "manual" });
      for (let i = 1; i < ids.length; i++) this.graph.reorder(ids[i], ids[i - 1], true);
    }
    this.pushGraph(); this.restartWatchers();
    return { created, existing, skipped, firstID: nodes[0] ? idOf(nodes[0]) ?? null : null };
  }
  /** Dateien in den Ordner einer Bubble kopieren (Originale bleiben, nichts wird überschrieben). Ohne `paths` öffnet sich die Dateiauswahl. */
  async importFiles(nodeID: string, paths?: string[]): Promise<number> {
    const n = this.graph.get(nodeID), dir = this.dirOf(nodeID);
    if (!n?.link || n.link.target !== "folder" || !dir || !fs.existsSync(dir)) { this.alert("Kein Ordner verknüpft", "Dateien lassen sich nur in eine Bubble einspielen, die mit einem Ordner verknüpft ist."); return 0; }
    const files = paths ?? (await this.platform.pickFile("Dateien in diesen Ordner einspielen", [{ name: "Dokumente", extensions: ["pdf", "pptx", "docx", "png", "jpg", "jpeg", "heic", "tif", "tiff"] }], true)) ?? [];
    let copied = 0;
    for (const f of files) {
      try {
        if (!fs.statSync(f).isFile()) continue;
        const name = uniqueName(sanitizeFolderName(path.basename(f)) || path.basename(f), (c) => fs.existsSync(path.join(dir, c)));
        fs.copyFileSync(f, path.join(dir, name)); copied++;
      } catch (e: any) { this.logs.add("error", `Datei nicht kopiert: ${e?.message ?? e}`); }
    }
    if (copied) { await this.syncNode(nodeID); if (n.kind === "module") this.analysis.enqueue(nodeID); }
    return copied;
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
    this.ai.stop();
    this.watcher.setRoots([]);
    if (this.saveTimer) { clearTimeout(this.saveTimer); this.saveTimer = null; }
    for (const entry of fs.readdirSync(this.store.root)) {
      try { fs.rmSync(path.join(this.store.root, entry), { recursive: true, force: true }); } catch (e: any) { this.logs.add("error", `Zurücksetzen: ${e?.message}`); }
    }
    this.platform.relaunch();
  }

  // ----- Übertragungsdatei (macOS <-> Windows) -----
  async exportTransfer(): Promise<boolean> {
    const indexes: Record<string, ModuleIndex | null> = {}, progress: Record<string, StudyProgress | null> = {}, plans: Record<string, ModulePlan | null> = {};
    for (const n of Object.values(this.graph.nodes)) {
      if (n.kind !== "module") continue;
      indexes[n.id] = this.analysis.loadIndex(n.id);
      progress[n.id] = this.store.read<StudyProgress>(`Progress/${n.id}.json`);
      plans[n.id] = this.store.read<ModulePlan>(`Plans/${n.id}.json`);
    }
    const file = buildTransfer({ graph: this.graph, settings: this.settings, indexes, progress, plans, platform: "Windows", appVersion: this.platform.version });
    const cards = normalizeStore(this.store.read("flashcards.json"));
    if (cards.decks.length) file.flashcards = { ...cards, notified: {}, log: cards.log.slice(-5000) };
    const ok = await this.platform.saveBinary("Uni-Sheets-Übertragungsdatei speichern", `Uni-Sheets.${TRANSFER_EXTENSION}`, encodeTransfer(file), [{ name: "Uni-Sheets-Übertragung", extensions: [TRANSFER_EXTENSION] }]);
    if (ok) this.logs.add("info", `Übertragungsdatei exportiert: ${file.nodes.length} Bubbles, ${Object.keys(file.modules).length} Module`);
    return ok;
  }

  async importTransfer(): Promise<boolean> {
    const picked = await this.platform.pickFile("Uni-Sheets-Übertragungsdatei öffnen", [{ name: "Uni-Sheets-Übertragung", extensions: [TRANSFER_EXTENSION] }]);
    if (!picked?.[0]) return false;
    let file;
    try { file = decodeTransfer(fs.readFileSync(picked[0])); }
    catch (e: any) { this.alert("Import nicht möglich", e instanceof TransferError ? e.message : `Die Datei konnte nicht gelesen werden (${e?.message}).`); return false; }
    const bubbles = file.nodes.filter((n) => n.kind !== "root" && n.kind !== "timer" && n.kind !== "settings" && n.kind !== "documents" && n.kind !== "flashcards").length;
    const choice = await this.platform.confirm("Übertragungsdatei importieren?", `Aufbau mit ${bubbles} Bubbles aus ${file.source.platform}-Version ${file.source.appVersion}`,
      "Die aktuelle Bubble-Struktur, der Lernstand und die Planung der enthaltenen Module werden ersetzt. Vorher wird eine Sicherung im Datenordner (Backups) angelegt. Deine Dateien werden nicht verändert.\n\nAls Nächstes wählst du für jeden verknüpften Ordner den passenden Ordner auf diesem Rechner (Abbrechen = ohne Verknüpfung importieren).", ["Importieren", "Abbrechen"]);
    if (choice !== 0) return false;
    const rootMap: Record<string, string | null> = {};
    for (const r of file.roots) {
      const sel = r.target === "file" ? (await this.platform.pickFile(`Datei für „${r.name}“ wählen`))?.[0] : await this.platform.pickFolder(`Ordner für „${r.name}“ wählen`);
      rootMap[r.id] = sel ?? null;
    }
    // Sicherung
    const stamp = new Date().toISOString().replace(/[:.]/g, "-");
    const backup = path.join(this.store.root, "Backups", `vor-import-${stamp}`);
    fs.mkdirSync(backup, { recursive: true });
    for (const rel of ["graph.json", "settings.json", "flashcards.json", "Detached.json", "Plans", "Progress", "Indexes"]) {
      const src = path.join(this.store.root, rel);
      if (fs.existsSync(src)) { try { fs.cpSync(src, path.join(backup, rel), { recursive: true }); } catch (e: any) { this.logs.add("error", `Sicherung ${rel}: ${e?.message}`); } }
    }
    // Anwenden
    const nodes = transferToNodes(file, rootMap);
    for (const n of Object.values(nodes)) if (n.link) n.isMissing = !fs.existsSync(this.dirOfLink(n.link));
    this.graph = BubbleGraph.fromJSON({ nodes, rootID: file.rootID });
    this.settings = transferSettings(file, this.settings);
    if (file.flashcards) { this.store.write("flashcards.json", { ...normalizeStore(file.flashcards), notified: {} }); this.emit({ type: "cards" }); }
    for (const [id, m] of Object.entries(file.modules)) {
      const pr = transferProgress(id, m); if (pr) this.store.write(`Progress/${id}.json`, pr);
      const pl = transferPlan(id, m); if (pl) this.store.write(`Plans/${id}.json`, pl);
      if (m.mode || m.exam) {
        const idx: ModuleIndex = this.analysis.loadIndex(id) ?? { schemaVersion: INDEX_SCHEMA_VERSION, moduleNodeID: id, mode: "unstructured", modeIsUserDefined: false, documents: [], groups: [], examDate: null, lastAnalyzedAt: null };
        if (m.mode) { idx.mode = m.mode; idx.modeIsUserDefined = true; }
        if (m.exam) idx.examDate = { date: m.exam.date, hasTime: m.exam.hasTime, ...(m.exam.durationMinutes != null ? { durationMinutes: m.exam.durationMinutes } : {}), ...(m.exam.location != null ? { location: m.exam.location } : {}), source: m.exam.source };
        this.analysis.saveIndex(idx);
      }
    }
    this.phases = {};
    this.restartWatchers();
    this.pushGraph();
    this.emit({ type: "settings", settings: this.settings });
    this.flush();
    this.logs.add("info", `Übertragungsdatei importiert: ${file.nodes.length} Bubbles, ${Object.keys(file.modules).length} Module`);
    for (const n of Object.values(this.graph.nodes)) if (n.autoSyncEnabled && n.link?.target === "folder" && !n.isMissing) void this.syncNode(n.id);
    void this.analyzeEverything();
    return true;
  }
  private dirOfLink(l: { rootPath: string; relativePath: string }) { return l.relativePath ? path.join(l.rootPath, ...l.relativePath.split("/")) : l.rootPath; }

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
    const wakeBefore = this.nightWakeBegin();
    this.settings = mergeSettings({ ...this.settings, ...patch, timer: { ...this.settings.timer, ...(patch.timer ?? {}) } });
    this.emit({ type: "settings", settings: this.settings });
    this.saveSoon();
    if ("liveSyncEnabled" in patch) this.restartWatchers();
    if (patch.localAI) { this.ai.resume(); this.ai.scheduleAll(this.linkedModuleIDs()); this.chat.scheduleContexts(this.linkedModuleIDs()); this.scheduleTick(); }
    // Uhrzeit geändert oder Durchlauf aus: Aufgabe nachziehen (braucht keine Adminrechte).
    if (patch.localAI && this.nightWakeBegin() !== wakeBefore) void this.syncNightWake();
    if ("hideFileExtensions" in patch) {
      syncOptions.hideExtensions = this.settings.hideFileExtensions !== false;
      if (applyExtensionVisibility(this.graph, syncOptions.hideExtensions)) this.pushGraph();
    }
    return this.settings;
  }

  async getIndex(moduleID: string) { this.currentModuleID = moduleID; this.analysis.prioritize(moduleID); return this.analysis.loadIndex(moduleID); }
  private linkedModuleIDs() { return Object.values(this.graph.nodes).filter((n) => n.kind === "module" && n.link?.target === "folder").map((n) => n.id); }

  // ----- Lokale KI -----
  /** Geplanter Durchlauf (Spiegel: UniSheets/LocalAI/AIScheduler.swift): Start/Ende des Zeitraums, Wachhalten. */
  scheduleTick(now = new Date()) {
    const sched = this.settings.localAI.schedule;
    const { action, window } = scheduleTransition(sched, now, this.scheduledWindow);
    this.scheduledWindow = window;
    if (action === "start" || action === "startRedo") {
      this.ai.resume();
      this.ai.setScheduled(windowEnd(sched, now)?.getTime() ?? null);
      this.logs.add("info", `Geplanter KI-Durchlauf beginnt (${action === "startRedo" ? "alles neu" : "offene Dateien"})`);
      this.runStarted = false; this.idleTicks = 0;
      this.nightFinished = false; this.nightRetries = 0;
      this.ai.nightModelOverride = null; this.ai.runStats = { refined: 0, failed: 0 };
      this.nightWake.log(`${NIGHT_BEGIN_MARKER} (${this.quitWhenDone ? "Uni-Sheets dafür gestartet" : "Uni-Sheets lief schon"}), Netzbetrieb: ${this.platform.onBattery?.() ? "nein" : "ja"}`);
      if (sched.wake.enabled) this.holdForNight();
      this.redoThisRun = action === "startRedo";
      if (action === "startRedo") {
        this.settings = mergeSettings({ ...this.settings, localAI: { ...this.settings.localAI, schedule: { ...sched, redoAllNext: false } } });
        this.emit({ type: "settings", settings: this.settings }); this.saveSoon();
      }
    } else if (action === "end") {
      this.ai.setScheduled(null);
      this.runStarted = false;
      this.logs.add("info", "Geplanter KI-Durchlauf beendet");
      if (sched.enabled && sched.onlyInWindow) this.ai.stop();
      this.finishNight("Zeitraum beendet");
      this.ai.nightModelOverride = null;
    }
    if (window !== null && !this.runStarted && !this.nightFinished) this.startRun();
    // Nichts mehr zu tun: Durchlauf schon vor dem Ende des Zeitraums abschließen (Apps zurückholen, Rechner darf schlafen).
    if (window !== null && this.runStarted && !this.nightFinished) {
      this.idleTicks = this.ai.busy || this.analysis.isBusy() ? 0 : this.idleTicks + 1;
      if (this.idleTicks >= 2) {
        this.idleTicks = 0;
        const error = this.ai.activity.lastError;
        if (error && this.nightRetries < 2) {
          this.nightRetries++; this.runStarted = false;
          this.nightWake.log(`Angehalten: ${error} Neuer Versuch (${this.nightRetries} von 2).`);
        } else this.finishNight(error ? "Nach Fehler beendet" : "Alles ausgewertet");
      }
    }
    this.updateAwake();
  }
  private updateAwake() {
    const s = this.settings.localAI.schedule;
    // Mit Wecken nie im Akkubetrieb wach halten: Der Rechner könnte zugeklappt in der Tasche stecken.
    const awake = this.nightHold || (this.scheduledWindow !== null && s.keepAwake && this.ai.busy && !(s.wake.enabled && this.platform.onBattery?.()));
    if (awake !== this.awake) { this.awake = awake; this.platform.keepAwake?.(awake); }
  }
  /** Durchlauf einmal je Zeitraum abschließen. */
  private finishNight(reason: string) {
    if (this.nightFinished) return;
    this.nightFinished = true;
    const { refined, failed } = this.ai.runStats, error = this.ai.activity.lastError;
    void this.relief.restore(this.settings.localAI, reason).catch((e) => this.logs.add("warn", `Apps zurückholen: ${e?.message ?? e}`)).then(async () => {
      if (error) this.nightWake.log(`Angehalten: ${error}`);
      this.nightWake.log(`Ende: ${reason}. ${refined} Datei(en) ausgewertet, ${failed} fehlgeschlagen.`);
      await this.releaseNight();
    });
  }

  // ----- Nachtlauf: wecken und absichern -----
  private holdForNight() {
    if (this.platform.onBattery?.()) return;
    this.nightHold = true; this.updateAwake();
    if (this.settings.localAI.schedule.wake.lidStaysAwake) void this.nightWake.holdLid().catch((e) => this.logs.add("warn", `Deckel-Einstellung: ${e?.message ?? e}`));
  }
  private async releaseNight() {
    this.nightHold = false; this.updateAwake();
    await this.nightWake.releaseLid().catch((e) => this.logs.add("warn", `Deckel-Einstellung: ${e?.message ?? e}`));
    if (this.quitWhenDone) this.platform.quit?.();
  }
  /** Start mit `--nightrun` (Aufgabenplanung). `launched`: Die App wurde eigens dafür gestartet, sonst lief sie schon. */
  async nightRunTriggered(launched: boolean, now = new Date()) {
    const sched = this.settings.localAI.schedule;
    if (launched) this.quitWhenDone = true;
    if (nightLaunchDecision(isActive(sched, now), nextStart(sched, now), now, sched.wake.leadMinutes) !== "quit") { if (!this.nightFinished || this.scheduledWindow === null) this.holdForNight(); return; }
    if (!launched) return;
    this.nightWake.log("Nachtlauf verpasst: Der Rechner ist erst nach dem Zeitraum aufgewacht, oder der Durchlauf ist ausgeschaltet.");
    await this.releaseNight();
  }
  /** Netzteil abgezogen: nicht länger wach halten (zugeklappt in der Tasche droht Überhitzung). */
  async nightOnBattery() {
    if (!this.nightHold) return;
    this.nightWake.log("Akkubetrieb: Der Rechner darf wieder schlafen.");
    this.nightHold = false; this.updateAwake();
    await this.nightWake.releaseLid().catch(() => {});
  }
  /** Weckzeit in Minuten nach Mitternacht, null = kein Wecken gewünscht. */
  private nightWakeBegin(): number | null {
    const s = this.settings.localAI.schedule;
    return s.enabled && s.wake.enabled ? beginMinutes(s.startMinutes, s.wake.leadMinutes) : null;
  }
  private nightWakeQueue: Promise<unknown> = Promise.resolve();
  private syncNightWake(): Promise<boolean> {
    // Nacheinander, immer mit dem neuesten Stand (beim Tippen der Uhrzeit kommen mehrere Änderungen kurz hintereinander).
    const run = this.nightWakeQueue.then(async () => {
      const begin = this.nightWakeBegin();
      const ok = await (begin === null ? this.nightWake.uninstall() : this.nightWake.install(begin));
      if (!ok) this.logs.add("warn", "Aufgabe für den Nachtlauf ließ sich nicht ändern");
      return ok;
    }).catch((e) => { this.logs.add("warn", `Aufgabe für den Nachtlauf: ${e?.message ?? e}`); return false; });
    this.nightWakeQueue = run;
    return run;
  }
  /** Einstellungen › „Aktualisieren“: Aufgabe neu anlegen bzw. entfernen. */
  async nightWakeApply() { return this.syncNightWake(); }
  async nightWakeStatus(): Promise<{ supported: boolean; status: NightWakeStatus; lastRun: string[]; logPath: string }> {
    await this.nightWakeQueue;
    const s = this.settings.localAI.schedule;
    return { supported: this.nightWake.supported, status: await this.nightWake.status(beginMinutes(s.startMinutes, s.wake.leadMinutes)), lastRun: lastNightRun(this.nightWake.lines()).slice(-8), logPath: this.nightWake.logFile };
  }
  /** KI-Server erreichbar machen und ein Modell finden, das lädt (null = Lauf nicht möglich). */
  private async prepareNightModel(s: LocalAISettings): Promise<string | null> {
    if (s.provider === "off") return null;
    const log = (t: string) => this.nightWake.log(t);
    if (!isConfigured(s)) { log("Lokale KI ist nicht fertig eingerichtet."); return null; }
    const client = new LocalAIClient(s);
    let st = await client.status();
    if (!st.reachable && s.provider === "ollama" && isLoopbackURL(s.baseURL)) {
      log("Ollama läuft nicht, wird gestartet.");
      if (this.nightWake.startOllama()) for (let i = 0; i < 24 && !st.reachable; i++) { await new Promise((r) => setTimeout(r, 5000)); st = await client.status(); }
    }
    if (!st.reachable) { log("KI-Server nicht erreichbar. Nichts ausgewertet."); return null; }
    const infos: Record<string, ModelInfo | null> = {};
    for (const m of st.models) infos[m.name] = await client.modelInfo(m.name);
    // Wie im Lauf selbst: Das Kontextfenster bestimmt mit, wie viel Speicher das Modell braucht.
    const probing: LocalAISettings = s.schedule.thorough || s.schedule.deepAnalysis ? { ...s, preset: "thorough" } : s;
    const r = await checkNightModel({ night: modelFor(s, "night"), day: s.model, installed: st.models, infos, ramGB: Math.round(os.totalmem() / 1024 ** 3) }, async (model) => {
      try {
        await new LocalAIClient({ ...probing, model }, undefined, 900_000).chat({ system: "Antworte knapp auf Deutsch.", prompt: "Antworte nur mit dem Wort: Bereit", maxTokens: 16 });
        return null;
      } catch (e: any) { return e instanceof LocalAIError ? e : new LocalAIError(e?.message ?? String(e)); }
    });
    r.notes.forEach(log);
    if (r.model && !r.notes.length) log(`Modell „${r.model}“ bereit.`);
    return r.model;
  }
  /** Beginn des Durchlaufs: erst (falls gewünscht) Speicher freimachen, dann prüfen, ob das Nachtmodell lädt, dann auswerten. */
  private startRun() {
    if (this.preparing) return;
    this.preparing = true;
    void this.prepareRun().catch((e) => this.logs.add("warn", `Nachtlauf vorbereiten: ${e?.message ?? e}`)).finally(() => { this.preparing = false; });
  }
  private async prepareRun() {
    if (this.settings.localAI.schedule.freeMemory.enabled) {
      const outcome = await this.relief.prepare(this.settings.localAI).catch((e) => { this.logs.add("warn", `Speicher freimachen fehlgeschlagen: ${e?.message ?? e}`); return "proceed"; });
      if (outcome !== "proceed" || this.scheduledWindow === null) return;
    }
    const ai = this.settings.localAI, chosen = await this.prepareNightModel(ai);
    if (this.scheduledWindow === null || this.runStarted || this.nightFinished) return;
    if (chosen === null) {
      // Nichts verwerfen, wenn gar kein Modell lädt: „alles neu“ bleibt für den nächsten Durchlauf vorgemerkt.
      if (this.redoThisRun) { this.settings = mergeSettings({ ...this.settings, localAI: { ...this.settings.localAI, schedule: { ...this.settings.localAI.schedule, redoAllNext: true } } }); this.emit({ type: "settings", settings: this.settings }); this.saveSoon(); }
      this.finishNight("Kein Modell verfügbar");
      return;
    }
    this.ai.nightModelOverride = sameModel(chosen, modelFor(ai, "night")) ? null : chosen;
    this.beginRun();
  }
  private beginRun() {
    this.runStarted = true; this.idleTicks = 0;
    this.ai.clearErrors();
    if (this.redoThisRun) { this.redoThisRun = false; for (const id of this.linkedModuleIDs()) this.ai.redo(id); }
    else this.ai.scheduleAll(this.linkedModuleIDs());
  }
  /** Programme, die im Nachtlauf beendet werden dürfen (ohne geschützte), samt Speicher; für die Einstellungen. */
  async memoryReliefApps(): Promise<RunningApp[]> {
    try { return offerable(await (this.platform.reliefSystem ?? new WindowsReliefSystem(() => this.platform.idleSeconds?.() ?? 0)).runningApps()); }
    catch (e: any) { this.logs.add("warn", `Programmliste: ${e?.message ?? e}`); return []; }
  }
  /** Beendete Apps und letzte Protokollzeilen des Speicher-Freimachens. */
  async memoryReliefStatus(): Promise<{ closed: ClosedApp[]; log: string[]; logPath: string }> {
    return { closed: this.relief.closed, log: this.relief.recentLog(12), logPath: this.reliefStore.logPath };
  }
  /** Soll die App beim Schließen des Fensters weiterlaufen (Infobereich)? */
  keepsRunningForSchedule() { const s = this.settings.localAI; return s.provider !== "off" && s.schedule.enabled; }

  async aiStatus(override?: Partial<AppSettings["localAI"]>) { return this.ai.status(override); }
  async aiTest() { return this.ai.test(); }
  async aiPull(model: string) { return this.ai.pull(model); }
  async aiCancelPull() { this.ai.cancelPull(); }
  async aiDeleteModel(model: string) { return this.ai.deleteModel(model); }
  async aiUnloadModel(model: string) { return this.ai.unloadModel(model); }
  async aiModelInfos() { return this.ai.modelInfos(); }
  async aiBenchmark(models: string[]) { return this.ai.benchmark(models); }
  async aiCancelBenchmark() { this.ai.cancelBenchmark(); }
  async aiRefine(moduleID: string | null, redo: boolean) {
    this.ai.resume();
    if (!allowsRefinement(this.settings.localAI.schedule, new Date())) this.ai.setManualRun(true);
    const ids = moduleID ? [moduleID] : this.linkedModuleIDs();
    for (const id of ids) { if (redo) this.ai.redo(id); else this.ai.schedule(id); }
  }
  async aiStop() { this.ai.stop(); }
  async aiExplain(moduleID: string, topicID: string) {
    try { return await this.ai.explain(moduleID, topicID); }
    catch (e: any) { this.logs.add("warn", `KI-Erklärung: ${e?.message ?? e}`); return null; }
  }
  async aiGenerateCards(moduleID: string, opts: { documentPaths?: string[]; perDocument?: number; focus?: string; existingFronts?: string[]; onlyPrepared?: boolean }) {
    return this.ai.generateCards(moduleID, opts, (done, total, file) => this.emit({ type: "aiCards", done, total, file }));
  }
  async aiCancelCards() { this.ai.cancelCards(); }
  async chatList(moduleID: string) { return { file: this.chat.list(moduleID), answering: false, preparing: false }; }
  async chatSend(moduleID: string, chatID: string | null, question: string, focus: ChatFocus) { return this.chat.send(moduleID, chatID, question, focus ?? {}); }
  async chatRetry(moduleID: string, chatID: string, focus: ChatFocus) { return this.chat.retry(moduleID, chatID, focus ?? {}); }
  async chatStop() { this.chat.stop(); }
  async chatDelete(moduleID: string, chatID: string | null) { this.chat.delete(moduleID, chatID); }
  async chatRemember(moduleID: string, chatID: string, messageID: string) { return this.chat.remember(moduleID, chatID, messageID); }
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
  /** Dateien im Modul umbenannt/verschoben: Ergänzungen, Lernstand und Kartenquellen hängen am Pfad und ziehen mit um. */
  private renamePaths(moduleID: string, renames: Record<string, string>) {
    const ann = this.store.read(`Annotations/${moduleID}.json`);
    if (ann) this.store.write(`Annotations/${moduleID}.json`, renameAnnotationPaths(normalizeAnnotations(ann, moduleID), renames));
    const progress = this.store.read<StudyProgress>(`Progress/${moduleID}.json`);
    if (progress) this.store.write(`Progress/${moduleID}.json`, renameProgressPaths({ ...emptyProgress(moduleID), ...progress }, renames));
    const cards = this.store.read("flashcards.json");
    if (cards) { this.store.write("flashcards.json", renameCardPaths(normalizeStore(cards), moduleID, renames)); this.emit({ type: "cards" }); }
    this.emit({ type: "renamed", moduleID, renames });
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
  private knowledge!: KnowledgeStore;

  resolveHandnote(moduleID: string, fileName: string): string | null {
    if (!/^[\w-]+$/.test(moduleID) || !/^[\w-]+\.\w+$/.test(fileName)) return null;
    const f = this.store.file(`Handnotes/${moduleID}/${fileName}`);
    return fs.existsSync(f) ? f : null;
  }

  async getStudyGuide(moduleID: string) {
    const idx = this.analysis.loadIndex(moduleID), n = this.graph.get(moduleID);
    // Mit eigener Anordnung (entfernte Dateien, Abschnitte, Titel) – wie in der Seitenleiste.
    if (!idx || !n) return null;
    const useAI = this.settings.showAIContent !== false;
    const knowledge = useAI ? this.knowledge.read(moduleID) : null;
    return { ...makeStudyGuide(applyAnnotations(idx, await this.getAnnotations(moduleID)), n.title, useAI), summary: knowledge ? parseModuleSummary(knowledge) : null };
  }
  async exportGuide(moduleID: string, kind: "guide" | "collection") {
    const g = await this.getStudyGuide(moduleID);
    if (!g) return false;
    return this.platform.saveFile("Lernzettel exportieren", `${kind === "guide" ? "Lernzettel" : "Formeln und Inhalte"} ${g.moduleName}.md`, kind === "guide" ? studyGuideMarkdown(g) : collectionMarkdown(g), [{ name: "Markdown", extensions: ["md"] }]);
  }

  /** Formelsammlung bzw. Lernzettel als `.md` in den Modulordner schreiben (überschreibt die eigene frühere Datei). */
  async saveGuideToModule(moduleID: string, kind: "guide" | "collection"): Promise<string | null> {
    const g = await this.getStudyGuide(moduleID), dir = this.dirOf(moduleID);
    if (!g || !dir || !fs.existsSync(dir) || !fs.statSync(dir).isDirectory()) return null;
    const safe = g.moduleName.replace(/[\\/:*?"<>|]/g, " ").replace(/\s+/g, " ").trim() || "Modul";
    const name = `${kind === "guide" ? "Lernzettel" : "Formelsammlung"} ${safe}.md`;
    try { fs.writeFileSync(path.join(dir, name), kind === "guide" ? studyGuideMarkdown(g) : collectionMarkdown(g), "utf8"); return name; }
    catch (e: any) { this.logs.add("error", `Datei nicht gespeichert: ${e?.message ?? e}`); this.alert("Nicht gespeichert", "Im Modulordner konnte keine Datei angelegt werden."); return null; }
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

  // ----- Lernkarten -----
  async getCards(): Promise<FlashStore> { return normalizeStore(this.store.read("flashcards.json")); }
  async saveCards(s: FlashStore) {
    if (this.resetting) return;
    const cur = normalizeStore(this.store.read("flashcards.json"));
    this.store.write("flashcards.json", { ...s, notified: { ...s.notified, ...cur.notified } });
  }
  async getBookmarks() { const r = this.store.read<{ items?: unknown[] }>("marks.json"); return Array.isArray(r?.items) ? r!.items! : []; }
  async setFlashcardsEnabled(enabled: boolean) { this.graph.setFlashcardsEnabled(enabled); this.pushGraph(); }
  async readTextFile(title: string) {
    const p = await this.platform.pickFile(title, [{ name: "Text, CSV, JSON", extensions: ["txt", "csv", "tsv", "json", "md"] }]);
    if (!p?.[0]) return null;
    return { name: path.basename(p[0]), text: fs.readFileSync(p[0], "utf8") };
  }
  /** Anki-Paket (.apkg) wählen und in Karten umwandeln (Bilder werden zu Platzhaltern). */
  async readAnkiPackage() {
    const p = await this.platform.pickFile("Anki-Paket importieren (.apkg)", [{ name: "Anki-Paket", extensions: ["apkg"] }]);
    if (!p?.[0]) return null;
    const r = await readApkg(p[0]);
    if (r.error) this.alert("Anki-Paket nicht importierbar", r.error);
    return { name: path.basename(p[0]), ...r };
  }
  async saveTextFile(title: string, defaultName: string, content: string, ext: string) { return this.platform.saveFile(title, defaultName, content, [{ name: ext.toUpperCase(), extensions: [ext] }]); }
  /** Gibt es mindestens einen Stapel mit eingeschalteter täglicher Erinnerung? (Dann bleibt die App beim Schließen im Infobereich.) */
  hasCardReminders(): boolean {
    if (this.resetting) return false;
    return normalizeStore(this.store.read("flashcards.json")).decks.some((d) => d.config.notify.enabled);
  }
  /** Prüft Erinnerungen der Stapel (jede Minute vom Hauptprozess aufgerufen): zur eingestellten Uhrzeit, nur bei fälligen Karten, einmal am Tag. */
  checkCardReminders(now = Date.now()) {
    if (this.resetting) return;
    const s = normalizeStore(this.store.read("flashcards.json"));
    const due = pendingReminders(s, now, -new Date(now).getTimezoneOffset());
    if (!due.length) return;
    for (const r of due) this.platform.desktopNotification(`Lernkarten: ${r.title}`, `${r.due} ${r.due === 1 ? "Karte ist" : "Karten sind"} zur Wiederholung fällig.`);
    this.store.write("flashcards.json", markNotified(s, due.map((r) => r.deckID), now, -new Date(now).getTimezoneOffset()));
    this.emit({ type: "cards" });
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
