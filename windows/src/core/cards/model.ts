/** Lernkarten-Datenmodell (Anki-artig). Identisches JSON-Format wie in Swift (`UniSheets/Flashcards`); alle Zeiten in Epoch-Millisekunden. */
export type CardType = "basic" | "reversed" | "cloze";
export type CardPhase = "new" | "learning" | "review" | "relearning";
export type Rating = 1 | 2 | 3 | 4; // Nochmal, Schwer, Gut, Leicht
export type CardOrigin = "manual" | "generated" | "imported" | "ai";

export interface NotifyConfig { enabled: boolean; hour: number; minute: number }
export interface DeckConfig {
  newPerDay: number; reviewsPerDay: number;
  /** Lernschritte in Minuten. */
  learningSteps: number[]; relearnSteps: number[];
  graduatingDays: number; easyDays: number; startEase: number; leechThreshold: number;
  notify: NotifyConfig;
}
export interface Deck {
  id: string; title: string; parentID: string | null;
  /** „set“ = Stapel mit Karten, „group“ = Gruppe (z. B. ein Semester), die andere Stapel bündelt. */
  kind: "set" | "group";
  createdAt: number; config: DeckConfig;
  /** Automatisch erzeugter Modul-Stapel. */
  moduleID?: string;
  /** Schlüssel erzeugter Karten, die der Nutzer gelöscht hat (kommen nicht wieder). */
  suppressed?: string[];
}
export interface SourceRef { moduleID?: string; documentPath?: string; title?: string; pageIndex?: number }
export interface Card {
  id: string; noteID: string; ord: number; deckID: string; type: CardType;
  front: string; back: string; extra?: string; tags: string[];
  origin: CardOrigin; genKey?: string; source?: SourceRef;
  phase: CardPhase; due: number; interval: number; ease: number; reps: number; lapses: number; step: number;
  lastReview?: number; suspended: boolean; buriedUntil?: number; flag: boolean; createdAt: number;
}
export interface ReviewLogEntry { cardID: string; deckID: string; at: number; rating: Rating; prevPhase: CardPhase; interval: number }
export interface FlashStore {
  version: 1; decks: Deck[]; cards: Card[]; log: ReviewLogEntry[];
  /** Deck-ID → Tagesschlüssel der zuletzt gesendeten Erinnerung. */
  notified: Record<string, string>;
}

export const DAY = 86_400_000;
export const MINUTE = 60_000;
export const ROLLOVER_HOURS = 4;
export const LEARN_AHEAD_MS = 20 * MINUTE;
export const MAX_LOG = 20_000;

export const defaultConfig = (): DeckConfig => ({
  newPerDay: 20, reviewsPerDay: 200, learningSteps: [1, 10], relearnSteps: [10],
  graduatingDays: 1, easyDays: 4, startEase: 2.5, leechThreshold: 8,
  notify: { enabled: false, hour: 18, minute: 0 },
});
export const emptyStore = (): FlashStore => ({ version: 1, decks: [], cards: [], log: [], notified: {} });

/** Tolerantes Normalisieren geladener Daten (fehlende Felder → Standard). */
export function normalizeStore(raw: any): FlashStore {
  const s = emptyStore();
  if (!raw || typeof raw !== "object") return s;
  const d = defaultConfig();
  s.decks = (Array.isArray(raw.decks) ? raw.decks : []).filter((x: any) => x && typeof x.id === "string").map((x: any): Deck => ({
    id: x.id, title: String(x.title ?? "Stapel"), parentID: x.parentID ?? null, kind: x.kind === "group" ? "group" : "set",
    createdAt: Number(x.createdAt) || 0, moduleID: x.moduleID ?? undefined, suppressed: Array.isArray(x.suppressed) ? x.suppressed : undefined,
    config: { ...d, ...(x.config ?? {}), notify: { ...d.notify, ...(x.config?.notify ?? {}) } },
  }));
  s.cards = (Array.isArray(raw.cards) ? raw.cards : []).filter((x: any) => x && typeof x.id === "string").map((x: any): Card => ({
    id: x.id, noteID: x.noteID ?? x.id, ord: Number(x.ord) || 0, deckID: x.deckID, type: x.type === "cloze" || x.type === "reversed" ? x.type : "basic",
    front: String(x.front ?? ""), back: String(x.back ?? ""), extra: x.extra ?? undefined, tags: Array.isArray(x.tags) ? x.tags.map(String) : [],
    origin: ["generated", "imported", "ai"].includes(x.origin) ? x.origin : "manual", genKey: x.genKey ?? undefined, source: x.source ?? undefined,
    phase: ["learning", "review", "relearning"].includes(x.phase) ? x.phase : "new", due: Number(x.due) || 0, interval: Number(x.interval) || 0,
    ease: Number(x.ease) || d.startEase, reps: Number(x.reps) || 0, lapses: Number(x.lapses) || 0, step: Number(x.step) || 0,
    lastReview: x.lastReview ?? undefined, suspended: !!x.suspended, buriedUntil: x.buriedUntil ?? undefined, flag: !!x.flag, createdAt: Number(x.createdAt) || 0,
  }));
  const ids = new Set(s.decks.map((x) => x.id));
  s.cards = s.cards.filter((c) => ids.has(c.deckID));
  s.log = Array.isArray(raw.log) ? raw.log.filter((x: any) => x && typeof x.cardID === "string") : [];
  s.notified = raw.notified && typeof raw.notified === "object" ? raw.notified : {};
  return s;
}
