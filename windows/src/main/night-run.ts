// Nachtlauf unter Windows: Ollama starten, Protokoll und Aufräumen des früheren Weckens (Aufgabenplanung, Deckel-Einstellung).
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
  private async releaseLid(): Promise<void> {
    if (!fs.existsSync(this.lidFile)) return;
    let old: unknown;
    try { old = JSON.parse(fs.readFileSync(this.lidFile, "utf8"))?.ac; } catch { /* beschädigt */ }
    // 1 = Energie sparen (Windows-Standard), falls die Sicherung unlesbar ist.
    const value = old === 1 || old === 2 || old === 3 ? old : 1;
    const a = await this.exec("powercfg.exe", ["/setacvalueindex", ...LID, String(value)]);
    const b = await this.exec("powercfg.exe", ["/setactive", "SCHEME_CURRENT"]);
    if (a.code === 0 && b.code === 0) fs.rmSync(this.lidFile, { force: true });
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
