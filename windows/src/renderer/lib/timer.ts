import type { TimerSettings } from "../../core/types";

export type TimerPhase = "focus" | "pause" | "longPause";
export interface TimerState { phase: TimerPhase; running: boolean; endAt: number | null; remainingMs: number; completedFocus: number; signalToken: number; lastSignal: TimerPhase | null }

export const phaseMs = (s: TimerSettings, phase: TimerPhase) => 60000 * (phase === "focus" ? s.focusMinutes : phase === "pause" ? s.pauseMinutes : s.longPauseMinutes);

/** Reine Timer-Logik über Ziel-Zeitpunkt (kein Drift). Zeit wird injiziert → testbar. */
export function initialTimer(s: TimerSettings): TimerState {
  return { phase: "focus", running: false, endAt: null, remainingMs: phaseMs(s, "focus"), completedFocus: 0, signalToken: 0, lastSignal: null };
}
export function start(t: TimerState, now: number): TimerState { return t.running ? t : { ...t, running: true, endAt: now + t.remainingMs }; }
export function pause(t: TimerState, now: number): TimerState { return t.running ? { ...t, running: false, endAt: null, remainingMs: Math.max(0, (t.endAt ?? now) - now) } : t; }
export function reset(t: TimerState, s: TimerSettings): TimerState { return { ...initialTimer(s), signalToken: t.signalToken }; }

function nextPhase(t: TimerState, s: TimerSettings): { phase: TimerPhase; completedFocus: number } {
  if (t.phase !== "focus") return { phase: "focus", completedFocus: t.completedFocus };
  const done = t.completedFocus + 1;
  return { phase: s.longPauseEvery > 0 && done % s.longPauseEvery === 0 ? "longPause" : "pause", completedFocus: done };
}
export function skip(t: TimerState, s: TimerSettings, now: number, signal = false): TimerState {
  const n = nextPhase(t, s);
  const base: TimerState = { ...t, phase: n.phase, completedFocus: n.completedFocus, remainingMs: phaseMs(s, n.phase), running: false, endAt: null,
    signalToken: signal ? t.signalToken + 1 : t.signalToken, lastSignal: signal ? t.phase : t.lastSignal };
  return signal && s.autoStartNextPhase ? start(base, now) : base;
}
export function tick(t: TimerState, s: TimerSettings, now: number): TimerState {
  if (!t.running || t.endAt === null) return t;
  const left = t.endAt - now;
  if (left > 0) return { ...t, remainingMs: left };
  return skip(t, s, now, true);
}
export function format(ms: number): string {
  const total = Math.ceil(ms / 1000), m = Math.floor(total / 60), sec = total % 60;
  return `${String(m).padStart(2, "0")}:${String(sec).padStart(2, "0")}`;
}
export const phaseLabel = (p: TimerPhase) => (p === "focus" ? "Lernen" : p === "pause" ? "Pause" : "Lange Pause");
