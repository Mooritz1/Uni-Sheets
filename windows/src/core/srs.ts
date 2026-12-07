import type { CardState, StudyProgress, TopicStatus } from "./types";

export const CARD_INTERVALS = [0, 1, 3, 7, 16, 35];
export const newCard = (): CardState => ({ box: 0, due: 0, reviews: 0, lapses: 0 });
export const isDue = (c: CardState, at: number) => c.due <= at;

/** Leitner: gewusst → nächstes Fach; nicht gewusst → Fach 0, in 10 Minuten erneut. */
export function reviewed(c: CardState, knewIt: boolean, at: number): CardState {
  const next = { ...c, reviews: c.reviews + 1, lastReviewed: at };
  if (knewIt) next.box = Math.min(CARD_INTERVALS.length - 1, c.box + 1); else { next.box = 0; next.lapses += 1; }
  next.due = knewIt ? at + CARD_INTERVALS[next.box] * 86400000 : at + 600000;
  return next;
}
export const nextStatus = (s: TopicStatus): TopicStatus => (s === "new" ? "understood" : s === "understood" ? "review" : "new");
export const emptyProgress = (moduleNodeID: string): StudyProgress => ({ moduleNodeID, topics: {}, cards: {}, doneTasks: [] });
