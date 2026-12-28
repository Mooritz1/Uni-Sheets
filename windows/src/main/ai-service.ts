// Optionale lokale KI im Hauptprozess: Status, Modell-Download, Auswertung der Dateien im Hintergrund,
// Erklärungen auf Abruf und Lernkarten. Spiegel: UniSheets/LocalAI/LocalAICoordinator.swift.
// Es geht nichts ins Internet: alle Anfragen gehen an den eingestellten lokalen Server (Ollama, LM Studio …).
import os from "node:os";
import path from "node:path";
import { randomUUID } from "node:crypto";
import {
  CARDS_SCHEMA, IMAGE_SCHEMA, LocalAIClient, LocalAIError, NOTES_OVERVIEW_SCHEMA, NOTES_SCHEMA, OVERVIEW_SCHEMA, SYSTEM_PROMPT,
  AIGrounding, annotationHints, annotationKeys, applySupplement, attachHints, hintText, newAnnotationKeys, supplementPrompt, supplementSpecs,
  applyRefinement, cardsPrompt, clearRefinement, explanationPrompt, imagePrompt, isConfigured, isFinal, needsAIRefinement, notesPrompt, overviewPrompt,
  parseCards, parseImage, parseNotes, parseOverview, recommendModel, refinementProgress, sameModel, sectionSpecs, tuningOf, allowsRefinement,
  BENCHMARK_TITLE, benchmarkBatch, scoreBenchmark, forRole,
  BENCHMARK_CHAT_MODULE, BENCHMARK_ANSWER_QUESTION, BENCHMARK_HONESTY_QUESTION, benchmarkChatPrompt, chatSystemPrompt, scoreAnswer, scoreCards, scoreHonesty,
  scoreDepth, scoreRelevance, aiGenKey, IMPROVE_SCHEMA, applyingImprovement, improvePrompt, isLean, keepBlock, knowledgeDigest, knowledgeMaterial,
  knowledgeSkeleton, hasGivenUp, withFailures, parseImprovement, summaryIsReplaceable, today, powerText, type Depth, type PowerBlock, type PowerInfo, type PowerScope,
  type AICard, type AIStatus, type BenchmarkResult, type LocalAISettings, type ModelInfo, type NotesResult,
} from "../core/localai";
import { benchmarkSlideJPEG } from "./benchmark-slide";
import { docOf, emptyAnnotations, emptyDoc, type DocAnnotations, type ModuleAnnotations } from "../core/annotations";
import { isNoiseLine } from "../core/analysis/noise";
import type { IndexedDocument, ModuleIndex, Topic } from "../core/types";
import { aiSource } from "./extraction-client";
import type { KnowledgeStore } from "./knowledge-store";
import { ReplyJournal, sha256Text, type JournalStore } from "./reply-journal";

export interface AIActivity {
  /** Gerade laufende Auswertung (Hintergrund) bzw. null. */
  refining: { moduleID: string; done: number; total: number; currentFile?: string } | null;
  /** Modell-Vergleich: Fortschritt und Ergebnisse (bleiben bis zum nächsten Vergleich stehen). */
  benchmark: { running: boolean; step?: string; done: number; total: number; results: BenchmarkResult[] };
  /** Modell-Download. */
  pull: { model: string; status: string; fraction?: number } | null;
  /** Letzter Fehler (z. B. Server nicht erreichbar) – wird in den Einstellungen angezeigt. */
  lastError: string | null;
  /** Geplanter Durchlauf läuft bis zu diesem Zeitpunkt (ms seit 1970) bzw. null. */
  scheduledUntil: number | null;
  /** Außerhalb des geplanten Zeitraums trotzdem auswerten („Jetzt trotzdem auswerten“). */
  manualRun: boolean;
  /** Stromschutz: Sperre, Override und Akkustand (setzt `AppService.checkPower`). */
  power: PowerInfo;
}

export interface AIHost {
  settings(): LocalAISettings;
  resolveModule(moduleID: string): { dir: string; name: string } | null;
  loadIndex(moduleID: string): ModuleIndex | null;
  saveIndex(idx: ModuleIndex): void;
  emitIndex(moduleID: string): void;
  emitActivity(a: AIActivity): void;
  /** Läuft gerade die eingebaute Analyse? Dann wartet die KI (Analyse hat Vorrang). */
  analysisBusy(): boolean;
  currentModule(): string | null;
  log(level: "info" | "warn" | "error", msg: string): void;
  /** Ergebnisse des Modell-Vergleichs speichern/laden (Datenordner, `Cache/model-benchmark.json`). */
  saveBenchmark?(results: BenchmarkResult[]): void;
  loadBenchmark?(): unknown;
  /** Modul-Wissen (`Kontext/…/Modul.md`), das der Nachtlauf verbessert. */
  knowledge?: KnowledgeStore;
  /** Datenordner für den Zwischenstand (`Cache/KI/`); ohne ihn beginnt eine unterbrochene Datei von vorn. */
  store?: JournalStore;
  /** Markierungen, Kommentare, Lesezeichen des Moduls. */
  annotations?(moduleID: string): ModuleAnnotations;
  /** Stromschutz: Grund, warum die KI für diesen Zweck gerade nicht laufen darf (null = sie darf). */
  powerBlock?(scope: PowerScope): PowerBlock | null;
  /** Ein Lauf ist zu Ende: Ein Override für ihn gilt nicht weiter. */
  runFinished?(scope: PowerScope): void;
}

/** Was der geplante Durchlauf an schon ausgewerteten Dateien noch tun soll. Spiegel: `AnalysisCoordinator.NightPlan`. */
export interface NightPlan {
  /** `deep`/`upgrade`: schon ausgewertete Dateien vertiefen bzw. mit dem Nachtmodell nachbessern (nur mit `improveDayFiles`). */
  model: string; deep: boolean; cards: boolean; upgrade: boolean;
  /** Mit Ersatzmodell: nur Dateien dieses Modells (Tagesmodell) nachbessern, nie Ergebnisse eines größeren überschreiben. */
  upgradeOnlyFrom?: string;
}

/** Hat der Nachtlauf an dieser (schon ausgewerteten) Datei noch etwas zu tun? */
export function needsNightWork(doc: IndexedDocument, plan: NightPlan | null): boolean {
  const n = doc.notes;
  if (!plan || !n?.aiRefinedAt || doc.failed || doc.kind === "organisational" || doc.pageCount <= 0 || isFinal(doc)) return false;
  if (needsPlanUpgrade(doc, plan)) return true;
  if (plan.deep && n.aiDepth !== "deep") return true;
  return plan.cards && n.aiCards === undefined;
}

/**
 * Gibt es in einer schon ausgewerteten Datei neue Markierungen, Kommentare oder Lesezeichen? Gilt auch für fertige
 * Tiefenanalysen: dort wird nur ergänzt (`supplementDocument`), nichts ersetzt. Spiegel: `AnalysisCoordinator.needsSupplement`.
 */
export const needsSupplement = (doc: IndexedDocument, a: DocAnnotations): boolean =>
  !!doc.notes?.aiRefinedAt && !doc.failed && doc.kind !== "organisational" && doc.pageCount > 0 && !needsAIRefinement(doc) && newAnnotationKeys(doc, a).length > 0;

/** Zahl der vorbereiteten Karten je Datei (nach Seitenzahl). Spiegel: `LocalAIEngine.preparedCardCount`. */
export const preparedCardCount = (d: IndexedDocument) => Math.min(40, Math.max(6, Math.round(d.pageCount * 0.9)));

/** Vorbereitete Karten, deren Frage es noch nicht gibt (null = keine vorbereitet). Spiegel: `LocalAIEngine.unusedPrepared`. */
export function unusedPrepared(doc: IndexedDocument, existingFronts: string[]): AICard[] | null {
  const prepared = doc.notes?.aiCards;
  if (!prepared?.length) return null;
  const known = new Set(existingFronts.map(aiGenKey));
  return prepared.filter((c) => !known.has(aiGenKey(c.front)));
}

const needsPlanUpgrade = (doc: IndexedDocument, plan: NightPlan) =>
  plan.upgrade && needsNightUpgrade(doc, plan.model) && (plan.upgradeOnlyFrom === undefined || sameModel(doc.notes!.aiModel!, plan.upgradeOnlyFrom));

/** Datei wurde tagsüber von einem anderen Modell ausgewertet als dem Nachtmodell. */
export function needsNightUpgrade(doc: IndexedDocument, nightModel: string | null): boolean {
  if (!nightModel || !doc.notes?.aiRefinedAt || !doc.notes.aiModel || doc.failed || isFinal(doc)) return false;
  return doc.notes.aiModel !== "Apple Intelligence" && !sameModel(doc.notes.aiModel, nightModel);
}

export interface AICardResult extends AICard { documentPath: string; documentTitle: string }

const withDepth = (d: IndexedDocument, depth: Depth): IndexedDocument => {
  if (!d.notes) return d;
  const { aiDepth: _d, ...rest } = d.notes;
  return { ...d, notes: depth === "deep" ? { ...rest, aiDepth: "deep" } : rest };
};
const docTitle = (d: IndexedDocument) => d.displayTitle || d.title || path.basename(d.relativePath);
const flat = (ts: Topic[]): Topic[] => ts.flatMap((t) => [t, ...flat(t.subtopics)]);

export class AIService {
  activity: AIActivity = { refining: null, pull: null, lastError: null, scheduledUntil: null, manualRun: false, power: { block: null, override: null, canOverride: false, percent: null }, benchmark: { running: false, done: 0, total: 0, results: [] } };
  private benchAbort: AbortController | null = null;
  private queue: string[] = [];
  private running = false;
  private stopped = false;
  private pullAbort: AbortController | null = null;
  private refineAbort: AbortController | null = null;
  private cardsAbort: AbortController | null = null;
  /** Läuft eine Kartenerzeugung, pausiert die Hintergrund-Auswertung (eine Anfrage nach der anderen). */
  private cardsRunning = false;
  private failed = new Set<string>();
  /** Nur für den laufenden Nachtlauf: Ersatz, wenn das Nachtmodell nicht lädt (siehe `core/localai/night-model.ts`). */
  nightModelOverride: string | null = null;
  /** Vom Nachtlauf ausgewertete bzw. fehlgeschlagene Dateien (setzt `AppService` zu Beginn zurück). */
  runStats = { refined: 0, failed: 0 };
  /** Modelle, die die Hintergrund-Auswertung seit dem letzten Entladen benutzt hat. */
  private used = new Set<string>();
  private nightSettings(s = this.host.settings()): LocalAISettings { const n = forRole(s, "night"); return this.nightModelOverride ? { ...n, model: this.nightModelOverride } : n; }

  constructor(private host: AIHost) {
    const saved = host.loadBenchmark?.();
    if (Array.isArray(saved)) this.activity.benchmark.results = saved.filter((r) => r && typeof r.model === "string");
  }

  /** Nur im geplanten Durchlauf: Tiefenanalyse, vorbereitete Karten und Nachbessern mit dem Nachtmodell. */
  get nightPlan(): NightPlan | null { return this.activity.scheduledUntil === null ? null : this.planForNight(); }
  private planForNight(): NightPlan {
    const s = this.host.settings();
    const model = this.nightSettings(s).model;
    return {
      model, deep: s.schedule.improveDayFiles && s.schedule.deepAnalysis, cards: s.schedule.prepareCards,
      upgrade: s.schedule.improveDayFiles && !!s.nightModel && !sameModel(model, s.model),
      ...(this.nightModelOverride ? { upgradeOnlyFrom: s.model } : {}),
    };
  }
  /** Hat die KI an dieser Datei etwas zu tun? Nur neue, geänderte und unvollständige Dateien, keine aufgegebenen. */
  private isOpen(d: IndexedDocument, plan: NightPlan | null, marks: (d: IndexedDocument) => DocAnnotations): boolean {
    return !this.failed.has(d.id) && !hasGivenUp(d) && (needsAIRefinement(d) || needsNightWork(d, plan) || needsSupplement(d, marks(d)));
  }
  /** Lohnt sich ein Nachtlauf? Sonst wird weder Speicher freigemacht noch ein Modell geladen. */
  hasNightWork(moduleIDs: string[]): boolean {
    if (!this.host.settings().notes) return false;
    const plan = this.planForNight();
    return moduleIDs.some((id) => {
      const marks = this.annotationsOf(id);
      // Frühere Fehler vergisst der Nachtlauf zu Beginn (`clearErrors`), bis die Datei aufgegeben ist.
      return !!this.host.loadIndex(id)?.documents.some((d) => !hasGivenUp(d) && (needsAIRefinement(d) || needsNightWork(d, plan) || needsSupplement(d, marks(d))))
        || (this.host.settings().schedule.improveKnowledge && this.knowledgeJob(id) !== null);
    });
  }
  private annotationsOf(moduleID: string): (d: IndexedDocument) => DocAnnotations {
    const a = this.host.annotations?.(moduleID) ?? emptyAnnotations(moduleID);
    return (d) => docOf(a, d.relativePath);
  }
  /** Nachtlauf: Module, deren Modul-Wissen verbessert werden soll, und schon erledigte in diesem Zeitraum. */
  private knowledgeQueue: string[] = [];
  private knowledgeDone = new Set<string>();
  private knowledgeWindow: number | null = null;

  private client(s = this.host.settings()) { return new LocalAIClient(s); }
  private emit(patch: Partial<AIActivity>) { this.activity = { ...this.activity, ...patch }; this.host.emitActivity(this.activity); }
  private get enabled() {
    const s = this.host.settings();
    return isConfigured(s) && s.notes && !this.blocked("analysis") && (this.activity.manualRun || allowsRefinement(s.schedule, new Date()));
  }
  private blocked(scope: PowerScope) { return this.host.powerBlock?.(scope) ?? null; }
  /** Abbruch-Schalter für die nächste Anfrage der Hintergrund-Auswertung. Wirft, wenn sie inzwischen gar nicht mehr laufen darf. */
  private beginRequest(): AbortController {
    if (this.stopped || this.blocked("analysis")) throw new LocalAIError("Abgebrochen", "cancelled");
    return (this.refineAbort = new AbortController());
  }
  /** Läuft gerade eine Hintergrund-Auswertung? */
  get busy() { return this.running; }
  /** Geplanten Durchlauf beginnen (bis `until`) bzw. beenden oder pausieren (null). */
  setScheduled(until: number | null) { if (this.activity.scheduledUntil !== until) this.emit({ scheduledUntil: until }); }
  setPower(power: PowerInfo) { if (JSON.stringify(power) !== JSON.stringify(this.activity.power)) this.emit({ power }); }

  /**
   * Netzteil weg, Akku leer oder Fenster zu: laufende Anfrage sofort abbrechen und die Modelle entladen. Die Warteschlange
   * bleibt stehen; die unterbrochene Datei kommt beim Weitermachen erneut dran, fertige Dateien sind schon gespeichert.
   */
  async pauseForPower(): Promise<void> {
    this.refineAbort?.abort();
    await this.unloadUsed();
  }
  private async unloadUsed(): Promise<void> {
    const models = [...this.used]; this.used.clear();
    if (isConfigured(this.host.settings())) await Promise.all(models.map((m) => this.client().unload(m).catch(() => {})));
  }
  /** „Jetzt trotzdem auswerten“: Zeitplan einmalig übergehen (bis zum Stoppen oder Ende des nächsten Zeitraums). */
  setManualRun(on: boolean) { if (this.activity.manualRun !== on) this.emit({ manualRun: on }); }

  /** Status für die Einstellungen: Server, Modelle, Fähigkeiten des gewählten Modells und RAM-Empfehlung. */
  async status(override?: Partial<LocalAISettings>): Promise<AIStatus & { capabilities: string[]; totalRAMGB: number; recommended: string; loaded: Record<string, number> }> {
    const s = { ...this.host.settings(), ...(override ?? {}) };
    const c = this.client(s);
    const st = await c.status();
    const installed = st.models.some((m) => sameModel(m.name, s.model));
    const caps = st.reachable && s.model && installed ? await c.capabilities(s.model) : [];
    const loaded = st.reachable ? await c.loaded() : {};
    const ram = Math.round(os.totalmem() / 1024 ** 3);
    return { ...st, capabilities: caps, totalRAMGB: ram, recommended: recommendModel(ram).id, loaded };
  }

  /** Fähigkeiten und Lesbarkeit aller installierten Ollama-Modelle (für die Einschätzung in der Liste). */
  async modelInfos(): Promise<Record<string, ModelInfo>> {
    const s = this.host.settings();
    if (s.provider !== "ollama") return {};
    const c = this.client(s);
    const st = await c.status();
    const out: Record<string, ModelInfo> = {};
    for (const m of st.models) { const i = await c.modelInfo(m.name); if (i) out[m.name] = i; }
    return out;
  }

  // ----- Modell-Vergleich -----

  private benchRunning = false;

  /**
   * Gibt jedem Modell dieselbe Probe-Unterlage (Text + Seitenbild) und bewertet die Antwort.
   * Die Hintergrund-Auswertung pausiert so lange; das gerade verwendete Modell kommt zuletzt und bleibt geladen.
   */
  async benchmark(models: string[]): Promise<BenchmarkResult[]> {
    if (this.benchRunning || !models.length || this.blocked("benchmark")) return this.activity.benchmark.results;
    const base = this.host.settings();
    const order = [...models.filter((m) => !sameModel(m, base.model)), ...models.filter((m) => sameModel(m, base.model))];
    const ctrl = new AbortController(); this.benchAbort = ctrl;
    this.benchRunning = true;
    this.refineAbort?.abort();
    // Ältere Ergebnisse anderer Modelle bleiben stehen; die verglichenen werden ersetzt.
    const before = this.activity.benchmark.results;
    const results: BenchmarkResult[] = before.filter((r) => !models.some((m) => sameModel(m, r.model)));
    let done = 0;
    const update = (step?: string) => this.emit({ benchmark: { running: this.benchRunning, step, done, total: order.length, results: [...results] } });
    try {
      for (const model of order) {
        if (ctrl.signal.aborted) break;
        update(model);
        const result = await this.benchmarkOne(model, base, sameModel(model, base.model), ctrl.signal);
        if (ctrl.signal.aborted) { await this.client(base).unload(model).catch(() => {}); break; }
        results.push(result);
        done++;
        this.host.saveBenchmark?.(results);
      }
    } finally {
      this.benchRunning = false; this.benchAbort = null;
      // Abgebrochen: Für nicht mehr getestete Modelle gilt das vorige Ergebnis weiter.
      results.push(...before.filter((r) => !results.some((x) => sameModel(x.model, r.model))));
      update(undefined);
      this.host.runFinished?.("benchmark");
      if (this.queue.length) void this.drain();
    }
    return results;
  }
  cancelBenchmark() { this.benchAbort?.abort(); }

  private async benchmarkOne(model: string, base: LocalAISettings, keepLoaded: boolean, signal: AbortSignal): Promise<BenchmarkResult> {
    // Große Modelle brauchen für die ausführlichen Aufgaben länger; nachts spielt das keine Rolle.
    const c = new LocalAIClient({ ...base, model }, undefined, 1_200_000);
    const info = await c.modelInfo(model);
    if (info && !info.readable) return { model, vision: false, error: `Lässt sich nicht laden${info.error ? `: ${info.error}` : ""}` };
    const vision = base.provider === "ollama" ? !!info?.capabilities.includes("vision") : true;
    let result: BenchmarkResult;
    try {
      const warm = await c.chatDetailed({ system: "Antworte knapp auf Deutsch.", prompt: "Antworte nur mit dem Wort: Bereit", maxTokens: 16 }, signal);
      const images = vision ? [await benchmarkSlideJPEG()] : undefined;
      const r = await c.chatDetailed({
        system: SYSTEM_PROMPT, prompt: notesPrompt({ documentTitle: BENCHMARK_TITLE, kind: "lecture", batch: benchmarkBatch(vision), part: 1, parts: 1, withOverview: true }),
        images, schema: NOTES_OVERVIEW_SCHEMA, maxTokens: 3000,
      }, signal);
      // Fragen wie im Modul-Chat: aus Auszügen antworten und belegen, bei fehlendem Stoff ehrlich bleiben; dazu Lernkarten.
      const system = chatSystemPrompt(BENCHMARK_CHAT_MODULE);
      const a = await c.chatDetailed({ system, prompt: benchmarkChatPrompt(BENCHMARK_ANSWER_QUESTION), maxTokens: 600, temperature: 0.3 }, signal);
      const h = await c.chatDetailed({ system, prompt: benchmarkChatPrompt(BENCHMARK_HONESTY_QUESTION), maxTokens: 500, temperature: 0.3 }, signal);
      // Ausführliche Lernkarten wie im Nachtlauf (Tiefenanalyse), mit Seitenbild.
      const k = await c.chatDetailed({
        system: SYSTEM_PROMPT, prompt: cardsPrompt({ moduleTitle: BENCHMARK_CHAT_MODULE, documentTitle: BENCHMARK_TITLE, batch: benchmarkBatch(vision), count: 6, existingFronts: [], depth: "deep" }),
        images, schema: CARDS_SCHEMA, maxTokens: 4000,
      }, signal);
      const ans = scoreAnswer(a.text);
      const cards = parseCards(k.text, benchmarkBatch(vision));
      const notes = parseNotes(r.text, benchmarkBatch(vision)), ov = parseOverview(r.text);
      const relevanceTexts = [...notes.summaries.filter((x): x is string => !!x), ...notes.keyPoints.map((x) => x.text), ...notes.terms.map((t) => `${t.term} ${t.explanation}`),
        ov.overview ?? "", ...ov.examFocus, ...cards.map((x) => `${x.front} ${x.back}`)];
      result = {
        model, score: scoreBenchmark(r.text, r.ms / 1000, vision),
        tasks: { ...ans, honesty: scoreHonesty(h.text), cards: scoreCards(cards), relevance: scoreRelevance(relevanceTexts), depth: scoreDepth(cards) }, answerMs: a.ms,
        ms: r.ms, loadMs: warm.ms, cardsMs: k.ms, tokensPerSecond: r.tokensPerSecond ?? a.tokensPerSecond, vision, testedAt: Date.now(),
      };
    } catch (e: any) {
      result = { model, vision, error: e?.message ?? String(e) };
    }
    if (!keepLoaded) await c.unload(model);
    return result;
  }

  /** Modell löschen (gibt Speicherplatz frei). */
  async deleteModel(model: string): Promise<{ ok: boolean; error?: string }> {
    const c = this.client({ ...this.host.settings(), provider: "ollama" });
    await c.unload(model);
    try { await c.delete(model); return { ok: true }; }
    catch (e: any) { return { ok: false, error: e?.message ?? String(e) }; }
  }

  /** Modell sofort aus dem Arbeitsspeicher nehmen. */
  async unloadModel(model: string): Promise<void> { await this.client().unload(model); }

  /** Testanfrage: misst die Antwortzeit mit dem gewählten Modell. */
  async test(): Promise<{ ok: boolean; ms: number; reply?: string; error?: string }> {
    const t0 = Date.now();
    try {
      const reply = await this.client().chat({ system: "Antworte kurz auf Deutsch.", prompt: "Sag in einem Satz, wofür ein Kondensator gut ist.", maxTokens: 80 });
      this.emit({ lastError: null });
      return { ok: true, ms: Date.now() - t0, reply: reply.trim().slice(0, 300) };
    } catch (e: any) { return { ok: false, ms: Date.now() - t0, error: e?.message ?? String(e) }; }
  }

  async pull(model: string): Promise<{ ok: boolean; error?: string }> {
    this.pullAbort?.abort();
    const ctrl = new AbortController(); this.pullAbort = ctrl;
    this.emit({ pull: { model, status: "Verbinde …" } });
    try {
      await this.client({ ...this.host.settings(), provider: "ollama" }).pull(model, (p) => this.emit({ pull: { model, status: p.status, fraction: p.fraction } }), ctrl.signal);
      this.emit({ pull: null, lastError: null });
      return { ok: true };
    } catch (e: any) {
      this.emit({ pull: null });
      return { ok: false, error: e?.message ?? String(e) };
    } finally { if (this.pullAbort === ctrl) this.pullAbort = null; }
  }
  cancelPull() { this.pullAbort?.abort(); }

  // ----- Hintergrund-Auswertung -----

  /** Modul vormerken (nach der Analyse, beim Start, nach Einstellungsänderung). */
  schedule(moduleID: string) {
    if (!this.enabled) return;
    if (!this.queue.includes(moduleID)) this.queue.push(moduleID);
    void this.drain();
  }
  scheduleAll(moduleIDs: string[]) { for (const id of moduleIDs) this.schedule(id); }

  /** Alle KI-Ergebnisse eines Moduls verwerfen und neu auswerten (z. B. nach Modellwechsel). */
  redo(moduleID: string) {
    const idx = this.host.loadIndex(moduleID);
    if (!idx) return;
    idx.documents = idx.documents.map(clearRefinement);
    this.host.saveIndex(idx); this.host.emitIndex(moduleID);
    for (const d of idx.documents) { this.failed.delete(d.id); if (this.host.store) ReplyJournal.remove(this.host.store, d.id); }
    this.schedule(moduleID);
  }

  stop() { this.stopped = true; this.setManualRun(false); this.queue = []; this.knowledgeQueue = []; this.refineAbort?.abort(); this.pullAbort?.abort(); }

  // ----- Modul-Wissen im Nachtlauf -----

  private queueKnowledge(moduleID: string) {
    if (!this.nightPlan || !this.host.settings().schedule.improveKnowledge || !this.host.knowledge) return;
    if (this.knowledgeWindow !== this.activity.scheduledUntil) { this.knowledgeWindow = this.activity.scheduledUntil; this.knowledgeDone.clear(); }
    if (!this.knowledgeDone.has(moduleID) && !this.knowledgeQueue.includes(moduleID) && this.knowledgeJob(moduleID)) this.knowledgeQueue.push(moduleID);
  }

  /** Stand der Auswertungen, aus dem das Modul-Wissen zuletzt entstand (Prüfsumme je Modul). */
  private static readonly KNOWLEDGE_STATE = "Cache/KI/modul-wissen.json";
  /** Was am Modul-Wissen zu tun ist; null, wenn sich seit dem letzten Mal nichts geändert hat oder es nichts zu verbessern gibt. */
  private knowledgeJob(moduleID: string): { text: string; material: string; state: string; idx: ModuleIndex; name: string } | null {
    const store = this.host.knowledge, idx = this.host.loadIndex(moduleID), mod = this.host.resolveModule(moduleID);
    if (!store || !idx || !mod) return null;
    const existing = store.read(moduleID), name = mod.name || "Modul";
    if (existing !== null ? isLean(existing) : !idx.documents.some((d) => d.kind === "lecture" || d.kind === "script" || d.kind === "exercise")) return null;
    const material = knowledgeMaterial(idx);
    if (!material) return null;
    const state = sha256Text(material);
    // Gelöschte `Modul.md` zählt als Änderung; fand die KI für ein Modul ohne Datei nichts, bleibt es dabei.
    if (this.host.store?.read<Record<string, string>>(AIService.KNOWLEDGE_STATE)?.[moduleID] === state + (existing === null ? "-" : "")) return null;
    return { text: existing ?? knowledgeSkeleton(name, moduleID, today()), material, state, idx, name };
  }

  /**
   * Kurzbeschreibung (nur Entwurf oder KI-Text) und belegte Notizen im keep-Bereich von `Modul.md` – nie auto-Abschnitte,
   * nie Verwaltungsordner. Module ohne Datei bekommen eine, wenn sie Lernstoff enthalten.
   */
  async improveKnowledge(moduleID: string): Promise<boolean> {
    this.knowledgeDone.add(moduleID);
    const store = this.host.knowledge, job = this.knowledgeJob(moduleID), date = today();
    if (!store || !job) return false;
    const { text, material, idx, name } = job;
    const s: LocalAISettings = { ...this.nightSettings(), preset: "thorough" };
    this.emit({ refining: { moduleID, done: 0, total: 0, currentFile: `Modul-Wissen: ${name}` } });
    let ctrl: AbortController | null = null;
    try {
      ctrl = this.beginRequest();
      this.used.add(s.model);
      const reply = await new LocalAIClient(s, undefined, 1_800_000).chat({
        system: SYSTEM_PROMPT, schema: IMPROVE_SCHEMA, maxTokens: 2400, temperature: 0.3,
        prompt: improvePrompt({ moduleTitle: name, knowledge: knowledgeDigest(text, 5000), material, existingNotes: keepBlock("notizen", text) ?? "", replaceSummary: summaryIsReplaceable(text) }),
      }, ctrl.signal);
      const imp = parseImprovement(reply, idx, s.model, date);
      // Datei erneut lesen: Nutzer oder „Merken“ könnten sie inzwischen geändert haben.
      const latest = store.read(moduleID) ?? text;
      const updated = applyingImprovement(imp, latest, s.model, date);
      if (updated !== latest) store.write(moduleID, updated);
      this.host.store?.write(AIService.KNOWLEDGE_STATE, { ...this.host.store.read<Record<string, string>>(AIService.KNOWLEDGE_STATE), [moduleID]: job.state + (store.read(moduleID) === null ? "-" : "") });
      this.host.log("info", `Modul-Wissen verbessert: ${imp.notes.length} Notiz(en)`);
      return updated !== latest;
    } catch (e: any) {
      if (e instanceof LocalAIError && (e.kind === "unreachable" || e.kind === "model")) { this.emit({ lastError: e.message }); this.knowledgeQueue = []; }
      // Unterbrochen (z. B. Netzteil weg): dieses Modul beim Weitermachen erneut.
      else if (e instanceof LocalAIError && e.kind === "cancelled") { this.knowledgeDone.delete(moduleID); if (!this.stopped) this.knowledgeQueue.push(moduleID); }
      else this.host.log("warn", `Modul-Wissen nicht verbessert: ${e?.message ?? e}`);
      return false;
    } finally { if (ctrl && this.refineAbort === ctrl) this.refineAbort = null; }
  }
  resume() { this.stopped = false; }
  /** Neuer Anlauf: frühere Fehler vergessen (Spiegel: `scheduleAllRefinements` auf dem Mac). */
  clearErrors() { this.failed.clear(); this.emit({ lastError: null }); }
  /** „Jetzt auswerten“: auch Dateien wieder versuchen, die nach mehreren Fehlern aufgegeben wurden. */
  retryFailed(moduleIDs: string[]) {
    this.clearErrors();
    for (const id of moduleIDs) {
      const idx = this.host.loadIndex(id);
      if (idx?.documents.some((d) => d.notes?.aiFailures)) { idx.documents = idx.documents.map((d) => withFailures(d, 0)); this.host.saveIndex(idx); }
    }
  }

  private async drain() {
    if (this.running) return;
    this.running = true;
    try {
      while (this.queue.length && this.enabled && !this.stopped) {
        // Geöffnetes Modul zuerst.
        const cur = this.host.currentModule();
        const i = cur ? this.queue.indexOf(cur) : -1;
        if (i > 0) { this.queue.splice(i, 1); this.queue.unshift(cur!); }
        const moduleID = this.queue[0];
        const finished = await this.refineNext(moduleID);
        if (finished) { this.queue.shift(); this.queueKnowledge(moduleID); }
        if (this.host.analysisBusy()) await new Promise((r) => setTimeout(r, 1500));
      }
      while (this.knowledgeQueue.length && this.nightPlan && this.enabled && !this.stopped) {
        if (this.benchRunning || this.cardsRunning) { await new Promise((r) => setTimeout(r, 1500)); continue; }
        await this.improveKnowledge(this.knowledgeQueue.shift()!);
      }
    } finally {
      this.running = false;
      this.emit({ refining: null });
      if (isConfigured(this.host.settings())) { this.used.add(this.host.settings().model); void this.unloadUsed(); }
      // Pausiert der Stromschutz den Lauf, hat `AppService` den Override schon beendet.
      this.host.runFinished?.("analysis");
    }
  }

  /** Wertet die nächste Datei eines Moduls aus. true = Modul fertig. */
  private async refineNext(moduleID: string): Promise<boolean> {
    const idx = this.host.loadIndex(moduleID);
    const mod = this.host.resolveModule(moduleID);
    if (!idx || !mod) return true;
    const plan = this.nightPlan, marks = this.annotationsOf(moduleID);
    const extra = (d: IndexedDocument) => needsNightWork(d, plan) || needsSupplement(d, marks(d));
    const doc = idx.documents.find((d) => this.isOpen(d, plan, marks));
    const p0 = refinementProgress(idx.documents);
    // Nachtarbeit und Ergänzungen an schon ausgewerteten Dateien zählen als noch offen.
    const open = idx.documents.filter((d) => !needsAIRefinement(d) && extra(d)).length;
    const prog = { done: Math.max(0, p0.done - open), total: p0.total };
    if (!doc) return true;
    while ((this.host.analysisBusy() || this.cardsRunning || this.benchRunning) && !this.stopped) await new Promise((r) => setTimeout(r, 1500));
    this.emit({ refining: { moduleID, done: prog.done, total: prog.total, currentFile: docTitle(doc) } });
    const journal = this.journal = this.host.store ? ReplyJournal.open(this.host.store, doc) : null;
    try {
      // Notizen neu, wenn noch keine da sind, ein anderes Modell nachgebessert wird oder die Tiefenanalyse fehlt.
      const redoNotes = needsAIRefinement(doc) || (!!plan && (needsPlanUpgrade(doc, plan) || (plan.deep && doc.notes?.aiDepth !== "deep")));
      const annotations = marks(doc);
      let updated = redoNotes ? await this.refineDocument(doc, mod.dir, plan && this.host.settings().schedule.deepAnalysis ? "deep" : "standard", annotations)
        : needsSupplement(doc, annotations) ? await this.supplementDocument(doc, mod.dir, mod.name, annotations) : doc;
      if (plan?.cards && updated.notes && (redoNotes || (updated.notes.aiCards === undefined && !isFinal(doc)))) {
        const cards = await this.prepareCards(updated, mod.dir, mod.name, annotations);
        updated = { ...updated, notes: { ...updated.notes!, aiCards: cards, aiCardsModel: this.nightSettings().model } };
      }
      // Datei könnte sich zwischenzeitlich geändert haben: nur übernehmen, wenn der Fingerabdruck noch passt.
      const fresh = this.host.loadIndex(moduleID);
      if (!fresh) return true;
      const k = fresh.documents.findIndex((d) => d.id === doc.id);
      const now = fresh.documents[k];
      if (now && now.fingerprint.size === doc.fingerprint.size && now.fingerprint.modifiedAt === doc.fingerprint.modifiedAt) fresh.documents[k] = withFailures(updated, 0);
      // Neues Datum oder neuer Name, aber gleicher Inhalt (z. B. iCloud): Das Ergebnis gilt weiter.
      else if (now && now.contentHash && now.contentHash === doc.contentHash && now.analyzedAt === doc.analyzedAt) fresh.documents[k] = withFailures({ ...now, notes: updated.notes }, 0);
      else return false;
      this.host.saveIndex(fresh); this.host.emitIndex(moduleID);
      if (this.host.store) ReplyJournal.remove(this.host.store, doc.id);
      this.runStats.refined++;
      this.emit({ lastError: null });
    } catch (e: any) {
      if (e instanceof LocalAIError && (e.kind === "unreachable" || e.kind === "model")) {
        // Server aus oder Modell fehlt: nicht jede Datei einzeln scheitern lassen.
        this.emit({ lastError: e.message });
        this.host.log("warn", `Lokale KI: ${e.message}`);
        this.queue = [];
        return true;
      }
      // Angehalten: Warteschlange ist schon leer. Vom Modell-Vergleich oder Stromschutz unterbrochen: dieselbe Datei später erneut
      // (`drain` hört auf, solange die KI nicht laufen darf).
      if (e instanceof LocalAIError && e.kind === "cancelled") return this.stopped;
      this.failed.add(doc.id);
      journal?.dropLast();
      const latest = this.host.loadIndex(moduleID), at = latest?.documents.findIndex((d) => d.id === doc.id && d.contentHash === doc.contentHash) ?? -1;
      if (latest && at >= 0) { latest.documents[at] = withFailures(latest.documents[at], (latest.documents[at].notes?.aiFailures ?? 0) + 1); this.host.saveIndex(latest); }
      this.runStats.failed++;
      this.host.log("warn", `KI-Auswertung übersprungen: ${e?.message ?? e}`);
    } finally { this.journal = null; }
    return false;
  }

  /** Zwischenstand der gerade ausgewerteten Datei. */
  private journal: ReplyJournal | null = null;
  private withJournal(c: LocalAIClient): LocalAIClient { c.memory = this.journal; return c; }

  /** Einstellungen und Client für die Hintergrund-Auswertung. */
  private refineClient(): { s: LocalAISettings; c: LocalAIClient } {
    const configured = this.host.settings();
    // Im geplanten Durchlauf: Nachtmodell und auf Wunsch gründlich (Zeit spielt nachts keine Rolle).
    const night = this.activity.scheduledUntil !== null;
    const s: LocalAISettings = night ? { ...this.nightSettings(configured), ...(configured.schedule.thorough || configured.schedule.deepAnalysis ? { preset: "thorough" as const } : {}) } : configured;
    this.used.add(s.model);
    // Nachts dürfen große Modelle sich Zeit lassen.
    return { s, c: this.withJournal(new LocalAIClient(s, undefined, night ? 1_800_000 : 300_000)) };
  }

  /**
   * Neue Markierungen/Kommentare in einer schon ausgewerteten Datei: nur die betroffenen Seiten ansehen und anhängen,
   * was dazu fehlt (Stichpunkte, Begriffe und – falls es vorbereitete Karten gibt – Karten). Spiegel: `LocalAIEngine.supplement`.
   */
  async supplementDocument(doc: IndexedDocument, moduleDir: string, moduleTitle: string, annotations: DocAnnotations): Promise<IndexedDocument> {
    const { s, c } = this.refineClient();
    const caps = await c.capabilities();
    const vision = s.vision && (s.provider !== "ollama" || caps.length === 0 || caps.includes("vision"));
    const ctrl = this.beginRequest();
    const src = await aiSource({ filePath: path.join(moduleDir, ...doc.relativePath.split("/")), type: doc.fileType, sections: supplementSpecs(doc, newAnnotationKeys(doc, annotations)), vision, tuning: tuningOf(s) });
    const results: NotesResult[] = [], cards: AICard[] = [], prepared = doc.notes?.aiCards;
    for (const b of attachHints(annotations, src.batches)) {
      if (this.stopped) throw new LocalAIError("Abgebrochen", "cancelled");
      const images = b.imagePages.map((p) => src.images[p]).filter(Boolean);
      const pages = new Set(b.sections.map((x) => x.firstPage));
      // Vorhandene Stichpunkte der betroffenen Themen nennen.
      const touched = sectionSpecs(doc).filter((x) => [...pages].some((p) => x.firstPage <= p && p <= x.lastPage));
      const near = (p: number) => pages.has(p) || touched.some((x) => x.firstPage <= p && p <= x.lastPage);
      const existing = (doc.notes?.aiKeyPoints ?? []).filter((k) => near(k.pageIndex)).map((k) => k.text);
      results.push(new AIGrounding(b).notes(parseNotes(await c.chat({ system: SYSTEM_PROMPT, prompt: supplementPrompt({ documentTitle: docTitle(doc), kind: doc.kind ?? "other", batch: b, existing }), images, schema: NOTES_SCHEMA, maxTokens: 2000 }, ctrl.signal), b)));
      if (!prepared) continue;
      const fronts = [...prepared.filter((k) => near(k.pageIndex ?? 0)).map((k) => k.front), ...cards.map((k) => k.front)];
      cards.push(...new AIGrounding(b).cards(parseCards(await c.chat({ system: SYSTEM_PROMPT, prompt: cardsPrompt({ moduleTitle, documentTitle: docTitle(doc), batch: b, count: b.sections.length, existingFronts: fronts, depth: "deep" }), images, schema: CARDS_SCHEMA, maxTokens: 3000, temperature: 0.3 }, ctrl.signal), b)));
    }
    return applySupplement(doc, results, cards, annotationKeys(annotations), randomUUID);
  }

  /**
   * Eine Datei auswerten: Abschnitte (mit Seitenbildern) → Kurzfassungen, Stichpunkte, Begriffe → Überblick.
   * Markierungen und Kommentare (`annotations`) gehen als Hinweise mit.
   */
  async refineDocument(doc: IndexedDocument, moduleDir: string, depth: Depth = "standard", annotations: DocAnnotations = emptyDoc()): Promise<IndexedDocument> {
    const { s, c } = this.refineClient();
    const deep = depth === "deep", factor = deep ? 2 : 1;
    const caps = await c.capabilities();
    const vision = s.vision && (s.provider !== "ollama" || caps.length === 0 || caps.includes("vision"));
    const ctrl = this.beginRequest();
    const file = path.join(moduleDir, ...doc.relativePath.split("/"));
    const src = await aiSource({ filePath: file, type: doc.fileType, sections: sectionSpecs(doc), vision, tuning: tuningOf(s) });
    const title = docTitle(doc), kind = doc.kind ?? "other";
    const batches = attachHints(annotations, src.batches);
    const finish = (d: IndexedDocument): IndexedDocument => { const x = withDepth(d, depth); return x.notes ? { ...x, notes: { ...x.notes, aiAnnotationKeys: annotationKeys(annotations) } } : x; };
    if (doc.fileType === "image") {
      const img = src.images[0];
      const r = parseImage(await c.chat({ system: SYSTEM_PROMPT, prompt: imagePrompt({ fileTitle: title, ocrText: src.ocrText, hints: batches[0]?.sections[0]?.hints }), images: img ? [img] : undefined, schema: IMAGE_SCHEMA, maxTokens: 1200 }, ctrl.signal));
      const results: NotesResult[] = [{ summaries: [r.overview], keyPoints: r.keyPoints.filter((x) => !isNoiseLine(x)).map((text) => ({ text, pageIndex: 0 })), terms: r.terms.map((t) => ({ ...t, pageIndex: 0 })) }];
      const out = applyRefinement(doc, { sections: src.batches.flatMap((b) => b.sections), results, overview: r.overview, examFocus: [], model: s.model }, new Date(), randomUUID);
      return finish(out);
    }
    const results: NotesResult[] = [];
    // Passt die Unterlage in einen Aufruf, kommt der Überblick gleich mit (eine Anfrage weniger, deutlich schneller).
    const single = batches.length === 1;
    let overview: string | null = null, examFocus: string[] = [];
    for (let i = 0; i < batches.length; i++) {
      const b = batches[i];
      const images = b.imagePages.map((p) => src.images[p]).filter(Boolean);
      const text = await c.chat({ system: SYSTEM_PROMPT, prompt: notesPrompt({ documentTitle: title, kind, batch: b, part: i + 1, parts: batches.length, withOverview: single, depth }), images, schema: single ? NOTES_OVERVIEW_SCHEMA : NOTES_SCHEMA, maxTokens: (single ? 3000 : 2400) * factor }, ctrl.signal);
      results.push(new AIGrounding(b).notes(parseNotes(text, b)));
      if (single) { const o = parseOverview(text); overview = o.overview; examFocus = o.examFocus; }
      if (this.stopped) throw new LocalAIError("Abgebrochen", "cancelled");
    }
    const sections = src.batches.flatMap((b) => b.sections);
    const summaries = sections.map((sec, i) => ({ title: sec.title, summary: results.flatMap((r) => r.summaries)[i] ?? "" })).filter((x) => x.summary);
    if (!single && summaries.length) {
      const o = parseOverview(await c.chat({ system: SYSTEM_PROMPT, prompt: overviewPrompt({ documentTitle: title, kind, summaries, depth }), schema: OVERVIEW_SCHEMA, maxTokens: deep ? 1600 : 900 }, ctrl.signal));
      overview = o.overview; examFocus = o.examFocus;
    }
    return finish(applyRefinement(doc, { sections, results, overview, examFocus, model: s.model }, new Date(), randomUUID));
  }

  /** Nachtlauf: ausführliche Lernkarten einer Datei vorbereiten (landen in `notes.aiCards`, nicht im Stapel). */
  private async prepareCards(doc: IndexedDocument, moduleDir: string, moduleTitle: string, annotations: DocAnnotations): Promise<AICard[]> {
    const s = this.nightSettings();
    const c = this.withJournal(new LocalAIClient(s, undefined, 1_800_000));
    const caps = await c.capabilities();
    const vision = s.vision && (s.provider !== "ollama" || caps.length === 0 || caps.includes("vision"));
    const ctrl = this.beginRequest();
    const src = await aiSource({ filePath: path.join(moduleDir, ...doc.relativePath.split("/")), type: doc.fileType, sections: sectionSpecs(doc), vision, tuning: tuningOf(s) });
    const wanted = preparedCardCount(doc);
    const total = Math.max(1, src.batches.reduce((n, x) => n + x.sections.length, 0));
    const out: AICard[] = []; const fronts: string[] = [];
    for (const b of attachHints(annotations, src.batches)) {
      if (this.stopped) throw new LocalAIError("Abgebrochen", "cancelled");
      const share = Math.max(2, Math.round(wanted * b.sections.length / total));
      const images = b.imagePages.map((p) => src.images[p]).filter(Boolean);
      const text = await c.chat({ system: SYSTEM_PROMPT, prompt: cardsPrompt({ moduleTitle, documentTitle: docTitle(doc), batch: b, count: share, existingFronts: fronts, depth: "deep" }), images, schema: CARDS_SCHEMA, maxTokens: 6000, temperature: 0.3 }, ctrl.signal);
      for (const card of new AIGrounding(b).cards(parseCards(text, b))) { out.push(card); fronts.push(card.front); }
    }
    return out;
  }

  // ----- Auf Abruf -----

  async explain(moduleID: string, topicID: string): Promise<string | null> {
    const s = this.host.settings();
    if (!isConfigured(s) || !s.explanations) return null;
    const idx = this.host.loadIndex(moduleID), mod = this.host.resolveModule(moduleID);
    if (!idx || !mod) return null;
    for (const d of idx.documents) {
      const t = flat(d.topics).find((x) => x.id === topicID);
      if (!t) continue;
      if (t.aiExplanation) return t.aiExplanation;
      const end = Math.max(t.pageIndex, t.endPageIndex ?? t.pageIndex);
      const c = this.client(forRole(s, "chat"));
      const caps = await c.capabilities();
      // Mit Bildverständnis gehen Seiten des Themas mit Abbildungen, Diagrammen oder Scans als Bild mit.
      const vision = s.vision && (s.provider !== "ollama" || caps.length === 0 || caps.includes("vision"));
      const tuning = tuningOf(s);
      const src = await aiSource({ filePath: path.join(mod.dir, ...d.relativePath.split("/")), type: d.fileType, sections: [{ title: t.title, firstPage: t.pageIndex, lastPage: end }], vision, tuning });
      const imagePages = src.batches.flatMap((b) => b.imagePages).filter((p) => src.images[p]).slice(0, tuning.imagesPerCall);
      const text = (await c.chat({
        system: SYSTEM_PROMPT.replace("- Antworte ausschließlich mit JSON im verlangten Format.", ""),
        prompt: explanationPrompt({ topicTitle: t.title, keyPoints: t.keyPoints.map((k) => k.text), sourceText: src.batches.map((b) => b.sections.map((x) => x.text).join("\n")).join("\n"), imagePages,
          hints: hintText(annotationHints(this.annotationsOf(moduleID)(d)), { first: t.pageIndex, last: end }) }),
        images: imagePages.length ? imagePages.map((p) => src.images[p]) : undefined, maxTokens: 600,
      })).trim();
      if (text.length < 20) return null;
      const update = (ts: Topic[]): Topic[] => ts.map((x) => (x.id === topicID ? { ...x, aiExplanation: text } : { ...x, subtopics: update(x.subtopics) }));
      const fresh = this.host.loadIndex(moduleID);
      if (fresh) { fresh.documents = fresh.documents.map((dd) => (dd.id === d.id ? { ...dd, topics: update(dd.topics) } : dd)); this.host.saveIndex(fresh); this.host.emitIndex(moduleID); }
      return text;
    }
    return null;
  }

  /**
   * Lernkarten aus den Unterlagen eines Moduls. `documentPaths` leer = alle Dateien (ohne Organisatorisches).
   * `perDocument` = ungefähre Kartenzahl je Datei (sonst nach Seitenzahl). Fortschritt über `onProgress`.
   * `onlyPrepared` = nur Karten aus dem Nachtlauf, ohne Anfrage an das Modell. Abbruch liefert das bis dahin Erzeugte.
   */
  async generateCards(moduleID: string, o: { documentPaths?: string[]; perDocument?: number; focus?: string; existingFronts?: string[]; onlyPrepared?: boolean }, onProgress: (done: number, total: number, file?: string) => void): Promise<{ cards: AICardResult[]; errors: string[] }> {
    const s = this.host.settings();
    if (!isConfigured(s)) throw new LocalAIError("Lokale KI ist nicht eingerichtet", "model");
    // Vorbereitete Karten brauchen kein Modell und damit auch kein Netzteil.
    const denied = () => { const b = o.onlyPrepared ? null : this.blocked("cards"); return b && `Angehalten: ${powerText(b, this.activity.power.percent)}`; };
    const no = denied();
    if (no) return { cards: [], errors: [no] };
    const idx = this.host.loadIndex(moduleID), mod = this.host.resolveModule(moduleID);
    if (!idx || !mod) return { cards: [], errors: ["Modul nicht analysiert"] };
    const docs = idx.documents.filter((d) => !d.failed && d.pageCount > 0 && d.kind !== "organisational" && (!o.documentPaths?.length || o.documentPaths.includes(d.relativePath)));
    const c = this.client(s);
    const caps = o.onlyPrepared ? [] : await c.capabilities();
    const vision = s.vision && (s.provider !== "ollama" || caps.length === 0 || caps.includes("vision"));
    const out: AICardResult[] = []; const errors: string[] = [];
    const fronts = [...(o.existingFronts ?? [])];
    const ctrl = new AbortController(); this.cardsAbort = ctrl;
    this.cardsRunning = true;
    try {
    for (let i = 0; i < docs.length; i++) {
      const stop = denied();
      if (stop) { errors.push(stop); break; }
      const d = docs[i];
      onProgress(i, docs.length, docTitle(d));
      try {
        const wanted = o.perDocument ?? Math.min(30, Math.max(4, Math.round(d.pageCount * 0.6)));
        // Vorbereitete Karten aus dem Nachtlauf kommen ohne Wartezeit (nur ohne Schwerpunkt).
        const prepared = o.focus?.trim() && !o.onlyPrepared ? null : unusedPrepared(d, fronts);
        if (prepared?.length) {
          for (const card of prepared.slice(0, o.perDocument ?? prepared.length)) { out.push({ ...card, documentPath: d.relativePath, documentTitle: docTitle(d) }); fronts.push(card.front); }
          continue;
        }
        if (o.onlyPrepared) continue;
        const src = await aiSource({ filePath: path.join(mod.dir, ...d.relativePath.split("/")), type: d.fileType, sections: sectionSpecs(d), vision, tuning: tuningOf(this.host.settings()) });
        for (const b of attachHints(this.annotationsOf(moduleID)(d), src.batches)) {
          const share = Math.max(2, Math.round(wanted * (b.sections.length / Math.max(1, src.batches.reduce((n, x) => n + x.sections.length, 0)))));
          const images = b.imagePages.map((p) => src.images[p]).filter(Boolean);
          const text = await c.chat({ system: SYSTEM_PROMPT, prompt: cardsPrompt({ moduleTitle: mod.name, documentTitle: docTitle(d), batch: b, count: share, focus: o.focus, existingFronts: fronts }), images, schema: CARDS_SCHEMA, maxTokens: 3000, temperature: 0.3 }, ctrl.signal);
          for (const card of new AIGrounding(b).cards(parseCards(text, b))) { out.push({ ...card, documentPath: d.relativePath, documentTitle: docTitle(d) }); fronts.push(card.front); }
        }
      } catch (e: any) {
        if (e instanceof LocalAIError && e.kind === "cancelled") { const why = denied(); if (why) errors.push(why); break; }
        if (e instanceof LocalAIError && (e.kind === "unreachable" || e.kind === "model")) { errors.push(e.message); break; }
        errors.push(`${docTitle(d)}: ${e?.message ?? e}`);
      }
    }
    } finally { this.cardsRunning = false; if (this.cardsAbort === ctrl) this.cardsAbort = null; }
    onProgress(docs.length, docs.length);
    if (!this.running && !o.onlyPrepared) void c.unload().catch(() => {});
    if (!o.onlyPrepared) this.host.runFinished?.("cards");
    return { cards: out, errors };
  }

  cancelCards() { this.cardsAbort?.abort(); }
}
