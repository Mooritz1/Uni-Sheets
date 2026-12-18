import { randomUUID } from "../uuid";
import { DAY, LEARN_AHEAD_MS, MAX_LOG, defaultConfig, type Card, type CardOrigin, type CardType, type Deck, type FlashStore, type Rating, type ReviewLogEntry, type SourceRef } from "./model";
import { answer, dayStart } from "./scheduler";
import { clozeNumbers, renderCloze, stripCloze, type Seg } from "./cloze";

export type Uid = () => string;
const touch = (s: FlashStore, patch: Partial<FlashStore>): FlashStore => ({ ...s, ...patch });
export const deckByID = (s: FlashStore, id: string) => s.decks.find((d) => d.id === id);

// MARK: Stapel ----------------------------------------------------------------------------------

export function createDeck(s: FlashStore, o: { title: string; kind?: "set" | "group"; parentID?: string | null; moduleID?: string }, now: number, uid: Uid = randomUUID): { store: FlashStore; deck: Deck } {
  const parentID = o.parentID && deckByID(s, o.parentID)?.kind === "group" ? o.parentID : null;
  const deck: Deck = { id: uid(), title: o.title.trim() || "Neuer Stapel", parentID, kind: o.kind ?? "set", createdAt: now, config: defaultConfig(), moduleID: o.moduleID };
  return { store: touch(s, { decks: [...s.decks, deck] }), deck };
}
export function updateDeck(s: FlashStore, id: string, patch: Partial<Pick<Deck, "title" | "config">>): FlashStore {
  return touch(s, { decks: s.decks.map((d) => (d.id === id ? { ...d, ...patch, title: patch.title !== undefined ? (patch.title.trim() || d.title) : d.title } : d)) });
}
/** Stapel mit allen Unterstapeln (Reihenfolge: Eltern vor Kindern). */
export function deckAndDescendants(s: FlashStore, id: string): Deck[] {
  const out: Deck[] = []; const walk = (i: string) => { const d = deckByID(s, i); if (!d || out.includes(d)) return; out.push(d); s.decks.filter((x) => x.parentID === i).forEach((x) => walk(x.id)); };
  walk(id); return out;
}
export function moveDeck(s: FlashStore, id: string, parentID: string | null): FlashStore {
  if (parentID !== null) { const p = deckByID(s, parentID); if (!p || p.kind !== "group" || deckAndDescendants(s, id).some((d) => d.id === parentID)) return s; }
  return touch(s, { decks: s.decks.map((d) => (d.id === id ? { ...d, parentID } : d)) });
}
/** Löscht Stapel samt Unterstapeln und Karten. Karten erzeugter Stapel werden nicht gemerkt (Stapel verschwindet ganz). */
export function deleteDeck(s: FlashStore, id: string): FlashStore {
  const gone = new Set(deckAndDescendants(s, id).map((d) => d.id));
  return touch(s, { decks: s.decks.filter((d) => !gone.has(d.id)), cards: s.cards.filter((c) => !gone.has(c.deckID)), log: s.log.filter((l) => !gone.has(l.deckID)) });
}

// MARK: Notizen und Karten ----------------------------------------------------------------------

export interface NoteInput { deckID: string; type: CardType; front: string; back: string; extra?: string; tags?: string[]; origin?: CardOrigin; genKey?: string; source?: SourceRef }
const cardCount = (type: CardType, front: string) => (type === "reversed" ? 2 : type === "cloze" ? Math.max(1, clozeNumbers(front).length) : 1);
export const parseTags = (s: string) => [...new Set(s.split(/[\s,;]+/).map((t) => t.replace(/^#/, "").trim()).filter(Boolean))];

export function newCard(n: NoteInput, noteID: string, ord: number, id: string, now: number, startEase: number): Card {
  return { id, noteID, ord, deckID: n.deckID, type: n.type, front: n.front, back: n.back, extra: n.extra || undefined, tags: n.tags ?? [], origin: n.origin ?? "manual", genKey: n.genKey, source: n.source,
    phase: "new", due: 0, interval: 0, ease: startEase, reps: 0, lapses: 0, step: 0, suspended: false, flag: false, createdAt: now };
}
/** Fügt eine Notiz hinzu (Basis: 1 Karte, Beidseitig: 2, Lückentext: je Lücke eine). */
export function addNote(s: FlashStore, n: NoteInput, now: number, uid: Uid = randomUUID): { store: FlashStore; cards: Card[] } {
  const deck = deckByID(s, n.deckID);
  if (!deck || deck.kind !== "set" || !n.front.trim() || (n.type !== "cloze" && !n.back.trim())) return { store: s, cards: [] };
  const noteID = uid();
  const cards = Array.from({ length: cardCount(n.type, n.front) }, (_, i) => newCard(n, noteID, i, uid(), now, deck.config.startEase));
  return { store: touch(s, { cards: [...s.cards, ...cards] }), cards };
}
/** Notiz bearbeiten: Texte/Tags aller Geschwisterkarten anpassen, Lücken ergänzen oder entfernen. */
export function updateNote(s: FlashStore, noteID: string, patch: { front?: string; back?: string; extra?: string; tags?: string[]; type?: CardType }, now: number, uid: Uid = randomUUID): FlashStore {
  const sibs = s.cards.filter((c) => c.noteID === noteID);
  if (!sibs.length) return s;
  const base = sibs[0];
  const type = patch.type ?? base.type;
  const upd = { front: patch.front ?? base.front, back: patch.back ?? base.back, extra: patch.extra !== undefined ? (patch.extra || undefined) : base.extra, tags: patch.tags ?? base.tags };
  const want = cardCount(type, upd.front);
  let cards = s.cards.map((c) => (c.noteID === noteID ? { ...c, ...upd, type, genKey: c.genKey && (patch.front !== undefined || patch.back !== undefined) ? undefined : c.genKey } : c));
  cards = cards.filter((c) => c.noteID !== noteID || c.ord < want);
  const have = cards.filter((c) => c.noteID === noteID).length;
  const ease = deckByID(s, base.deckID)?.config.startEase ?? 2.5;
  for (let i = have; i < want; i++) cards.push(newCard({ deckID: base.deckID, type, ...upd, origin: base.origin, source: base.source }, noteID, i, uid(), now, ease));
  return touch(s, { cards });
}
/** Löscht eine Notiz; erzeugte Karten werden gemerkt, damit sie bei der nächsten Synchronisation nicht zurückkommen. */
export function deleteNote(s: FlashStore, noteID: string): FlashStore {
  const gone = s.cards.filter((c) => c.noteID === noteID);
  if (!gone.length) return s;
  const keys = gone.map((c) => c.genKey).filter((k): k is string => !!k);
  const decks = keys.length ? s.decks.map((d) => (d.id === gone[0].deckID ? { ...d, suppressed: [...new Set([...(d.suppressed ?? []), ...keys])] } : d)) : s.decks;
  return touch(s, { decks, cards: s.cards.filter((c) => c.noteID !== noteID), log: s.log.filter((l) => !gone.some((c) => c.id === l.cardID)) });
}
export const moveNote = (s: FlashStore, noteID: string, deckID: string): FlashStore => (deckByID(s, deckID)?.kind === "set" ? touch(s, { cards: s.cards.map((c) => (c.noteID === noteID ? { ...c, deckID } : c)) }) : s);
const mapNote = (s: FlashStore, noteID: string, f: (c: Card) => Card) => touch(s, { cards: s.cards.map((c) => (c.noteID === noteID ? f(c) : c)) });
export const setSuspended = (s: FlashStore, noteID: string, suspended: boolean) => mapNote(s, noteID, (c) => ({ ...c, suspended }));
export const setFlag = (s: FlashStore, noteID: string, flag: boolean) => mapNote(s, noteID, (c) => ({ ...c, flag }));
export const buryNote = (s: FlashStore, noteID: string, now: number, tzMin: number) => mapNote(s, noteID, (c) => ({ ...c, buriedUntil: dayStart(now, tzMin) + DAY }));
/** „Vergessen“: Karte zurück auf neu. */
export const forgetCard = (s: FlashStore, cardID: string): FlashStore => touch(s, { cards: s.cards.map((c) => (c.id === cardID ? { ...c, phase: "new", due: 0, interval: 0, reps: 0, lapses: 0, step: 0, lastReview: undefined, suspended: false } : c)) });
export const setDue = (s: FlashStore, cardID: string, days: number, now: number, tzMin: number): FlashStore =>
  touch(s, { cards: s.cards.map((c) => (c.id === cardID ? { ...c, phase: "review", interval: Math.max(1, days), due: dayStart(now, tzMin) + Math.max(0, days) * DAY, reps: Math.max(1, c.reps) } : c)) });

// MARK: Rendern ---------------------------------------------------------------------------------

export interface Rendered { question: Seg[]; answer: Seg[]; extra?: string }
const plain = (t: string): Seg[] => [{ text: t, kind: "plain" }];
export function renderCard(c: Card): Rendered {
  if (c.type === "cloze") return { question: renderCloze(c.front, c.ord, false), answer: renderCloze(c.front, c.ord, true), extra: c.back || c.extra };
  if (c.type === "reversed" && c.ord === 1) return { question: plain(c.back), answer: plain(c.front), extra: c.extra };
  return { question: plain(c.front), answer: plain(c.back), extra: c.extra };
}
export const plainFront = (c: Card) => (c.type === "cloze" ? stripCloze(c.front) : c.front);

// MARK: Lernen ----------------------------------------------------------------------------------

export interface Counts { new: number; learning: number; review: number; total: number; suspended: number }
const logToday = (s: FlashStore, deckID: string, now: number, tzMin: number) => {
  const from = dayStart(now, tzMin); let nw = 0, rv = 0;
  for (let i = s.log.length - 1; i >= 0; i--) { const l = s.log[i]; if (l.at < from) break; if (l.deckID !== deckID) continue; if (l.prevPhase === "new") nw++; else if (l.prevPhase === "review") rv++; }
  return { nw, rv };
};
const isBuried = (c: Card, now: number) => !!c.buriedUntil && c.buriedUntil > now;
const studyable = (c: Card, now: number) => !c.suspended && !isBuried(c, now);

/** Kartenwarteschlange für einen Stapel (inkl. Unterstapel) unter Tageslimits. Reihenfolge: Lernen → Wiederholen → Neu → Lernen (vorgezogen). */
export function queue(s: FlashStore, deckID: string, now: number, tzMin: number): { learning: Card[]; review: Card[]; fresh: Card[]; ahead: Card[] } {
  const decks = deckAndDescendants(s, deckID);
  const learning: Card[] = [], review: Card[] = [], fresh: Card[] = [], ahead: Card[] = [];
  for (const d of decks) {
    const cards = s.cards.filter((c) => c.deckID === d.id && studyable(c, now));
    const done = logToday(s, d.id, now, tzMin);
    const learn = cards.filter((c) => c.phase === "learning" || c.phase === "relearning");
    learning.push(...learn.filter((c) => c.due <= now)); ahead.push(...learn.filter((c) => c.due > now && c.due <= now + LEARN_AHEAD_MS));
    review.push(...cards.filter((c) => c.phase === "review" && c.due <= now).sort((a, b) => a.due - b.due).slice(0, Math.max(0, d.config.reviewsPerDay - done.rv)));
    fresh.push(...cards.filter((c) => c.phase === "new").sort((a, b) => a.createdAt - b.createdAt || a.ord - b.ord).slice(0, Math.max(0, d.config.newPerDay - done.nw)));
  }
  learning.sort((a, b) => a.due - b.due); ahead.sort((a, b) => a.due - b.due);
  return { learning, review, fresh, ahead };
}
export function nextCard(s: FlashStore, deckID: string, now: number, tzMin: number): Card | null {
  const q = queue(s, deckID, now, tzMin);
  return q.learning[0] ?? q.review[0] ?? q.fresh[0] ?? q.ahead[0] ?? null;
}
export function counts(s: FlashStore, deckID: string, now: number, tzMin: number): Counts {
  const q = queue(s, deckID, now, tzMin);
  const ids = new Set(deckAndDescendants(s, deckID).map((d) => d.id));
  const all = s.cards.filter((c) => ids.has(c.deckID));
  return { new: q.fresh.length, learning: q.learning.length + q.ahead.length, review: q.review.length, total: all.length, suspended: all.filter((c) => c.suspended).length };
}
export const dueTotal = (c: Counts) => c.new + c.learning + c.review;

export interface UndoSnapshot { before: Card; logLength: number }
/** Antwort eintragen. Liefert zusätzlich einen Rückgängig-Schnappschuss. */
export function review(s: FlashStore, cardID: string, rating: Rating, now: number, tzMin: number): { store: FlashStore; undo: UndoSnapshot } | null {
  const card = s.cards.find((c) => c.id === cardID); const deck = card && deckByID(s, card.deckID);
  if (!card || !deck) return null;
  const next = answer(card, rating, now, deck.config, tzMin);
  const entry: ReviewLogEntry = { cardID, deckID: card.deckID, at: now, rating, prevPhase: card.phase, interval: next.interval };
  const log = [...s.log, entry]; if (log.length > MAX_LOG) log.splice(0, log.length - MAX_LOG);
  return { store: touch(s, { cards: s.cards.map((c) => (c.id === cardID ? next : c)), log }), undo: { before: card, logLength: s.log.length + 1 } };
}
export function undoReview(s: FlashStore, u: UndoSnapshot): FlashStore {
  return touch(s, { cards: s.cards.map((c) => (c.id === u.before.id ? u.before : c)), log: s.log.length >= u.logLength ? s.log.slice(0, u.logLength - 1) : s.log });
}

// MARK: Baum, Suche, Statistik ------------------------------------------------------------------

export interface DeckNode { deck: Deck; children: DeckNode[]; counts: Counts }
export function deckTree(s: FlashStore, now: number, tzMin: number): DeckNode[] {
  const nat = (a: Deck, b: Deck) => a.title.localeCompare(b.title, "de", { numeric: true, sensitivity: "base" });
  const build = (parent: string | null): DeckNode[] => s.decks.filter((d) => d.parentID === parent).sort(nat).map((d) => ({ deck: d, children: build(d.id), counts: counts(s, d.id, now, tzMin) }));
  return build(null);
}
export function deckPath(s: FlashStore, id: string): string {
  const parts: string[] = []; let cur = deckByID(s, id); let guard = 0;
  while (cur && guard++ < 50) { parts.unshift(cur.title); cur = cur.parentID ? deckByID(s, cur.parentID) : undefined; }
  return parts.join(" › ");
}
/** Suche: Freitext sowie `deck:`, `tag:`, `is:new|due|learn|review|suspended|buried|flagged`, `type:`, `origin:`; `-` verneint. */
export function search(s: FlashStore, query: string, now: number, tzMin: number, scopeDeckID?: string): Card[] {
  const scope = scopeDeckID ? new Set(deckAndDescendants(s, scopeDeckID).map((d) => d.id)) : null;
  const terms = (query.match(/-?(?:\w+:)?(?:"[^"]*"|\S+)/g) ?? []).map((t) => t.replace(/"/g, ""));
  const low = (x: string) => x.toLowerCase();
  const test = (c: Card, term: string): boolean => {
    const m = /^(\w+):(.*)$/.exec(term);
    if (m) {
      const v = low(m[2]);
      switch (low(m[1])) {
        case "deck": return low(deckPath(s, c.deckID)).includes(v);
        case "tag": return c.tags.some((t) => low(t).includes(v));
        case "type": return c.type === v || (v === "lücke" && c.type === "cloze");
        case "origin": return c.origin === v;
        case "is": return v === "new" ? c.phase === "new" : v === "learn" ? c.phase === "learning" || c.phase === "relearning" : v === "review" ? c.phase === "review"
          : v === "due" ? c.phase !== "new" && c.due <= now : v === "suspended" ? c.suspended : v === "buried" ? isBuried(c, now) : v === "flagged" ? c.flag : false;
      }
    }
    return low(`${c.front} ${c.back} ${c.extra ?? ""} ${c.tags.join(" ")}`).includes(low(term));
  };
  return s.cards.filter((c) => (!scope || scope.has(c.deckID)) && terms.every((t) => (t.startsWith("-") && t.length > 1 ? !test(c, t.slice(1)) : test(c, t))));
}

export interface Stats { total: number; fresh: number; learning: number; young: number; mature: number; suspended: number; reviewsToday: number; retention: number | null; streak: number; dueForecast: number[]; last30: { day: string; count: number }[] }
export function stats(s: FlashStore, deckID: string | null, now: number, tzMin: number): Stats {
  const ids = deckID ? new Set(deckAndDescendants(s, deckID).map((d) => d.id)) : null;
  const cards = s.cards.filter((c) => !ids || ids.has(c.deckID));
  const log = s.log.filter((l) => !ids || ids.has(l.deckID));
  const from = dayStart(now, tzMin);
  const perDay = new Map<number, number>();
  for (const l of log) { const d = Math.round((from - dayStart(l.at, tzMin)) / DAY); perDay.set(d, (perDay.get(d) ?? 0) + 1); }
  const rev = log.filter((l) => l.prevPhase === "review"); const recent = rev.filter((l) => l.at >= from - 30 * DAY);
  let streak = 0; { let i = perDay.has(0) ? 0 : 1; while (perDay.has(i)) { streak++; i++; } }
  const forecast = Array.from({ length: 14 }, (_, i) => cards.filter((c) => c.phase === "review" && !c.suspended && Math.max(0, Math.floor((c.due - from) / DAY)) === i).length);
  return { total: cards.length, fresh: cards.filter((c) => c.phase === "new").length, learning: cards.filter((c) => c.phase === "learning" || c.phase === "relearning").length,
    young: cards.filter((c) => c.phase === "review" && c.interval < 21).length, mature: cards.filter((c) => c.phase === "review" && c.interval >= 21).length,
    suspended: cards.filter((c) => c.suspended).length, reviewsToday: perDay.get(0) ?? 0,
    retention: recent.length ? recent.filter((l) => l.rating > 1).length / recent.length : null, streak, dueForecast: forecast,
    last30: Array.from({ length: 30 }, (_, i) => ({ day: String(29 - i), count: perDay.get(29 - i) ?? 0 })) };
}

/** Quellenpfade der Karten nachziehen, wenn Dateien im Modul umbenannt oder verschoben wurden. Spiegel: `FlashStore.renamePaths`. */
export function renameCardPaths(s: FlashStore, moduleID: string, renames: Record<string, string>): FlashStore {
  return { ...s, cards: s.cards.map((c) => {
    const next = c.source?.moduleID?.toLowerCase() === moduleID.toLowerCase() && c.source.documentPath ? renames[c.source.documentPath] : undefined;
    return next ? { ...c, source: { ...c.source, documentPath: next } } : c;
  }) };
}
