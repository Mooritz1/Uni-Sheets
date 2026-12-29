// Nachtlauf unter Windows: Ollama starten, zugeklappt weiterlaufen, Protokoll und Aufräumen des früheren Weckens (Aufgabenplanung, Deckel-Einstellung).
// Spiegel: `NightRun.swift` und `NightWakeCleanup.swift` in `UniSheets/LocalAI/`.
import { execFile, spawn } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { LEGACY_TASK_NAME } from "../core/localai";

export type Exec = (file: string, args: string[]) => Promise<{ stdout: string; code: number }>;
/** Ohne Shell: Argumente gehen einzeln an das Programm. */
const defaultExec: Exec = (file, args) => new Promise((resolve) => {
  execFile(file, args, { windowsHide: true, timeout: 30_000 }, (err, stdout) => resolve({ stdout: String(stdout ?? ""), code: err ? 1 : 0 }));
});

/** Wert von „Beim Zuklappen“ im Netzbetrieb (0 nichts, 1 Energie sparen, 2 Ruhezustand, 3 herunterfahren) aus `powercfg /qh`. */
export function parseLidAction(output: string): number | null {
  // Sprachunabhängig: Die beiden letzten Hexwerte sind „Netzbetrieb“ und „Akkubetrieb“.
  const values = output.match(/0x[0-9a-f]{8}\b/gi) ?? [];
  const ac = values.length >= 2 ? parseInt(values[values.length - 2], 16) : NaN;
  return ac >= 0 && ac <= 3 ? ac : null;
}

const LID = ["SCHEME_CURRENT", "SUB_BUTTONS", "LIDACTION"];

export class NightRun {
  private lidFile: string;
  readonly logFile: string;
  constructor(root: string, private exec: Exec = defaultExec, private platform: string = process.platform) {
    this.lidFile = path.join(root, "NightWake", "lid.json");
    this.logFile = path.join(root, "Logs", "Nachtlauf.log");
  }

  // ----- Früheres Wecken entfernen (braucht keine Adminrechte) -----

  /** Löscht die alte Aufgabe und stellt „Beim Zuklappen“ zurück, falls ein alter Nachtlauf das geändert hatte. */
  async removeLegacyWake(): Promise<boolean> {
    if (this.platform !== "win32") return true;
    await this.releaseLid();
    if ((await this.exec("schtasks.exe", ["/Query", "/TN", LEGACY_TASK_NAME])).code !== 0) return true;
    const ok = (await this.exec("schtasks.exe", ["/Delete", "/TN", LEGACY_TASK_NAME, "/F"])).code === 0;
    this.log(ok ? "Früheres Wecken zum Nachtlauf entfernt." : "Früheres Wecken ließ sich nicht entfernen: Aufgabe „Uni-Sheets Nachtlauf“ bitte in der Aufgabenplanung löschen.");
    return ok;
  }

  // ----- Zugeklappt weiterlaufen (nur solange der Durchlauf ansteht oder läuft, siehe `AppService.updateAwake`) -----

  /** Zuklappen im Netzbetrieb ohne Wirkung. Der alte Wert wird vorher gesichert, damit ihn auch ein Neustart zurückholt. */
  async holdLid(): Promise<void> {
    if (this.platform !== "win32" || fs.existsSync(this.lidFile)) return;
    const old = parseLidAction((await this.exec("powercfg.exe", ["/qh", ...LID])).stdout);
    if (old === null) { this.log("Einstellung „Beim Zuklappen“ nicht lesbar, bleibt unverändert."); return; }
    if (old === 0) return;
    fs.mkdirSync(path.dirname(this.lidFile), { recursive: true });
    fs.writeFileSync(this.lidFile, JSON.stringify({ ac: old }));
    await this.setLid(0);
  }
  async releaseLid(): Promise<void> {
    if (this.platform !== "win32" || !fs.existsSync(this.lidFile)) return;
    let old: unknown;
    try { old = JSON.parse(fs.readFileSync(this.lidFile, "utf8"))?.ac; } catch { /* beschädigt */ }
    // 1 = Energie sparen (Windows-Standard), falls die Sicherung unlesbar ist.
    if (await this.setLid(old === 1 || old === 2 || old === 3 ? old : 1)) fs.rmSync(this.lidFile, { force: true });
  }
  private async setLid(value: number): Promise<boolean> {
    const a = await this.exec("powercfg.exe", ["/setacvalueindex", ...LID, String(value)]);
    const b = await this.exec("powercfg.exe", ["/setactive", "SCHEME_CURRENT"]);
    return a.code === 0 && b.code === 0;
  }

  // ----- Ollama -----

  /** Startet Ollama im Hintergrund, falls installiert. */
  startOllama(): boolean {
    const app = path.join(process.env.LOCALAPPDATA ?? "", "Programs", "Ollama", "ollama app.exe");
    const [file, args] = this.platform === "win32" && fs.existsSync(app) ? [app, [] as string[]] : ["ollama", ["serve"]];
    try {
      const child = spawn(file, args, { detached: true, stdio: "ignore", windowsHide: true });
      child.on("error", () => {});
      child.unref();
      return true;
    } catch { return false; }
  }

  // ----- Protokoll (`Logs/Nachtlauf.log`) -----

  log(text: string, now = new Date()) {
    const p = (n: number) => String(n).padStart(2, "0");
    const stamp = `${now.getFullYear()}-${p(now.getMonth() + 1)}-${p(now.getDate())} ${p(now.getHours())}:${p(now.getMinutes())}:${p(now.getSeconds())}`;
    try {
      fs.mkdirSync(path.dirname(this.logFile), { recursive: true });
      fs.writeFileSync(this.logFile, [...this.lines().slice(-399), `${stamp} ${text}`].join("\n") + "\n");
    } catch { /* egal */ }
  }
  lines(): string[] { try { return fs.readFileSync(this.logFile, "utf8").split("\n").filter(Boolean); } catch { return []; } }
}
