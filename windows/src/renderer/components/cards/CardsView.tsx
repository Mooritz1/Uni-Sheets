import { useEffect, useState } from "react";
import { deckAndDescendants, deckPath, deckTree, deleteDeck, dueTotal, exportDelimitedText, moveDeck, stats, type DeckNode } from "../../../core/cards";
import { api } from "../../lib/bridge";
import { confirmDialog, showMenu } from "../../ui";
import { useApp } from "../../store";
import { Browser } from "./Browser";
import { AIDialog, CardDialog, DeckDialog, GenerateDialog, ImportDialog } from "./Dialogs";
import { Study } from "./Study";
import { FlashProvider, tzMin, useFlash } from "./useFlash";

type Tab = "today" | "browse" | "marks" | "stats";
interface Mark { id: string; moduleID: string; documentPath: string; pageIndex: number; title: string; note?: string; createdAt: number }

export function CardsView() { return <FlashProvider><Shell /></FlashProvider>; }

function Shell() {
  const app = useApp(); const { store, update } = useFlash();
  const [tab, setTab] = useState<Tab>("today"); const [study, setStudy] = useState<string | null>(null); const [browseDeck, setBrowseDeck] = useState<string | undefined>();
  const [dlg, setDlg] = useState<null | { t: "deck"; deck?: string; kind?: "set" | "group"; parent?: string | null } | { t: "card"; deck?: string; prefill?: { front?: string; back?: string; source?: any } } | { t: "import" } | { t: "gen" } | { t: "ai" }>(null);
  if (study) return <div className="cards-wrap"><Study deckID={study} onExit={() => setStudy(null)} /></div>;
  const tabs: [Tab, string][] = [["today", "Heute"], ["browse", "Karten"], ["marks", "Lesezeichen"], ["stats", "Statistik"]];
  return (
    <div className="cards-wrap">
      <div className="cards-head">
        <h2>Lernkarten</h2>
        <div className="seg">{tabs.map(([k, l]) => <button key={k} className={tab === k ? "on" : ""} onClick={() => setTab(k)}>{l}</button>)}</div>
        <div className="grow" />
        <button className="btn small" onClick={() => setDlg({ t: "card" })}>＋ Karte</button>
        <button className="btn small" onClick={() => setDlg({ t: "deck", kind: "set" })}>＋ Stapel</button>
        <button className="btn small" onClick={() => setDlg({ t: "deck", kind: "group" })}>＋ Gruppe</button>
        <button className="btn small" onClick={() => setDlg({ t: "gen" })}>Aus Unterlagen …</button>
        <button className="btn small" onClick={() => setDlg({ t: "import" })}>Importieren …</button>
        <button className="ai-hidden" title="Karten mit einer KI erstellen (Prompt und Import)" onClick={() => setDlg({ t: "ai" })}>✦</button>
      </div>
      {tab === "today" && <Today onStudy={setStudy} onBrowse={(id) => { setBrowseDeck(id); setTab("browse"); }} onDlg={setDlg as any} />}
      {tab === "browse" && <Browser key={browseDeck ?? ""} initialDeck={browseDeck} />}
      {tab === "marks" && <Marks onCard={(prefill) => setDlg({ t: "card", prefill })} />}
      {tab === "stats" && <Stats />}
      {dlg?.t === "deck" && <DeckDialog deck={dlg.deck ? store.decks.find((d) => d.id === dlg.deck) : undefined} kind={dlg.kind} parentID={dlg.parent} onClose={() => setDlg(null)} />}
      {dlg?.t === "card" && <CardDialog deckID={dlg.deck} prefill={dlg.prefill} onClose={() => setDlg(null)} />}
      {dlg?.t === "import" && <ImportDialog onClose={() => setDlg(null)} toast={app.toast} />}
      {dlg?.t === "gen" && <GenerateDialog onClose={() => setDlg(null)} toast={app.toast} />}
      {dlg?.t === "ai" && <AIDialog onClose={() => setDlg(null)} toast={app.toast} />}
      <span hidden>{update.length}</span>
    </div>
  );
}

function Today({ onStudy, onBrowse, onDlg }: { onStudy: (id: string) => void; onBrowse: (id: string) => void; onDlg: (d: any) => void }) {
  const app = useApp(); const { store, update } = useFlash();
  const [now, setNow] = useState(Date.now()); useEffect(() => { const t = setInterval(() => setNow(Date.now()), 30_000); return () => clearInterval(t); }, []);
  const tree = deckTree(store, now, tzMin());
  const menu = (e: React.MouseEvent, n: DeckNode) => {
    const d = n.deck; const groups = store.decks.filter((g) => g.kind === "group" && !deckAndDescendants(store, d.id).some((x) => x.id === g.id));
    showMenu(e, [
      ...(d.kind === "set" ? [{ label: "Lernen", onClick: () => onStudy(d.id) }, { label: "Karte hinzufügen …", onClick: () => onDlg({ t: "card", deck: d.id }) }] : [{ label: "Alle Stapel darin lernen", onClick: () => onStudy(d.id) }, { label: "Stapel in Gruppe anlegen …", onClick: () => onDlg({ t: "deck", kind: "set", parent: d.id }) }]),
      { label: "Karten durchsuchen", onClick: () => onBrowse(d.id) },
      { sep: true },
      { label: "Umbenennen / Optionen / Erinnerung …", onClick: () => onDlg({ t: "deck", deck: d.id }) },
      ...(d.parentID ? [{ label: "Aus Gruppe lösen", onClick: () => update((s) => moveDeck(s, d.id, null)) }] : []),
      ...groups.filter((g) => g.id !== d.parentID).slice(0, 8).map((g) => ({ label: `In „${deckPath(store, g.id)}“ verschieben`, onClick: () => update((s) => moveDeck(s, d.id, g.id)) })),
      { label: "Exportieren (Anki-Text) …", onClick: async () => { if (await api.saveTextFile("Stapel exportieren", `${d.title}.txt`, exportDelimitedText(store, d.id), "txt")) app.toast("Exportiert"); } },
      { sep: true },
      { label: "Löschen …", onClick: async () => { if (await confirmDialog("Stapel löschen?", `„${d.title}“ mit allen Karten${d.kind === "group" ? " und Unterstapeln" : ""} wird gelöscht.`, "Löschen", true)) update((s) => deleteDeck(s, d.id)); } },
    ]);
  };
  const row = (n: DeckNode, depth: number): React.ReactNode => (
    <div key={n.deck.id}>
      <div className="deck-row" style={{ paddingLeft: 14 + depth * 22 }} onContextMenu={(e) => menu(e, n)} onDoubleClick={() => onStudy(n.deck.id)}>
        <span className="deck-ico">{n.deck.kind === "group" ? "🗂" : "▭"}</span>
        <span className="deck-title grow" onClick={() => onStudy(n.deck.id)}>{n.deck.title}{n.deck.config.notify.enabled && <span className="muted small" title="Erinnerung aktiv"> 🔔</span>}{n.deck.moduleID && <span className="muted small"> · Modul</span>}</span>
        <span className="c-new" title="Neu">{n.counts.new || "·"}</span><span className="c-learn" title="Lernen">{n.counts.learning || "·"}</span><span className="c-rev" title="Wiederholen">{n.counts.review || "·"}</span>
        <button className="btn small" disabled={!dueTotal(n.counts)} onClick={() => onStudy(n.deck.id)}>Lernen</button>
        <button className="icon-btn" onClick={(e) => { e.stopPropagation(); menu(e, n); }}>⋯</button>
      </div>
      {n.children.map((c) => row(c, depth + 1))}
    </div>
  );
  if (!store.decks.length) return (
    <div className="cards-empty glass-card">
      <h3>Noch keine Lernkarten</h3>
      <p className="muted">Lege einen Stapel an, importiere Karten aus Anki oder erzeuge Karten aus deinen Unterlagen. Gruppen (z. B. „5. Semester“) bündeln mehrere Stapel.</p>
      <div style={{ display: "flex", gap: 8, justifyContent: "center" }}><button className="btn primary" onClick={() => onDlg({ t: "deck", kind: "set" })}>Stapel anlegen</button><button className="btn" onClick={() => onDlg({ t: "gen" })}>Aus Unterlagen erzeugen</button><button className="btn" onClick={() => onDlg({ t: "import" })}>Anki-Import</button></div>
    </div>);
  return (
    <div className="deck-list glass-card">
      <div className="deck-head muted small"><span className="grow">Stapel</span><span title="Neu">Neu</span><span title="Lernen">Lernen</span><span title="Wiederholen">Fällig</span><span style={{ width: 130 }} /></div>
      {tree.map((n) => row(n, 0))}
    </div>
  );
}

function Marks({ onCard }: { onCard: (p: { front?: string; back?: string; source?: any }) => void }) {
  const app = useApp(); const [marks, setMarks] = useState<Mark[] | null>(null);
  useEffect(() => { void api.getBookmarks().then((m) => setMarks(m as Mark[])); }, []);
  if (!marks) return <div className="muted">Lade …</div>;
  if (!marks.length) return <div className="cards-empty glass-card"><h3>Keine Lesezeichen</h3><p className="muted">Lesezeichen setzt du im Modul-Viewer an wichtigen Stellen. Sie erscheinen hier gesammelt und lassen sich mit einem Klick in Lernkarten verwandeln.</p></div>;
  const byModule = new Map<string, Mark[]>(); for (const m of marks) byModule.set(m.moduleID, [...(byModule.get(m.moduleID) ?? []), m]);
  return (
    <div className="deck-list glass-card" style={{ padding: 12 }}>
      {[...byModule].map(([id, list]) => (
        <div key={id} style={{ marginBottom: 14 }}>
          <div className="muted small" style={{ margin: "4px 8px" }}>{app.nodes[id]?.title ?? "Modul"}</div>
          {list.sort((a, b) => a.documentPath.localeCompare(b.documentPath, "de", { numeric: true }) || a.pageIndex - b.pageIndex).map((m) => (
            <div key={m.id} className="deck-row">
              <span className="deck-ico">🔖</span>
              <span className="grow"><b>{m.title}</b><span className="muted small"> · {m.documentPath.split("/").pop()} · S. {m.pageIndex + 1}</span>{m.note && <div className="muted small">{m.note}</div>}</span>
              {app.nodes[id] && <button className="btn small" onClick={() => app.open(id)}>Modul öffnen</button>}
              <button className="btn small" onClick={() => onCard({ front: m.title, back: m.note ?? "", source: { moduleID: id, documentPath: m.documentPath, title: m.documentPath.split("/").pop(), pageIndex: m.pageIndex } })}>Karte erstellen</button>
            </div>))}
        </div>))}
    </div>
  );
}

function Stats() {
  const { store } = useFlash(); const [deck, setDeck] = useState("");
  const s = stats(store, deck || null, Date.now(), tzMin());
  const max = Math.max(1, ...s.dueForecast); const max30 = Math.max(1, ...s.last30.map((x) => x.count));
  const Kpi = ({ l, v }: { l: string; v: string | number }) => <div className="kpi"><div className="v">{v}</div><div className="muted small">{l}</div></div>;
  return (
    <div className="glass-card" style={{ padding: 18, display: "grid", gap: 16 }}>
      <label className="field" style={{ maxWidth: 320 }}>Stapel<select value={deck} onChange={(e) => setDeck(e.target.value)}><option value="">Alle</option>{store.decks.map((d) => <option key={d.id} value={d.id}>{deckPath(store, d.id)}</option>)}</select></label>
      <div className="kpis"><Kpi l="Karten" v={s.total} /><Kpi l="Neu" v={s.fresh} /><Kpi l="Lernen" v={s.learning} /><Kpi l="Jung (<21 T)" v={s.young} /><Kpi l="Reif (≥21 T)" v={s.mature} /><Kpi l="Pausiert" v={s.suspended} /><Kpi l="Heute gelernt" v={s.reviewsToday} /><Kpi l="Behaltensquote (30 T)" v={s.retention === null ? "–" : `${Math.round(s.retention * 100)} %`} /><Kpi l="Serie (Tage)" v={s.streak} /></div>
      <div><div className="muted small">Fällig in den nächsten 14 Tagen</div><div className="bars">{s.dueForecast.map((v, i) => <div key={i} title={`${v}`} style={{ height: `${(v / max) * 100}%` }} />)}</div></div>
      <div><div className="muted small">Gelernt in den letzten 30 Tagen</div><div className="bars">{[...s.last30].reverse().map((x, i) => <div key={i} title={`${x.count}`} style={{ height: `${(x.count / max30) * 100}%` }} />)}</div></div>
    </div>
  );
}
