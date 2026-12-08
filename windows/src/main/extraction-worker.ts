// Einstiegspunkt des Analyse-Prozesses (Electron `utilityProcess`).
// pdf.js, tesseract.js und die Text-Analyse laufen hier statt im Hauptprozess, damit dessen
// Ereignisschleife frei bleibt: Fenster und IPC reagieren auch während großer Analysen.
// Stürzt etwas ab (z. B. native OCR), endet nur dieser Prozess; der Hauptprozess startet ihn neu.
import { setOcrLangDir, shutdownOCR } from "./extraction";
import { runJob, type ExtractionJob } from "./extraction-jobs";

interface ParentPort {
  on(event: "message", listener: (e: { data: any }) => void): void;
  postMessage(message: unknown): void;
}
const port = (process as unknown as { parentPort?: ParentPort }).parentPort;
if (!port) throw new Error("extraction-worker muss als utilityProcess gestartet werden");

// pdf.js hält jeden Electron-Prozess mit `process.type !== "browser"` für einen Browser
// (`isNodeJS` = false) und greift dann auf `document` zu („document is not defined“).
// Ein utilityProcess ist aber ein reiner Node-Prozess; pdf.js wird erst später geladen.
try { Object.defineProperty(process, "type", { value: "browser", configurable: true }); } catch { /* ignore */ }

if (process.env.UNISHEETS_OCR_DIR) setOcrLangDir(process.env.UNISHEETS_OCR_DIR);

// Aufträge nacheinander abarbeiten: Speicher pro Datei freigeben, OCR-Worker nicht überlasten.
let chain: Promise<void> = Promise.resolve();

port.on("message", ({ data }) => {
  const msg = data as { id: number; job: ExtractionJob } | { shutdown: true };
  if ("shutdown" in msg) {
    chain = chain.then(async () => { await shutdownOCR().catch(() => {}); process.exit(0); });
    return;
  }
  chain = chain.then(async () => {
    try {
      port.postMessage({ id: msg.id, ok: true, result: await runJob(msg.job) });
    } catch (e: any) {
      port.postMessage({ id: msg.id, ok: false, error: String(e?.message ?? e) });
    }
  });
});

// Endet der Hauptprozess hart (Absturz, Task-Manager), nicht als Waise weiterrechnen.
const parentPID = process.ppid;
setInterval(() => { try { process.kill(parentPID, 0); } catch { process.exit(0); } }, 5000).unref();

process.on("unhandledRejection", () => { /* einzelne fehlgeschlagene Jobs melden sich über ihr Promise */ });
