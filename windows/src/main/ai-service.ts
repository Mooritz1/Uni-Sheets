// Optionale lokale KI im Hauptprozess: Status, Modell-Download, Auswertung der Dateien im Hintergrund,
// Erklärungen auf Abruf und Lernkarten. Spiegel: UniSheets/LocalAI/LocalAICoordinator.swift.
// Es geht nichts ins Internet: alle Anfragen gehen an den eingestellten lokalen Server (Ollama, LM Studio …).
import os from "node:os";
import path from "node:path";
import { randomUUID } from "node:crypto";
import {
  CARDS_SCHEMA, IMAGE_SCHEMA, LocalAIClient, LocalAIError, NOTES_OVERVIEW_SCHEMA, NOTES_SCHEMA, OVERVIEW_SCHEMA, SYSTEM_PROMPT,
  applyRefinement, cardsPrompt, clearRefinement, explanationPrompt, imagePrompt, isConfigured, needsAIRefinement, notesPrompt, overviewPrompt,
  parseCards, parseImage, parseNotes, parseOverview, recommendModel, refinementProgress, sameModel, sectionSpecs, tuningOf, allowsRefinement,
  BENCHMARK_TITLE, benchmarkBatch, scoreBenchmark, forRole,
  BENCHMARK_CHAT_MODULE, BENCHMARK_ANSWER_QUESTION, BENCHMARK_HONESTY_QUESTION, benchmarkChatPrompt, chatSystemPrompt, scoreAnswer, scoreCards, scoreHonesty,
  type AICard, type AIStatus, type BenchmarkResult, type LocalAISettings, type ModelInfo, type NotesResult,
} from "../core/localai";
import { benchmarkSlideJPEG } from "./benchmark-slide";
import type { IndexedDocument, ModuleIndex, Topic } from "../core/types";
import { aiSource } from "./extraction-client";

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
}

/** Datei wurde tagsüber von einem anderen Modell ausgewertet als dem Nachtmodell. */
export function needsNightUpgrade(doc: IndexedDocument, nightModel: string | null): boolean {
  if (!nightModel || !doc.notes?.aiRefinedAt || !doc.notes.aiModel || doc.failed) return false;
  return doc.notes.aiModel !== "Apple Intelligence" && !sameModel(doc.notes.aiModel, nightModel);
}

export interface AICardResult extends AICard { documentPath: string; documentTitle: string }

const docTitle = (d: IndexedDocument) => d.displayTitle || d.title || path.basename(d.relativePath);
const flat = (ts: Topic[]): Topic[] => ts.flatMap((t) => [t, ...flat(t.subtopics)]);

export class AIService {
  activity: AIActivity = { refining: null, pull: null, lastError: null, scheduledUntil: null, manualRun: false, benchmark: { running: false, done: 0, total: 0, results: [] } };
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

  constructor(private host: AIHost) {
    const saved = host.loadBenchmark?.();
    if (Array.isArray(saved)) this.activity.benchmark.results = saved.filter((r) => r && typeof r.model === "string");
  }

  /** Im geplanten Durchlauf mit eigenem Nachtmodell: Modell, auf das tagsüber ausgewertete Dateien gehoben werden. */
  private get nightUpgradeModel(): string | null {
    const s = this.host.settings();
    if (this.activity.scheduledUntil === null || !s.schedule.upgradeToNightModel || !s.nightModel || sameModel(s.nightModel, s.model)) return null;
    return s.nightModel;
  }
  private needsWork(d: IndexedDocument) { return needsAIRefinement(d) || needsNightUpgrade(d, this.nightUpgradeModel); }

  private client(s = this.host.settings()) { return new LocalAIClient(s); }
  private emit(patch: Partial<AIActivity>) { this.activity = { ...this.activity, ...patch }; this.host.emitActivity(this.activity); }
  private get enabled() {
    const s = this.host.settings();
    return isConfigured(s) && s.notes && (this.activity.manualRun || allowsRefinement(s.schedule, new Date()));
  }
  /** Läuft gerade eine Hintergrund-Auswertung? */
  get busy() { return this.running; }
  /** Geplanten Durchlauf beginnen (bis `until`) bzw. beenden (null). */
  setScheduled(until: number | null) { this.emit({ scheduledUntil: until, ...(until === null ? { manualRun: false } : {}) }); }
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
    if (this.benchRunning || !models.length) return this.activity.benchmark.results;
    const base = this.host.settings();
    const order = [...models.filter((m) => !sameModel(m, base.model)), ...models.filter((m) => sameModel(m, base.model))];
    const ctrl = new AbortController(); this.benchAbort = ctrl;
    this.benchRunning = true;
    this.refineAbort?.abort();
    // Ältere Ergebnisse anderer Modelle bleiben stehen; die verglichenen werden ersetzt.
    const results: BenchmarkResult[] = this.activity.benchmark.results.filter((r) => !models.some((m) => sameModel(m, r.model)));
    let done = 0;
    const update = (step?: string) => this.emit({ benchmark: { running: this.benchRunning, step, done, total: order.length, results: [...results] } });
    try {
      for (const model of order) {
        if (ctrl.signal.aborted) break;
        update(model);
        results.push(await this.benchmarkOne(model, base, sameModel(model, base.model), ctrl.signal));
        done++;
        this.host.saveBenchmark?.(results);
      }
    } finally {
      this.benchRunning = false; this.benchAbort = null;
      update(undefined);
      if (this.queue.length) void this.drain();
    }
    return results;
  }
  cancelBenchmark() { this.benchAbort?.abort(); }

  private async benchmarkOne(model: string, base: LocalAISettings, keepLoaded: boolean, signal: AbortSignal): Promise<BenchmarkResult> {
    const c = this.client({ ...base, model });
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
      const k = await c.chatDetailed({
        system: SYSTEM_PROMPT, prompt: cardsPrompt({ moduleTitle: BENCHMARK_CHAT_MODULE, documentTitle: BENCHMARK_TITLE, batch: benchmarkBatch(false), count: 4, existingFronts: [] }),
        schema: CARDS_SCHEMA, maxTokens: 1500,
      }, signal);
      const ans = scoreAnswer(a.text);
      result = {
        model, score: scoreBenchmark(r.text, r.ms / 1000, vision), tasks: { ...ans, honesty: scoreHonesty(h.text), cards: scoreCards(k.text) }, answerMs: a.ms,
        ms: r.ms, loadMs: warm.ms, tokensPerSecond: r.tokensPerSecond ?? a.tokensPerSecond, vision, testedAt: Date.now(),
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
    for (const d of idx.documents) this.failed.delete(d.id);
    this.schedule(moduleID);
  }

  stop() { this.stopped = true; this.setManualRun(false); this.queue = []; this.refineAbort?.abort(); this.pullAbort?.abort(); }
  resume() { this.stopped = false; }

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
        if (finished) this.queue.shift();
        if (this.host.analysisBusy()) await new Promise((r) => setTimeout(r, 1500));
      }
    } finally {
      this.running = false;
      this.emit({ refining: null });
      if (isConfigured(this.host.settings())) void this.client().unload().catch(() => {});
    }
  }

  /** Wertet die nächste Datei eines Moduls aus. true = Modul fertig. */
  private async refineNext(moduleID: string): Promise<boolean> {
    const idx = this.host.loadIndex(moduleID);
    const mod = this.host.resolveModule(moduleID);
    if (!idx || !mod) return true;
    const doc = idx.documents.find((d) => this.needsWork(d) && !this.failed.has(d.id));
    const prog = refinementProgress(idx.documents);
    if (!doc) return true;
    while ((this.host.analysisBusy() || this.cardsRunning || this.benchRunning) && !this.stopped) await new Promise((r) => setTimeout(r, 1500));
    this.emit({ refining: { moduleID, done: prog.done, total: prog.total, currentFile: docTitle(doc) } });
    try {
      const updated = await this.refineDocument(doc, mod.dir);
      // Datei könnte sich zwischenzeitlich geändert haben: nur übernehmen, wenn der Fingerabdruck noch passt.
      const fresh = this.host.loadIndex(moduleID);
      if (!fresh) return true;
      const k = fresh.documents.findIndex((d) => d.id === doc.id && d.fingerprint.size === doc.fingerprint.size && d.fingerprint.modifiedAt === doc.fingerprint.modifiedAt);
      if (k >= 0) { fresh.documents[k] = updated; this.host.saveIndex(fresh); this.host.emitIndex(moduleID); }
      this.emit({ lastError: null });
    } catch (e: any) {
      if (e instanceof LocalAIError && (e.kind === "unreachable" || e.kind === "model")) {
        // Server aus oder Modell fehlt: nicht jede Datei einzeln scheitern lassen.
        this.emit({ lastError: e.message });
        this.host.log("warn", `Lokale KI: ${e.message}`);
        this.queue = [];
        return true;
      }
      // Vom Modell-Vergleich unterbrochen: dieselbe Datei danach erneut.
      if (e instanceof LocalAIError && e.kind === "cancelled" && this.benchRunning) return false;
      if (e instanceof LocalAIError && e.kind === "cancelled") { this.queue = []; return true; }
      this.failed.add(doc.id);
      this.host.log("warn", `KI-Auswertung übersprungen: ${e?.message ?? e}`);
    }
    return false;
  }

  /** Eine Datei auswerten: Abschnitte (mit Seitenbildern) → Kurzfassungen, Stichpunkte, Begriffe → Überblick. */
  async refineDocument(doc: IndexedDocument, moduleDir: string): Promise<IndexedDocument> {
    const configured = this.host.settings();
    // Im geplanten Durchlauf: Nachtmodell und auf Wunsch gründlich (Zeit spielt nachts keine Rolle).
    const night = this.activity.scheduledUntil !== null;
    const s: LocalAISettings = night ? { ...forRole(configured, "night"), ...(configured.schedule.thorough ? { preset: "thorough" as const } : {}) } : configured;
    const c = this.client(s);
    const caps = await c.capabilities();
    const vision = s.vision && (s.provider !== "ollama" || caps.length === 0 || caps.includes("vision"));
    const ctrl = new AbortController(); this.refineAbort = ctrl;
    const file = path.join(moduleDir, ...doc.relativePath.split("/"));
    const src = await aiSource({ filePath: file, type: doc.fileType, sections: sectionSpecs(doc), vision, tuning: tuningOf(s) });
    const title = docTitle(doc), kind = doc.kind ?? "other";
    if (doc.fileType === "image") {
      const img = src.images[0];
      const r = parseImage(await c.chat({ system: SYSTEM_PROMPT, prompt: imagePrompt({ fileTitle: title, ocrText: src.ocrText }), images: img ? [img] : undefined, schema: IMAGE_SCHEMA, maxTokens: 1200 }, ctrl.signal));
      const results: NotesResult[] = [{ summaries: [r.overview], keyPoints: r.keyPoints.map((text) => ({ text, pageIndex: 0 })), terms: r.terms.map((t) => ({ ...t, pageIndex: 0 })) }];
      return applyRefinement(doc, { sections: src.batches.flatMap((b) => b.sections), results, overview: r.overview, examFocus: [], model: s.model }, new Date(), randomUUID);
    }
    const results: NotesResult[] = [];
    // Passt die Unterlage in einen Aufruf, kommt der Überblick gleich mit (eine Anfrage weniger, deutlich schneller).
    const single = src.batches.length === 1;
    let overview: string | null = null, examFocus: string[] = [];
    for (let i = 0; i < src.batches.length; i++) {
      const b = src.batches[i];
      const images = b.imagePages.map((p) => src.images[p]).filter(Boolean);
      const text = await c.chat({ system: SYSTEM_PROMPT, prompt: notesPrompt({ documentTitle: title, kind, batch: b, part: i + 1, parts: src.batches.length, withOverview: single }), images, schema: single ? NOTES_OVERVIEW_SCHEMA : NOTES_SCHEMA, maxTokens: single ? 3000 : 2400 }, ctrl.signal);
      results.push(parseNotes(text, b));
      if (single) { const o = parseOverview(text); overview = o.overview; examFocus = o.examFocus; }
      if (this.stopped) throw new LocalAIError("Abgebrochen", "cancelled");
    }
    const sections = src.batches.flatMap((b) => b.sections);
    const summaries = sections.map((sec, i) => ({ title: sec.title, summary: results.flatMap((r) => r.summaries)[i] ?? "" })).filter((x) => x.summary);
    if (!single && summaries.length) {
      const o = parseOverview(await c.chat({ system: SYSTEM_PROMPT, prompt: overviewPrompt({ documentTitle: title, kind, summaries }), schema: OVERVIEW_SCHEMA, maxTokens: 900 }, ctrl.signal));
      overview = o.overview; examFocus = o.examFocus;
    }
    return applyRefinement(doc, { sections, results, overview, examFocus, model: s.model }, new Date(), randomUUID);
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
        prompt: explanationPrompt({ topicTitle: t.title, keyPoints: t.keyPoints.map((k) => k.text), sourceText: src.batches.map((b) => b.sections.map((x) => x.text).join("\n")).join("\n"), imagePages }),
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
   */
  async generateCards(moduleID: string, o: { documentPaths?: string[]; perDocument?: number; focus?: string; existingFronts?: string[] }, onProgress: (done: number, total: number, file?: string) => void): Promise<{ cards: AICardResult[]; errors: string[] }> {
    const s = this.host.settings();
    if (!isConfigured(s)) throw new LocalAIError("Lokale KI ist nicht eingerichtet", "model");
    const idx = this.host.loadIndex(moduleID), mod = this.host.resolveModule(moduleID);
    if (!idx || !mod) return { cards: [], errors: ["Modul nicht analysiert"] };
    const docs = idx.documents.filter((d) => !d.failed && d.pageCount > 0 && d.kind !== "organisational" && (!o.documentPaths?.length || o.documentPaths.includes(d.relativePath)));
    const c = this.client(s);
    const caps = await c.capabilities();
    const vision = s.vision && (s.provider !== "ollama" || caps.length === 0 || caps.includes("vision"));
    const out: AICardResult[] = []; const errors: string[] = [];
    const fronts = [...(o.existingFronts ?? [])];
    const ctrl = new AbortController(); this.cardsAbort = ctrl;
    this.cardsRunning = true;
    try {
    for (let i = 0; i < docs.length; i++) {
      const d = docs[i];
      onProgress(i, docs.length, docTitle(d));
      try {
        const src = await aiSource({ filePath: path.join(mod.dir, ...d.relativePath.split("/")), type: d.fileType, sections: sectionSpecs(d), vision, tuning: tuningOf(this.host.settings()) });
        const wanted = o.perDocument ?? Math.min(30, Math.max(4, Math.round(d.pageCount * 0.6)));
        for (const b of src.batches) {
          const share = Math.max(2, Math.round(wanted * (b.sections.length / Math.max(1, src.batches.reduce((n, x) => n + x.sections.length, 0)))));
          const images = b.imagePages.map((p) => src.images[p]).filter(Boolean);
          const text = await c.chat({ system: SYSTEM_PROMPT, prompt: cardsPrompt({ moduleTitle: mod.name, documentTitle: docTitle(d), batch: b, count: share, focus: o.focus, existingFronts: fronts }), images, schema: CARDS_SCHEMA, maxTokens: 3000, temperature: 0.3 }, ctrl.signal);
          for (const card of parseCards(text, b)) { out.push({ ...card, documentPath: d.relativePath, documentTitle: docTitle(d) }); fronts.push(card.front); }
        }
      } catch (e: any) {
        if (e instanceof LocalAIError && (e.kind === "unreachable" || e.kind === "cancelled" || e.kind === "model")) throw e;
        errors.push(`${docTitle(d)}: ${e?.message ?? e}`);
      }
    }
    } finally { this.cardsRunning = false; if (this.cardsAbort === ctrl) this.cardsAbort = null; }
    onProgress(docs.length, docs.length);
    if (!this.running) void c.unload().catch(() => {});
    return { cards: out, errors };
  }

  cancelCards() { this.cardsAbort?.abort(); }
}
