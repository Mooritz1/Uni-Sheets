/**
 * „Rechner zum Nachtlauf wecken“ (Teil von `AISchedule`, Spiegel: `UniSheets/LocalAI/NightWake.swift`).
 * Eine Aufgabe der Windows-Aufgabenplanung (ohne Adminrechte) weckt den Rechner und startet Uni-Sheets mit `--nightrun`
 * im Infobereich. Reine Funktionen; ausgeführt wird das in `main/night-wake.ts`.
 */
export interface NightWakeSettings {
  enabled: boolean;
  /** Schon so viele Minuten vor Beginn wach bleiben (0 = nur 2 Minuten vorher wecken). */
  leadMinutes: number;
  /** Während des Laufs im Netzbetrieb: Zuklappen löst keinen Ruhezustand aus (danach gilt wieder die alte Einstellung). */
  lidStaysAwake: boolean;
}
export const LEAD_CHOICES = [0, 30, 60, 180];
export const defaultNightWake = (): NightWakeSettings => ({ enabled: false, leadMinutes: 0, lidStaysAwake: false });
export function normalizeNightWake(raw: unknown): NightWakeSettings {
  const r = (raw && typeof raw === "object" ? raw : {}) as Record<string, unknown>;
  return { enabled: r.enabled === true, leadMinutes: LEAD_CHOICES.includes(r.leadMinutes as number) ? (r.leadMinutes as number) : 0, lidStaysAwake: r.lidStaysAwake === true };
}

export const NIGHT_TASK_NAME = "Uni-Sheets Nachtlauf";
export const NIGHT_ARGUMENT = "--nightrun";

/** Wecken 2 Minuten vor Beginn bzw. `lead` Minuten vorher (über Mitternacht). */
export const beginMinutes = (start: number, lead: number) => (((start - Math.max(lead, 2)) % 1440) + 1440) % 1440;

const escapeXML = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const two = (n: number) => String(n).padStart(2, "0");

/**
 * Aufgabe als XML. Startet nur im Netzbetrieb. `StopIfGoingOnBatteries` bleibt aus: Windows würde Uni-Sheets sonst beim
 * Abziehen des Netzteils hart beenden, auch wenn du gerade darin arbeitest. Das übernimmt die App selbst.
 */
export function taskXML({ exePath, begin, user }: { exePath: string; begin: number; user?: string }): string {
  if (!Number.isInteger(begin) || begin < 0 || begin > 1439) throw new Error("Ungültige Uhrzeit");
  return `<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Weckt den Rechner für den geplanten KI-Durchlauf von Uni-Sheets. Ein- und ausschalten in Uni-Sheets unter Einstellungen, Lokale KI.</Description></RegistrationInfo>
  <Triggers><CalendarTrigger><StartBoundary>2026-01-01T${two(Math.floor(begin / 60))}:${two(begin % 60)}:00</StartBoundary><Enabled>true</Enabled><ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay></CalendarTrigger></Triggers>
  <Principals><Principal id="Author">${user ? `<UserId>${escapeXML(user)}</UserId>` : ""}<LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>true</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <Enabled>true</Enabled>
    <WakeToRun>true</WakeToRun>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author"><Exec><Command>${escapeXML(exePath)}</Command><Arguments>${NIGHT_ARGUMENT}</Arguments></Exec></Actions>
</Task>
`;
}

const unescapeXML = (s: string) => s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, "&");

export type NightWakeStatus = "notInstalled" | "outdated" | "current";
/** `xml`: Ausgabe von `schtasks /Query /XML` (null = Aufgabe fehlt). */
export function taskStatus(xml: string | null, expected: { exePath: string; begin: number }): NightWakeStatus {
  if (xml === null) return "notInstalled";
  const command = xml.match(/<Command>([^<]*)<\/Command>/)?.[1], time = xml.match(/<StartBoundary>[^<]*T(\d\d):(\d\d)/);
  const same = command !== undefined && unescapeXML(command).toLowerCase() === expected.exePath.toLowerCase()
    && !!time && +time[1] * 60 + +time[2] === expected.begin;
  return same ? "current" : "outdated";
}

/**
 * Was „Beim Zuklappen“ im Netzbetrieb tut, aus `powercfg /query SCHEME_CURRENT SUB_BUTTONS LIDACTION`. Die Ausgabe ist
 * übersetzt, deshalb zählen nur die Zahlen: Die letzten beiden Hex-Werte sind Netzbetrieb und Akku.
 */
export function parseLidAction(output: string): number | null {
  const values = [...output.matchAll(/:\s*0x([0-9a-f]{8})\s*$/gim)].map((m) => parseInt(m[1], 16));
  const ac = values.length >= 2 ? values[values.length - 2] : undefined;
  return ac !== undefined && ac >= 0 && ac <= 3 ? ac : null;
}

/** Was eine mit `--nightrun` gestartete App tun soll: auswerten, kurz auf den Beginn warten oder wieder beenden (Zeitraum verpasst). */
export function nightLaunchDecision(active: boolean, next: Date | null, now: Date, lead: number): "run" | "wait" | "quit" {
  if (active) return "run";
  return next && next.getTime() - now.getTime() <= (Math.max(lead, 2) + 1) * 60_000 ? "wait" : "quit";
}

export const NIGHT_BEGIN_MARKER = "Nachtlauf beginnt";
/** Zeilen des letzten Nachtlaufs (für „Letzter Nachtlauf“ in den Einstellungen). */
export function lastNightRun(lines: string[]): string[] {
  let i = lines.length - 1;
  while (i >= 0 && !lines[i].includes(NIGHT_BEGIN_MARKER)) i--;
  return i < 0 ? lines.slice(-3) : lines.slice(i);
}
