// Nachtlauf-Wecken unter Windows: Aufgabenplanung, Deckel-Einstellung, Ollama starten, Protokoll.
// Spiegel: `UniSheets/LocalAI/NightWakeInstaller.swift` und `NightRun.swift`; Regeln in `core/localai/night-wake.ts`.
import { execFile, spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { NIGHT_TASK_NAME, parseLidAction, taskStatus, taskXML, type NightWakeStatus } from "../core/localai";

export type Exec = (file: string, args: string[]) => Promise<{ stdout: string; code: number }>;
/** Ohne Shell: Argumente gehen einzeln an das Programm. */
const defaultExec: Exec = (file, args) => new Promise((resolve) => {
  execFile(file, args, { windowsHide: true, timeout: 30_000 }, (err, stdout) => resolve({ stdout: String(stdout ?? ""), code: err ? 1 : 0 }));
});

const LID = ["SCHEME_CURRENT", "SUB_BUTTONS", "LIDACTION"];

export class NightWake {
  private lidFile: string;
  readonly logFile: string;
  constructor(root: string, private exec: Exec = defaultExec, private platform: string = process.platform,
    /** Portable Fassung: Pfad der eigentlichen Datei, nicht des entpackten Temp-Ordners. */
    readonly exePath: string = process.env.PORTABLE_EXECUTABLE_FILE ?? process.execPath,
    private user: string | undefined = process.env.USERNAME ? `${process.env.USERDOMAIN ? `${process.env.USERDOMAIN}\\` : ""}${process.env.USERNAME}` : undefined) {
    this.lidFile = path.join(root, "NightWake", "lid.json");
    this.logFile = path.join(root, "Logs", "Nachtlauf.log");
  }
  get supported() { return this.platform === "win32"; }

  // ----- Aufgabenplanung -----

  async status(begin: number): Promise<NightWakeStatus> {
    if (!this.supported) return "notInstalled";
    const r = await this.exec("schtasks.exe", ["/Query", "/TN", NIGHT_TASK_NAME, "/XML"]);
    return taskStatus(r.code === 0 ? r.stdout : null, { exePath: this.exePath, begin });
  }
  /** Anlegen bzw. ersetzen (ohne Adminrechte, nur für den angemeldeten Nutzer). */
  async install(begin: number): Promise<boolean> {
    if (!this.supported) return false;
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "unisheets-task-"));
    try {
      const file = path.join(dir, "task.xml");
      // `schtasks` erwartet UTF-16 mit BOM.
      fs.writeFileSync(file, "\ufeff" + taskXML({ exePath: this.exePath, begin, user: this.user }), "utf16le");
      return (await this.exec("schtasks.exe", ["/Create", "/TN", NIGHT_TASK_NAME, "/XML", file, "/F"])).code === 0;
    } finally { fs.rmSync(dir, { recursive: true, force: true }); }
  }
  async uninstall(): Promise<boolean> {
    if (!this.supported) return true;
    if ((await this.exec("schtasks.exe", ["/Query", "/TN", NIGHT_TASK_NAME])).code !== 0) return true;
    return (await this.exec("schtasks.exe", ["/Delete", "/TN", NIGHT_TASK_NAME, "/F"])).code === 0;
  }

  // ----- Deckel -----

  /** Zuklappen im Netzbetrieb ohne Wirkung. Der alte Wert wird vorher gesichert, damit ihn auch ein Neustart zurückholt. */
  async holdLid(): Promise<void> {
    if (!this.supported || fs.existsSync(this.lidFile)) return;
    const old = parseLidAction((await this.exec("powercfg.exe", ["/qh", ...LID])).stdout);
    if (old === null) { this.log("Einstellung „Beim Zuklappen“ nicht lesbar, bleibt unverändert."); return; }
    if (old === 0) return;
    fs.mkdirSync(path.dirname(this.lidFile), { recursive: true });
    fs.writeFileSync(this.lidFile, JSON.stringify({ ac: old }));
    await this.setLid(0);
  }
  async releaseLid(): Promise<void> {
    if (!this.supported || !fs.existsSync(this.lidFile)) return;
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
    const [file, args] = this.supported && fs.existsSync(app) ? [app, [] as string[]] : ["ollama", ["serve"]];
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
