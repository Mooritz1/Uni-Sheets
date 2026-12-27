/** Protokoll des Nachtlaufs und Namen des früheren Weckens. Spiegel: `NightRun.swift` und `NightWakeCleanup.swift` in `UniSheets/LocalAI/`. */

/**
 * Frühere Versionen konnten den Rechner über diese Aufgabe der Windows-Aufgabenplanung wecken und Uni-Sheets unsichtbar
 * starten. Das gibt es nicht mehr (die KI läuft nur in der offenen App); die Aufgabe wird beim Start entfernt.
 */
export const LEGACY_TASK_NAME = "Uni-Sheets Nachtlauf";
export const LEGACY_NIGHT_ARGUMENT = "--nightrun";

export const NIGHT_BEGIN_MARKER = "Nachtlauf beginnt";
/** Zeilen des letzten Nachtlaufs (für „Letzter Nachtlauf“ in den Einstellungen). */
export function lastNightRun(lines: string[]): string[] {
  let i = lines.length - 1;
  while (i >= 0 && !lines[i].includes(NIGHT_BEGIN_MARKER)) i--;
  return i < 0 ? lines.slice(-3) : lines.slice(i);
}
