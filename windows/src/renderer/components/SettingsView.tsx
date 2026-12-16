import { api } from "../lib/bridge";
import { confirmDetach, confirmResetApp } from "../lib/reset";
import { detachableRoots } from "../../core/detach";
import { useApp } from "../store";
import type { AccentChoice, AppSettings } from "../../core/types";
import { Icon, type IconName } from "../icons";
import { LocalAITab } from "./settings/LocalAITab";

const SUGGEST_URL = "https://github.com/Mooritz1/Uni-Sheets/issues/new?template=verbesserungsvorschlag.yml";
const ACCENTS: [AccentChoice, string, string][] = [["monochrome", "Monochrom", "#111"], ["graphite", "Graphit", "#3a3f47"], ["blue", "Blau", "#2563eb"], ["indigo", "Indigo", "#4f46e5"], ["teal", "Petrol", "#0f766e"], ["green", "Grün", "#2f7d4f"], ["orange", "Orange", "#c2570c"], ["rose", "Rosé", "#be3a62"]];

/** Bereiche der Einstellungen. Spiegel: `SettingsTab` in `UniSheets/Views/Settings/SettingsView.swift`. */
export const SETTINGS_TABS: [string, string, IconName][] = [
  ["general", "Allgemein", "gear"], ["appearance", "Darstellung", "palette"], ["ai", "Lokale KI", "sparkles"], ["data", "Daten", "drive"], ["privacy", "Datenschutz", "shield"],
];

export function Seg<T extends string>({ value, options, onChange }: { value: T; options: [T, string][]; onChange: (v: T) => void }) {
  return <div className="seg">{options.map(([v, l]) => <button key={v} className={v === value ? "on" : ""} onClick={() => onChange(v)}>{l}</button>)}</div>;
}

export function SettingsView() {
  const app = useApp();
  const s = app.settings;
  const set = (p: Partial<AppSettings>) => app.updateSettings(p);
  const start = s.startScreen.type;
  const docs = Object.values(app.nodes).find((n) => n.kind === "documents");
  const canDetach = !!docs && detachableRoots(docs, app.children(docs.id)).length > 0;
  const modules = Object.values(app.nodes).filter((n) => n.kind === "module" || n.kind === "semester" || n.kind === "folder");
  const check = (label: string, key: keyof AppSettings, hint?: string) => (
    <div className="line"><span>{label}{hint && <div className="small muted">{hint}</div>}</span><input type="checkbox" checked={Boolean(s[key])} onChange={(e) => set({ [key]: e.target.checked } as Partial<AppSettings>)} /></div>
  );
  const tab = SETTINGS_TABS.some(([k]) => k === s.settingsTab) ? s.settingsTab! : "general";
  return (
    <div className="settings">
      <nav className="settings-tabs glass-card" role="tablist">
        {SETTINGS_TABS.map(([k, label, icon]) => (
          <button key={k} role="tab" aria-selected={tab === k} className={tab === k ? "on" : ""} onClick={() => set({ settingsTab: k })}>
            <Icon name={icon} size={17} /><span>{label}</span>
          </button>
        ))}
      </nav>
      {tab === "general" && <>
      <div className="group glass-card">
        <h3>Start</h3>
        <div className="line"><span>Startbildschirm</span>
          <select value={start === "node" ? (s.startScreen as { id: string }).id : start} onChange={(e) => { const v = e.target.value; set({ startScreen: v === "canvas" ? { type: "canvas" } : v === "lastOpened" ? { type: "lastOpened" } : { type: "node", id: v } }); }}>
            <option value="canvas">Start-Canvas</option><option value="lastOpened">Zuletzt geöffnet</option>
            {modules.map((m) => <option key={m.id} value={m.id}>{m.title}</option>)}
          </select></div>
      </div>
      <div className="group glass-card">
        <h3>Analyse & Sync</h3>
        {check("Live-Überwachung der verknüpften Ordner", "liveSyncEnabled", "Neue Dateien werden automatisch analysiert")}
        {check("Notizen und Lernzettel erzeugen", "aiNotesEnabled")}
        <div className="line"><span>Ausführliche Auswertung mit KI<div className="small muted">Optional. Verbessert Zusammenfassungen, Stichpunkte und Karteikarten, auch für Scans und Bilder.</div></span>
          <button className="btn" onClick={() => set({ settingsTab: "ai" })}>Lokale KI …</button></div>
        <div className="line"><span>Alle Dateien jetzt analysieren<div className="small muted">Analysiert neue und geänderte Dateien aller Module (inkl. OCR für Scans), unveränderte werden übersprungen</div></span>
          <button className="btn" disabled={app.overall.running} onClick={() => void api.analyzeEverything()}>{app.overall.running ? "läuft …" : "Starten"}</button></div>
      </div>
      </>}
      {tab === "appearance" && <>
      <div className="group glass-card">
        <h3>Darstellung</h3>
        <div className="line"><span>Erscheinungsbild</span><Seg value={s.appearance} options={[["system", "System"], ["light", "Hell"], ["dark", "Dunkel"]]} onChange={(appearance) => set({ appearance })} /></div>
        <div className="line"><span>Akzentfarbe</span><div className="swatches">{ACCENTS.map(([k, label, c]) => <button key={k} title={label} className={`swatch ${s.accent === k ? "sel" : ""}`} style={{ background: c }} onClick={() => set({ accent: k })} />)}</div></div>
        <div className="line"><span>Kontrast</span><Seg value={s.contrast} options={[["soft", "Sanft"], ["standard", "Standard"], ["high", "Hoch"]]} onChange={(contrast) => set({ contrast })} /></div>
        <div className="line"><span>Glow-Intensität</span><input type="range" min={0} max={1} step={0.05} value={s.glowIntensity} onChange={(e) => set({ glowIntensity: Number(e.target.value) })} /></div>
        {check("Bewegung reduzieren", "reduceMotion", "Keine Zoom-Übergänge")}
        {check("Bubbles schweben leicht", "canvasIdleMotion")}
        {check("Sammel-Bubble „Dateien“ auf dem Start-Canvas", "canvasShowsLooseFiles")}
      </div>
      <div className="group glass-card">
        <h3>Bubbles</h3>
        {check("Dateiendungen ausblenden", "hideFileExtensions", "Zeigt „Skript“ statt „Skript.pdf“ in Bubbles. Nur die Anzeige ändert sich, Dateien bleiben unberührt; umbenannte Bubbles bleiben, wie sie sind.")}
        {check("Vor „Aus Uni-Sheets entfernen“ nachfragen", "confirmBubbleRemoval", "Entfernte Bubbles lassen sich per Rechtsklick ins Leere wiederholen. Dateien auf der Platte bleiben immer unberührt.")}
      </div>
      </>}
      {tab === "ai" && <LocalAITab />}
      {tab === "data" && <>
      <div className="group glass-card">
        <h3>Übertragen (macOS ⇄ Windows)</h3>
        <div className="line"><span>Aufbau exportieren<div className="small muted">Speichert Bubble-Struktur, Lernstand, Planung, Klausurtermine und Einstellungen in einer kompakten .unisheets-Datei (ohne Pfade und ohne Dateiinhalte). Die Datei enthält deine Modulnamen: nur selbst weitergeben.</div></span>
          <button className="btn" onClick={() => void api.exportTransfer()}>Exportieren …</button></div>
        <div className="line"><span>Aufbau importieren<div className="small muted">Liest eine .unisheets-Datei von macOS oder Windows. Du wählst die passenden Ordner auf diesem Rechner, vorher wird eine Sicherung angelegt.</div></span>
          <button className="btn" onClick={() => void api.importTransfer()}>Importieren …</button></div>
      </div>
      <div className="group glass-card">
        <h3>Zurücksetzen</h3>
        <div className="line"><span>Uni-Ordner trennen<div className="small muted">{canDetach ? `Löst „${docs!.title}“ und entfernt die erzeugten Bubbles. Analysen und Lernstand bleiben für ein erneutes Verknüpfen gespeichert.` : "Kein Uni-Ordner verknüpft."}</div></span>
          <button className="btn" disabled={!canDetach} onClick={() => docs && void confirmDetach(docs)}>Trennen …</button></div>
        <div className="line"><span>App komplett zurücksetzen<div className="small muted">Löscht alle Bubbles, Analysen, Lernstand, Termine und Einstellungen. Deine Dateien bleiben unverändert.</div></span>
          <button className="btn danger" onClick={() => void confirmResetApp()}>Zurücksetzen …</button></div>
      </div>
      </>}
      {tab === "privacy" && <>
      <div className="group glass-card">
        <h3>Datenschutz & Fehlerberichte</h3>
        {check("Bei Fehlern nach einem anonymen Bericht fragen", "askToReportErrors", "Es wird nie automatisch etwas gesendet. Berichte enthalten keine Pfade, Dateinamen oder Modulnamen.")}
        <div className="muted small">Alle Daten liegen lokal in %APPDATA%\UniSheets. Uni-Sheets arbeitet vollständig offline; auch die optionale KI läuft nur auf diesem Rechner.</div>
      </div>
      <div className="group glass-card">
        <h3>Feedback</h3>
        <div className="line"><span>Verbesserung vorschlagen<div className="small muted">Öffnet das GitHub-Formular im Browser. Es wird nichts automatisch gesendet oder vorausgefüllt. Bitte keine persönlichen Daten eintragen (öffentliches Repository).</div></span>
          <button className="btn" onClick={() => void api.openExternal(SUGGEST_URL)}>Vorschlagen …</button></div>
      </div>
      </>}
      <div className="muted small" style={{ textAlign: "center" }}>Uni-Sheets {app.version}</div>
    </div>
  );
}
