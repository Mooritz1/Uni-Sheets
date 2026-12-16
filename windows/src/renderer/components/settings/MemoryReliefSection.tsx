// Einstellungen › Lokale KI › „Speicher für den Nachtlauf“: Programme mit hohem Speicherverbrauch dürfen während des
// geplanten Durchlaufs beendet werden, damit das große Nachtmodell in den Arbeitsspeicher passt. Standardmäßig aus.
// Spiegel: `UniSheets/Views/Settings/MemoryReliefSection.swift`, Logik in `core/localai/memory-relief.ts`.
import { useCallback, useEffect, useState } from "react";
import { api } from "../../lib/bridge";
import { confirmDialog } from "../../ui";
import { allowsApp, gb, type AllowedApp, type ClosedApp, type MemoryReliefSettings, type RunningApp } from "../../../core/localai/memory-relief";

export function MemoryReliefSection({ relief, nightModel, onChange }: { relief: MemoryReliefSettings; nightModel: string; onChange: (p: Partial<MemoryReliefSettings>) => void }) {
  const [offered, setOffered] = useState<RunningApp[]>([]);
  const [loading, setLoading] = useState(false);
  const [status, setStatus] = useState<{ closed: ClosedApp[]; log: string[]; logPath: string }>({ closed: [], log: [], logPath: "" });

  const refresh = useCallback(async () => {
    setLoading(true);
    try { setOffered(await api.memoryReliefApps()); } catch { /* Liste bleibt */ }
    setLoading(false);
  }, []);
  const refreshStatus = useCallback(async () => { try { setStatus(await api.memoryReliefStatus()); } catch { /* egal */ } }, []);

  useEffect(() => {
    if (!relief.enabled) return;
    void refresh(); void refreshStatus();
    const t1 = setInterval(() => void refresh(), 20_000), t2 = setInterval(() => void refreshStatus(), 10_000);
    return () => { clearInterval(t1); clearInterval(t2); };
  }, [relief.enabled, refresh, refreshStatus]);

  const enable = async (on: boolean) => {
    if (!on) { onChange({ enabled: false }); return; }
    const ok = await confirmDialog("Speicherverbraucher im Nachtlauf beenden?",
      "Uni-Sheets darf dann während des geplanten Durchlaufs Programme beenden, die du in der Liste erlaubst. Standardmäßig ist keins erlaubt. Es beendet nur sauber (Fenster schließen), nie mit Gewalt.", "Einschalten");
    if (ok) onChange({ enabled: true });
  };
  const toggle = (app: AllowedApp, on: boolean) => onChange({ allowed: [...relief.allowed.filter((a) => a.id !== app.id), ...(on ? [app] : [])] });

  const rows: { app: AllowedApp; memory?: number }[] = [
    ...offered.map((o) => ({ app: { id: o.id, name: o.name }, memory: o.memoryBytes })),
    ...relief.allowed.filter((a) => !offered.some((o) => o.id === a.id)).map((app) => ({ app })),
  ];

  return (
    <div className="group glass-card">
      <h3>Speicher für den Nachtlauf</h3>
      <div className="line"><span>Speicher für das Nachtmodell freimachen<div className="small muted">Reicht der freie Arbeitsspeicher nicht für das Nachtmodell, beendet Uni-Sheets zu Beginn des Durchlaufs die Programme, die du unten erlaubst, und holt sie danach zurück. Aus, solange du es nicht einschaltest.</div></span>
        <input type="checkbox" aria-label="Speicher für das Nachtmodell freimachen" checked={relief.enabled} onChange={(e) => void enable(e.target.checked)} /></div>
      {relief.enabled && <>
        <div className="small"><b>Diese Programme dürfen beendet werden</b></div>
        {rows.length === 0 && <div className="small muted">{loading ? "Suche laufende Programme …" : "Keine geeigneten Programme gefunden."}</div>}
        {rows.map(({ app, memory }) => (
          <div className="line" key={app.id}>
            <span>{app.name}</span>
            <span className="row-l"><span className="small muted">{memory == null ? "läuft gerade nicht" : gb(memory)}</span>
              <input type="checkbox" aria-label={`${app.name} darf beendet werden`} checked={allowsApp(relief, app.id)} onChange={(e) => toggle(app, e.target.checked)} /></span>
          </div>
        ))}
        <div className="line"><span className="small muted">Systemprogramme, Uni-Sheets, Ollama und LM Studio erscheinen nie in der Liste.</span>
          <button className="btn small" onClick={() => void refresh()}>Liste aktualisieren</button></div>
        <div className="line"><span>Andere Ollama-Modelle vorher entladen<div className="small muted">Gibt den Speicher von Modellen frei, die gerade geladen sind (nicht das Nachtmodell). Sie laden sich bei Bedarf von selbst neu.</div></span>
          <input type="checkbox" checked={relief.unloadOtherModels} onChange={(e) => onChange({ unloadOtherModels: e.target.checked })} /></div>
        <div className="line"><span>Beendete Programme danach wieder starten<div className="small muted">Am Ende des Zeitraums oder sobald alles ausgewertet ist. Die Programme öffnen sich im Hintergrund.</div></span>
          <input type="checkbox" checked={relief.restartAfter} onChange={(e) => onChange({ restartAfter: e.target.checked })} /></div>
        {status.closed.length > 0 && <div className="small muted">Gerade beendet: {status.closed.map((c) => c.name).join(", ")}</div>}
        <details>
          <summary>Protokoll</summary>
          {status.log.length === 0 ? <div className="small muted">Noch nichts passiert.</div> : status.log.map((l, i) => <div className="small muted" key={i}>{l}</div>)}
          {status.logPath && <div className="small muted">Datei: {status.logPath}</div>}
        </details>
        <div className="small muted">So geht Uni-Sheets vor: Es prüft zu Beginn, ob für „{nightModel || "das Nachtmodell"}“ genug Speicher frei ist (Modellgröße plus Reserve), und greift nur ein, wenn das nicht reicht und das Beenden der erlaubten Programme auch wirklich genug freimacht. Es beendet nur sauber (Fenster schließen) und nur, wenn du seit zehn Minuten nichts bedient hast. Hat ein Programm ungespeicherte Änderungen und fragt nach, bleibt es offen und wird übersprungen. Die Speicherangaben sind Schätzungen. Alles steht im Protokoll.</div>
      </>}
    </div>
  );
}
