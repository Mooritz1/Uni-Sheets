import { useApp } from "../store";
import { format, phaseLabel, phaseMs } from "../lib/timer";
import { SOUND_NAMES, playSignal } from "../lib/sound";
import type { TimerSettings } from "../../core/types";

export function TimerPill({ onOpen }: { onOpen?: () => void }) {
  const { timer, timerCtl, flash, settings } = useApp();
  const idle = !timer.running && timer.remainingMs === phaseMs(settings.timer, timer.phase) && timer.completedFocus === 0 && timer.phase === "focus";
  return (
    <div className={`pill timer-pill ${flash && timer.signalToken ? "pulse" : ""}`} key={timer.signalToken} onContextMenu={(e) => { e.preventDefault(); timerCtl.reset(); }} title="Rechtsklick: Zurücksetzen">
      <span className="time" onClick={onOpen} style={{ cursor: "pointer" }}>{format(timer.remainingMs)}</span>
      <span className="phase">{idle ? "bereit" : phaseLabel(timer.phase)}</span>
      <button className="icon-btn" onClick={() => (timer.running ? timerCtl.pause() : timerCtl.start())} aria-label={timer.running ? "Pause" : "Start"}>{timer.running ? "❚❚" : "▶"}</button>
      <button className="icon-btn" onClick={timerCtl.skip} aria-label="Phase überspringen">⏭</button>
    </div>
  );
}

function Seg<T extends string>({ value, options, onChange }: { value: T; options: [T, string][]; onChange: (v: T) => void }) {
  return <div className="seg">{options.map(([v, l]) => <button key={v} className={v === value ? "on" : ""} onClick={() => onChange(v)}>{l}</button>)}</div>;
}

export function TimerOptionsView() {
  const { settings, updateSettings, timer, timerCtl } = useApp();
  const t = settings.timer;
  const set = (p: Partial<TimerSettings>) => updateSettings({ timer: { ...t, ...p } });
  const num = (label: string, key: keyof TimerSettings, min: number, max: number, hint?: string) => (
    <label className="field">{label}{hint && <span className="small muted">{hint}</span>}
      <input type="number" min={min} max={max} value={t[key] as number} onChange={(e) => set({ [key]: Math.max(min, Math.min(max, Number(e.target.value) || min)) } as Partial<TimerSettings>)} /></label>
  );
  return (
    <div className="settings">
      <div className="group glass-card">
        <div className="big-timer">{format(timer.remainingMs)}</div>
        <div style={{ textAlign: "center" }} className="muted">{phaseLabel(timer.phase)} · {timer.completedFocus} Lernphase(n) abgeschlossen</div>
        <div style={{ display: "flex", gap: 10, justifyContent: "center" }}>
          <button className="btn primary" onClick={() => (timer.running ? timerCtl.pause() : timerCtl.start())}>{timer.running ? "Pause" : "Start"}</button>
          <button className="btn" onClick={timerCtl.skip}>Überspringen</button>
          <button className="btn" onClick={timerCtl.reset}>Zurücksetzen</button>
        </div>
      </div>
      <div className="group glass-card">
        <h3>Zeiten</h3>
        {num("Lernzeit (Minuten)", "focusMinutes", 1, 240)}
        {num("Pause (Minuten)", "pauseMinutes", 1, 60)}
        {num("Lange Pause nach … Lernphasen", "longPauseEvery", 0, 12, "0 = aus")}
        {t.longPauseEvery > 0 && num("Lange Pause (Minuten)", "longPauseMinutes", 1, 120)}
        <div className="line"><span>Nächste Phase automatisch starten</span><input type="checkbox" checked={t.autoStartNextPhase} onChange={(e) => set({ autoStartNextPhase: e.target.checked })} /></div>
      </div>
      <div className="group glass-card">
        <h3>Signal</h3>
        <div className="line"><span>Art</span><Seg value={t.signal} options={[["visual", "Visuell"], ["acoustic", "Akustisch"], ["audiovisual", "Audiovisuell"]]} onChange={(signal) => set({ signal })} /></div>
        {t.signal !== "visual" && (
          <div className="line"><span>Klang</span>
            <span style={{ display: "flex", gap: 8 }}>
              <select value={t.soundName} onChange={(e) => set({ soundName: e.target.value })}>{SOUND_NAMES.map((s) => <option key={s}>{s}</option>)}</select>
              <button className="btn small" onClick={() => playSignal(t.soundName)}>Anhören</button>
            </span></div>
        )}
        <div className="muted small">Visuell: Das ganze Fenster hellt kurz auf und die Timer-Pill pulsiert.</div>
      </div>
    </div>
  );
}
