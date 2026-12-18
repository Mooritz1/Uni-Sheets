// Modul-Chat mit der lokalen KI im Hauptprozess: Chats laden/speichern, passende Stellen suchen, Antwort streamen.
// Spiegel: UniSheets/LocalAI/ModuleChatController.swift und ModuleChatContextWriter.swift.
// Chats und Datei-Kontexte liegen im Datenordner der App (`Chats/`, `ChatContext/`), nie im Modulordner.
import path from "node:path";
import { randomUUID } from "node:crypto";
import {
  LocalAIClient, LocalAIError, annotationHints, hintText, chatOutline, chatSnippets, chatSourceLabel, chatSystemPrompt, chatTitleFrom, chatUserPrompt, citedNumbers, contextMatches,
  emptyChatContext, forRole, isConfigured, mergeChatContext, missingChatContext, normalizeChatContext, normalizeChatFile, selectChatSnippets, tuningOf,
  budgetFor, appendingNotes, chatNoteText, knowledgeDigest, knowledgeSkeleton, noteLine, today, type ChatContextMove, type ChatMessage, type ChatSource, type DocumentChatContext, type LocalAISettings, type ModuleChat, type ModuleChatContext, type ModuleChatFile,
} from "../core/localai";
import { docOf, emptyAnnotations, type ModuleAnnotations } from "../core/annotations";
import type { ModuleIndex } from "../core/types";
import type { JSONStore } from "./store";
import { chatPages } from "./extraction-client";
import type { KnowledgeStore } from "./knowledge-store";

export interface ChatHost {
  settings(): LocalAISettings;
  resolveModule(moduleID: string): { dir: string; name: string } | null;
  loadIndex(moduleID: string): ModuleIndex | null;
  emit(moduleID: string, file: ModuleChatFile, state: { answering: boolean; status?: string; preparing?: boolean }): void;
  log(level: "info" | "warn" | "error", msg: string): void;
  /** Läuft gerade die eingebaute Analyse? Dann wartet das Nachholen der Kontexte. */
  analysisBusy?(): boolean;
  currentModule?(): string | null;
  /** Modul-Wissen (`Kontext/…/Modul.md`). */
  knowledge?: KnowledgeStore;
  /** Markierungen, Kommentare, Lesezeichen des Moduls. */
  annotations?(moduleID: string): ModuleAnnotations;
}

export interface ChatFocus { path?: string | null; page?: number | null; onlyFocus?: boolean }

const now = () => Date.now();

export class ChatService {
  private files = new Map<string, ModuleChatFile>();
  private abort: AbortController | null = null;
  private answeringModule: string | null = null;
  /** Schreibt Kontexte nacheinander (Analyse und Nachholen können gleichzeitig laufen). */
  private contextChain: Promise<void> = Promise.resolve();
  private preparing = new Set<string>();
  /** Module, deren Kontext noch geprüft bzw. nachgeholt werden soll. */
  private backfill: string[] = [];
  private backfilling = false;

  constructor(private store: JSONStore, private host: ChatHost) {}

  // ----- Datei-Kontext -----

  loadContext(moduleID: string): ModuleChatContext { return normalizeChatContext(this.store.read(`ChatContext/${moduleID}.json`)); }

  /** Nach der Analyse: Seitentexte der gelesenen Dateien speichern, entfernte Dateien vergessen. */
  saveContexts(moduleID: string, fresh: Record<string, DocumentChatContext>, keep: Set<string>, moves: ChatContextMove[] = []): Promise<void> {
    this.contextChain = this.contextChain.then(() => {
      const merged = mergeChatContext(this.loadContext(moduleID), fresh, keep, moves);
      this.store.write(`ChatContext/${moduleID}.json`, merged);
    }).catch((e) => this.host.log("warn", `Chat-Kontext nicht gespeichert: ${e?.message ?? e}`));
    return this.contextChain;
  }

  /**
   * Kontext für Dateien nachholen, die vor dieser Version analysiert wurden (nur Textebene, ohne Texterkennung;
   * gescannte Seiten steuern weiter Themen und Stichpunkte aus dem Index bei).
   */
  async ensureContext(moduleID: string, idx: ModuleIndex): Promise<ModuleChatContext> {
    await this.contextChain;
    const ctx = this.loadContext(moduleID);
    const mod = this.host.resolveModule(moduleID);
    const missing = missingChatContext(ctx, idx).filter((d) => d.fileType !== "image");
    if (!missing.length || !mod) return ctx;
    this.preparing.add(moduleID);
    this.emitFile(moduleID);
    const fresh: Record<string, DocumentChatContext> = {};
    try {
      for (const d of missing) {
        try {
          const passages = await chatPages(path.join(mod.dir, ...d.relativePath.split("/")), d.fileType);
          fresh[d.relativePath] = { size: d.fingerprint.size, modifiedAt: d.fingerprint.modifiedAt, passages, complete: true };
        } catch (e: any) {
          // Nicht lesbar: leeren Kontext merken, damit die Datei nicht bei jedem Start erneut versucht wird.
          // Einen vorhandenen (gekürzten) Kontext dabei behalten.
          const old = ctx.documents[d.relativePath];
          fresh[d.relativePath] = { size: d.fingerprint.size, modifiedAt: d.fingerprint.modifiedAt, passages: contextMatches(old, d.fingerprint) ? old.passages : [], complete: true };
          this.host.log("warn", `Chat-Kontext nicht lesbar: ${e?.message ?? e}`);
        }
      }
      await this.saveContexts(moduleID, fresh, new Set(idx.documents.map((d) => d.relativePath)));
    } finally { this.preparing.delete(moduleID); }
    return this.loadContext(moduleID);
  }

  /**
   * Jedes Modul bekommt seinen eigenen Kontext: Module prüfen und Fehlendes im Hintergrund nachholen, nach der
   * eingebauten Analyse und das geöffnete Modul zuerst. Nur bei eingerichteter lokaler KI. Spiegel: `scheduleChatContexts`.
   */
  scheduleContexts(moduleIDs: string[]) {
    if (!isConfigured(this.host.settings())) return;
    for (const id of moduleIDs) if (!this.backfill.includes(id)) this.backfill.push(id);
    void this.runBackfill();
  }

  private async runBackfill() {
    if (this.backfilling) return;
    this.backfilling = true;
    try {
      while (this.backfill.length) {
        if (this.host.analysisBusy?.()) { await new Promise((r) => setTimeout(r, 2000)); continue; }
        const cur = this.host.currentModule?.() ?? null;
        const i = cur ? this.backfill.indexOf(cur) : -1;
        const id = this.backfill.splice(i >= 0 ? i : 0, 1)[0];
        const idx = this.host.loadIndex(id);
        if (!idx) continue;
        try { await this.ensureContext(id, idx); } catch (e: any) { this.host.log("warn", `Chat-Kontext: ${e?.message ?? e}`); }
      }
    } finally { this.backfilling = false; }
  }

  // ----- Chats -----

  list(moduleID: string): ModuleChatFile {
    let f = this.files.get(moduleID);
    if (!f) { f = normalizeChatFile(this.store.read(`Chats/${moduleID}.json`)); this.files.set(moduleID, f); }
    return f;
  }

  private persist(moduleID: string) {
    const f = this.files.get(moduleID);
    if (f) this.store.write(`Chats/${moduleID}.json`, f);
  }

  private emitFile(moduleID: string, status?: string) {
    this.host.emit(moduleID, this.list(moduleID), { answering: this.answeringModule === moduleID, status, preparing: this.preparing.has(moduleID) });
  }

  delete(moduleID: string, chatID: string | null) {
    if (this.answeringModule === moduleID) this.stop();
    const f = this.list(moduleID);
    f.chats = chatID ? f.chats.filter((c) => c.id !== chatID) : [];
    this.persist(moduleID);
    this.emitFile(moduleID);
  }

  /** Modul entfernt: Chats und Kontext löschen. */
  forget(moduleID: string) {
    this.backfill = this.backfill.filter((id) => id !== moduleID);
    this.files.delete(moduleID);
    this.store.delete(`Chats/${moduleID}.json`);
    this.store.delete(`ChatContext/${moduleID}.json`);
  }

  stop() { this.abort?.abort(); }

  // ----- Modul-Wissen -----

  /** Modul-Wissen für den Prompt, leer wenn es keins gibt. */
  knowledgeDigest(moduleID: string, limit: number): string {
    const text = this.host.knowledge?.read(moduleID);
    return text ? knowledgeDigest(text, limit) : "";
  }

  /** „Merken“: Antwort als belegte Notiz ins Modul-Wissen übernehmen (legt die Datei an, wenn es noch keine gibt). */
  remember(moduleID: string, chatID: string, messageID: string): { ok: boolean; error?: string } {
    const store = this.host.knowledge;
    const chat = this.list(moduleID).chats.find((c) => c.id === chatID);
    const message = chat?.messages.find((m) => m.id === messageID);
    if (!store || !chat || !message || message.role !== "assistant" || !message.text) return { ok: false, error: "Antwort nicht gefunden" };
    try {
      const date = today();
      const text = store.read(moduleID) ?? knowledgeSkeleton(this.host.resolveModule(moduleID)?.name || "Modul", moduleID, date);
      const sources = (message.sources ?? []).slice(0, 3).map((x) => `${x.documentPath.split("/").pop()}, S. ${x.page + 1}`);
      const r = appendingNotes([noteLine(chatNoteText(message.text), sources, message.model ?? "KI", date)], text);
      if (r.added) store.write(moduleID, r.text);
      message.remembered = true;
      this.persist(moduleID);
      this.emitFile(moduleID);
      return { ok: true };
    } catch (e: any) {
      return { ok: false, error: `Notiz nicht gespeichert: ${e?.message ?? e}` };
    }
  }

  /** Letzte Frage eines Chats erneut stellen (nach Fehler oder Abbruch). */
  async retry(moduleID: string, chatID: string, focus: ChatFocus): Promise<{ chatID: string } | { error: string }> {
    const chat = this.list(moduleID).chats.find((c) => c.id === chatID);
    if (!chat) return { error: "Chat nicht gefunden" };
    let k = -1;
    chat.messages.forEach((m, i) => { if (m.role === "user") k = i; });
    if (k < 0) return { error: "Keine Frage" };
    const question = chat.messages[k].text;
    chat.messages = chat.messages.slice(0, k);
    return this.send(moduleID, chatID, question, focus);
  }

  /** Frage stellen. Die Antwort kommt über `emit` Stück für Stück; zurück kommt sofort die Chat-ID. */
  async send(moduleID: string, chatID: string | null, question: string, focus: ChatFocus): Promise<{ chatID: string } | { error: string }> {
    const q = question.trim();
    if (!q) return { error: "Leere Frage" };
    if (this.answeringModule) return { error: "Es läuft schon eine Antwort." };
    const base = this.host.settings();
    if (!isConfigured(base)) return { error: "Die lokale KI ist nicht eingerichtet." };
    const s = forRole(base, "chat");
    const f = this.list(moduleID);
    let chat = chatID ? f.chats.find((c) => c.id === chatID) : undefined;
    if (!chat) { chat = { id: randomUUID(), title: chatTitleFrom(q), createdAt: now(), updatedAt: now(), messages: [] }; f.chats.push(chat); }
    const history = chat.messages.filter((m) => !m.error).map((m) => ({ fromUser: m.role === "user", text: m.text }));
    const previous = [...chat.messages].reverse().find((m) => m.role === "user")?.text ?? "";
    chat.messages.push({ id: randomUUID(), role: "user", text: q, createdAt: now() });
    const answer: ChatMessage = { id: randomUUID(), role: "assistant", text: "", createdAt: now(), model: s.model };
    chat.messages.push(answer);
    chat.updatedAt = now();
    this.answeringModule = moduleID;
    this.persist(moduleID);
    this.emitFile(moduleID, "Suche passende Stellen …");
    void this.answer(moduleID, chat, answer, q, previous, history, focus, s);
    return { chatID: chat.id };
  }

  private async answer(moduleID: string, chat: ModuleChat, answer: ChatMessage, q: string, previous: string, history: { fromUser: boolean; text: string }[], focus: ChatFocus, s: LocalAISettings) {
    const ctrl = new AbortController(); this.abort = ctrl;
    let lastEmit = 0;
    try {
      const idx = this.host.loadIndex(moduleID);
      if (!idx) throw new LocalAIError("Das Modul ist noch nicht analysiert.", "server");
      const ctx = await this.ensureContext(moduleID, idx).catch(() => emptyChatContext());
      const onlyFocus = !!focus.onlyFocus && !!focus.path;
      const budget = Math.min(14_000, Math.max(5_000, Math.round(budgetFor(tuningOf(s)).charsPerCall * 0.8)));
      const chosen = selectChatSnippets(`${q} ${previous}`, chatSnippets(idx, ctx), { budget, focusPath: focus.path, onlyFocus, focusPage: focus.page });
      const sources: ChatSource[] = chosen.map((c, i) => ({ n: i + 1, documentPath: c.documentPath, page: c.page, label: chatSourceLabel(c.documentTitle, c.page) }));
      const knowledge = this.knowledgeDigest(moduleID, onlyFocus ? 2500 : 6000);
      const prompt = chatUserPrompt({
        question: q, sources: sources.map((x, i) => ({ n: x.n, label: x.label, text: chosen[i].text })), history,
        moduleOutline: onlyFocus || knowledge ? "" : chatOutline(idx), knowledge,
        annotations: focus.path ? hintText(annotationHints(docOf(this.host.annotations?.(moduleID) ?? emptyAnnotations(moduleID), focus.path)), { near: focus.page ?? undefined, limit: 1500 }) : "",
      });
      this.emitFile(moduleID, "Denkt nach …");
      const title = this.host.resolveModule(moduleID)?.name || "Modul";
      const r = await new LocalAIClient(s).chatStream({
        system: chatSystemPrompt(title), prompt, maxTokens: 1200, temperature: 0.3, contextTokens: Math.max(tuningOf(s).contextTokens, 8192),
      }, (piece) => {
        answer.text += piece;
        if (now() - lastEmit > 80) { lastEmit = now(); this.emitFile(moduleID); }
      }, ctrl.signal);
      answer.text = r.text.trim();
      const cited = citedNumbers(answer.text);
      answer.sources = cited.map((n) => sources.find((x) => x.n === n)).filter((x): x is ChatSource => !!x);
      if (!answer.text) answer.error = "Das Modell hat keine Antwort geliefert.";
    } catch (e: any) {
      answer.error = e instanceof LocalAIError && e.kind === "cancelled" ? "Abgebrochen" : (e?.message ?? String(e));
    } finally {
      if (this.abort === ctrl) this.abort = null;
      this.answeringModule = null;
      chat.updatedAt = now();
      this.persist(moduleID);
      this.emitFile(moduleID);
    }
  }
}
