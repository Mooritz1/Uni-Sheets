import { DAY, MINUTE, ROLLOVER_HOURS, type Card, type DeckConfig, type Rating } from "./model";

/** Beginn des aktuellen Lerntags (Wechsel um 4 Uhr lokal, wie Anki). `tzMin` = Minuten östlich von UTC. */
export function dayStart(now: number, tzMin: number): number {
  const shift = tzMin * MINUTE + ROLLOVER_HOURS * 3_600_000;
  return Math.floor((now + shift) / DAY) * DAY - shift;
}
export const dayKey = (now: number, tzMin: number) => new Date(dayStart(now, tzMin) + tzMin * MINUTE + ROLLOVER_HOURS * 3_600_000).toISOString().slice(0, 10);

const MAX_INTERVAL = 36_500;
const MIN_EASE = 1.3;
const round = (x: number) => Math.round(x);

function stepsFor(card: Card, cfg: DeckConfig) { return card.phase === "relearning" ? cfg.relearnSteps : cfg.learningSteps; }

/** Wartezeit (Minuten) für einen „Schwer“-Druck im Lernschritt. */
function hardDelay(steps: number[], step: number): number {
  const cur = steps[Math.min(step, steps.length - 1)] ?? 1;
  if (step === 0 && steps.length > 1) return (steps[0] + steps[1]) / 2;
  if (step === 0) return cur * 1.5;
  return cur;
}

function graduate(card: Card, days: number, now: number, tzMin: number, cfg: DeckConfig): Card {
  void cfg;
  return { ...card, phase: "review", interval: days, step: 0, due: dayStart(now, tzMin) + days * DAY };
}

/** Antwort auf eine Karte einarbeiten (Anki-SM-2-Verfahren mit Lernschritten). */
export function answer(card: Card, rating: Rating, now: number, cfg: DeckConfig, tzMin: number): Card {
  const c: Card = { ...card, reps: card.reps + 1, lastReview: now, buriedUntil: undefined };
  if (c.phase === "new") { c.phase = "learning"; c.step = 0; c.ease = cfg.startEase; }
  if (c.phase === "learning" || c.phase === "relearning") {
    const steps = stepsFor(c, cfg);
    const back = c.phase === "relearning";
    if (rating === 1) { c.step = 0; c.due = now + (steps[0] ?? 1) * MINUTE; return c; }
    if (rating === 2) { c.due = now + hardDelay(steps, c.step) * MINUTE; return c; }
    if (rating === 4) return back ? graduate(c, Math.max(1, c.interval), now, tzMin, cfg) : graduate(c, cfg.easyDays, now, tzMin, cfg);
    const next = c.step + 1;
    if (next >= steps.length) return back ? graduate(c, Math.max(1, c.interval), now, tzMin, cfg) : graduate(c, cfg.graduatingDays, now, tzMin, cfg);
    c.step = next; c.due = now + steps[next] * MINUTE; return c;
  }
  // Wiederholung
  const late = Math.max(0, Math.floor((dayStart(now, tzMin) - c.due) / DAY)); // überfällige Tage
  const ivl = c.interval;
  if (rating === 1) {
    c.lapses += 1; c.ease = Math.max(MIN_EASE, c.ease - 0.2);
    c.interval = 1; c.phase = "relearning"; c.step = 0; c.due = now + (cfg.relearnSteps[0] ?? 10) * MINUTE;
    if (c.lapses >= cfg.leechThreshold && !c.tags.includes("leech")) { c.tags = [...c.tags, "leech"]; c.suspended = true; }
    return c;
  }
  const hard = Math.max(ivl + 1, round((ivl + late / 4) * 1.2));
  const good = Math.max(hard + 1, round((ivl + late / 2) * c.ease));
  const easy = Math.max(good + 1, round((ivl + late) * c.ease * 1.3));
  if (rating === 2) { c.interval = Math.min(MAX_INTERVAL, hard); c.ease = Math.max(MIN_EASE, c.ease - 0.15); }
  else if (rating === 3) c.interval = Math.min(MAX_INTERVAL, good);
  else { c.interval = Math.min(MAX_INTERVAL, easy); c.ease += 0.15; }
  c.due = dayStart(now, tzMin) + c.interval * DAY;
  return c;
}

export function formatInterval(ms: number): string {
  const m = ms / MINUTE;
  if (m < 1) return "<1 Min";
  if (m < 60) return `${Math.round(m)} Min`;
  const h = m / 60;
  if (h < 24) return `${Math.round(h)} Std`;
  const d = h / 24;
  if (d < 31) return `${Math.round(d)} T`;
  if (d < 365) return `${(d / 30.4).toFixed(1).replace(/\.0$/, "").replace(".", ",")} Mon`;
  return `${(d / 365).toFixed(1).replace(/\.0$/, "").replace(".", ",")} J`;
}

/** Beschriftungen der vier Antwort-Knöpfe („10 Min“, „3 T“ …). */
export function previewLabels(card: Card, now: number, cfg: DeckConfig, tzMin: number): [string, string, string, string] {
  const l = ([1, 2, 3, 4] as Rating[]).map((r) => { const n = answer(card, r, now, cfg, tzMin); return formatInterval(n.phase === "review" ? n.interval * DAY : n.due - now); });
  return [l[0], l[1], l[2], l[3]];
}
