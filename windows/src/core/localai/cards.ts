// Lernkarten der lokalen KI in den Speicher übernehmen. Spiegel: `UniSheets/LocalAI/LocalAICards.swift`.
import { randomUUID } from "../uuid";
import { addNote, createDeck } from "../cards/store";
import type { FlashStore } from "../cards/model";
import type { AICard } from "./prompts";

type Uid = () => string;
export interface GeneratedAICard extends AICard { documentPath: string; documentTitle: string }

const norm = (s: string) => s.toLowerCase().normalize("NFKD").replace(/[^\p{L}\p{N}]+/gu, " ").trim();
/** Stabiler Schlüssel einer KI-Karte (gleich wie `CardQuality.genKey("ai", front)` auf macOS). */
export const aiGenKey = (front: string) => `ai|${norm(front)}`;

/** Modul-Stapel suchen oder anlegen (bei Semester/Ordner als Eltern in einer gleichnamigen Gruppe). */
export function ensureModuleDeck(s: FlashStore, moduleID: string, title: string, groupTitle: string | null, now: number, uid: Uid = randomUUID): { store: FlashStore; deckID: string } {
  const existing = s.decks.find((d) => d.moduleID === moduleID);
  if (existing) return { store: s, deckID: existing.id };
  let store = s; let parentID: string | null = null;
  if (groupTitle) {
    const grp = store.decks.find((d) => d.kind === "group" && d.title === groupTitle && !d.parentID);
    if (grp) parentID = grp.id;
    else { const r = createDeck(store, { title: groupTitle, kind: "group" }, now, uid); store = r.store; parentID = r.deck.id; }
  }
  const r = createDeck(store, { title, parentID, moduleID }, now, uid);
  return { store: r.store, deckID: r.deck.id };
}

/** Fügt KI-Karten hinzu (Herkunft „ai“, Quelle mit Seite). Gleiche Frage im Stapel oder von dir gelöschte → übersprungen. */
export function addAICards(s: FlashStore, cards: GeneratedAICard[], deckID: string, moduleID: string, now: number, uid: Uid = randomUUID): { store: FlashStore; added: number; duplicates: number } {
  const deck = s.decks.find((d) => d.id === deckID);
  const suppressed = new Set(deck?.suppressed ?? []);
  const known = new Set(s.cards.filter((c) => c.deckID === deckID).flatMap((c) => [c.genKey, aiGenKey(c.front)].filter((k): k is string => !!k)));
  let store = s, added = 0, duplicates = 0;
  for (const c of cards) {
    const key = aiGenKey(c.front);
    if (suppressed.has(key) || known.has(key)) { duplicates++; continue; }
    const r = addNote(store, { deckID, type: c.type, front: c.front, back: c.back, extra: c.extra, tags: c.tags.length ? c.tags : ["KI"], origin: "ai", genKey: key,
      source: { moduleID, documentPath: c.documentPath, title: c.documentTitle, pageIndex: c.pageIndex ?? 0 } }, now, uid);
    if (r.cards.length) { store = r.store; added++; known.add(key); }
  }
  return { store, added, duplicates };
}
