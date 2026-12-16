import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFile, spawn } from "node:child_process";
import {
  IDLE_SECONDS_REQUIRED, MAX_WAIT_FOR_IDLE_MS, QUIT_TIMEOUT_SECONDS, allowsApp, candidates, decide, gb, isProtected, neededBytes, offerable,
  sameModelName, timestamp, type ClosedApp, type RunningApp,
} from "../core/localai/memory-relief";
import type { LocalAISettings } from "../core/localai/settings";

/**
 * Speicher für den Nachtlauf freimachen (Spiegel: `UniSheets/LocalAI/MemoryReliefRunner.swift`).
 * Logik und Sicherheitsregeln stehen in `core/localai/memory-relief.ts`; hier der Ablauf und der Windows-Zugriff.
 */

/** Systemzugriff (in Tests ersetzbar). */
export interface ReliefSystem {
  physicalBytes(): number;
  /** Verfügbarer Speicher (frei plus sofort wiederverwendbar). */
  availableBytes(): number;
  /** Sekunden seit der letzten Eingabe (Maus, Tastatur). */
  idleSeconds(): number;
  runningApps(): Promise<RunningApp[]>;
  isRunning(id: string): Promise<boolean>;
  /** Bittet die App höflich, sich zu beenden (Fenster schließen). Erzwingt nie etwas. */
  requestQuit(id: string): Promise<boolean>;
  launch(launchPath: string): Promise<boolean>;
}

/** Ollama-Seite: Größe des Nachtmodells, geladene Modelle, Entladen. */
export interface ReliefModels {
  sizeBytes(model: string): Promise<number | null>;
  loaded(): Promise<Record<string, number>>;
  unload(model: string): Promise<void>;
}

/** Zustand (beendete Apps) und Protokoll (`MemoryRelief/state.json`, `Logs/Nachtlauf-Speicher.log`). */
export interface ReliefStore {
  loadClosed(): ClosedApp[];
  saveClosed(closed: ClosedApp[]): void;
  append(line: string): void;
  tail(count: number): string[];
}

export const MAX_LOG_LINES = 400;

export class FileReliefStore implements ReliefStore {
  private stateFile: string; private logFile: string;
  constructor(root: string) {
    this.stateFile = path.join(root, "MemoryRelief", "state.json");
    this.logFile = path.join(root, "Logs", "Nachtlauf-Speicher.log");
  }
  get logPath() { return this.logFile; }
  loadClosed(): ClosedApp[] {
    try {
      const j = JSON.parse(fs.readFileSync(this.stateFile, "utf8"));
      return (Array.isArray(j?.closed) ? j.closed : []).filter((a: any) => typeof a?.id === "string" && typeof a?.name === "string")
        .map((a: any) => ({ id: a.id, name: a.name, launchPath: typeof a.launchPath === "string" ? a.launchPath : undefined, closedAt: Number(a.closedAt) || 0 }));
    } catch { return []; }
  }
  saveClosed(closed: ClosedApp[]) {
    try {
      fs.mkdirSync(path.dirname(this.stateFile), { recursive: true });
      const tmp = this.stateFile + ".tmp";
      fs.writeFileSync(tmp, JSON.stringify({ closed }));
      fs.renameSync(tmp, this.stateFile);
    } catch { /* Protokoll bleibt wichtiger als der Zustand */ }
  }
  append(line: string) {
    try {
      fs.mkdirSync(path.dirname(this.logFile), { recursive: true });
      const lines = [...this.tail(MAX_LOG_LINES - 1), line];
      fs.writeFileSync(this.logFile, lines.join("\n") + "\n");
    } catch { /* egal */ }
  }
  tail(count: number): string[] {
    try { return fs.readFileSync(this.logFile, "utf8").split("\n").filter((l) => l.length > 0).slice(-count); } catch { return []; }
  }
}

export type PrepareOutcome = "proceed" | "waitForIdle";

export interface RunnerOptions {
  /** Wartezeit in Sekunden (in Tests ohne Warten). */
  pause?: (seconds: number) => Promise<void>;
  now?: () => number;
}

/** Führt das Freimachen aus und stellt danach den Normalzustand wieder her. Alle Schritte stehen im Protokoll. */
export class MemoryReliefRunner {
  private waitingSince: number | null = null;
  private closedApps: ClosedApp[];
  private pause: (seconds: number) => Promise<void>;
  private now: () => number;
  constructor(private system: ReliefSystem, private models: ReliefModels, private store: ReliefStore, opts: RunnerOptions = {}) {
    this.pause = opts.pause ?? ((s) => new Promise((r) => setTimeout(r, s * 1000)));
    this.now = opts.now ?? (() => Date.now());
    this.closedApps = store.loadClosed();
  }

  get closed(): ClosedApp[] { return [...this.closedApps]; }
  recentLog(count = 12): string[] { return this.store.tail(count); }

  private log(message: string) { this.store.append(`${timestamp(new Date(this.now()))} ${message}`); }

  /** Vor dem Nachtlauf: prüft den Speicher und beendet bei Bedarf erlaubte Apps. Nach „waitForIdle“ erneut aufrufen. */
  async prepare(ai: LocalAISettings): Promise<PrepareOutcome> {
    const relief = ai.schedule.freeMemory;
    if (!relief.enabled) return "proceed";
    if (ai.provider !== "ollama") { this.log("Speicher freimachen übersprungen: gilt nur mit Ollama."); return "proceed"; }
    const night = ai.nightModel || ai.model;
    if (!night) { this.log("Speicher freimachen übersprungen: kein Nachtmodell gewählt."); return "proceed"; }
    const size = await this.models.sizeBytes(night);
    if (!size || size <= 0) { this.log(`Speicher freimachen übersprungen: Größe von „${night}“ unbekannt, nichts beendet.`); return "proceed"; }
    const loaded = await this.models.loaded();
    if (Object.keys(loaded).some((n) => sameModelName(n, night))) { this.log(`„${night}“ ist schon geladen, nichts zu tun.`); return "proceed"; }
    const needed = neededBytes(size);
    const available = this.system.availableBytes();
    const others = Object.entries(loaded).filter(([n]) => !sameModelName(n, night));
    const unloadable = relief.unloadOtherModels ? others.reduce((s, [, b]) => s + b, 0) : 0;
    const cands = candidates(await this.system.runningApps(), relief);
    const d = decide(needed, available, unloadable, this.system.physicalBytes(), cands);
    switch (d.kind) {
      case "enough":
        this.log(`Speicher reicht: ${gb(available)} verfügbar, für „${night}“ nötig etwa ${gb(needed)}. Nichts beendet.`);
        return "proceed";
      case "tooBig":
        this.log(`„${night}“ braucht etwa ${gb(needed)} und passt auf diesem Rechner auch bei leerem Speicher nicht (${gb(this.system.physicalBytes())} gesamt). Nichts beendet; ein kleineres Nachtmodell wählen.`);
        return "proceed";
      case "insufficient":
        this.log(`Selbst mit allen erlaubten Apps wären nur etwa ${gb(d.reachable)} frei, nötig ${gb(needed)}. Nichts beendet.`);
        return "proceed";
      case "free": {
        // Eingriff nur, wenn der Nutzer nichts bedient.
        if (this.system.idleSeconds() < IDLE_SECONDS_REQUIRED) {
          const t = this.now();
          if (this.waitingSince === null) {
            this.waitingSince = t;
            this.log(`Speicher knapp (${gb(available)} verfügbar, nötig ${gb(needed)}), aber du bist aktiv. Warte auf Ruhe.`);
          }
          if (t - this.waitingSince < MAX_WAIT_FOR_IDLE_MS) return "waitForIdle";
          this.waitingSince = null;
          this.log(`Nach ${Math.round(MAX_WAIT_FOR_IDLE_MS / 60_000)} Minuten immer noch aktiv: nichts beendet, der Nachtlauf startet trotzdem.`);
          return "proceed";
        }
        this.waitingSince = null;
        this.log(`Speicher knapp: ${gb(available)} verfügbar, für „${night}“ nötig etwa ${gb(needed)}.`);
        await this.free(needed, d.order, others, relief);
        return "proceed";
      }
    }
  }

  private async free(needed: number, order: RunningApp[], others: [string, number][], relief: LocalAISettings["schedule"]["freeMemory"]) {
    if (relief.unloadOtherModels && others.length) {
      for (const [name, bytes] of [...others].sort((a, b) => a[0].localeCompare(b[0]))) {
        await this.models.unload(name);
        this.log(`Ollama-Modell „${name}“ entladen (etwa ${gb(bytes)}).`);
      }
      await this.pause(3);
    }
    let available = this.system.availableBytes();
    if (available >= needed) { this.log(`Nach dem Entladen reicht der Speicher (${gb(available)} verfügbar). Keine App beendet.`); return; }
    for (const app of order) {
      // Sicherheitsnetz: nie etwas Geschütztes oder nicht Erlaubtes, auch wenn die Liste anderes enthielte.
      if (isProtected(app) || !allowsApp(relief, app.id)) continue;
      if (!(await this.system.isRunning(app.id))) continue;
      if (!(await this.system.requestQuit(app.id))) { this.log(`„${app.name}“ hat die Bitte zum Beenden nicht angenommen, übersprungen.`); continue; }
      this.log(`„${app.name}“ (etwa ${gb(app.memoryBytes)}) gebeten, sich zu beenden.`);
      let waited = 0;
      while (waited < QUIT_TIMEOUT_SECONDS && (await this.system.isRunning(app.id))) { await this.pause(1); waited += 1; }
      if (await this.system.isRunning(app.id)) {
        this.log(`„${app.name}“ ist noch offen und fragt vermutlich wegen ungespeicherter Änderungen nach. Übersprungen, nichts erzwungen.`);
        continue;
      }
      this.closedApps.push({ id: app.id, name: app.name, launchPath: app.launchPath, closedAt: this.now() });
      this.store.saveClosed(this.closedApps);
      this.log(`„${app.name}“ sauber beendet.`);
      await this.pause(2);
      available = this.system.availableBytes();
      if (available >= needed) break;
    }
    this.log(`Verfügbar jetzt ${gb(available)}, nötig ${gb(needed)}: Speicher ${available >= needed ? "reicht jetzt" : "reicht trotzdem nicht ganz"}. Der Nachtlauf startet.`);
  }

  /** Nach dem Nachtlauf: beendete Apps wieder starten (falls erlaubt) und den Zustand zurücksetzen. */
  async restore(ai: LocalAISettings, reason: string) {
    this.waitingSince = null;
    if (!this.closedApps.length) return;
    const pending = this.closedApps;
    this.closedApps = [];
    this.store.saveClosed([]);
    if (!ai.schedule.freeMemory.restartAfter) {
      this.log(`${reason}: ${pending.length} beendete App(s) bleiben zu (Neustart ist aus): ${pending.map((a) => a.name).join(", ")}.`);
      return;
    }
    this.log(`${reason}: starte ${pending.length} beendete App(s) wieder.`);
    for (const app of pending) {
      if (await this.system.isRunning(app.id)) { this.log(`„${app.name}“ läuft schon wieder, nichts zu tun.`); continue; }
      if (!app.launchPath) { this.log(`„${app.name}“ kann nicht automatisch gestartet werden (kein Pfad).`); continue; }
      this.log((await this.system.launch(app.launchPath)) ? `„${app.name}“ gestartet.` : `„${app.name}“ ließ sich nicht starten.`);
    }
  }
}

// ----- Windows-Zugriff -----

/** Erlaubte Zeichen einer Prozesskennung (kommt aus den Einstellungen und geht in einen PowerShell-Aufruf). */
export const SAFE_ID = /^[A-Za-z0-9_.\- ]{1,80}$/;

type Exec = (file: string, args: string[]) => Promise<{ stdout: string; code: number }>;
const defaultExec: Exec = (file, args) => new Promise((resolve) => {
  execFile(file, args, { windowsHide: true, maxBuffer: 16 * 1024 * 1024, timeout: 30_000 }, (err, stdout) => {
    resolve({ stdout: String(stdout ?? ""), code: err ? (typeof (err as any).code === "number" ? (err as any).code : 1) : 0 });
  });
});

interface RawProc { n: string; i: number; w: number; h: number; p?: string | null; d?: string | null }

/**
 * Windows: laufende Programme mit Fenster über PowerShell (`Get-Process`), Beenden mit `taskkill /PID` OHNE `/F`
 * (schickt nur die Bitte zum Schließen; Programme mit ungespeicherten Änderungen fragen nach und bleiben offen).
 */
export class WindowsReliefSystem implements ReliefSystem {
  constructor(private idle: () => number, private exec: Exec = defaultExec, private platform: string = process.platform) {}

  physicalBytes() { return os.totalmem(); }
  /** `os.freemem()` meldet unter Windows den verfügbaren Speicher (frei plus Standby-Cache). */
  availableBytes() { return os.freemem(); }
  idleSeconds() { return this.idle(); }

  private async processes(): Promise<RawProc[]> {
    if (this.platform !== "win32") return [];
    const script = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; Get-Process | Where-Object { $_.SessionId -ne 0 } | ForEach-Object { " +
      "$w=[int64]$_.MainWindowHandle; $d=$null; if ($w -ne 0) { try { $d=$_.Description } catch {} }; " +
      "[pscustomobject]@{ n=$_.ProcessName; i=$_.Id; w=[int64]$_.WorkingSet64; h=$w; p=$_.Path; d=$d } } | ConvertTo-Json -Compress";
    const r = await this.exec("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", script]);
    if (r.code !== 0 || !r.stdout.trim()) return [];
    try { const j = JSON.parse(r.stdout); return Array.isArray(j) ? j : [j]; } catch { return []; }
  }

  async runningApps(): Promise<RunningApp[]> {
    const groups = new Map<string, RawProc[]>();
    for (const p of await this.processes()) {
      if (!p || typeof p.n !== "string") continue;
      const key = p.n.toLowerCase();
      groups.set(key, [...(groups.get(key) ?? []), p]);
    }
    const out: RunningApp[] = [];
    for (const [id, procs] of groups) {
      const windowed = procs.filter((p) => Number(p.h) !== 0);
      if (!windowed.length || !SAFE_ID.test(id)) continue;
      const main = windowed[0];
      const launchPath = main.p && /\.exe$/i.test(main.p) ? main.p : undefined;
      out.push({ id, name: (main.d && main.d.trim()) || main.n, memoryBytes: procs.reduce((s, p) => s + (Number(p.w) || 0), 0), launchPath });
    }
    return out;
  }

  async isRunning(id: string): Promise<boolean> {
    if (this.platform !== "win32" || !SAFE_ID.test(id)) return false;
    const r = await this.exec("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", `@(Get-Process -Name '${id}' -ErrorAction SilentlyContinue).Count`]);
    return r.code === 0 && Number(r.stdout.trim()) > 0;
  }

  async requestQuit(id: string): Promise<boolean> {
    if (this.platform !== "win32" || !SAFE_ID.test(id) || isProtected({ id, name: id })) return false;
    const pids = (await this.processes()).filter((p) => String(p.n).toLowerCase() === id && Number(p.h) !== 0).map((p) => Number(p.i)).filter((n) => Number.isInteger(n) && n > 0);
    let sent = false;
    // Ohne /F: nur die Bitte zum Schließen. Nie erzwingen.
    for (const pid of pids) { const r = await this.exec("taskkill.exe", ["/PID", String(pid)]); sent = sent || r.code === 0; }
    return sent;
  }

  async launch(launchPath: string): Promise<boolean> {
    if (!/\.exe$/i.test(launchPath) || !fs.existsSync(launchPath)) return false;
    return new Promise((resolve) => {
      try {
        const child = spawn(launchPath, [], { detached: true, stdio: "ignore", windowsHide: false });
        child.once("error", () => resolve(false));
        child.once("spawn", () => { child.unref(); resolve(true); });
      } catch { resolve(false); }
    });
  }
}

/** Ollama-Anbindung über den `LocalAIClient`. */
export function ollamaReliefModels(client: () => { status(): Promise<{ models: { name: string; sizeBytes?: number }[] }>; loaded(): Promise<Record<string, number>>; unload(model?: string): Promise<void> }): ReliefModels {
  return {
    async sizeBytes(model) { try { return (await client().status()).models.find((m) => sameModelName(m.name, model))?.sizeBytes ?? null; } catch { return null; } },
    loaded: () => client().loaded(),
    unload: (model) => client().unload(model),
  };
}

export { offerable };
