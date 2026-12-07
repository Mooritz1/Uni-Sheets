import { useEffect, useMemo, useRef, useState } from "react";
import type { IndexedDocument, ModuleIndex, Topic } from "../../core/types";
import { type OutlineRow, flattenTopic, numbered, sections, topicContaining } from "../../core/outline";
import { api } from "../lib/bridge";
import { useApp } from "../store";
import { PdfViewer, type PageJump } from "./PdfViewer";

export function KeyPointCard({ doc, topic, onJump }: { doc: IndexedDocument; topic: Topic | null; onJump: (page: number) => void }) {
  const notes = doc.notes;
  if (!topic) return (
    <div className="card glass-card" style={{ height: "100%" }}>
      <h2>{doc.displayTitle ?? doc.title}</h2><div className="range">{doc.pageCount} Seiten{doc.usedOCR ? " · OCR" : ""}</div>
      {notes?.aiOverview || notes?.overview ? <p>{notes.aiOverview || notes.overview}</p> : <p className="muted">Keine Zusammenfassung verfügbar.</p>}
      {!!notes?.importantPoints.length && <><div className="sectionhead">Wichtige Punkte</div>{notes.importantPoints.slice(0, 8).map((p) => <div className="kp" key={p.id}><span>•</span><span>{p.text}</span><button className="jump" onClick={() => onJump(p.pageIndex)}>S. {p.pageIndex + 1}</button></div>)}</>}
      {!!doc.keywords.length && <><div className="sectionhead">Schlüsselbegriffe</div><div className="chips">{doc.keywords.map((k) => <span key={k} className="chip">{k}</span>)}</div></>}
    </div>
  );
  const end = topic.endPageIndex ?? topic.pageIndex;
  const summary = topic.keyPoints.find((k) => k.kind === "summary");
  const defs = topic.keyPoints.filter((k) => k.kind === "definition");
  const forms = topic.keyPoints.filter((k) => k.kind === "formula");
  const pts = topic.keyPoints.filter((k) => k.kind === "keyPoint");
  const digest = notes?.digests.find((d) => d.topicID === topic.id);
  return (
    <div className="card glass-card" style={{ height: "100%" }}>
      <h2>{topic.title}</h2>
      <div className="range">{end > topic.pageIndex ? `Seiten ${topic.pageIndex + 1}–${end + 1}` : `Seite ${topic.pageIndex + 1}`}</div>
      {(digest?.aiSummary || summary) && <p>{digest?.aiSummary || summary!.text}</p>}
      {topic.aiExplanation && <p>{topic.aiExplanation}</p>}
      {!!defs.length && <><div className="sectionhead">Definitionen</div>{defs.map((d) => <div className="def" key={d.id}>{d.text} <button className="jump" onClick={() => onJump(d.pageIndex)}>S. {d.pageIndex + 1}</button></div>)}</>}
      {!!forms.length && <><div className="sectionhead">Formeln</div>{forms.map((f) => <div key={f.id}><span className="formula">{f.text}</span> <button className="jump" onClick={() => onJump(f.pageIndex)}>S. {f.pageIndex + 1}</button></div>)}</>}
      {!!pts.length && <><div className="sectionhead">Stichpunkte</div>{pts.map((p) => <div className="kp" key={p.id}><span>•</span><span>{p.text}</span><button className="jump" onClick={() => onJump(p.pageIndex)}>S. {p.pageIndex + 1}</button></div>)}</>}
      {!!topic.subtopics.length && <><div className="sectionhead">Unterthemen</div>{topic.subtopics.map((s) => <div key={s.id}><button className="jump" style={{ marginLeft: 0, fontSize: 13 }} onClick={() => onJump(s.pageIndex)}>{s.title} · S. {s.pageIndex + 1}</button></div>)}</>}
      {!!doc.keywords.length && <><div className="sectionhead">Schlüsselbegriffe</div><div className="chips">{doc.keywords.slice(0, 10).map((k) => <span key={k} className="chip">{k}</span>)}</div></>}
    </div>
  );
}

type SortMode = "auto" | "lectures" | "topics";

export function ModuleDocs({ moduleID, index }: { moduleID: string; index: ModuleIndex | null }) {
  const app = useApp();
  const [filter, setFilter] = useState("");
  const [docID, setDocID] = useState<string | null>(null);
  const [topicID, setTopicID] = useState<string | null>(null);
  const [collapsed, setCollapsed] = useState<Set<string>>(new Set());
  const [jump, setJump] = useState<PageJump | undefined>();
  const [showCard, setShowCard] = useState(app.settings.moduleShowsKeyPointCard);
  const [sbWidth, setSbWidth] = useState(app.settings.moduleSidebarWidth);
  const [cardFrac, setCardFrac] = useState(app.settings.moduleCardFraction);
  const [sortMenu, setSortMenu] = useState(false);
  const pendingJump = useRef<number | null>(null);
  const body = useRef<HTMLDivElement>(null);
  const secs = useMemo(() => (index ? sections(index, filter) : []), [index, filter]);
  const doc = index?.documents.find((d) => d.id === docID) ?? null;
  const topic = doc && topicID ? doc.topics.flatMap(flattenTopic).find((t) => t.id === topicID) ?? null : null;

  useEffect(() => { if (index && !doc && index.documents.length) setDocID(sections(index)[0]?.documentIDs[0] ?? index.documents[0].id); }, [index]); // eslint-disable-line
  useEffect(() => { const h = (e: KeyboardEvent) => { if (e.ctrlKey && e.key.toLowerCase() === "k") { e.preventDefault(); setShowCard((v) => !v); } }; window.addEventListener("keydown", h); return () => window.removeEventListener("keydown", h); }, []);
  useEffect(() => { app.updateSettings({ moduleShowsKeyPointCard: showCard }); }, [showCard]); // eslint-disable-line

  const goto = (d: string, page: number | null, t: string | null) => {
    setDocID(d); setTopicID(t);
    if (page !== null) { pendingJump.current = page; setJump({ page, token: Date.now() }); }
  };
  const onPage = (p: number) => {
    if (pendingJump.current !== null) { if (Math.abs(p - pendingJump.current) <= 1) pendingJump.current = null; else return; }
    if (!doc) return;
    const t = topicContaining(p, doc, topicID ?? undefined);
    if ((t?.id ?? null) !== topicID) setTopicID(t?.id ?? null);
  };
  const dragDivider = (kind: "sb" | "card") => (e: React.PointerEvent) => {
    const el = e.currentTarget as HTMLElement; el.setPointerCapture(e.pointerId);
    const rect = body.current!.getBoundingClientRect();
    const mv = (ev: PointerEvent) => { if (kind === "sb") setSbWidth(Math.min(520, Math.max(200, ev.clientX - rect.left))); else setCardFrac(Math.min(0.65, Math.max(0.25, (rect.right - ev.clientX) / rect.width))); };
    const up = () => { el.removeEventListener("pointermove", mv); el.removeEventListener("pointerup", up); if (kind === "sb") app.updateSettings({ moduleSidebarWidth: sbWidth }); else app.updateSettings({ moduleCardFraction: cardFrac }); };
    el.addEventListener("pointermove", mv); el.addEventListener("pointerup", up);
  };
  const toggle = (id: string) => setCollapsed((c) => { const n = new Set(c); n.has(id) ? n.delete(id) : n.add(id); return n; });

  const renderRow = (r: OutlineRow, depth: number): React.ReactNode => {
    const key = r.id, kids = r.children;
    const selected = r.kind === "document" ? r.documentID === docID && !topicID : r.topicID === topicID;
    const closed = collapsed.has(key);
    return (
      <div key={key}>
        <div className={`row-item ${selected ? "sel" : ""}`} style={{ paddingLeft: 8 + depth * 14 }}
          onClick={() => goto(r.documentID, r.kind === "topic" ? r.pageIndex : null, r.topicID ?? null)}>
          {kids.length ? <span onClick={(e) => { e.stopPropagation(); toggle(key); }} style={{ width: 12, opacity: .6 }}>{closed ? "▸" : "▾"}</span> : <span style={{ width: 12 }} />}
          <span style={{ flex: 1 }}>{r.title}</span>
          {r.badge && <span className="badge">{r.badge}</span>}
          {r.pageIndex !== null && <span className="page">S. {r.pageIndex + 1}</span>}
        </div>
        {!closed && kids.map((k) => renderRow(k, depth + 1))}
      </div>
    );
  };

  const phase = app.phases[moduleID];
  if (!index) return (
    <div className="empty"><div>
      {phase ? <><div style={{ fontSize: 16, fontWeight: 600 }}>Analyse läuft …</div><div className="muted">{phase.state === "running" ? `${phase.completed ?? 0} von ${phase.total ?? "?"} · ${phase.currentFile ?? ""}` : "In der Warteschlange"}</div></>
        : <><div style={{ fontSize: 16, fontWeight: 600 }}>Noch nicht analysiert</div><div className="muted">Dieses Modul wurde noch nicht eingelesen.</div><button className="btn primary" onClick={() => void api.analyze(moduleID, false)}>Jetzt analysieren</button></>}
    </div></div>
  );
  if (!index.documents.length) return <div className="empty"><div><div style={{ fontSize: 16, fontWeight: 600 }}>Keine Dokumente gefunden</div><div className="muted">Lege PDFs, Präsentationen oder Bilder in den Modulordner – sie werden automatisch ergänzt.</div></div></div>;

  const isPdf = doc?.fileType === "pdf";
  return (
    <div className="module-body" ref={body}>
      <div className="sidebar glass-card" style={{ width: sbWidth }}>
        <div className="tools">
          <input type="search" placeholder="Themen suchen …" value={filter} onChange={(e) => setFilter(e.target.value)} />
          <span style={{ position: "relative" }}>
            <button className="icon-btn" title="Sortierung & Analyse" onClick={() => setSortMenu((v) => !v)}>⋯</button>
            {sortMenu && (
              <div className="ctx" style={{ position: "absolute", right: 0, top: 34 }} onMouseLeave={() => setSortMenu(false)}>
                {(["auto", "lectures", "topics"] as SortMode[]).map((m) => <button key={m} onClick={() => { setSortMenu(false); void api.setMode(moduleID, m === "auto" ? null : m === "lectures" ? "structured" : "unstructured"); }}>{m === "auto" ? `Automatisch (${index.mode === "structured" ? "Vorlesungen" : "Themen"})` : m === "lectures" ? "Nach Vorlesungen" : "Nach Themen"}{(m === "auto" ? !index.modeIsUserDefined : index.modeIsUserDefined && index.mode === (m === "lectures" ? "structured" : "unstructured")) ? " ✓" : ""}</button>)}
                <hr /><button onClick={() => { setSortMenu(false); void api.analyze(moduleID, true); }}>Neu analysieren</button>
              </div>)}
          </span>
        </div>
        {phase && <div className="small muted" style={{ padding: "0 14px 6px" }}>{phase.state === "running" ? `Analysiere ${phase.completed ?? 0}/${phase.total ?? "?"} …` : "Warteschlange …"}</div>}
        <div className="scroll">
          {secs.map((s) => (
            <div key={s.id}>
              <div className="sec-title" onClick={() => toggle(s.id)}><span style={{ width: 12, opacity: .6 }}>{collapsed.has(s.id) ? "▸" : "▾"}</span>{numbered(s.title, s.number)}</div>
              {!collapsed.has(s.id) && s.rows.map((r) => renderRow(r, 0))}
            </div>
          ))}
          {!secs.length && <div className="muted small" style={{ padding: 14 }}>Keine Treffer.</div>}
        </div>
      </div>
      <div className="divider" onPointerDown={dragDivider("sb")} />
      <div className="viewer glass-card" style={{ flex: 1 }}>
        <div className="viewer-head">
          <span className="grow">{doc?.displayTitle ?? doc?.title ?? ""}</span>
          {doc && <button className="btn small" onClick={() => void api.openFile(moduleID, doc.relativePath)}>Extern öffnen</button>}
          <button className={`btn small ${showCard ? "primary" : ""}`} onClick={() => setShowCard((v) => !v)} title="Strg+K">Stichpunkte</button>
        </div>
        <div style={{ flex: 1, minHeight: 0, display: "flex" }}>
          <div style={{ flex: 1, minWidth: 0 }}>
            {doc && isPdf && <ViewerPdf moduleID={moduleID} rel={doc.relativePath} jump={jump} onPage={onPage} />}
            {doc && doc.fileType === "image" && <ViewerImage moduleID={moduleID} rel={doc.relativePath} />}
            {doc && (doc.fileType === "docx" || doc.fileType === "pptx") && <div className="empty"><div><div>Diese Datei wird extern geöffnet (Word/PowerPoint).</div><div className="muted small">Themen und Stichpunkte stehen trotzdem links und rechts zur Verfügung.</div><button className="btn primary" onClick={() => void api.openFile(moduleID, doc.relativePath)}>Datei öffnen</button></div></div>}
          </div>
          {showCard && doc && (<><div className="divider" onPointerDown={dragDivider("card")} /><div style={{ width: `${cardFrac * 100}%`, minWidth: 260, padding: "10px 10px 10px 0" }}><KeyPointCard doc={doc} topic={topic} onJump={(p) => goto(doc.id, p, topicID)} /></div></>)}
        </div>
      </div>
    </div>
  );
}

function ViewerPdf({ moduleID, rel, jump, onPage }: { moduleID: string; rel: string; jump?: PageJump; onPage: (p: number) => void }) {
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => { let c = false; api.fileURL(moduleID, rel).then((u) => !c && setUrl(u)); return () => { c = true; }; }, [moduleID, rel]);
  return url ? <PdfViewer url={url} jump={jump} onPage={onPage} /> : null;
}
function ViewerImage({ moduleID, rel }: { moduleID: string; rel: string }) {
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => { let c = false; api.fileURL(moduleID, rel).then((u) => !c && setUrl(u)); return () => { c = true; }; }, [moduleID, rel]);
  return <div className="pdf-scroll" style={{ height: "100%" }}>{url && <img src={url} style={{ maxWidth: "100%", display: "block", margin: "0 auto" }} />}</div>;
}
