// Einstellungen und Modell-Katalog der optionalen lokalen KI (Spiegel: UniSheets/LocalAI/LocalAISettings.swift).
// Die App funktioniert ohne KI vollständig; die lokale KI verbessert Zusammenfassungen, Stichpunkte,
// Begriffe, Bilder/Scans und Lernkarten. Es geht nie etwas ins Internet: nur an den eingestellten lokalen Server.

/** "ollama" = Ollama (empfohlen), "openai" = OpenAI-kompatibler lokaler Server (LM Studio, llama.cpp, Jan …). */
export type AIProvider = "off" | "ollama" | "openai";

export interface LocalAISettings {
  provider: AIProvider;
  /** Adresse des lokalen Servers. Ollama: http://127.0.0.1:11434, LM Studio: http://127.0.0.1:1234/v1 */
  baseURL: string;
  /** Modellname, z. B. „qwen3.5:4b“. Leer = noch keins gewählt. */
  model: string;
  /** Zusammenfassungen, Überblick, Stichpunkte und Begriffe je Datei erzeugen. */
  notes: boolean;
  /** Seiten als Bild mitschicken (Scans, Diagramme, Tafelbilder, Fotos). Braucht ein Modell mit Bildverständnis. */
  vision: boolean;
  /** Lernkarten mit der KI erzeugen. */
  cards: boolean;
  /** Erklärungen auf Abruf in der Stichpunkt-Karte. */
  explanations: boolean;
  /** So lange bleibt das Modell nach der letzten Anfrage im Arbeitsspeicher (Minuten, 0 = sofort freigeben). */
  keepAliveMinutes: number;
}

export const DEFAULT_OLLAMA_URL = "http://127.0.0.1:11434";
export const DEFAULT_OPENAI_URL = "http://127.0.0.1:1234/v1";

/** Website, die die eigene Hardware erkennt und passende lokale Modelle zeigt. */
export const MODEL_FINDER_URL = "https://www.canirun.ai";
/** Ollama-Bibliothek, gefiltert auf Modelle mit Bildverständnis (PDF-Seiten, Fotos, Scans). */
export const VISION_MODELS_URL = "https://ollama.com/search?c=vision";
export const OLLAMA_DOWNLOAD_URL = "https://ollama.com/download";
export const LMSTUDIO_URL = "https://lmstudio.ai";

export const defaultLocalAI = (): LocalAISettings => ({
  provider: "off", baseURL: DEFAULT_OLLAMA_URL, model: "", notes: true, vision: true, cards: true, explanations: true, keepAliveMinutes: 2,
});

/** Gespeicherte Werte tolerant übernehmen (fehlende/kaputte Felder → Standard). */
export function normalizeLocalAI(raw: unknown): LocalAISettings {
  const d = defaultLocalAI();
  if (!raw || typeof raw !== "object") return d;
  const r = raw as Record<string, unknown>;
  const bool = (k: keyof LocalAISettings) => (typeof r[k] === "boolean" ? (r[k] as boolean) : (d[k] as boolean));
  const provider: AIProvider = r.provider === "ollama" || r.provider === "openai" ? r.provider : "off";
  const keep = typeof r.keepAliveMinutes === "number" && isFinite(r.keepAliveMinutes) ? Math.min(60, Math.max(0, Math.round(r.keepAliveMinutes))) : d.keepAliveMinutes;
  return {
    provider,
    baseURL: typeof r.baseURL === "string" && r.baseURL.trim() ? r.baseURL.trim() : provider === "openai" ? DEFAULT_OPENAI_URL : DEFAULT_OLLAMA_URL,
    model: typeof r.model === "string" ? r.model.trim() : "",
    notes: bool("notes"), vision: bool("vision"), cards: bool("cards"), explanations: bool("explanations"), keepAliveMinutes: keep,
  };
}

/** Ist die KI eingeschaltet und vollständig eingerichtet (Server + Modell)? */
export const isConfigured = (s: LocalAISettings) => s.provider !== "off" && !!s.model && !!s.baseURL;

/** Nur Adressen auf diesem Rechner gelten als „lokal“. Andere Adressen sind erlaubt, werden aber deutlich markiert. */
export function isLoopbackURL(url: string): boolean {
  try {
    const host = new URL(url).hostname.replace(/^\[|\]$/g, "").toLowerCase();
    return host === "localhost" || host === "::1" || /^127\.\d+\.\d+\.\d+$/.test(host) || host.endsWith(".localhost");
  } catch { return false; }
}

// MARK: Modell-Katalog ------------------------------------------------------------------------

export interface CatalogModel {
  id: string;
  label: string;
  /** Download-Größe in GB (Ollama, 4-Bit). */
  sizeGB: number;
  /** Ab so viel Arbeitsspeicher (GB) empfohlen. */
  minRAMGB: number;
  blurb: string;
}

/**
 * Kuratierte Auswahl (Stand Dezember 2026, Ollama-Bibliothek). Alle Modelle verstehen Text und Bilder,
 * schreiben gut Deutsch und halten sich an ein JSON-Schema. Qwen 3.5 ist für seine Größe besonders stark
 * bei Dokumenten, Tabellen, Formeln und Texterkennung.
 */
export const MODEL_CATALOG: CatalogModel[] = [
  { id: "qwen3.5:2b", label: "Qwen 3.5 · 2B", sizeGB: 2.7, minRAMGB: 8, blurb: "Für Rechner mit 8 GB. Schnell, solide bei Texten und Folien." },
  { id: "qwen3.5:4b", label: "Qwen 3.5 · 4B", sizeGB: 3.4, minRAMGB: 16, blurb: "Empfohlen: wenig Arbeitsspeicher, stark bei PDFs, Scans und Formeln." },
  { id: "qwen3.5:9b", label: "Qwen 3.5 · 9B", sizeGB: 6.6, minRAMGB: 24, blurb: "Beste Qualität für 24 GB und mehr, etwas langsamer." },
  { id: "gemma4:e4b", label: "Gemma 4 · E4B", sizeGB: 6.6, minRAMGB: 16, blurb: "Alternative von Google, sehr gutes Deutsch, versteht auch Handschrift." },
];

/** Empfehlung nach Arbeitsspeicher (GB). Sparsam: im Zweifel das kleinere Modell. */
export function recommendModel(totalRAMGB: number): CatalogModel {
  if (totalRAMGB >= 32) return MODEL_CATALOG[2];
  if (totalRAMGB >= 12) return MODEL_CATALOG[1];
  return MODEL_CATALOG[0];
}

/** Lesbare Größe („3,4 GB“). */
/** Modell, das nach dem Umschalten auf einen Server von selbst gewählt wird: die Empfehlung, sonst ein anderes
 *  installiertes Katalog-Modell, sonst das erste installierte. Spiegel: `CatalogModel.autoChoice` (Swift). */
export function autoModelChoice(installed: string[], recommended: string): string | null {
  const has = (id: string) => installed.find((n) => sameModel(n, id));
  return has(recommended) ?? MODEL_CATALOG.map((m) => has(m.id)).find(Boolean) ?? installed[0] ?? null;
}

export function formatGB(bytes: number): string {
  const gb = bytes / 1e9;
  return `${gb >= 10 ? Math.round(gb) : gb.toFixed(1).replace(".", ",")} GB`;
}

/** „gemma4“ = „gemma4:latest“; Groß-/Kleinschreibung egal. */
export function sameModel(a: string, b: string): boolean {
  const norm = (x: string) => { const t = x.trim().toLowerCase(); return t.includes(":") ? t : `${t}:latest`; };
  return !!a && !!b && norm(a) === norm(b);
}
