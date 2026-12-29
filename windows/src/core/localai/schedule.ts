import { defaultMemoryRelief, normalizeMemoryRelief, type MemoryReliefSettings } from "./memory-relief";

/**
 * Geplanter KI-Durchlauf, z. B. jede Nacht von 01:00 bis 07:00 (Spiegel: `UniSheets/LocalAI/AISchedule.swift`).
 * Der Durchlauf arbeitet nur, solange das Fenster offen ist und der Rechner am Netzteil hängt (siehe `power.ts`).
 * Reine Funktionen auf lokaler Uhrzeit, damit sie ohne Electron testbar sind.
 */
export interface AISchedule {
  enabled: boolean;
  /** Beginn und Ende in Minuten nach Mitternacht. Ende vor Beginn = über Mitternacht. */
  startMinutes: number;
  endMinutes: number;
  /** Tagsüber nicht auswerten: Die KI arbeitet nur im geplanten Zeitraum. */
  onlyInWindow: boolean;
  /** Im Zeitraum gründlicher auswerten (Voreinstellung „Gründlich“). */
  thorough: boolean;
  /** Rechner für den Durchlauf nicht einschlafen lassen, auch zugeklappt (nur am Netzteil und solange noch Dateien offen sind). */
  keepAwake: boolean;
  /** Beim nächsten Durchlauf einmal alles verwerfen und vollständig neu auswerten. */
  redoAllNext: boolean;
  /**
   * Tagsüber schon ausgewertete Dateien nachts noch einmal auswerten (Tiefenanalyse, Nachtmodell). Standard aus: Jede Datei
   * wird sonst nur einmal ausgewertet (Moritz, 2026-12-28). Ersetzt `upgradeToNightModel`, das von selbst an war.
   */
  improveDayFiles: boolean;
  /** Tiefenanalyse: Dateien, die nachts drankommen, ausführlich auswerten (ohne Organisatorisches und Wiederholungen). */
  deepAnalysis: boolean;
  /** Ausführliche Lernkarten je Datei vorbereiten (in `notes.aiCards`, nicht in den Stapeln). */
  prepareCards: boolean;
  /** Modul-Wissen (`Kontext/…/Modul.md`) verbessern: Kurzbeschreibung und belegte Notizen. */
  improveKnowledge: boolean;
  /** Optional: Speicherverbraucher beenden, solange das große Nachtmodell auswertet (Standard: aus, siehe `memory-relief.ts`). */
  freeMemory: MemoryReliefSettings;
}

export const defaultSchedule = (): AISchedule => ({ enabled: false, startMinutes: 60, endMinutes: 420, onlyInWindow: false, thorough: false, keepAwake: true, redoAllNext: false, improveDayFiles: false, deepAnalysis: true, prepareCards: true, improveKnowledge: true, freeMemory: defaultMemoryRelief() });

export function normalizeSchedule(raw: unknown): AISchedule {
  const d = defaultSchedule();
  if (!raw || typeof raw !== "object") return d;
  const r = raw as Record<string, unknown>;
  const bool = (k: Exclude<keyof AISchedule, "freeMemory">) => (typeof r[k] === "boolean" ? (r[k] as boolean) : (d[k] as boolean));
  const min = (k: "startMinutes" | "endMinutes") => (typeof r[k] === "number" && isFinite(r[k] as number) ? Math.min(1439, Math.max(0, Math.round(r[k] as number))) : d[k]);
  return { enabled: bool("enabled"), startMinutes: min("startMinutes"), endMinutes: min("endMinutes"), onlyInWindow: bool("onlyInWindow"), thorough: bool("thorough"), keepAwake: bool("keepAwake"), redoAllNext: bool("redoAllNext"), improveDayFiles: bool("improveDayFiles"),
    deepAnalysis: bool("deepAnalysis"), prepareCards: bool("prepareCards"), improveKnowledge: bool("improveKnowledge"), freeMemory: normalizeMemoryRelief(r.freeMemory) };
}

/** Länge des Zeitraums in Minuten (gleiche Uhrzeiten = 24 Stunden). */
export function durationMinutes(s: AISchedule): number {
  const d = (s.endMinutes - s.startMinutes + 1440) % 1440;
  return d === 0 ? 1440 : d;
}

const at = (day: Date, offsetDays: number, minutes: number) => new Date(day.getFullYear(), day.getMonth(), day.getDate() + offsetDays, 0, minutes);
const addMinutes = (d: Date, m: number) => { const x = new Date(d); x.setMinutes(x.getMinutes() + m); return x; };

/** Beginn des Zeitraums, in dem `now` liegt, sonst null. */
export function windowStart(s: AISchedule, now: Date): Date | null {
  if (!s.enabled) return null;
  for (const offset of [0, -1]) {
    const start = at(now, offset, s.startMinutes), end = addMinutes(start, durationMinutes(s));
    if (now >= start && now < end) return start;
  }
  return null;
}
export const isActive = (s: AISchedule, now: Date) => windowStart(s, now) !== null;
export function windowEnd(s: AISchedule, now: Date): Date | null { const st = windowStart(s, now); return st ? addMinutes(st, durationMinutes(s)) : null; }
export function nextStart(s: AISchedule, now: Date): Date | null {
  if (!s.enabled) return null;
  for (const offset of [0, 1]) { const st = at(now, offset, s.startMinutes); if (st > now) return st; }
  return null;
}
/** So lange vor dem Beginn bleibt der Rechner für den Durchlauf wach (er weckt sich nie selbst). */
export const WAIT_AWAKE_HOURS = 6;
/** Beginnt der nächste Durchlauf bald genug, um bis dahin wach zu bleiben? */
export function startsSoon(s: AISchedule, now: Date): boolean {
  const next = nextStart(s, now);
  return next !== null && next.getTime() - now.getTime() <= WAIT_AWAKE_HOURS * 3_600_000;
}
/** Darf die KI jetzt im Hintergrund auswerten? */
export const allowsRefinement = (s: AISchedule, now: Date) => !s.enabled || !s.onlyInWindow || isActive(s, now);

export const clock = (m: number) => `${String(Math.floor(m / 60)).padStart(2, "0")}:${String(m % 60).padStart(2, "0")}`;
export const parseClock = (v: string): number | null => { const m = v.match(/^(\d{1,2}):(\d{2})$/); if (!m) return null; const h = +m[1], mi = +m[2]; return h < 24 && mi < 60 ? h * 60 + mi : null; };

/** „Heute, 01:00 bis 07:00“ / „Läuft gerade, bis 07:00“ / „Aus“. */
export function scheduleStatus(s: AISchedule, now: Date): string {
  if (!s.enabled) return "Aus";
  if (isActive(s, now)) return `Läuft gerade, bis ${clock(s.endMinutes)}`;
  const next = nextStart(s, now);
  if (!next) return "";
  const day = next.toDateString() === now.toDateString() ? "Heute" : "Morgen";
  return `${day}, ${clock(s.startMinutes)} bis ${clock(s.endMinutes)}`;
}

/** Was der Planer bei einem Zeitschritt tun soll (reine Zustandslogik, Spiegel von `AIScheduler.tick`). */
export type ScheduleAction = "none" | "start" | "startRedo" | "end";
export function scheduleTransition(s: AISchedule, now: Date, activeWindow: number | null): { action: ScheduleAction; window: number | null } {
  const st = windowStart(s, now)?.getTime() ?? null;
  if (st !== null && st !== activeWindow) return { action: s.redoAllNext ? "startRedo" : "start", window: st };
  if (st === null && activeWindow !== null) return { action: "end", window: null };
  return { action: "none", window: activeWindow };
}
