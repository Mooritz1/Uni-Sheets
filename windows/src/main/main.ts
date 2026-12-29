import { app, BrowserWindow, Tray, nativeImage, Notification, dialog, ipcMain, net, powerMonitor, powerSaveBlocker, protocol, shell, Menu } from "electron";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { API_NAMES, type AppEvent } from "../shared/api";
import { AppService, type Platform } from "./app-service";
import { setWorkerOcrDir, shutdownExtraction } from "./extraction-client";
import { JSONStore } from "./store";
import { LEGACY_NIGHT_ARGUMENT } from "../core/localai/night-run";
import { NightRun } from "./night-run";
import fs from "node:fs";

protocol.registerSchemesAsPrivileged([{ scheme: "unisheets-file", privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true, bypassCSP: true } }]);

let win: BrowserWindow | null = null;
let service: AppService;

const platform: Platform = {
  version: app.getVersion(),
  platform: process.platform === "win32" ? "Windows" : process.platform === "darwin" ? "macOS" : "Linux",
  osVersion: os.release(),
  userName: os.userInfo().username,
  async pickFolder(title) {
    const r = await dialog.showOpenDialog(win!, { title, properties: ["openDirectory"] });
    return r.canceled ? null : r.filePaths[0];
  },
  async pickFile(title, filters, multi) {
    const r = await dialog.showOpenDialog(win!, { title, filters, properties: multi ? ["openFile", "multiSelections"] : ["openFile"] });
    return r.canceled ? null : r.filePaths;
  },
  async saveFile(title, defaultName, content, filters) {
    const r = await dialog.showSaveDialog(win!, { title, defaultPath: path.join(app.getPath("documents"), defaultName), filters });
    if (r.canceled || !r.filePath) return false;
    fs.writeFileSync(r.filePath, content, "utf8");
    return true;
  },
  async saveBinary(title, defaultName, data, filters) {
    const r = await dialog.showSaveDialog(win!, { title, defaultPath: path.join(app.getPath("documents"), defaultName), filters });
    if (r.canceled || !r.filePath) return false;
    fs.writeFileSync(r.filePath, data);
    return true;
  },
  async confirm(title, message, detail, buttons) {
    const r = await dialog.showMessageBox(win!, { type: "question", title, message, detail, buttons, defaultId: 0, cancelId: buttons.length - 1, noLink: true });
    return r.response;
  },
  async openPath(p) { await shell.openPath(p); },
  async reveal(p) { shell.showItemInFolder(p); },
  async openExternal(url) { await shell.openExternal(url); },
  relaunch() { app.relaunch(); app.exit(0); },
  async confirmReport(summary) {
    const r = await dialog.showMessageBox(win!, {
      type: "question", title: "Fehlerbericht senden?", message: "In Uni-Sheets ist ein Fehler aufgetreten.",
      detail: `Möchtest du einen anonymen Fehlerbericht erstellen?\n\n• Es werden keine Pfade, Dateinamen, Modulnamen oder E-Mail-Adressen übertragen.\n• Nichts wird automatisch gesendet: Der Bericht öffnet sich als vorbefülltes GitHub-Ticket (du prüfst ihn vor dem Absenden) oder wird als Datei gespeichert.\n\n${summary}`,
      buttons: ["Als GitHub-Ticket öffnen", "Als Datei speichern", "Nicht senden"], defaultId: 2, cancelId: 2, noLink: true,
    });
    return r.response === 0 ? "issue" : r.response === 1 ? "file" : "no";
  },
  desktopNotification(title, body) { if (Notification.isSupported()) { const n = new Notification({ title, body, silent: false }); n.on("click", () => { win?.show(); win?.focus(); }); n.show(); } },
  notify(title, message) { if (win) void dialog.showMessageBox(win!, { type: "info", title, message }); },
  idleSeconds() { return powerMonitor.getSystemIdleTime(); },
  onBattery() { return powerMonitor.isOnBatteryPower(); },
  windowOpen() { return win !== null && !inTray; },
  keepAwake(on) {
    // Geplanter KI-Durchlauf: Ruhezustand verhindern, solange noch Dateien ausgewertet werden (Bildschirm darf aus).
    if (on && awakeBlocker === null) awakeBlocker = powerSaveBlocker.start("prevent-app-suspension");
    else if (!on && awakeBlocker !== null) { powerSaveBlocker.stop(awakeBlocker); awakeBlocker = null; }
  },
};
let awakeBlocker: number | null = null;

let reporting = false;
const reported = new Map<string, number>();
async function handleFatal(title: string, err: unknown) {
  const e = err as Error;
  // Ohne Fenster antwortet niemand: nur protokollieren.
  if (!win) { service?.logs.add("error", `${title}: ${e?.message ?? err}`); return; }
  const key = `${title}:${String(e?.message).slice(0, 80)}`;
  if (reporting || Date.now() - (reported.get(key) ?? 0) < 5 * 60_000) return;
  reported.set(key, Date.now());
  reporting = true;
  try { await service?.reportProblem(title, String(e?.message ?? err), e?.stack); } finally { reporting = false; }
}

// Infobereich (Tray): Ist eine Lernkarten-Erinnerung eingeschaltet, beendet das Schließen des Fensters die App nicht,
// damit die Erinnerung zur eingestellten Zeit kommt. „Beenden“ im Tray-Menü beendet sie wirklich.
let tray: Tray | null = null;
let quitting = false;
/** Fenster in den Infobereich geschlossen: Die lokale KI pausiert dann. */
let inTray = false;
function showWindow() {
  if (!win) createWindow();
  win?.show(); if (win?.isMinimized()) win.restore(); win?.focus();
  inTray = false; service?.powerChanged();
}
function ensureTray() {
  if (tray) return;
  const img = nativeImage.createFromPath(path.join(__dirname, "..", "..", "build", "icon.png")).resize({ width: 16, height: 16 });
  tray = new Tray(img);
  tray.setToolTip("Uni-Sheets – läuft im Hintergrund (Lernkarten-Erinnerungen)");
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: "Uni-Sheets öffnen", click: showWindow },
    { type: "separator" },
    { label: "Beenden", click: () => { quitting = true; app.quit(); } },
  ]));
  tray.on("click", showWindow);
}

function createWindow() {
  win = new BrowserWindow({
    width: 1280, height: 820, minWidth: 900, minHeight: 600, title: "Uni-Sheets", backgroundColor: "#f6f6f4",
    titleBarStyle: process.platform === "win32" ? "default" : "hiddenInset",
    webPreferences: { preload: path.join(__dirname, "preload.js"), contextIsolation: true, nodeIntegration: false, sandbox: true },
  });
  Menu.setApplicationMenu(null);
  win.webContents.setWindowOpenHandler(({ url }) => { if (/^https:\/\//.test(url)) void shell.openExternal(url); return { action: "deny" }; });
  win.webContents.on("will-navigate", (e, url) => { if (!url.startsWith("file://")) e.preventDefault(); });
  void win.loadFile(path.join(__dirname, "..", "renderer", "index.html"));
  win.on("close", (e) => {
    if (quitting || process.platform === "darwin" || !service?.hasCardReminders()) return;
    e.preventDefault(); win?.hide(); ensureTray();
    inTray = true; service?.powerChanged();
  });
  win.on("closed", () => { win = null; service?.powerChanged(); });
  inTray = false; service?.powerChanged();
}

// Eine Aufgabe früherer Versionen startet Uni-Sheets nachts unsichtbar: nur noch diese Aufgabe entfernen und beenden.
const legacyNightLaunch = process.argv.includes(LEGACY_NIGHT_ARGUMENT);
// Nur eine Instanz: Läuft Uni-Sheets schon, zeigt sie ihr Fenster.
const primary = process.env.UNISHEETS_DATA_DIR !== undefined || app.requestSingleInstanceLock();
if (!primary) app.exit(0);
app.on("second-instance", (_e, argv) => { if (!argv.includes(LEGACY_NIGHT_ARGUMENT)) showWindow(); });

if (primary) void app.whenReady().then(async () => {
  const root = process.env.UNISHEETS_DATA_DIR ?? path.join(app.getPath("appData"), "UniSheets");
  if (legacyNightLaunch) { await new NightRun(root).removeLegacyWake().catch(() => {}); app.exit(0); return; }
  setWorkerOcrDir(path.join(root, "Cache", "ocr"));
  service = new AppService(new JSONStore(root), platform);
  service.emit = (e: AppEvent) => win?.webContents.send("event", e);

  protocol.handle("unisheets-file", (req) => {
    const u = new URL(req.url);
    const parts = u.pathname.split("/").filter(Boolean).map(decodeURIComponent);
    const abs = u.hostname === "h" ? service.resolveHandnote(parts[0], parts[1] ?? "") : service.resolveFile(parts[0], parts.slice(1).join("/"));
    return abs ? net.fetch(pathToFileURL(abs).toString()) : new Response("not found", { status: 404 });
  });
  ipcMain.handle("api", async (_e, name: string, ...args: unknown[]) => {
    if (!(API_NAMES as string[]).includes(name)) throw new Error("Unbekannter Aufruf");
    try { return await (service as any)[name](...args); }
    catch (err: any) { service.logs.add("error", `${name}: ${err?.message}`); void handleFatal(`Fehler in ${name}`, err); throw err; }
  });
  createWindow();
  // Stromschutz der lokalen KI: sofort reagieren, nicht erst bei der nächsten Prüfung alle 30 Sekunden.
  powerMonitor.on("on-battery", () => service.powerChanged());
  powerMonitor.on("on-ac", () => service.powerChanged());
  powerMonitor.on("resume", () => service.powerChanged());
  // Lernkarten-Erinnerungen (laufen, solange die App läuft).
  setTimeout(() => service.checkCardReminders(), 8000);
  setInterval(() => service.checkCardReminders(), 60_000);
  app.on("activate", () => { if (!BrowserWindow.getAllWindows().length) createWindow(); });
});

process.on("uncaughtException", (e) => void handleFatal("Unerwarteter Fehler", e));
process.on("unhandledRejection", (e) => void handleFatal("Unbehandelter Fehler", e));
let aiStopped = false;
app.on("before-quit", (e) => {
  quitting = true; tray?.destroy(); tray = null; service?.flush();
  if (service && !aiStopped) {
    // Die KI darf nach dem Beenden nicht weiterrechnen: Anfrage abbrechen, Modell entladen (höchstens 2 Sekunden warten).
    e.preventDefault(); aiStopped = true;
    void Promise.race([service.stopAI(), new Promise((r) => setTimeout(r, 2000))]).catch(() => {}).finally(() => app.quit());
    return;
  }
  void shutdownExtraction();
});
app.on("window-all-closed", () => { if (process.platform !== "darwin") app.quit(); });
