// Einstellungen › Lokale KI › „Nachtlauf absichern“: Rechner wecken, zugeklappt wach halten, Uni-Sheets im Infobereich
// starten; dazu „Letzter Nachtlauf“. Spiegel: `UniSheets/Views/Settings/NightWakeSection.swift`, Logik in `core/localai/night-wake.ts`.
import { useCallback, useEffect, useState } from "react";
import { api } from "../../lib/bridge";
import { confirmDialog } from "../../ui";
import { LEAD_CHOICES, type NightWakeSettings, type NightWakeStatus } from "../../../core/localai/night-wake";
import { clock, type AISchedule } from "../../../core/localai/schedule";

const LEAD_LABELS: Record<number, string> = { 0: "Nur wecken", 30: "Ab 30 Minuten vorher", 60: "Ab 1 Stunde vorher", 180: "Ab 3 Stunden vorher" };

export function NightWakeSection({ schedule, onChange }: { schedule: AISchedule; onChange: (p: Partial<NightWakeSettings>) => void }) {
  const wake = schedule.wake;
  const [state, setState] = useState<{ supported: boolean; status: NightWakeStatus; lastRun: string[]; logPath: string } | null>(null);
  const refresh = useCallback(async () => { try { setState(await api.nightWakeStatus()); } catch { /* Anzeige bleibt */ } }, []);
  useEffect(() => {
    void refresh();
    const t = setInterval(() => void refresh(), 10_000);
    return () => clearInterval(t);
  }, [refresh, wake.enabled, wake.leadMinutes, schedule.startMinutes]);

  const enable = async (on: boolean) => {
    if (!on) { onChange({ enabled: false }); return; }
    const ok = await confirmDialog("Rechner zum Nachtlauf wecken?",
      `Uni-Sheets legt dafür eine Aufgabe in der Windows-Aufgabenplanung an. Sie weckt den Rechner vor dem Zeitraum von ${clock(schedule.startMinutes)} bis ${clock(schedule.endMinutes)}, nur am Netzteil, und startet Uni-Sheets im Infobereich. Adminrechte braucht sie nicht. Beim Ausschalten wird sie wieder entfernt.`, "Einrichten");
    if (ok) onChange({ enabled: true });
  };

  return (
    <div className="group glass-card">
      <h3>Nachtlauf absichern</h3>
      {state?.supported !== false && <div className="line"><span>Rechner zum Nachtlauf wecken<div className="small muted">Weckt den Rechner kurz vor Beginn, startet Uni-Sheets im Infobereich und hält ihn wach, bis alles ausgewertet ist. Nur am Netzteil.</div></span>
        <input type="checkbox" aria-label="Rechner zum Nachtlauf wecken" checked={wake.enabled} onChange={(e) => void enable(e.target.checked)} /></div>}
      {wake.enabled && state?.supported !== false && <>
        <div className="line"><span>Schon vorher wach bleiben<div className="small muted">Uni-Sheets startet dann früher und lässt den Rechner am Netzteil nicht einschlafen, falls das Wecken auf deinem Gerät nicht klappt.</div></span>
          <select aria-label="Schon vorher wach bleiben" value={wake.leadMinutes} onChange={(e) => onChange({ leadMinutes: Number(e.target.value) })}>
            {LEAD_CHOICES.map((m) => <option key={m} value={m}>{LEAD_LABELS[m]}</option>)}
          </select></div>
        <div className="line"><span>Auch zugeklappt weiterlaufen<div className="small muted">Schaltet während des Laufs am Netzteil „Beim Zuklappen: Energie sparen“ aus und stellt danach deine Einstellung wieder her.</div></span>
          <input type="checkbox" aria-label="Auch zugeklappt weiterlaufen" checked={wake.lidStaysAwake} onChange={(e) => onChange({ lidStaysAwake: e.target.checked })} /></div>
        <div className="line"><span>Status</span>
          <span className="row-l">{state === null ? <span className="muted">Wird geprüft …</span> : state.status === "current" ? <span className="muted">Eingerichtet</span> : <>
            <span className="warn-text">{state.status === "outdated" ? "Weicht von den Einstellungen ab" : "Nicht eingerichtet"}</span>
            <button className="btn small" onClick={() => void api.nightWakeApply().then(refresh)}>Aktualisieren</button></>}</span></div>
        <div className="small muted">Lass das Netzteil angeschlossen; im Akkubetrieb startet kein Nachtlauf. In den Windows-Energieoptionen muss „Zeitgeber zur Aktivierung zulassen“ eingeschaltet sein.</div>
      </>}
      <div>Letzter Nachtlauf</div>
      {!state?.lastRun.length && <div className="small muted">Noch keiner protokolliert.</div>}
      {state?.lastRun.map((l, i) => <div className="small muted" key={i}>{l}</div>)}
      {!!state?.lastRun.length && <div className="small muted">Datei: {state.logPath}</div>}
    </div>
  );
}
