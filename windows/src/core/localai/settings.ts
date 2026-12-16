// Einstellungen und Modell-Katalog der optionalen lokalen KI (Spiegel: UniSheets/LocalAI/LocalAISettings.swift).
// Die App funktioniert ohne KI vollständig; die lokale KI verbessert Zusammenfassungen, Stichpunkte,
// Begriffe, Bilder/Scans und Lernkarten. Es geht nie etwas ins Internet: nur an den eingestellten lokalen Server.
import { defaultSchedule, normalizeSchedule, type AISchedule } from "./schedule";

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
  /** Tempo/Gründlichkeit. Bei „custom“ gelten die Einzelwerte darunter. */
  preset: AIPreset;
  contextTokens: number;
  imageMaxSide: number;
  imagesPerCall: number;
  thinking: boolean;
  /** Geplanter Durchlauf (z. B. nachts). */
  schedule: AISchedule;
  /** Modell für den geplanten Durchlauf (leer = wie `model`). Nachts darf es größer und langsamer sein. */
  nightModel: string;
  /** Modell für Chat und Erklärungen (leer = wie `model`). Hier zählt eine schnelle Antwort. */
  chatModel: string;
}

/** Wofür ein Modell gerade arbeitet. */
export type AIRole = "background" | "night" | "chat";

/** Modell für eine Aufgabe (fällt auf das Standardmodell zurück). */
export function modelFor(s: LocalAISettings, role: AIRole): string {
  if (role === "night") return s.nightModel || s.model;
  if (role === "chat") return s.chatModel || s.model;
  return s.model;
}
/** Einstellungen mit dem Modell der Aufgabe. */
export const forRole = (s: LocalAISettings, role: AIRole): LocalAISettings => ({ ...s, model: modelFor(s, role) });

/** Voreinstellungen für Tempo und Gründlichkeit (Spiegel: `AIPreset` in LocalAISettings.swift). */
export type AIPreset = "fast" | "balanced" | "thorough" | "custom";
export const PRESETS: { id: AIPreset; label: string; detail: string }[] = [
  { id: "fast", label: "Schnell", detail: "Kleinere Abschnitte, Seitenbilder in geringerer Auflösung. Für Rechner mit wenig Arbeitsspeicher oder sehr viele Dateien." },
  { id: "balanced", label: "Ausgewogen", detail: "Empfohlen: gute Ergebnisse bei angenehmem Tempo." },
  { id: "thorough", label: "Gründlich", detail: "Mehr Text und Seitenbilder je Anfrage, höhere Auflösung, das Modell denkt vor der Antwort nach. Deutlich langsamer, braucht mehr Arbeitsspeicher." },
  { id: "custom", label: "Eigene", detail: "Alle Werte selbst wählen." },
];

/** Wirksame Werte für Anfragen und Seitenbilder. */
export interface AITuning { contextTokens: number; imageMaxSide: number; imagesPerCall: number; thinking: boolean }
export const CONTEXT_CHOICES = [8192, 16384, 32768];
export const IMAGE_CHOICES = [1024, 1280, 1600];

export function presetTuning(p: AIPreset): AITuning {
  if (p === "fast") return { contextTokens: 8192, imageMaxSide: 1024, imagesPerCall: 2, thinking: false };
  if (p === "thorough") return { contextTokens: 32768, imageMaxSide: 1600, imagesPerCall: 5, thinking: true };
  return { contextTokens: 16384, imageMaxSide: 1280, imagesPerCall: 3, thinking: false };
}
export const tuningOf = (s: LocalAISettings): AITuning => s.preset === "custom"
  ? { contextTokens: s.contextTokens, imageMaxSide: s.imageMaxSide, imagesPerCall: s.imagesPerCall, thinking: s.thinking }
  : presetTuning(s.preset);
/** Empfehlung nach Arbeitsspeicher (GB). */
export const recommendedPreset = (ramGB: number): AIPreset => (ramGB >= 32 ? "thorough" : ramGB >= 12 ? "balanced" : "fast");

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
  preset: "balanced", contextTokens: 16384, imageMaxSide: 1280, imagesPerCall: 3, thinking: false, schedule: defaultSchedule(), nightModel: "", chatModel: "",
});

/** Gespeicherte Werte tolerant übernehmen (fehlende/kaputte Felder → Standard). */
export function normalizeLocalAI(raw: unknown): LocalAISettings {
  const d = defaultLocalAI();
  if (!raw || typeof raw !== "object") return d;
  const r = raw as Record<string, unknown>;
  const bool = (k: keyof LocalAISettings) => (typeof r[k] === "boolean" ? (r[k] as boolean) : (d[k] as boolean));
  const provider: AIProvider = r.provider === "ollama" || r.provider === "openai" ? r.provider : "off";
  const num = (k: "contextTokens" | "imageMaxSide" | "imagesPerCall", min: number, max: number) =>
    typeof r[k] === "number" && isFinite(r[k] as number) ? Math.min(max, Math.max(min, Math.round(r[k] as number))) : d[k];
  const keep = typeof r.keepAliveMinutes === "number" && isFinite(r.keepAliveMinutes) ? Math.min(60, Math.max(0, Math.round(r.keepAliveMinutes))) : d.keepAliveMinutes;
  return {
    provider,
    baseURL: typeof r.baseURL === "string" && r.baseURL.trim() ? r.baseURL.trim() : provider === "openai" ? DEFAULT_OPENAI_URL : DEFAULT_OLLAMA_URL,
    model: typeof r.model === "string" ? r.model.trim() : "",
    notes: bool("notes"), vision: bool("vision"), cards: bool("cards"), explanations: bool("explanations"), keepAliveMinutes: keep,
    preset: r.preset === "fast" || r.preset === "thorough" || r.preset === "custom" ? r.preset : "balanced",
    contextTokens: num("contextTokens", 2048, 131072), imageMaxSide: num("imageMaxSide", 512, 2048), imagesPerCall: num("imagesPerCall", 1, 8),
    thinking: bool("thinking"),
    schedule: normalizeSchedule(r.schedule),
    nightModel: typeof r.nightModel === "string" ? r.nightModel.trim() : "",
    chatModel: typeof r.chatModel === "string" ? r.chatModel.trim() : "",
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

/** Größere Modelle für den Nachtlauf (Zeit egal, Qualität zählt). Ob sie auf dem Rechner taugen, zeigt der Modellvergleich. */
export const NIGHT_CATALOG: CatalogModel[] = [
  { id: "qwen3.5:9b", label: "Qwen 3.5 · 9B", sizeGB: 6.6, minRAMGB: 16, blurb: "Deutlich gründlicher als 4B und passt gut in 16 bis 24 GB." },
  { id: "qwen3.5:27b", label: "Qwen 3.5 · 27B", sizeGB: 17, minRAMGB: 32, blurb: "Noch einmal gründlicher, aber langsam. Ab 32 GB; mit 24 GB knapp, nur nachts und mit wenig anderen Programmen." },
];

/** Vorschlag für ein größeres Nachtmodell, das noch nicht installiert ist: das größte, das sicher passt, sonst ein knappes. Spiegel: `nightSuggestion` (Swift). */
export function nightSuggestion(installed: string[], totalRAMGB: number): CatalogModel | null {
  const open = NIGHT_CATALOG.filter((m) => !installed.some((n) => sameModel(n, m.id)));
  return [...open].reverse().find((m) => m.minRAMGB <= totalRAMGB) ?? open.find((m) => m.minRAMGB <= totalRAMGB + 8) ?? null;
}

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
