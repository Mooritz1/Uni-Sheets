// HTTP-Client für lokale Sprachmodelle (Spiegel: UniSheets/LocalAI/LocalAIClient.swift).
// Ollama (nativ: /api/…) und OpenAI-kompatible Server (/v1/chat/completions). `fetch` ist injizierbar (Tests).
import { tuningOf, type LocalAISettings } from "./settings";

export type FetchLike = (url: string, init?: { method?: string; headers?: Record<string, string>; body?: string; signal?: AbortSignal }) => Promise<{ ok: boolean; status: number; text(): Promise<string>; body?: any }>;

export interface InstalledModel { name: string; sizeBytes?: number; parameterSize?: string; quantization?: string; family?: string }
/** Angaben aus `/api/show`. `readable: false` = Ollama kann das Modell nicht lesen (defekt oder zu neu). */
export interface ModelInfo { readable: boolean; capabilities: string[]; contextLength?: number; error?: string }
/** Antwort samt Messwerten (Vergleich, Probelauf). */
export interface ChatResult { text: string; outputTokens?: number; tokensPerSecond?: number; ms: number }
export interface AIStatus { reachable: boolean; version?: string; models: InstalledModel[]; error?: string }

export interface ChatRequest {
  system: string;
  prompt: string;
  /** Bilder als Base64 (JPEG/PNG, ohne data:-Präfix). */
  images?: string[];
  /** JSON-Schema der Antwort (strukturierte Ausgabe). */
  schema?: object;
  maxTokens?: number;
  temperature?: number;
  /** Kontextfenster in Tokens (nur Ollama). */
  contextTokens?: number;
}

export class LocalAIError extends Error {
  /** `outOfMemory`: Das Modell passt nicht in den freien Arbeitsspeicher (dann ist `kind` „model“). */
  constructor(message: string, public kind: "unreachable" | "model" | "server" | "timeout" | "cancelled" = "server", public outOfMemory = false) { super(message); }
}

/**
 * Fehlerantwort des Servers einordnen. Kann das Modell gar nicht laden, trifft das jede Datei: „model“ hält den Lauf an,
 * „server“ überspringt nur die eine Datei. Spiegel: `LocalAIError.server` in `UniSheets/LocalAI/LocalAIClient.swift`.
 */
export function serverError(status: number | null, text: string): LocalAIError {
  const lower = text.toLowerCase();
  const tooBig = lower.includes("more system memory") || lower.includes("insufficient memory")
    || (lower.includes("requires") && lower.includes("available") && /[gm]ib/.test(lower));
  if (tooBig) {
    const sizes = [...text.matchAll(/([\d.]+) ?([GM]iB)/g)].slice(0, 2).map((m) => `${m[1].replace(".", ",")} ${m[2]}`);
    const detail = sizes.length === 2 ? ` (nötig ${sizes[0]}, frei ${sizes[1]})` : "";
    return new LocalAIError(`Das Modell passt nicht in den freien Arbeitsspeicher${detail}. Andere Programme schließen oder ein kleineres Modell wählen.`, "model", true);
  }
  if (["failed to load", "load failed", "unable to load model"].some((x) => lower.includes(x))) return new LocalAIError(`Das Modell lässt sich nicht laden: ${text}`, "model");
  return new LocalAIError(status === null ? text : `Server meldet ${status}: ${text}`, status === 404 ? "model" : "server");
}

const trimSlash = (s: string) => s.replace(/\/+$/, "");

/** Basis-URL für OpenAI-kompatible Server: hängt `/v1` an, falls es fehlt. */
export function openAIBase(url: string): string {
  const b = trimSlash(url.trim());
  return /\/v\d+$/.test(b) ? b : `${b}/v1`;
}
/** Basis-URL für Ollama: entfernt ein versehentliches `/v1` oder `/api`. */
export function ollamaBase(url: string): string {
  return trimSlash(url.trim()).replace(/\/(v1|api)$/, "");
}

/** Liest eine NDJSON-Zeile tolerant. */
function parseLine(line: string): any { try { return JSON.parse(line); } catch { return null; } }

/** Merkt sich Antworten einer noch nicht fertigen Datei (siehe `main/reply-journal.ts`). */
export interface ReplyMemory { get(request: string): string | null; set(request: string, reply: string): void }

export class LocalAIClient {
  /** Gesetzt: Schon beantwortete Anfragen kommen von hier statt noch einmal vom Modell. */
  memory: ReplyMemory | null = null;
  private capabilityCache = new Map<string, string[]>();
  constructor(private settings: LocalAISettings, private fetchImpl: FetchLike = (globalThis.fetch as unknown as FetchLike), private timeoutMs = 300_000) {}

  get provider() { return this.settings.provider; }

  private async request(url: string, init: { method?: string; body?: unknown; signal?: AbortSignal; timeoutMs?: number } = {}): Promise<string> {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(new LocalAIError("Zeitüberschreitung", "timeout")), init.timeoutMs ?? this.timeoutMs);
    const onAbort = () => ctrl.abort(new LocalAIError("Abgebrochen", "cancelled"));
    // Schon vorher abgebrochen (z. B. Netzteil gezogen, während Seiten gelesen wurden): gar nicht erst anfragen.
    if (init.signal?.aborted) { clearTimeout(timer); throw new LocalAIError("Abgebrochen", "cancelled"); }
    init.signal?.addEventListener("abort", onAbort);
    try {
      const res = await this.fetchImpl(url, {
        method: init.method ?? (init.body === undefined ? "GET" : "POST"),
        headers: init.body === undefined ? undefined : { "Content-Type": "application/json" },
        body: init.body === undefined ? undefined : JSON.stringify(init.body),
        signal: ctrl.signal,
      });
      const text = await res.text();
      if (!res.ok) {
        let msg = text.slice(0, 300);
        try { const j = JSON.parse(text); msg = j?.error?.message ?? j?.error ?? msg; } catch { /* Klartext */ }
        throw serverError(res.status, String(msg));
      }
      return text;
    } catch (e: any) {
      if (e instanceof LocalAIError) throw e;
      if (ctrl.signal.aborted) throw (ctrl.signal.reason instanceof LocalAIError ? ctrl.signal.reason : new LocalAIError("Abgebrochen", "cancelled"));
      throw new LocalAIError(`Lokaler KI-Server nicht erreichbar (${e?.cause?.code ?? e?.message ?? e})`, "unreachable");
    } finally {
      clearTimeout(timer);
      init.signal?.removeEventListener("abort", onAbort);
    }
  }

  /** Erreichbarkeit, Version und installierte Modelle. */
  async status(): Promise<AIStatus> {
    try {
      if (this.settings.provider === "openai") {
        const j = JSON.parse(await this.request(`${openAIBase(this.settings.baseURL)}/models`, { timeoutMs: 5000 }));
        return { reachable: true, models: (j?.data ?? []).map((m: any) => ({ name: String(m.id) })) };
      }
      const base = ollamaBase(this.settings.baseURL);
      const v = JSON.parse(await this.request(`${base}/api/version`, { timeoutMs: 5000 }));
      const t = JSON.parse(await this.request(`${base}/api/tags`, { timeoutMs: 5000 }));
      const models: InstalledModel[] = (t?.models ?? []).map((m: any) => ({ name: String(m.name ?? m.model), sizeBytes: m.size, parameterSize: m.details?.parameter_size || undefined, quantization: m.details?.quantization_level || undefined, family: m.details?.family || undefined }));
      return { reachable: true, version: v?.version, models };
    } catch (e: any) {
      return { reachable: false, models: [], error: e?.message ?? String(e) };
    }
  }

  /** Fähigkeiten eines Ollama-Modells („completion“, „vision“, „thinking“). OpenAI-kompatibel: unbekannt (leer). */
  async capabilities(model = this.settings.model): Promise<string[]> {
    if (this.settings.provider !== "ollama" || !model) return [];
    const hit = this.capabilityCache.get(model);
    if (hit) return hit;
    try {
      const j = JSON.parse(await this.request(`${ollamaBase(this.settings.baseURL)}/api/show`, { body: { model }, timeoutMs: 10_000 }));
      const caps: string[] = Array.isArray(j?.capabilities) ? j.capabilities.map(String) : [];
      this.capabilityCache.set(model, caps);
      return caps;
    } catch { return []; }
  }

  /** Fähigkeiten und Lesbarkeit eines installierten Modells (nur Ollama; sonst null). */
  async modelInfo(model: string): Promise<ModelInfo | null> {
    if (this.settings.provider !== "ollama" || !model) return null;
    try {
      const j = JSON.parse(await this.request(`${ollamaBase(this.settings.baseURL)}/api/show`, { body: { model }, timeoutMs: 15_000 }));
      const caps: string[] = Array.isArray(j?.capabilities) ? j.capabilities.map(String) : [];
      const ctxKey = Object.keys(j?.model_info ?? {}).find((k) => k.endsWith(".context_length"));
      return { readable: caps.length > 0, capabilities: caps, contextLength: ctxKey ? Number(j.model_info[ctxKey]) : undefined, error: caps.length ? undefined : "Ollama meldet keine Fähigkeiten" };
    } catch (e: any) {
      if (e instanceof LocalAIError && (e.kind === "unreachable" || e.kind === "timeout")) return null;
      return { readable: false, capabilities: [], error: e?.message ?? String(e) };
    }
  }

  /** Lädt ein Modell herunter (nur Ollama) und meldet den Fortschritt (0…1). */
  async pull(model: string, onProgress: (p: { status: string; fraction?: number }) => void, signal?: AbortSignal): Promise<void> {
    if (this.settings.provider !== "ollama") throw new LocalAIError("Herunterladen geht nur mit Ollama. In LM Studio lädst du Modelle in der App selbst.", "server");
    const ctrl = new AbortController();
    const onAbort = () => ctrl.abort();
    signal?.addEventListener("abort", onAbort);
    try {
      const res = await this.fetchImpl(`${ollamaBase(this.settings.baseURL)}/api/pull`, {
        method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ model, stream: true }), signal: ctrl.signal,
      });
      if (!res.ok) throw new LocalAIError(`Download nicht möglich (${res.status}): ${(await res.text()).slice(0, 200)}`, res.status === 404 ? "model" : "server");
      const handle = (line: string) => {
        const j = parseLine(line.trim());
        if (!j) return;
        if (j.error) throw new LocalAIError(String(j.error), "model");
        onProgress({ status: String(j.status ?? ""), fraction: j.total ? Math.min(1, (j.completed ?? 0) / j.total) : undefined });
      };
      const body = res.body;
      if (body && typeof body.getReader === "function") {
        const reader = body.getReader(); const dec = new TextDecoder(); let buf = "";
        for (;;) {
          const { value, done } = await reader.read();
          if (done) break;
          buf += dec.decode(value, { stream: true });
          let i: number;
          while ((i = buf.indexOf("\n")) >= 0) { handle(buf.slice(0, i)); buf = buf.slice(i + 1); }
        }
        if (buf.trim()) handle(buf);
      } else {
        for (const line of (await res.text()).split("\n")) handle(line);
      }
      this.capabilityCache.delete(model);
    } catch (e: any) {
      if (e instanceof LocalAIError) throw e;
      if (ctrl.signal.aborted) throw new LocalAIError("Download abgebrochen", "cancelled");
      throw new LocalAIError(`Lokaler KI-Server nicht erreichbar (${e?.message ?? e})`, "unreachable");
    } finally { signal?.removeEventListener("abort", onAbort); }
  }

  /**
   * Antwort Stück für Stück (Ollama-Stream), für den Modul-Chat. OpenAI-kompatible Server: ganze Antwort auf einmal.
   * `onDelta` bekommt jeweils den neuen Text.
   */
  async chatStream(req: ChatRequest, onDelta: (piece: string) => void, signal?: AbortSignal): Promise<ChatResult> {
    const model = this.settings.model;
    if (!model) throw new LocalAIError("Kein Modell gewählt", "model");
    const t0 = Date.now();
    if (this.settings.provider === "openai") {
      const { text, tokens } = await this.chatOpenAI(model, req, signal);
      onDelta(text);
      const ms = Date.now() - t0;
      return { text, outputTokens: tokens, tokensPerSecond: tokens != null ? tokens / Math.max(ms / 1000, 0.001) : undefined, ms };
    }
    const tuning = tuningOf(this.settings);
    const caps = await this.capabilities(model);
    const think = tuning.thinking && caps.includes("thinking");
    const body = {
      model, stream: true,
      keep_alive: `${Math.max(0, this.settings.keepAliveMinutes)}m`,
      messages: [{ role: "system", content: req.system }, { role: "user", content: req.prompt }],
      options: { temperature: req.temperature ?? 0.2, num_ctx: req.contextTokens ?? tuning.contextTokens, ...(req.maxTokens ? { num_predict: think ? req.maxTokens * 3 : req.maxTokens } : {}) },
      ...(caps.includes("thinking") ? { think } : {}),
    };
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(new LocalAIError("Zeitüberschreitung des lokalen KI-Servers", "timeout")), this.timeoutMs);
    const onAbort = () => ctrl.abort(new LocalAIError("Abgebrochen", "cancelled"));
    signal?.addEventListener("abort", onAbort);
    let text = "", count: number | undefined, nanos: number | undefined;
    const handle = (line: string) => {
      const j = parseLine(line.trim());
      if (!j) return;
      if (j.error) throw serverError(null, String(j.error));
      const piece = j.message?.content;
      if (typeof piece === "string" && piece) { text += piece; onDelta(piece); }
      if (j.done) { count = typeof j.eval_count === "number" ? j.eval_count : undefined; nanos = j.eval_duration; }
    };
    try {
      const res = await this.fetchImpl(`${ollamaBase(this.settings.baseURL)}/api/chat`, {
        method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body), signal: ctrl.signal,
      });
      if (!res.ok) {
        const raw = await res.text();
        let msg = raw.slice(0, 300);
        try { msg = JSON.parse(raw)?.error ?? msg; } catch { /* Klartext */ }
        throw serverError(res.status, String(msg));
      }
      const stream = res.body;
      if (stream && typeof stream.getReader === "function") {
        const reader = stream.getReader(); const dec = new TextDecoder(); let buf = "";
        for (;;) {
          const { value, done } = await reader.read();
          if (done) break;
          buf += dec.decode(value, { stream: true });
          let i: number;
          while ((i = buf.indexOf("\n")) >= 0) { handle(buf.slice(0, i)); buf = buf.slice(i + 1); }
        }
        if (buf.trim()) handle(buf);
      } else {
        for (const line of (await res.text()).split("\n")) handle(line);
      }
    } catch (e: any) {
      if (e instanceof LocalAIError) throw e;
      if (ctrl.signal.aborted) throw (ctrl.signal.reason instanceof LocalAIError ? ctrl.signal.reason : new LocalAIError("Abgebrochen", "cancelled"));
      throw new LocalAIError(`Lokaler KI-Server nicht erreichbar (${e?.cause?.code ?? e?.message ?? e})`, "unreachable");
    } finally {
      clearTimeout(timer);
      signal?.removeEventListener("abort", onAbort);
    }
    const tps = count != null && nanos && nanos > 0 ? count / (nanos / 1e9) : undefined;
    return { text, outputTokens: count, tokensPerSecond: tps, ms: Date.now() - t0 };
  }

  /** Eine Anfrage, Antwort als Text (bei Schema: JSON-Text). */
  async chat(req: ChatRequest, signal?: AbortSignal): Promise<string> {
    if (!this.memory) return (await this.chatDetailed(req, signal)).text;
    if (signal?.aborted) throw new LocalAIError("Abgebrochen", "cancelled");
    // Das Tagesdatum im Prompt zählt nicht mit: Ein Nachtlauf geht über Mitternacht. Den Dateiinhalt sichert `ReplyMemory` ab.
    const key = JSON.stringify([this.settings.model, tuningOf(this.settings), req.system, req.prompt.replace(/Heute ist der \d{4}-\d\d-\d\d/, ""),
      req.schema ?? null, req.maxTokens ?? null, req.temperature ?? null, req.images?.length ?? 0]);
    const known = this.memory.get(key);
    if (known !== null) return known;
    const { text } = await this.chatDetailed(req, signal);
    this.memory.set(key, text);
    return text;
  }

  /** Wie `chat`, mit Dauer und Tempo. */
  async chatDetailed(req: ChatRequest, signal?: AbortSignal): Promise<ChatResult> {
    const model = this.settings.model;
    if (!model) throw new LocalAIError("Kein Modell gewählt", "model");
    const t0 = Date.now();
    const tuning = tuningOf(this.settings);
    if (this.settings.provider === "openai") {
      const { text, tokens } = await this.chatOpenAI(model, req, signal);
      const ms = Date.now() - t0;
      return { text, outputTokens: tokens, tokensPerSecond: tokens != null ? tokens / Math.max(ms / 1000, 0.001) : undefined, ms };
    }
    const caps = await this.capabilities(model);
    const think = tuning.thinking && caps.includes("thinking");
    const body: Record<string, unknown> = {
      model, stream: false,
      keep_alive: `${Math.max(0, this.settings.keepAliveMinutes)}m`,
      messages: [
        { role: "system", content: req.system },
        { role: "user", content: req.prompt, ...(req.images?.length ? { images: req.images } : {}) },
      ],
      options: { temperature: req.temperature ?? 0.2, num_ctx: req.contextTokens ?? tuning.contextTokens, ...(req.maxTokens ? { num_predict: think ? req.maxTokens * 3 : req.maxTokens } : {}) },
      ...(req.schema ? { format: req.schema } : {}),
      // Denkende Modelle (Qwen 3.5, Gemma 4): standardmäßig ohne „Nachdenken“ (viel schneller), bei „Gründlich“ mit.
      ...(caps.includes("thinking") ? { think } : {}),
    };
    const j = JSON.parse(await this.request(`${ollamaBase(this.settings.baseURL)}/api/chat`, { body, signal }));
    const content = j?.message?.content;
    if (typeof content !== "string") throw new LocalAIError("Leere Antwort des Modells", "server");
    const count = typeof j.eval_count === "number" ? j.eval_count : undefined;
    const tps = count != null && j.eval_duration > 0 ? count / (j.eval_duration / 1e9) : undefined;
    return { text: content, outputTokens: count, tokensPerSecond: tps, ms: Date.now() - t0 };
  }

  private async chatOpenAI(model: string, req: ChatRequest, signal?: AbortSignal): Promise<{ text: string; tokens?: number }> {
    const user = req.images?.length
      ? [{ type: "text", text: req.prompt }, ...req.images.map((b64) => ({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${b64}` } }))]
      : req.prompt;
    const body: Record<string, unknown> = {
      model, temperature: req.temperature ?? 0.2, stream: false,
      messages: [{ role: "system", content: req.system }, { role: "user", content: user }],
      ...(req.maxTokens ? { max_tokens: req.maxTokens } : {}),
    };
    const url = `${openAIBase(this.settings.baseURL)}/chat/completions`;
    const send = async (withSchema: boolean) => JSON.parse(await this.request(url, {
      body: withSchema && req.schema ? { ...body, response_format: { type: "json_schema", json_schema: { name: "antwort", strict: false, schema: req.schema } } } : body, signal,
    }));
    let j: any;
    try { j = await send(true); }
    catch (e) {
      // Manche Server kennen `response_format` nicht – dann ohne Schema (die Prompts beschreiben das Format zusätzlich).
      if (!(e instanceof LocalAIError) || e.kind !== "server" || !req.schema) throw e;
      j = await send(false);
    }
    const content = j?.choices?.[0]?.message?.content;
    if (typeof content !== "string") throw new LocalAIError("Leere Antwort des Modells", "server");
    return { text: content, tokens: typeof j?.usage?.completion_tokens === "number" ? j.usage.completion_tokens : undefined };
  }

  /** Gibt den Arbeitsspeicher sofort frei (Ollama: Modell entladen). */
  async unload(model = this.settings.model): Promise<void> {
    if (this.settings.provider !== "ollama" || !model) return;
    try { await this.request(`${ollamaBase(this.settings.baseURL)}/api/generate`, { body: { model, keep_alive: 0 }, timeoutMs: 10_000 }); } catch { /* egal */ }
  }

  /** Löscht ein heruntergeladenes Modell (nur Ollama). */
  async delete(model: string): Promise<void> {
    if (this.settings.provider !== "ollama") throw new LocalAIError("Modelle löschst du in LM Studio unter „My Models“.", "server");
    await this.request(`${ollamaBase(this.settings.baseURL)}/api/delete`, { method: "DELETE", body: { model }, timeoutMs: 30_000 });
    this.capabilityCache.delete(model);
  }

  /** Gerade im Arbeitsspeicher geladene Modelle (Name → Bytes). */
  async loaded(): Promise<Record<string, number>> {
    if (this.settings.provider !== "ollama") return {};
    try {
      const j = JSON.parse(await this.request(`${ollamaBase(this.settings.baseURL)}/api/ps`, { timeoutMs: 5000 }));
      return Object.fromEntries((j?.models ?? []).map((m: any) => [String(m.name ?? m.model), Number(m.size) || 0]));
    } catch { return {}; }
  }
}
