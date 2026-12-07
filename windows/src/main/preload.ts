import { contextBridge, ipcRenderer, webUtils } from "electron";
import type { AppEvent } from "../shared/api";

// Sandbox-Preload: darf nur 'electron' laden → kein Import weiterer Module zur Laufzeit.
contextBridge.exposeInMainWorld("unisheets", {
  call: (name: string, ...args: unknown[]) => ipcRenderer.invoke("api", name, ...args),
  onEvent(cb: (e: AppEvent) => void) {
    const h = (_: unknown, e: AppEvent) => cb(e);
    ipcRenderer.on("event", h);
    return () => ipcRenderer.removeListener("event", h);
  },
  pathForFile(file: File): string { try { return webUtils.getPathForFile(file); } catch { return ""; } },
});
