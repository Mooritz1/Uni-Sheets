// Optionale lokale KI im Hauptprozess: Status, Modell-Download, Auswertung der Dateien im Hintergrund,
// Erklärungen auf Abruf und Lernkarten. Spiegel: UniSheets/LocalAI/LocalAICoordinator.swift.
// Es geht nichts ins Internet: alle Anfragen gehen an den eingestellten lokalen Server (Ollama, LM Studio …).
import os from "node:os";
import path from "node:path";
import { randomUUID } from "node:crypto";
import {
  CARDS_SCHEMA, IMAGE_SCHEMA, LocalAIClient, LocalAIError, NOTES_OVERVIEW_SCHEMA, NOTES_SCHEMA, OVERVIEW_SCHEMA, SYSTEM_PROMPT,
  applyRefinement, cardsPrompt, clearRefinement, explanationPrompt, imagePrompt, isConfigured, needsAIRefinement, notesPrompt, overviewPrompt,
  parseCards, parseImage, parseNotes, parseOverview, recommendModel, refinementProgress, sameModel, sectionSpecs,
  type AICard, type AIStatus, type LocalAISettings, type NotesResult,
} from "../core/localai";
import type { IndexedDocument, ModuleIndex, Topic } from "../core/types";
import { aiSource } from "./extraction-client";

export interface AIActivity {
  /** Gerade laufende Auswertung (Hintergrund) bzw. null. */
  refining: { moduleID: string; done: number; total: number; currentFile?: string } | null;
  /** Modell-Download. */
  pull: { model: string; status: string; fraction?: number } | null;
  /** Letzter Fehler (z. B. Server nicht erreichbar) – wird in den Einstellungen angezeigt. */
  lastError: string | null;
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
}

export interface AICardResult extends AICard { documentPath: string; documentTitle: string }

const docTitle = (d: IndexedDocument) => d.displayTitle || d.title || path.basename(d.relativePath);
const flat = (ts: Topic[]): Topic[] => ts.flatMap((t) => [t, ...flat(t.subtopics)]);

export class AIService {
  activity: AIActivity = { refining: null, pull: null, lastError: null };
  private queue: string[] = [];
  private running = false;
  private stopped = false;
  private pullAbort: AbortController | null = null;
  private refineAbort: AbortController | null = null;
  private cardsAbort: AbortController | null = null;
  /** Läuft eine Kartenerzeugung, pausiert die Hintergrund-Auswertung (eine Anfrage nach der anderen). */
  private cardsRunning = false;
  private failed = new Set<string>();

  constructor(private host: AIHost) {}

  private client(s = this.host.settings()) { return new LocalAIClient(s); }
  private emit(patch: Partial<AIActivity>) { this.activity = { ...this.activity, ...patch }; this.host.emitActivity(this.activity); }
  private get enabled() { const s = this.host.settings(); return isConfigured(s) && s.notes; }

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

  stop() { this.stopped = true; this.queue = []; this.refineAbort?.abort(); this.pullAbort?.abort(); }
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
      if (this.enabled) void this.client().unload().catch(() => {});
    }
  }

  /** Wertet die nächste Datei eines Moduls aus. true = Modul fertig. */
  private async refineNext(moduleID: string): Promise<boolean> {
    const idx = this.host.loadIndex(moduleID);
    const mod = this.host.resolveModule(moduleID);
    if (!idx || !mod) return true;
    const doc = idx.documents.find((d) => needsAIRefinement(d) && !this.failed.has(d.id));
    const prog = refinementProgress(idx.documents);
    if (!doc) return true;
    while ((this.host.analysisBusy() || this.cardsRunning) && !this.stopped) await new Promise((r) => setTimeout(r, 1500));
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
      if (e instanceof LocalAIError && e.kind === "cancelled") { this.queue = []; return true; }
      this.failed.add(doc.id);
      this.host.log("warn", `KI-Auswertung übersprungen: ${e?.message ?? e}`);
    }
    return false;
  }

  /** Eine Datei auswerten: Abschnitte (mit Seitenbildern) → Kurzfassungen, Stichpunkte, Begriffe → Überblick. */
  async refineDocument(doc: IndexedDocument, moduleDir: string): Promise<IndexedDocument> {
    const s = this.host.settings();
    const c = this.client(s);
    const caps = await c.capabilities();
    const vision = s.vision && (s.provider !== "ollama" || caps.length === 0 || caps.includes("vision"));
    const ctrl = new AbortController(); this.refineAbort = ctrl;
    const file = path.join(moduleDir, ...doc.relativePath.split("/"));
    const src = await aiSource({ filePath: file, type: doc.fileType, sections: sectionSpecs(doc), vision });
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
      const src = await aiSource({ filePath: path.join(mod.dir, ...d.relativePath.split("/")), type: d.fileType, sections: [{ title: t.title, firstPage: t.pageIndex, lastPage: end }], vision: false });
      const text = (await this.client(s).chat({ system: SYSTEM_PROMPT.replace("- Antworte ausschließlich mit JSON im verlangten Format.", ""), prompt: explanationPrompt({ topicTitle: t.title, keyPoints: t.keyPoints.map((k) => k.text), sourceText: src.batches[0]?.sections[0]?.text ?? "" }), maxTokens: 600 })).trim();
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
        const src = await aiSource({ filePath: path.join(mod.dir, ...d.relativePath.split("/")), type: d.fileType, sections: sectionSpecs(d), vision });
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
