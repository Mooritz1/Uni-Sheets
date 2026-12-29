import type { ChildSortMode, AnalysisPhase, AppSettings, BubbleNode, ExamDate, ModuleEvent, ModuleIndex, ModulePlan, StudyProgress } from "../core/types";
import type { FlashStore } from "../core/cards";
import type { Handnote, ModuleAnnotations } from "../core/annotations";
import type { StudyGuide } from "../core/studyguide";
import type { AIStatus, BenchmarkResult, ClosedApp, LocalAISettings, ModelInfo, ModuleChatFile, RunningApp } from "../core/localai";
import type { AIActivity, AICardResult } from "../main/ai-service";

export type { AIActivity, AICardResult };
export interface AIStatusDTO extends AIStatus { capabilities: string[]; totalRAMGB: number; recommended: string; loaded: Record<string, number> }

export interface AppState {
  graph: { nodes: Record<string, BubbleNode>; rootID: string };
  settings: AppSettings;
  phases: Record<string, AnalysisPhase>;
  scanning: string[];
  version: string;
  platform: string;
  overall: { running: boolean; completed: number; total: number; memoryMB?: number };
  ai: AIActivity;
}

export interface ExamCandidateDTO { exam: ExamDate; confidence: number; context: string }
export interface MoveResult { moved: number; undoToken: string }

/** Alle Aufrufe des Renderers an den Hauptprozess. */
export interface Api {
  getState(): Promise<AppState>;
  // Graph
  addBubble(parentID: string, title: string, kind?: BubbleNode["kind"]): Promise<string | null>;
  renameBubble(id: string, title: string): Promise<void>;
  setBubbleKind(id: string, kind: BubbleNode["kind"]): Promise<void>;
  /** Endgültig löschen (nur sinnvoll für virtuelle Bubbles); Dateien auf der Platte bleiben. */
  removeBubble(id: string): Promise<void>;
  /** „Aus Uni-Sheets entfernen“: ausblenden, wiederholbar. Analysen und Notizen bleiben erhalten. */
  hideBubble(id: string): Promise<void>;
  restoreBubble(id: string): Promise<void>;
  /** Blendet alle Geschwister aus; liefert deren IDs (für „Rückgängig“). */
  showOnlyBubble(id: string): Promise<string[]>;
  setSortMode(id: string, mode: ChildSortMode): Promise<void>;
  /** `id` vor/hinter `targetID` setzen; schaltet die Ebene auf manuelle Sortierung. */
  reorderBubble(id: string, targetID: string, after: boolean): Promise<void>;
  /** In einen anderen Ordner/ein Semester ziehen (nur im Uni-Sheets-Graphen, Dateien auf der Platte bleiben). */
  moveBubble(id: string, newParentID: string): Promise<boolean>;
  /** undefined = automatisch, "" = kein Tag, sonst eigener Text. */
  setBubbleTag(id: string, tag: string | undefined): Promise<void>;
  setCanvasPosition(id: string, pos: { x: number; y: number } | null): Promise<void>;
  setShowsOnCanvas(id: string, shows: boolean | null): Promise<void>;
  linkFolder(id: string, autoScan: boolean): Promise<boolean>;
  linkFile(id: string): Promise<boolean>;
  /** Neuer, echter Ordner (Bubble + Ordner auf der Festplatte) im verknüpften Ordner der Eltern-Bubble. */
  createFolder(parentID: string, name: string, kind: "semester" | "module" | "folder"): Promise<string | null>;
  /** Entwurf (eingerückte Liste) in echte Ordner + Bubbles verwandeln. */
  createStructure(parentID: string, text: string): Promise<{ created: number; existing: number; skipped: number; firstID: string | null } | null>;
  /** Dateien in den Ordner einer Bubble kopieren (ohne `paths` öffnet sich die Dateiauswahl); gibt die Anzahl zurück. */
  importFiles(nodeID: string, paths?: string[]): Promise<number>;
  unlink(id: string): Promise<void>;
  /** Uni-Ordner trennen: Auto-Bubbles entfernen, IDs merken (Stand bleibt für erneutes Verknüpfen). */
  detachFolder(id: string): Promise<void>;
  /** Gesamten Aufbau (Bubbles, Lernstand, Planung, Einstellungen) als kompakte Übertragungsdatei speichern. */
  exportTransfer(): Promise<boolean>;
  /** Übertragungsdatei (von macOS oder Windows) einlesen und den Aufbau übernehmen. */
  importTransfer(): Promise<boolean>;
  /** Alle lokalen Daten löschen und die App neu starten. */
  resetApp(): Promise<void>;
  syncNode(id: string): Promise<void>;
  revealNode(id: string): Promise<void>;
  addLinkedChild(parentID: string, kind: "folder" | "file"): Promise<string | null>;
  // Einstellungen
  updateSettings(patch: Partial<AppSettings>): Promise<AppSettings>;
  // Analyse / Modul
  getIndex(moduleID: string): Promise<ModuleIndex | null>;
  analyze(moduleID: string, full: boolean): Promise<void>;
  analyzeEverything(): Promise<void>;
  setMode(moduleID: string, mode: "structured" | "unstructured" | null): Promise<void>;
  setExamDate(moduleID: string, exam: ExamDate | null): Promise<void>;
  examCandidatesFromFile(moduleID: string, path?: string): Promise<ExamCandidateDTO[] | null>;
  exportExam(moduleID: string): Promise<boolean>;
  fileURL(moduleID: string, relativePath: string): Promise<string>;
  openFile(moduleID: string, relativePath: string): Promise<void>;
  // Viewer-Ergänzungen
  getAnnotations(moduleID: string): Promise<ModuleAnnotations>;
  saveAnnotations(a: ModuleAnnotations): Promise<void>;
  importHandnotes(moduleID: string, pageIndex: number | null, markID?: string, paths?: string[]): Promise<Handnote[]>;
  deleteHandnoteFile(moduleID: string, fileName: string): Promise<void>;
  handnoteURL(moduleID: string, fileName: string): Promise<string>;
  getStudyGuide(moduleID: string): Promise<StudyGuide | null>;
  exportGuide(moduleID: string, kind: "guide" | "collection"): Promise<boolean>;
  /** Lernzettel bzw. Formelsammlung als Markdown-Datei direkt im Modulordner ablegen; gibt den Dateinamen zurück. */
  saveGuideToModule(moduleID: string, kind: "guide" | "collection"): Promise<string | null>;
  // Planung
  getPlan(moduleID: string): Promise<ModulePlan>;
  savePlan(plan: ModulePlan): Promise<void>;
  ensureEventFolder(moduleID: string, eventID: string): Promise<string | null>;
  addFilesToEvent(moduleID: string, eventID: string, paths?: string[]): Promise<MoveResult | null>;
  undoMove(token: string): Promise<void>;
  openEventFolder(moduleID: string, eventID: string): Promise<void>;
  exportEvent(moduleID: string, eventID: string): Promise<boolean>;
  // Lernfortschritt
  getProgress(moduleID: string): Promise<StudyProgress>;
  saveProgress(p: StudyProgress): Promise<void>;
  // Lernkarten
  getCards(): Promise<FlashStore>;
  saveCards(s: FlashStore): Promise<void>;
  setFlashcardsEnabled(enabled: boolean): Promise<void>;
  /** Textdatei wählen (Anki-Export, CSV, KI-Antwort) und lesen. */
  readAnkiPackage(): Promise<{ name: string; cards: import("../core/cards").ImportedCard[]; withMedia: number; skipped: number } | null>;
  readTextFile(title: string): Promise<{ name: string; text: string } | null>;
  saveTextFile(title: string, defaultName: string, content: string, ext: string): Promise<boolean>;
  /** Lesezeichen des Modul-Viewers (`marks.json`, siehe PROGRESS.md › Übergaben); leer, solange keine existieren. */
  getBookmarks(): Promise<unknown[]>;
  // Berichte
  reportProblem(title: string, message: string, stack?: string): Promise<void>;
  // Lokale KI (optional)
  /** Server, installierte Modelle, Fähigkeiten des Modells; `override` prüft ungespeicherte Eingaben. */
  aiStatus(override?: Partial<LocalAISettings>): Promise<AIStatusDTO>;
  aiTest(): Promise<{ ok: boolean; ms: number; reply?: string; error?: string }>;
  aiPull(model: string): Promise<{ ok: boolean; error?: string }>;
  aiCancelPull(): Promise<void>;
  aiDeleteModel(model: string): Promise<{ ok: boolean; error?: string }>;
  aiUnloadModel(model: string): Promise<void>;
  /** Fähigkeiten und Lesbarkeit aller installierten Ollama-Modelle. */
  aiModelInfos(): Promise<Record<string, ModelInfo>>;
  /** Modell-Vergleich mit der Probe-Unterlage; Fortschritt kommt über `ai.benchmark` im App-Zustand. */
  /** `onBattery`: Der Nutzer hat der Akku-Warnung für diesen einen Lauf zugestimmt (siehe `core/localai/power.ts`). */
  aiBenchmark(models: string[], onBattery?: boolean): Promise<BenchmarkResult[]>;
  aiCancelBenchmark(): Promise<void>;
  /** Alle Module (bzw. eines) jetzt mit der KI auswerten; neu = vorhandene KI-Ergebnisse verwerfen. */
  aiRefine(moduleID: string | null, redo: boolean, onBattery?: boolean): Promise<boolean>;
  /** Akkustand aus dem Fenster (Battery Status API; der Hauptprozess kennt nur „Netzteil ja/nein“). */
  reportBattery(percent: number, charging: boolean): Promise<void>;
  aiStop(): Promise<void>;
  aiExplain(moduleID: string, topicID: string): Promise<string | null>;
  aiGenerateCards(moduleID: string, opts: { documentPaths?: string[]; perDocument?: number; focus?: string; existingFronts?: string[]; onlyPrepared?: boolean; onBattery?: boolean }): Promise<{ cards: AICardResult[]; errors: string[] }>;
  aiCancelCards(): Promise<void>;
  /** Modul-Chat: gespeicherte Chats eines Moduls (Datenordner der App, nicht Modulordner). */
  chatList(moduleID: string): Promise<{ file: ModuleChatFile; answering: boolean; preparing: boolean }>;
  /** Frage stellen; die Antwort kommt Stück für Stück über das Ereignis `aiChat`. `chatID` null = neuer Chat. */
  chatSend(moduleID: string, chatID: string | null, question: string, focus: ChatFocusDTO): Promise<{ chatID: string } | { error: string }>;
  chatRetry(moduleID: string, chatID: string, focus: ChatFocusDTO): Promise<{ chatID: string } | { error: string }>;
  chatStop(): Promise<void>;
  /** `chatID` null = alle Chats des Moduls löschen. */
  chatDelete(moduleID: string, chatID: string | null): Promise<void>;
  /** „Merken“: Antwort als belegte Notiz ins Modul-Wissen (`Kontext/…/Modul.md` im Datenordner). */
  chatRemember(moduleID: string, chatID: string, messageID: string): Promise<{ ok: boolean; error?: string }>;
  /** Nachtlauf › Speicher freimachen: laufende Programme, die beendet werden dürfen (ohne geschützte), nach Speicher absteigend. */
  memoryReliefApps(): Promise<RunningApp[]>;
  /** Gerade beendete Programme und die letzten Protokollzeilen. */
  memoryReliefStatus(): Promise<{ closed: ClosedApp[]; log: string[]; logPath: string }>;
  /** Protokoll des letzten Nachtlaufs. */
  nightRunStatus(): Promise<{ lastRun: string[]; logPath: string }>;
  openExternal(url: string): Promise<void>;
}

/** Geöffnete Datei und Seite im Viewer; `onlyFocus` = nur in dieser Datei suchen. */
export interface ChatFocusDTO { path?: string | null; page?: number | null; onlyFocus?: boolean }

export type AppEvent =
  | { type: "graph"; graph: AppState["graph"] }
  | { type: "settings"; settings: AppSettings }
  | { type: "phase"; moduleID: string; phase: AnalysisPhase | null; overall: AppState["overall"] }
  | { type: "index"; moduleID: string }
  /** Dateien im Modul umbenannt/verschoben (alt → neu): offene Ansichten ziehen ihre Schlüssel nach. */
  | { type: "renamed"; moduleID: string; renames: Record<string, string> }
  | { type: "scanning"; ids: string[] }
  | { type: "cards" }
  | { type: "alert"; title: string; message: string }
  | { type: "ai"; activity: AIActivity }
  | { type: "aiCards"; done: number; total: number; file?: string }
  | { type: "aiChat"; moduleID: string; file: ModuleChatFile; answering: boolean; status?: string; preparing?: boolean };

export const API_NAMES: (keyof Api)[] = ["getState", "addBubble", "renameBubble", "setBubbleKind", "removeBubble", "hideBubble", "restoreBubble", "setSortMode", "reorderBubble", "moveBubble", "setBubbleTag", "setCanvasPosition", "setShowsOnCanvas", "linkFolder", "linkFile", "unlink", "createFolder", "createStructure", "importFiles", "detachFolder", "resetApp", "exportTransfer", "importTransfer", "syncNode", "revealNode", "addLinkedChild", "updateSettings", "getIndex", "analyze", "analyzeEverything", "setMode", "setExamDate", "examCandidatesFromFile", "exportExam", "fileURL", "openFile", "getAnnotations", "saveAnnotations", "importHandnotes", "deleteHandnoteFile", "handnoteURL", "getStudyGuide", "exportGuide", "saveGuideToModule", "getPlan", "savePlan", "ensureEventFolder", "addFilesToEvent", "undoMove", "openEventFolder", "exportEvent", "getProgress", "saveProgress", "getCards", "saveCards", "setFlashcardsEnabled", "readTextFile", "readAnkiPackage", "saveTextFile", "getBookmarks", "reportProblem", "openExternal", "showOnlyBubble", "aiStatus", "aiTest", "aiPull", "aiCancelPull", "aiDeleteModel", "aiUnloadModel", "aiModelInfos", "aiBenchmark", "aiCancelBenchmark", "aiRefine", "aiStop", "aiExplain", "aiGenerateCards", "aiCancelCards", "chatList", "chatSend", "chatRetry", "chatStop", "chatDelete", "chatRemember", "memoryReliefApps", "memoryReliefStatus", "nightRunStatus", "reportBattery"];
export type _Unused = ModuleEvent;
