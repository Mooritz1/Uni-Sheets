import { useState } from "react";
import type { ExamDate } from "../../core/types";
import type { ExamCandidateDTO } from "../../shared/api";
import { api, pathForFile } from "../lib/bridge";
import { useApp } from "../store";
import { useOutsideClose } from "../ui";

export function countdown(date: Date, hasTime: boolean, now = new Date()): { text: string; urgency: "calm" | "soon" | "imminent" | "past" } {
  const ms = date.getTime() - now.getTime();
  if (ms < 0) return { text: "vorbei", urgency: "past" };
  const mins = Math.floor(ms / 60000), days = Math.ceil((hasTime ? ms : date.getTime() - new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()) / 86400000);
  if (hasTime && mins < 60) return { text: `in ${mins} min`, urgency: "imminent" };
  if (hasTime && ms < 86400000) return { text: `in ${Math.floor(mins / 60)} Std.`, urgency: "imminent" };
  if (days <= 1) return { text: days <= 0 ? "heute" : "morgen", urgency: "imminent" };
  return { text: `in ${days} Tagen`, urgency: days <= 14 ? "soon" : "calm" };
}
export const dateText = (e: ExamDate) => new Date(e.date).toLocaleString("de-DE", e.hasTime ? { weekday: "short", day: "2-digit", month: "long", year: "numeric", hour: "2-digit", minute: "2-digit" } : { weekday: "short", day: "2-digit", month: "long", year: "numeric" });
const toLocalInput = (iso: string, hasTime: boolean) => { const d = new Date(iso), p = (n: number) => String(n).padStart(2, "0"); return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}` + (hasTime ? `T${p(d.getHours())}:${p(d.getMinutes())}` : ""); };

export function ExamPill({ moduleID, exam }: { moduleID: string; exam: ExamDate | null }) {
  const [open, setOpen] = useState(false);
  const [over, setOver] = useState(false);
  const app = useApp();
  const cd = exam ? countdown(new Date(exam.date), exam.hasTime) : null;
  const onDrop = async (e: React.DragEvent) => {
    e.preventDefault(); setOver(false);
    const f = e.dataTransfer.files[0]; if (!f) return;
    const cands = await api.examCandidatesFromFile(moduleID, pathForFile(f));
    if (cands?.length) { await api.setExamDate(moduleID, cands[0].exam); app.toast(`Klausurtermin erkannt: ${dateText(cands[0].exam)}`); } else app.toast("Kein Klausurtermin gefunden");
  };
  return (
    <span style={{ position: "relative" }} onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)} onDrop={onDrop}>
      <button className={`pill exam-pill ${cd?.urgency ?? ""}`} style={over ? { outline: "2px dashed var(--accent)" } : undefined} onClick={() => setOpen((o) => !o)}>
        🎓 {exam ? <>{dateText(exam)} · <b>{cd!.text}</b></> : "Klausurtermin festlegen"}
      </button>
      {open && <ExamEditor moduleID={moduleID} exam={exam} onClose={() => setOpen(false)} />}
    </span>
  );
}

function ExamEditor({ moduleID, exam, onClose }: { moduleID: string; exam: ExamDate | null; onClose: () => void }) {
  const ref = useOutsideClose(onClose);
  const app = useApp();
  const [hasTime, setHasTime] = useState(exam?.hasTime ?? true);
  const [date, setDate] = useState(exam ? toLocalInput(exam.date, exam.hasTime) : "");
  const [duration, setDuration] = useState(exam?.durationMinutes ? String(exam.durationMinutes) : "");
  const [location, setLocation] = useState(exam?.location ?? "");
  const [cands, setCands] = useState<ExamCandidateDTO[] | null>(null);
  const save = async () => {
    if (!date) return;
    const d = new Date(hasTime ? date : date + "T00:00");
    if (isNaN(d.getTime())) return;
    await api.setExamDate(moduleID, { date: d.toISOString(), hasTime, durationMinutes: duration ? Number(duration) : undefined, location: location || undefined, source: "manual" });
    onClose();
  };
  return (
    <div ref={ref} className="popover glass-card" style={{ top: 44, left: 0, background: "var(--glass-strong)" }}>
      <label className="field">Datum{hasTime ? " und Uhrzeit" : ""}<input type={hasTime ? "datetime-local" : "date"} value={date} onChange={(e) => setDate(e.target.value)} /></label>
      <label className="line small"><span>Uhrzeit angeben</span><input type="checkbox" checked={hasTime} onChange={(e) => { setHasTime(e.target.checked); setDate((d) => (e.target.checked ? (d.includes("T") ? d : d ? d + "T08:00" : d) : d.slice(0, 10))); }} /></label>
      <label className="field">Dauer (Minuten)<input type="number" min={0} value={duration} onChange={(e) => setDuration(e.target.value)} /></label>
      <label className="field">Raum<input value={location} onChange={(e) => setLocation(e.target.value)} /></label>
      <button className="btn small" onClick={async () => { const c = await api.examCandidatesFromFile(moduleID); setCands(c ?? []); }}>Aus Prüfungsplan erkennen …</button>
      {cands && (cands.length ? cands.map((c, i) => (
        <button key={i} className="btn small" style={{ textAlign: "left", borderRadius: 10 }} onClick={() => { const d = new Date(c.exam.date); setHasTime(c.exam.hasTime); setDate(toLocalInput(c.exam.date, c.exam.hasTime)); if (c.exam.durationMinutes) setDuration(String(c.exam.durationMinutes)); if (c.exam.location) setLocation(c.exam.location); void d; setCands(null); }}>
          {dateText(c.exam)} · {Math.round(c.confidence * 100)} %<div className="muted small">{c.context}</div></button>)) : <div className="small muted">Kein Datum gefunden.</div>)}
      <div className="row" style={{ display: "flex", gap: 8, justifyContent: "space-between" }}>
        <span style={{ display: "flex", gap: 6 }}>
          <button className="btn small" disabled={!exam} onClick={() => void api.exportExam(moduleID).then((ok) => ok && app.toast("Kalenderdatei gespeichert – per Doppelklick in Outlook/Kalender importieren"))}>In Kalender (.ics)</button>
          <button className="btn small danger" disabled={!exam} onClick={async () => { await api.setExamDate(moduleID, null); onClose(); }}>Entfernen</button>
        </span>
        <button className="btn small primary" onClick={save}>Speichern</button>
      </div>
    </div>
  );
}
