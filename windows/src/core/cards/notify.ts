import { counts, dueTotal } from "./store";
import { dayKey, dayStart } from "./scheduler";
import { MINUTE, type FlashStore } from "./model";

export interface Reminder { deckID: string; title: string; due: number }
/** Erinnerungen, die jetzt fällig sind: Uhrzeit des Stapels erreicht, heute noch nicht gesendet, Karten fällig. */
export function pendingReminders(s: FlashStore, now: number, tzMin: number): Reminder[] {
  const today = dayKey(now, tzMin); const out: Reminder[] = [];
  const localMinutes = (((Math.floor(now / MINUTE) + tzMin) % 1440) + 1440) % 1440;
  void dayStart;
  for (const d of s.decks) {
    const n = d.config.notify; if (!n.enabled) continue;
    if (s.notified[d.id] === today) continue;
    if (localMinutes < n.hour * 60 + n.minute) continue;
    const due = dueTotal(counts(s, d.id, now, tzMin));
    if (due > 0) out.push({ deckID: d.id, title: d.title, due });
  }
  return out;
}
export const markNotified = (s: FlashStore, deckIDs: string[], now: number, tzMin: number): FlashStore => ({ ...s, notified: { ...s.notified, ...Object.fromEntries(deckIDs.map((i) => [i, dayKey(now, tzMin)])) } });
