// Einstellungen › Lokale KI › „Letzter Nachtlauf“: Protokoll des geplanten Durchlaufs.
// Spiegel: `UniSheets/Views/Settings/NightRunSection.swift`.
import { useEffect, useState } from "react";
import { api } from "../../lib/bridge";

export function LastNightRun() {
  const [state, setState] = useState<{ lastRun: string[]; logPath: string } | null>(null);
  useEffect(() => {
    const refresh = () => { void api.nightRunStatus().then(setState).catch(() => { /* Anzeige bleibt */ }); };
    refresh();
    const t = setInterval(refresh, 10_000);
    return () => clearInterval(t);
  }, []);
  return (
    <div className="group glass-card">
      <h3>Letzter Nachtlauf</h3>
      {!state?.lastRun.length && <div className="small muted">Noch keiner protokolliert.</div>}
      {state?.lastRun.map((l, i) => <div className="small muted" key={i}>{l}</div>)}
      {!!state?.lastRun.length && <div className="small muted">Datei: {state.logPath}</div>}
    </div>
  );
}
