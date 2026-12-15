import { Component, type ReactNode, useEffect } from "react";
import { api } from "./lib/bridge";
import { useApp } from "./store";
import { CanvasView } from "./components/CanvasView";
import { FileView } from "./components/FileView";
import { GridView } from "./components/GridView";
import { ModuleView } from "./components/ModuleView";
import { SettingsView } from "./components/SettingsView";
import { TimerOptionsView, TimerPill } from "./components/Timer";
import { UIHost } from "./ui";
import { Icon } from "./icons";
import { CardsView } from "./components/cards/CardsView";
import { OrganizeHost } from "./components/Organize";

function Breadcrumbs() {
  const app = useApp();
  const path = app.path(app.nav.id);
  return (
    <div className="glass crumbs">
      {app.canBack && <><button className="back" title="Zurück (Alt+←)" onClick={app.back}><Icon name="chevronLeft" size={13} weight={2} /></button><span className="sep vbar" /></>}
      {path.map((n, i) => (
        <span key={n.id} style={{ display: "contents" }}>
          {i > 0 && <span className="sep">›</span>}
          <button className={i === 0 ? "title" : ""} disabled={i === path.length - 1} onClick={() => app.open(n.id)}>{n.kind === "root" && <Icon name="book" size={13} />}{n.kind === "root" ? "Uni-Sheets" : n.title}</button>
        </span>
      ))}
    </div>
  );
}

function CurrentView() {
  const app = useApp();
  const n = app.node(app.nav.id);
  if (!n) return null;
  switch (n.kind) {
    case "root": return <CanvasView />;
    case "timer": return <TimerOptionsView />;
    case "settings": return <SettingsView />;
    case "flashcards": return <CardsView />;
    case "module": return <ModuleView id={n.id} />;
    case "file": return <FileView id={n.id} />;
    default: return <GridView id={n.id} />;
  }
}

export function App() {
  const app = useApp();
  const n = app.node(app.nav.id);
  const o = app.nav.origin;
  useEffect(() => { document.title = n ? `Uni-Sheets – ${n.kind === "root" ? "Start" : n.title}` : "Uni-Sheets"; }, [n]);
  return (
    <div className="app">
      <div className="bg-glow" />
      <div className="topbar">
        <Breadcrumbs />
        <div style={{ display: "flex", gap: 10, alignItems: "center" }}>
          {app.overall.running && (() => {
            const mb = app.overall.memoryMB;
            const mem = mb ? (mb >= 1024 ? `${(mb / 1024).toFixed(1).replace(".", ",")} GB` : `${mb} MB`) : "";
            return <span className="pill small" style={mb && mb >= 4096 ? { color: "#b45309" } : undefined} title="Die Analyse belegt Arbeitsspeicher, solange sie läuft. Nach dem Ende gibt ein Neustart der App den Speicher frei.">Analyse läuft · {app.overall.completed}/{app.overall.total} Module{mem ? ` · Speicher ${mem}` : ""}</span>;
          })()}
          {!app.overall.running && app.ai.refining?.currentFile && (
            <span className="pill small" style={{ cursor: "pointer", maxWidth: 380, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}
              title="Die lokale KI verbessert Zusammenfassungen, Stichpunkte und Begriffe im Hintergrund. Klicken für Einstellungen."
              onClick={() => { const t = Object.values(app.nodes).find((x) => x.kind === "settings"); app.updateSettings({ settingsTab: "ai" }); if (t) app.open(t.id); }}>
              ✦ KI wertet aus · {Math.min(app.ai.refining.done + 1, app.ai.refining.total)}/{app.ai.refining.total} · {app.ai.refining.currentFile}
            </span>
          )}
          {(n?.kind === "module" || n?.kind === "file") && <TimerPill onOpen={() => { const t = Object.values(app.nodes).find((x) => x.kind === "timer"); if (t) app.open(t.id); }} />}
        </div>
      </div>
      <div key={app.nav.id} className={`view ${app.nav.back ? "back" : ""} ${n?.kind === "root" ? "fullbleed" : ""}`} style={{ ["--zx" as string]: `${o?.x ?? 50}%`, ["--zy" as string]: `${o?.y ?? 50}%` }}>
        <CurrentView />
      </div>
      {app.flash > 0 && <div key={app.flash} className="signal-flash" />}
      {app.toasts.map((t) => (
        <div key={t.id} className="toast glass"><span>{t.text}</span>{t.action && <button className="btn small" onClick={t.action.run}>{t.action.label}</button>}</div>
      ))}
      {app.alert && (
        <div className="modal-back" onClick={app.dismissAlert}>
          <div className="modal glass-card" style={{ background: "var(--glass-strong)" }} onClick={(e) => e.stopPropagation()}>
            <h3>{app.alert.title}</h3><div className="muted">{app.alert.message}</div>
            <div className="row"><button className="btn primary" onClick={app.dismissAlert}>OK</button></div>
          </div>
        </div>
      )}
      <OrganizeHost />
      <UIHost />
    </div>
  );
}

/** Fängt Render-Fehler ab und bietet (nur nach Abfrage) einen anonymen Bericht an. */
export class ErrorBoundary extends Component<{ children: ReactNode }, { error: Error | null }> {
  state = { error: null as Error | null };
  static getDerivedStateFromError(error: Error) { return { error }; }
  componentDidCatch(error: Error) { void api.reportProblem("Anzeigefehler", error.message, error.stack); }
  render() {
    if (!this.state.error) return this.props.children;
    return <div className="empty"><div><div style={{ fontSize: 18, fontWeight: 600 }}>Etwas ist schiefgelaufen</div><div className="muted">Die Ansicht konnte nicht angezeigt werden.</div><button className="btn primary" onClick={() => this.setState({ error: null })}>Erneut versuchen</button></div></div>;
  }
}
