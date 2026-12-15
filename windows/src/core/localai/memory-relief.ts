/**
 * Optional: Während des geplanten Nachtlaufs Speicherfresser beenden, damit das große Nachtmodell in den Arbeitsspeicher passt,
 * und danach wieder in den Normalzustand zurückkehren (Spiegel: `UniSheets/LocalAI/MemoryRelief.swift`).
 *
 * Sicherheitsregeln (verbindlich, auch in `main/memory-relief.ts`):
 * - Standardmäßig **aus**; beendet wird nur, was der Nutzer ausdrücklich in der Liste erlaubt hat.
 * - Nie Systemprogramme, nie Uni-Sheets selbst, nie Ollama/LM Studio.
 * - Nur sauber beenden (Fenster schließen), nie erzwingen. Fragt eine App wegen ungespeicherter Änderungen nach, bleibt sie offen.
 * - Nur eingreifen, wenn der freie Speicher nicht reicht **und** das Beenden der erlaubten Apps ihn auch reichen lässt.
 */
export interface AllowedApp { id: string; name: string }

export interface MemoryReliefSettings {
  /** Hauptschalter. Standard: aus. */
  enabled: boolean;
  /** Apps, die beendet werden dürfen (Kennung auf Windows: Prozessname in Kleinbuchstaben ohne „.exe“). */
  allowed: AllowedApp[];
  /** Andere in Ollama geladene Modelle (nicht das Nachtmodell) vorher entladen. */
  unloadOtherModels: boolean;
  /** Beendete Apps am Ende (Zeitraum vorbei oder alles ausgewertet) wieder starten. */
  restartAfter: boolean;
}

export const defaultMemoryRelief = (): MemoryReliefSettings => ({ enabled: false, allowed: [], unloadOtherModels: false, restartAfter: true });

export function normalizeMemoryRelief(raw: unknown): MemoryReliefSettings {
  const d = defaultMemoryRelief();
  if (!raw || typeof raw !== "object") return d;
  const r = raw as Record<string, unknown>;
  const bool = (k: "enabled" | "unloadOtherModels" | "restartAfter") => (typeof r[k] === "boolean" ? (r[k] as boolean) : d[k]);
  const seen = new Set<string>();
  const allowed: AllowedApp[] = [];
  if (Array.isArray(r.allowed)) {
    for (const a of r.allowed) {
      const id = typeof a?.id === "string" ? a.id : "";
      if (!id || seen.has(id)) continue;
      seen.add(id);
      allowed.push({ id, name: typeof a?.name === "string" && a.name ? a.name : id });
    }
  }
  return { enabled: bool("enabled"), allowed, unloadOtherModels: bool("unloadOtherModels"), restartAfter: bool("restartAfter") };
}

export const allowsApp = (s: MemoryReliefSettings, id: string) => s.allowed.some((a) => a.id === id);

/** Eine laufende App mit ihrem (ungefähren) Speicherverbrauch. */
export interface RunningApp {
  id: string;
  name: string;
  memoryBytes: number;
  /** Pfad zum Starten nach dem Nachtlauf; fehlt er, ist die App nicht neu startbar. */
  launchPath?: string;
}

/** Eine vom Nachtlauf beendete App (gespeichert, damit sie auch nach einem Absturz oder Neustart wieder gestartet werden kann). */
export interface ClosedApp { id: string; name: string; launchPath?: string; closedAt: number }

const GIB = 1_073_741_824;
/** Laufzeit-Aufschlag auf die Modellgröße. */
export const OVERHEAD_FACTOR = 1.15;
/** Fester Zuschlag für Kontext (KV-Cache), Seitenbilder und etwas Luft für das System: 2,5 GiB. */
export const EXTRA_BYTES = 2.5 * GIB;
/** So viel vom Arbeitsspeicher kann ein Modell höchstens belegen. */
export const MAX_SHARE_OF_PHYSICAL = 0.9;
/** So lange muss der Nutzer nichts bedient haben, bevor etwas beendet wird (Sekunden). */
export const IDLE_SECONDS_REQUIRED = 600;
/** So lange wartet der Nachtlauf auf Ruhe, danach läuft er ohne Eingriff (Millisekunden). */
export const MAX_WAIT_FOR_IDLE_MS = 30 * 60_000;
/** So lange bekommt eine App Zeit zum Beenden, bevor sie als „fragt nach“ übersprungen wird (Sekunden). */
export const QUIT_TIMEOUT_SECONDS = 25;

/** Geschätzter freier Speicher, den das Nachtmodell braucht (Größe der Modelldatei × Aufschlag + Zuschlag). */
export const neededBytes = (modelBytes: number) => Math.floor(modelBytes * OVERHEAD_FACTOR) + EXTRA_BYTES;

// ----- Geschützte Programme -----

/** Prozessnamen/Kennungen (kleingeschrieben, ohne „.exe“), die nie beendet werden: Windows-Oberfläche und -Dienste, lokale KI-Server. */
export const PROTECTED_IDS = new Set([
  "explorer", "dwm", "winlogon", "csrss", "wininit", "services", "lsass", "smss", "svchost", "system", "registry", "taskmgr",
  "searchhost", "searchapp", "searchui", "startmenuexperiencehost", "shellexperiencehost", "textinputhost", "applicationframehost",
  "runtimebroker", "sihost", "ctfmon", "fontdrvhost", "securityhealthsystray", "systemsettings", "lockapp", "widgets", "msedgewebview2",
  "ollama", "ollama app", "lm studio", "lm-studio", "lmstudio", "uni-sheets", "unisheets", "electron",
  // macOS (gleiche Regeln, falls Einstellungen übertragen werden)
  "com.apple.finder", "com.apple.dock", "de.unisheets.app", "com.electron.ollama",
]);
/** Namensbestandteile geschützter Programme (kleingeschrieben). */
export const PROTECTED_NAME_PARTS = ["ollama", "lm studio", "lmstudio", "uni-sheets", "unisheets", "llama"];
/** Systemordner (Kleinbuchstaben, Schrägstriche): Programme von dort werden nie angeboten. */
export const PROTECTED_PATH_PARTS = ["/windows/", "/windowsapps/", "/system32/", "/syswow64/"];

export function isProtected(app: { id: string; name: string; launchPath?: string }): boolean {
  const id = app.id.toLowerCase(), name = app.name.toLowerCase();
  if (PROTECTED_IDS.has(id)) return true;
  if (PROTECTED_NAME_PARTS.some((p) => name.includes(p) || id.includes(p))) return true;
  const p = (app.launchPath ?? "").toLowerCase().replace(/\\/g, "/");
  if (p && PROTECTED_PATH_PARTS.some((part) => p.includes(part))) return true;
  return false;
}

/** Apps, die in der Liste angeboten werden: nicht geschützt, nach Speicher absteigend. */
export function offerable(apps: RunningApp[]): RunningApp[] {
  return apps.filter((a) => !isProtected(a)).sort((a, b) => b.memoryBytes - a.memoryBytes || a.name.localeCompare(b.name, "de"));
}

/** Laufende Apps, die der Nutzer freigegeben hat (und die nicht geschützt sind), nach Speicher absteigend. */
export const candidates = (running: RunningApp[], s: MemoryReliefSettings) => offerable(running).filter((a) => allowsApp(s, a.id));

// ----- Entscheidung -----

export type Decision =
  /** Es ist genug frei, nichts zu tun. */
  | { kind: "enough" }
  /** Das Modell passt auch bei leerem Rechner nicht. */
  | { kind: "tooBig" }
  /** Selbst mit allen erlaubten Apps und entladenen Modellen reicht der Speicher nicht: gar nichts beenden. */
  | { kind: "insufficient"; reachable: number }
  /** So viel fehlt; die Apps in dieser Reihenfolge beenden, bis es reicht. */
  | { kind: "free"; order: RunningApp[] };

/**
 * @param needed geschätzter Bedarf (`neededBytes`)
 * @param available aktuell verfügbarer Speicher
 * @param unloadable Speicher anderer geladener Modelle, der durch Entladen frei wird (0 ohne die Option)
 * @param physical gesamter Arbeitsspeicher
 */
export function decide(needed: number, available: number, unloadable: number, physical: number, cands: RunningApp[]): Decision {
  if (available >= needed) return { kind: "enough" };
  if (needed > physical * MAX_SHARE_OF_PHYSICAL) return { kind: "tooBig" };
  const afterUnload = available + unloadable;
  if (afterUnload >= needed) return { kind: "free", order: [] };
  const pool = cands.reduce((s, a) => s + a.memoryBytes, 0);
  if (afterUnload + pool < needed) return { kind: "insufficient", reachable: afterUnload + pool };
  const deficit = needed - afterUnload;
  const desc = [...cands].sort((a, b) => b.memoryBytes - a.memoryBytes);
  // Möglichst wenige Apps: die kleinste, die allein reicht; sonst von der größten an.
  const single = [...desc].reverse().find((a) => a.memoryBytes >= deficit);
  const order = single ? [single, ...desc.filter((a) => a.id !== single.id)] : desc;
  return { kind: "free", order };
}

// ----- Text -----

export function gb(bytes: number): string {
  const v = bytes / GIB;
  return (v >= 10 ? v.toFixed(0) : v.toFixed(1)).replace(".", ",") + " GB";
}

export function timestamp(d: Date = new Date()): string {
  const p = (n: number) => String(n).padStart(2, "0");
  return `${p(d.getDate())}.${p(d.getMonth() + 1)}. ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
}

/** Ollama nennt Modelle mit und ohne „:latest“. */
export function sameModelName(a: string, b: string): boolean {
  const norm = (s: string) => { const t = s.toLowerCase(); return t.endsWith(":latest") ? t.slice(0, -7) : t; };
  return norm(a) === norm(b);
}
