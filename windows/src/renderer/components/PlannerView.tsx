import { useEffect, useRef, useState } from "react";
import type { ModuleEvent, ModulePlan } from "../../core/types";
import { api, pathForFile } from "../lib/bridge";
import { useApp } from "../store";

const SUGGESTIONS = ["Vorleistung", "Praktikum", "Abgabe", "Testat", "Übungsschein", "Präsentation"];
const toInput = (iso: string | null, hasTime: boolean) => { if (!iso) return ""; const d = new Date(iso), p = (n: number) => String(n).padStart(2, "0"); return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}` + (hasTime ? `T${p(d.getHours())}:${p(d.getMinutes())}` : ""); };
const sortEvents = (e: ModuleEvent[]) => [...e].sort((a, b) => (a.date && b.date ? (a.date < b.date ? -1 : a.date > b.date ? 1 : a.createdAt < b.createdAt ? -1 : 1) : a.date ? -1 : b.date ? 1 : a.createdAt < b.createdAt ? -1 : 1));

export function PlannerView({ moduleID }: { moduleID: string }) {
  const app = useApp();
  const [plan, setPlan] = useState<ModulePlan | null>(null);
  const timer = useRef<NodeJS.Timeout | null>(null);
  const [over, setOver] = useState<string | null>(null);
  useEffect(() => { void api.getPlan(moduleID).then(setPlan); }, [moduleID]);
  const change = (fn: (p: ModulePlan) => ModulePlan) => setPlan((p) => {
    if (!p) return p;
    const n = fn(p);
    if (timer.current) clearTimeout(timer.current);
    timer.current = setTimeout(() => void api.savePlan(n).then(() => api.getPlan(moduleID)).then((fresh) => setPlan((cur) => (cur ? { ...cur, events: cur.events.map((e) => ({ ...e, folderName: fresh.events.find((f) => f.id === e.id)?.folderName ?? e.folderName })) } : cur))), 500);
    return n;
  });
  useEffect(() => () => { if (timer.current) { clearTimeout(timer.current); } }, []);
  if (!plan) return null;
  const patch = (id: string, p: Partial<ModuleEvent>) => change((pl) => ({ ...pl, events: pl.events.map((e) => (e.id === id ? { ...e, ...p } : e)) }));
  const add = (title: string) => change((pl) => ({ ...pl, events: [...pl.events, { id: crypto.randomUUID(), title, date: null, hasTime: false, note: "", createdAt: new Date().toISOString() }] }));
  const addFiles = async (ev: ModuleEvent, paths?: string[]) => {
    await api.savePlan(plan);
    const r = await api.addFilesToEvent(moduleID, ev.id, paths);
    if (r) { setPlan(await api.getPlan(moduleID)); app.toast(`${r.moved} Datei(en) zugeordnet`, { label: "Rückgängig", run: () => void api.undoMove(r.undoToken).then(() => app.toast("Rückgängig gemacht")) }); }
  };
  return (
    <div className="plan">
      <div className="list">
        {sortEvents(plan.events).map((ev) => (
          <div key={ev.id} className="event glass-card">
            <div className="head">
              <input className="t" value={ev.title} onChange={(e) => patch(ev.id, { title: e.target.value })} placeholder="Titel" />
              <button className="btn small" onClick={() => void api.exportEvent(moduleID, ev.id).then((ok) => ok && app.toast("Kalenderdatei gespeichert"))}>Kalender</button>
              <button className="icon-btn" title="Termin löschen (Ordner bleibt)" onClick={() => change((pl) => ({ ...pl, events: pl.events.filter((e) => e.id !== ev.id) }))}>✕</button>
            </div>
            <div className="meta">
              <input type={ev.hasTime ? "datetime-local" : "date"} value={toInput(ev.date, ev.hasTime)} onChange={(e) => patch(ev.id, { date: e.target.value ? new Date(ev.hasTime ? e.target.value : e.target.value + "T00:00").toISOString() : null })} />
              <label className="small" style={{ display: "flex", alignItems: "center", gap: 4 }}><input type="checkbox" checked={ev.hasTime} onChange={(e) => patch(ev.id, { hasTime: e.target.checked, date: ev.date ? (() => { const d = new Date(ev.date); if (e.target.checked && d.getHours() === 0) d.setHours(8); return d.toISOString(); })() : null })} />Uhrzeit</label>
              <input type="number" placeholder="Dauer (min)" style={{ width: 110 }} value={ev.durationMinutes ?? ""} onChange={(e) => patch(ev.id, { durationMinutes: e.target.value ? Number(e.target.value) : undefined })} />
              <input placeholder="Ort" value={ev.location ?? ""} onChange={(e) => patch(ev.id, { location: e.target.value || undefined })} />
            </div>
            <textarea rows={2} placeholder="Notiz / Kommentar" value={ev.note} onChange={(e) => patch(ev.id, { note: e.target.value })} style={{ resize: "vertical", padding: 8, borderRadius: 10, border: "1px solid var(--line)", background: "var(--glass-strong)" }} />
            <div className={`dropzone ${over === ev.id ? "over" : ""}`} onDragOver={(e) => { e.preventDefault(); setOver(ev.id); }} onDragLeave={() => setOver(null)}
              onDrop={(e) => { e.preventDefault(); setOver(null); const paths = [...e.dataTransfer.files].map(pathForFile).filter(Boolean); if (paths.length) void addFiles(ev, paths); }}>
              {ev.folderName ? <>Ordner „{ev.folderName}“ · Dateien hierher ziehen </> : "Dateien hierher ziehen (Ordner wird angelegt) "}
              <button className="btn small" onClick={() => void addFiles(ev)}>Dateien wählen …</button>{" "}
              {ev.folderName && <button className="btn small" onClick={() => void api.openEventFolder(moduleID, ev.id)}>Ordner öffnen</button>}
              <div className="small muted">Dateien aus dem Modul werden verschoben, externe kopiert – jeweils mit „Rückgängig“.</div>
            </div>
          </div>
        ))}
        {!plan.events.length && <div className="muted" style={{ padding: 20 }}>Noch keine Termine. Lege rechts einen an (Vorleistung, Praktikum, Abgabe …).</div>}
      </div>
      <div style={{ display: "grid", gap: 10, alignContent: "start" }}>
        <div className="glass-card" style={{ padding: 14, display: "grid", gap: 8 }}>
          <b>Neuer Termin</b>
          <div className="chips">{SUGGESTIONS.map((s) => <button key={s} className="chip" onClick={() => add(s)}>{s}</button>)}</div>
          <button className="btn small" onClick={() => add("Neuer Termin")}>Eigener Titel</button>
        </div>
        <div className="glass-card" style={{ padding: 14, display: "grid", gap: 6, flex: 1 }}>
          <b>Modul-Notizen</b>
          <textarea rows={12} value={plan.notes} onChange={(e) => change((p) => ({ ...p, notes: e.target.value }))} placeholder="Freie Notizen zum Modul …" style={{ resize: "vertical", padding: 8, borderRadius: 10, border: "1px solid var(--line)", background: "var(--glass-strong)" }} />
        </div>
      </div>
    </div>
  );
}
