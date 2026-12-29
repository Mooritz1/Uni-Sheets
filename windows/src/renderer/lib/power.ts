// Stromschutz der lokalen KI im Fenster: Akkustand melden und vor einem Lauf auf Akku warnen. Regeln: `core/localai/power.ts`.
import { OVERRIDE_BUTTON, OVERRIDE_TITLE, overrideWarning, type PowerInfo } from "../../core/localai/power";
import { confirmDialog } from "../ui";
import { api } from "./bridge";

interface BatteryManager extends EventTarget { level: number; charging: boolean }

/** Meldet Akkustand und Laden an den Hauptprozess: bei jeder Änderung und jede Minute (ältere Werte gelten dort als unbekannt). */
export function startBatteryReports(): () => void {
  let stopped = false, stop = () => {};
  const get = (navigator as Navigator & { getBattery?: () => Promise<BatteryManager> }).getBattery;
  if (!get) return stop;
  void get.call(navigator).then((b) => {
    if (stopped) return;
    const report = () => void api.reportBattery(Math.floor(b.level * 100 + 1e-6), b.charging).catch(() => {});
    report();
    const timer = setInterval(report, 60_000), events = ["levelchange", "chargingchange"];
    for (const e of events) b.addEventListener(e, report);
    stop = () => { clearInterval(timer); for (const e of events) b.removeEventListener(e, report); };
  }).catch(() => {});
  return () => { stopped = true; stop(); };
}

/** Vor einem Lauf: am Netzteil ohne Rückfrage, auf Akku erst nach der Warnung. null = nicht starten. */
export async function confirmBatteryRun(p: PowerInfo): Promise<{ onBattery: boolean } | null> {
  if (!p.block) return { onBattery: false };
  if (!p.canOverride) return null;
  return (await confirmDialog(OVERRIDE_TITLE, overrideWarning(p.percent), OVERRIDE_BUTTON, true)) ? { onBattery: true } : null;
}
