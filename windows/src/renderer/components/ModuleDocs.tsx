import { useEffect, useMemo, useRef, useState } from "react";
import type { IndexedDocument, ModuleIndex, Topic } from "../../core/types";
import { type OutlineRow, flattenTopic, numbered, sections, topicContaining } from "../../core/outline";
import { api } from "../lib/bridge";
import { useApp } from "../store";
import { PdfViewer, clampZoom, type CommentDraft, type ContextInfo, type PageJump, type Tool } from "./PdfViewer";
import { addCustomSection, hideDocument, hiddenItems, moveDocument, moveSection, removeSection, renameDocument, renameSection, resetOrder, resolvedSections, setSplitSemesters, restoreDocument, restoreSection, shiftDocument, shiftSection, emptyLayout, isEmptyLayout, type ModuleLayout } from "../../core/layout";
import { applyAnnotations, countIn, docOf, newID, nowISO, topicKey, topicRange, type Handnote, type MarkColor } from "../../core/annotations";
import type { AnnotationsHandle } from "../lib/useAnnotations";
import { HandnotePanel } from "./HandnotePanel";
import { ViewerToolbar } from "./ViewerToolbar";
import { FIT_KEY, parseFit, type FitMode } from "../lib/pdffit";
import { confirmDialog, promptText, showMenu } from "../ui";

/** Umschalter „KI-Fassung | Original“ (global, Einstellung `showAIContent`). Spiegel: `AIContentSwitch` (macOS). */
export function AIContentSwitch() {
  const app = useApp();
  const on = app.settings.showAIContent !== false;
  return (
    <div className="seg ai-switch" title="KI-Fassung der lokalen KI oder Original der eingebauten Analyse anzeigen">
      <button className={on ? "on" : ""} onClick={() => app.updateSettings({ showAIContent: true })}>✦ KI</button>
      <button className={!on ? "on" : ""} onClick={() => app.updateSettings({ showAIContent: false })}>Original</button>
    </div>
  );
}

export function KeyPointCard({ moduleID, doc, topic, onJump }: { moduleID: string; doc: IndexedDocument; topic: Topic | null; onJump: (page: number) => void }) {
  const app = useApp();
  const notes = doc.notes;
  const refined = !!notes?.aiRefinedAt;
  const useAI = refined && app.settings.showAIContent !== false;
  const ai = app.settings.localAI;
  const canExplain = ai.provider !== "off" && !!ai.model && ai.explanations;
  const [explaining, setExplaining] = useState(false);
  const [explainError, setExplainError] = useState(false);
  useEffect(() => { setExplaining(false); setExplainError(false); }, [topic?.id]);
  const source = useAI ? <div className="small muted ai-source">✦ Erstellt mit {notes?.aiModel ?? "lokaler KI"}</div> : null;
  const header = (title: string, sub: string) => (
    <div className="card-head"><div><h2>{title}</h2><div className="range">{sub}</div></div>{refined && <AIContentSwitch />}</div>
  );
  if (!topic) {
    const points = useAI && notes?.aiKeyPoints?.length ? notes.aiKeyPoints : notes?.importantPoints ?? [];
    const overview = useAI ? notes?.aiOverview || notes?.overview : notes?.overview;
    return (
      <div className="card glass-card" style={{ height: "100%" }}>
        {header(doc.displayTitle ?? doc.title, `${doc.pageCount} Seiten${doc.usedOCR ? " · OCR" : ""}`)}
        {overview ? <p>{overview}</p> : <p className="muted">Keine Zusammenfassung verfügbar.</p>}
        {source}
        {useAI && !!notes?.aiExamFocus?.length && <><div className="sectionhead">Klausur-Schwerpunkte</div>{notes.aiExamFocus.map((f, i) => <div className="kp" key={i}><span>★</span><span>{f}</span></div>)}</>}
        {!!points.length && <><div className="sectionhead">{useAI ? "Stichpunkte" : "Wichtige Punkte"}</div>{points.slice(0, useAI ? 14 : 8).map((p) => <div className="kp" key={p.id}><span>•</span><span>{p.text}</span><button className="jump" onClick={() => onJump(p.pageIndex)}>S. {p.pageIndex + 1}</button></div>)}</>}
        {useAI && !!notes?.aiTerms?.length && <><div className="sectionhead">Begriffe</div>{notes.aiTerms.slice(0, 12).map((d, i) => <div className="def" key={i}><b>{d.term}</b>: {d.explanation} <button className="jump" onClick={() => onJump(d.pageIndex)}>S. {d.pageIndex + 1}</button></div>)}</>}
        {useAI && !!notes?.aiFormulas?.length && <><div className="sectionhead">Formeln</div>{notes.aiFormulas.map((f) => <div key={f.id} style={{ margin: "6px 0" }}>{f.label && <b>{f.label}: </b>}<span className="formula">{f.expression}</span> <button className="jump" onClick={() => onJump(f.pageIndex)}>S. {f.pageIndex + 1}</button>{!!f.symbols.length && <div className="small muted">{f.symbols.join(" · ")}</div>}</div>)}</>}
        {!!doc.keywords.length && <><div className="sectionhead">Schlüsselbegriffe</div><div className="chips">{doc.keywords.map((k) => <span key={k} className="chip">{k}</span>)}</div></>}
      </div>
    );
  }
  const end = topic.endPageIndex ?? topic.pageIndex;
  const summary = topic.keyPoints.find((k) => k.kind === "summary");
  const defs = topic.keyPoints.filter((k) => k.kind === "definition");
  const forms = topic.keyPoints.filter((k) => k.kind === "formula");
  const pts = topic.keyPoints.filter((k) => k.kind === "keyPoint");
  const digest = notes?.digests.find((d) => d.topicID === topic.id);
  const text = useAI ? digest?.aiSummary || summary?.text : summary?.text;
  const explain = async () => {
    setExplaining(true); setExplainError(false);
    const r = await api.aiExplain(moduleID, topic.id);
    setExplaining(false); if (!r) setExplainError(true);
  };
  return (
    <div className="card glass-card" style={{ height: "100%" }}>
      {header(topic.title, end > topic.pageIndex ? `Seiten ${topic.pageIndex + 1}–${end + 1}` : `Seite ${topic.pageIndex + 1}`)}
      {text && <p>{text}</p>}
      {useAI && digest?.aiSummary && source}
      {topic.aiExplanation ? <><div className="sectionhead">Erklärung ✦</div><p>{topic.aiExplanation}</p></>
        : canExplain && <div className="row-l" style={{ margin: "6px 0" }}><button className="btn small" disabled={explaining} onClick={() => void explain()}>{explaining ? "Erklärt …" : "✦ In eigenen Worten erklären"}</button>
          {explainError && <span className="small muted">Keine Erklärung möglich. Läuft die lokale KI?</span>}</div>}
      {!!defs.length && <><div className="sectionhead">Definitionen</div>{defs.map((d) => <div className="def" key={d.id}>{d.text} <button className="jump" onClick={() => onJump(d.pageIndex)}>S. {d.pageIndex + 1}</button></div>)}</>}
      {!!forms.length && <><div className="sectionhead">Formeln</div>{forms.map((f) => <div key={f.id}><span className="formula">{f.text}</span> <button className="jump" onClick={() => onJump(f.pageIndex)}>S. {f.pageIndex + 1}</button></div>)}</>}
      {!!pts.length && <><div className="sectionhead">Stichpunkte</div>{pts.map((p) => <div className="kp" key={p.id}><span>•</span><span>{p.text}</span><button className="jump" onClick={() => onJump(p.pageIndex)}>S. {p.pageIndex + 1}</button></div>)}</>}
      {!!topic.subtopics.length && <><div className="sectionhead">Unterthemen</div>{topic.subtopics.map((s) => <div key={s.id}><button className="jump" style={{ marginLeft: 0, fontSize: 13 }} onClick={() => onJump(s.pageIndex)}>{s.title} · S. {s.pageIndex + 1}</button></div>)}</>}
      {!!doc.keywords.length && <><div className="sectionhead">Schlüsselbegriffe</div><div className="chips">{doc.keywords.slice(0, 10).map((k) => <span key={k} className="chip">{k}</span>)}</div></>}
    </div>
  );
}

type SortMode = "auto" | "lectures" | "topics";

let lastNavToken = 0; // jeder Sprung aus dem Lesezeichen-Tab wird nur einmal ausgeführt
export interface DocsNav { path: string; page: number; token: number; handID?: string }

export function ModuleDocs({ moduleID, index: rawIndex, annotations, nav, onFocus }: { moduleID: string; index: ModuleIndex | null; annotations: AnnotationsHandle; nav?: DocsNav; onFocus?: (path: string | null, page: number) => void }) {
  const app = useApp();
  const ann = annotations;
  // Eigene Titel, ausgeblendete und angelegte Abschnitte – nur in der Anzeige, der Analyse-Index bleibt unberührt.
  const index = useMemo(() => (rawIndex ? applyAnnotations(rawIndex, ann.ann) : null), [rawIndex, ann.ann]);
  const [tool, setTool] = useState<Tool>("select");
  const [color, setColor] = useState<MarkColor>("yellow");
  const [zoom, setZoom] = useState(1);
  const [fit, setFitState] = useState<FitMode>(() => parseFit(localStorage.getItem(FIT_KEY)));
  const setFit = (f: FitMode) => { setFitState(f); setZoom(1); try { localStorage.setItem(FIT_KEY, f); } catch { /* egal */ } };
  const [page, setPage] = useState(0);
  const [pageCount, setPageCount] = useState(0);
  const [handID, setHandID] = useState<string | null>(null);
  const [newComment, setNewComment] = useState<{ pageIndex: number; x: number; y: number; token: number } | undefined>();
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
  const dragRef = useRef<{ kind: "doc" | "sec"; id: string } | null>(null);
  const [dropMark, setDropMark] = useState<{ key: string; pos: "before" | "after" | "into" } | null>(null);
  const body = useRef<HTMLDivElement>(null);
  const secs = useMemo(() => (index ? sections(index, filter) : []), [index, filter]);
  const doc = index?.documents.find((d) => d.id === docID) ?? null;
  const topic = doc && topicID ? doc.topics.flatMap(flattenTopic).find((t) => t.id === topicID) ?? null : null;

  // Geöffnete Datei und Seite für den Modul-Chat („Geöffnete Datei“, Fragen zur aktuellen Seite).
  useEffect(() => { onFocus?.(doc?.relativePath ?? null, page); }, [doc?.relativePath, page]); // eslint-disable-line
  useEffect(() => { if (index && !doc && index.documents.length) setDocID(sections(index)[0]?.documentIDs[0] ?? index.documents[0].id); }, [index]); // eslint-disable-line
  useEffect(() => { const h = (e: KeyboardEvent) => { if (e.ctrlKey && e.key.toLowerCase() === "k") { e.preventDefault(); setShowCard((v) => !v); } }; window.addEventListener("keydown", h); return () => window.removeEventListener("keydown", h); }, []);
  useEffect(() => { app.updateSettings({ moduleShowsKeyPointCard: showCard }); }, [showCard]); // eslint-disable-line

  useEffect(() => {
    if (!index || !nav || nav.token === lastNavToken) return;
    const d = index.documents.find((x) => x.relativePath === nav.path);
    if (!d) return;
    lastNavToken = nav.token;
    const t = topicContaining(nav.page, d)?.id ?? null;
    goto(d.id, nav.page, t);
    if (nav.handID) setHandID(nav.handID);
  }, [nav?.token, !!index]); // eslint-disable-line
  useEffect(() => {
    const h = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null;
      if (t?.closest("input, textarea, select") || t?.isContentEditable) return;
      if ((e.ctrlKey || e.metaKey) && !e.shiftKey && e.key.toLowerCase() === "z") { if (ann.undo()) e.preventDefault(); }
      else if (e.key === "Escape") setTool("select");
    };
    window.addEventListener("keydown", h); return () => window.removeEventListener("keydown", h);
  }, [ann]);

  const goto = (d: string, page: number | null, t: string | null) => {
    if (d !== docID) { setPage(0); setHandID(null); }
    setDocID(d); setTopicID(t);
    if (page !== null) { pendingJump.current = page; setJump({ page, token: Date.now() }); }
  };
  const onPage = (p: number) => {
    setPage(p);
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


  // ----- Eigene Ergänzungen -----
  const path = doc?.relativePath ?? "";
  const dAnn = docOf(ann.ann, path);
  const rawTopic = (id: string): Topic | undefined => rawIndex?.documents.flatMap((d) => d.topics.flatMap(flattenTopic)).find((t) => t.id === id);
  const defaultBookmarkTitle = (p: number) => { const t = doc ? topicContaining(p, doc) : undefined; return t ? `${t.title} (S. ${p + 1})` : `Seite ${p + 1}`; };

  const renameTopic = async (docPath: string, id: string, shown: string) => {
    const d = docOf(ann.ann, docPath), custom = d.customTopics.find((c) => c.id === id);
    const v = await promptText("Titel ändern", shown, "Neuer Titel (leer = Originaltitel)", "Speichern");
    if (v === null) return;
    const t = v.trim();
    if (custom) { if (t) ann.change(docPath, (x) => ({ ...x, customTopics: x.customTopics.map((c) => (c.id === id ? { ...c, title: t } : c)) })); return; }
    const orig = rawTopic(id); if (!orig) return;
    ann.change(docPath, (x) => {
      const titles = { ...x.topicTitles }; const key = topicKey(orig);
      if (t && t !== orig.title) titles[key] = t; else delete titles[key];
      return { ...x, topicTitles: titles };
    });
  };
  const addSection = async (docPath: string, pageIndex: number, parentKey?: string | null) => {
    const v = await promptText("Neuer Abschnitt", "", `Beginnt auf Seite ${pageIndex + 1}`, "Anlegen");
    if (!v?.trim()) return;
    const id = newID();
    ann.change(docPath, (x) => ({ ...x, customTopics: [...x.customTopics, { id, title: v.trim(), pageIndex, ...(parentKey !== undefined ? { parentKey } : {}) }] }));
    setTopicID(id);
  };
  const removeTopic = (docPath: string, id: string) => {
    const d = docOf(ann.ann, docPath);
    if (d.customTopics.some((c) => c.id === id)) { ann.change(docPath, (x) => ({ ...x, customTopics: x.customTopics.filter((c) => c.id !== id) })); return; }
    const orig = rawTopic(id); if (!orig) return;
    ann.change(docPath, (x) => ({ ...x, hiddenTopics: [...new Set([...x.hiddenTopics, topicKey(orig)])] }));
  };
  const toggleBookmark = (p: number) => {
    if (!doc) return;
    ann.change(doc.relativePath, (x) => x.bookmarks.some((b) => b.pageIndex === p)
      ? { ...x, bookmarks: x.bookmarks.filter((b) => b.pageIndex !== p) }
      : { ...x, bookmarks: [...x.bookmarks, { id: newID(), pageIndex: p, title: defaultBookmarkTitle(p), createdAt: nowISO() }] });
  };
  const bookmarkMenu = (id: string, e: React.MouseEvent) => {
    if (!doc) return;
    const b = dAnn.bookmarks.find((x) => x.id === id); if (!b) return;
    e.stopPropagation();
    showMenu(e, [
      { label: "Lesezeichen umbenennen …", onClick: async () => { const v = await promptText("Lesezeichen", b.title, "Titel", "Speichern"); if (v?.trim()) ann.change(doc.relativePath, (x) => ({ ...x, bookmarks: x.bookmarks.map((y) => (y.id === id ? { ...y, title: v.trim() } : y)) })); } },
      { label: "Lesezeichen entfernen", onClick: () => ann.change(doc.relativePath, (x) => ({ ...x, bookmarks: x.bookmarks.filter((y) => y.id !== id) })) },
    ]);
  };
  const saveComment = (draft: CommentDraft, text: string) => {
    if (!doc) return;
    ann.change(doc.relativePath, (x) => draft.id
      ? { ...x, comments: x.comments.map((c) => (c.id === draft.id ? { ...c, text } : c)) }
      : { ...x, comments: [...x.comments, { id: newID(), pageIndex: draft.pageIndex, x: draft.x, y: draft.y, text, rects: draft.rects, markID: draft.markID, createdAt: nowISO() }] });
  };
  const addHandnotes = async (pageIndex: number, markID?: string, paths?: string[]) => {
    if (!doc) return;
    const list = await api.importHandnotes(moduleID, pageIndex, markID, paths);
    if (!list.length) return;
    ann.change(doc.relativePath, (x) => ({ ...x, handnotes: [...x.handnotes, ...list] }));
    setHandID(list[0].id);
  };
  const handnoteActions = {
    rename: async (h: Handnote) => { const v = await promptText("Mitschrift umbenennen", h.title, "Titel", "Speichern"); if (v?.trim() && doc) ann.change(doc.relativePath, (x) => ({ ...x, handnotes: x.handnotes.map((y) => (y.id === h.id ? { ...y, title: v.trim() } : y)) }), false); },
    relink: (h: Handnote) => { if (doc) ann.change(doc.relativePath, (x) => ({ ...x, handnotes: x.handnotes.map((y) => (y.id === h.id ? { ...y, pageIndex: page, markID: undefined } : y)) })); },
    remove: async (h: Handnote) => {
      if (!doc || !(await confirmDialog("Mitschrift entfernen?", `„${h.title}“ wird aus Uni-Sheets entfernt (die Originaldatei bleibt, wo sie war).`, "Entfernen", true))) return;
      ann.change(doc.relativePath, (x) => ({ ...x, handnotes: x.handnotes.filter((y) => y.id !== h.id) }), false);
      void api.deleteHandnoteFile(moduleID, h.fileName); setHandID(null);
    },
  };
  const pageMenu = (c: ContextInfo) => {
    if (!doc) return;
    const items = [] as { label?: string; onClick?: () => void; sep?: boolean }[];
    if (c.markID) {
      items.push({ label: "Markierung entfernen", onClick: () => ann.change(doc.relativePath, (x) => ({ ...x, marks: x.marks.filter((m) => m.id !== c.markID) })) });
      items.push({ label: "Mitschrift mit Markierung verknüpfen …", onClick: () => void addHandnotes(c.pageIndex, c.markID) });
      items.push({ sep: true });
    }
    items.push({ label: "Kommentar hier einfügen", onClick: () => setNewComment({ pageIndex: c.pageIndex, x: c.x, y: c.y, token: Date.now() }) });
    items.push({ label: dAnn.bookmarks.some((b) => b.pageIndex === c.pageIndex) ? `Lesezeichen von Seite ${c.pageIndex + 1} entfernen` : `Lesezeichen auf Seite ${c.pageIndex + 1} setzen`, onClick: () => toggleBookmark(c.pageIndex) });
    items.push({ label: "Mitschrift zu dieser Seite hinzufügen …", onClick: () => void addHandnotes(c.pageIndex) });
    items.push({ sep: true });
    items.push({ label: `Abschnitt ab Seite ${c.pageIndex + 1} anlegen …`, onClick: () => void addSection(doc.relativePath, c.pageIndex) });
    showMenu({ clientX: c.clientX, clientY: c.clientY }, items);
  };
  const rowMenu = (e: React.MouseEvent, r: OutlineRow) => {
    const docRel = index?.documents.find((d) => d.id === r.documentID)?.relativePath; if (!docRel) return;
    const d = docOf(ann.ann, docRel);
    if (r.kind === "document") {
      showMenu(e, [...docItems(docRel), { sep: true }, { label: `Abschnitt auf Seite ${page + 1} anlegen …`, onClick: () => void addSection(docRel, page), disabled: r.documentID !== docID }]);
      return;
    }
    const id = r.topicID!, isCustom = d.customTopics.some((c) => c.id === id);
    const orig = isCustom ? undefined : rawTopic(id);
    const hasOverride = !!orig && topicKey(orig) in d.topicTitles;
    const start = r.pageIndex ?? 0;
    showMenu(e, [
      { label: "Umbenennen …", onClick: () => void renameTopic(docRel, id, r.title) },
      ...(hasOverride ? [{ label: "Originaltitel wiederherstellen", onClick: () => ann.change(docRel, (x) => { const t = { ...x.topicTitles }; delete t[topicKey(orig!)]; return { ...x, topicTitles: t }; }) }] : []),
      { sep: true },
      { label: "Unterabschnitt anlegen …", onClick: () => void addSection(docRel, start, isCustom ? id : topicKey(orig!)) },
      { label: "Abschnitt darunter anlegen …", onClick: () => { const t = index?.documents.flatMap((d) => d.topics.flatMap(flattenTopic)).find((x) => x.id === id); const pc = index?.documents.find((d) => d.relativePath === docRel)?.pageCount ?? start + 1; void addSection(docRel, Math.min(pc - 1, (t?.endPageIndex ?? start) + 1), null); } },
      { label: dAnn.bookmarks.some((b) => b.pageIndex === start) ? "Lesezeichen entfernen" : "Lesezeichen auf Startseite setzen", onClick: () => ann.change(docRel, (x) => x.bookmarks.some((b) => b.pageIndex === start) ? { ...x, bookmarks: x.bookmarks.filter((b) => b.pageIndex !== start) } : { ...x, bookmarks: [...x.bookmarks, { id: newID(), pageIndex: start, title: r.title, createdAt: nowISO() }] }) },
      { sep: true },
      { label: isCustom ? "Abschnitt löschen" : "Aus der Liste ausblenden", onClick: () => removeTopic(docRel, id) },
    ]);
  };

  // ----- Anordnung der Seitenleiste: Dateien/Abschnitte verschieben, umbenennen, entfernen -----
  const layout = ann.ann.layout;
  const hidden = useMemo(() => (rawIndex ? hiddenItems(rawIndex, layout) : { documents: [], sections: [] }), [rawIndex, layout]);
  const L = (fn: (l: ModuleLayout | undefined) => ModuleLayout) => ann.changeLayout(fn);
  const secInfo = useMemo(() => (index ? resolvedSections(index) : []), [index]);
  const pathOf = (documentID: string) => index?.documents.find((d) => d.id === documentID)?.relativePath;
  const docTitleOf = (p: string) => { const d = index?.documents.find((x) => x.relativePath === p); return d ? (d.displayTitle?.trim() || d.title || p) : p; };
  const sectionOfPath = (p: string) => secInfo.find((x) => x.paths.includes(p));
  const renameDoc = async (p: string) => {
    const v = await promptText("Datei umbenennen", docTitleOf(p), "Titel in der Zusammenfassung (leer = Originaltitel)", "Speichern");
    if (v !== null) L((l) => renameDocument(l, p, v));
  };
  const moveDocTo = (p: string, sectionID: string) => { if (index) L((l) => moveDocument(l, index, p, sectionID, null)); };
  const moveDocToNew = async (p: string) => {
    if (!index) return;
    const v = await promptText("Neuer Abschnitt", "", "Titel des Abschnitts", "Anlegen");
    if (!v?.trim()) return;
    L((l) => { const r = addCustomSection(l, index, v); return moveDocument(r.layout, applyAnnotations(rawIndex!, { ...ann.ann, layout: r.layout }), p, r.id, null); });
  };
  const docItems = (p: string) => {
    const cur = sectionOfPath(p);
    const targets = secInfo.filter((x) => x.id !== cur?.id).slice(0, 14);
    return [
      { label: "Datei umbenennen …", onClick: () => void renameDoc(p) },
      { label: "Nach oben", onClick: () => index && L((l) => shiftDocument(l, index, p, -1)), disabled: !cur || cur.paths.indexOf(p) <= 0 },
      { label: "Nach unten", onClick: () => index && L((l) => shiftDocument(l, index, p, 1)), disabled: !cur || cur.paths.indexOf(p) >= cur.paths.length - 1 },
      { sep: true },
      ...targets.map((t) => ({ label: `Verschieben nach „${numbered(t.title, t.number)}“`, onClick: () => moveDocTo(p, t.id) })),
      { label: "In neuen Abschnitt verschieben …", onClick: () => void moveDocToNew(p) },
      { sep: true },
      { label: "Aus der Zusammenfassung entfernen", onClick: () => L((l) => hideDocument(l, p)) },
    ];
  };
  const newSection = async (beforeID: string | null = null) => {
    if (!index) return;
    const v = await promptText("Neuer Abschnitt", "", "Titel (z. B. „Praktikum“ oder „Altklausuren“)", "Anlegen");
    if (v?.trim()) L((l) => addCustomSection(l, index, v, beforeID).layout);
  };
  const sectionMenu = (e: React.MouseEvent, id: string) => {
    const info = secInfo.find((x) => x.id === id.toLowerCase()); if (!info || !index) return;
    const single = info.paths.length === 1 && !info.kind ? info.paths[0] : null;
    const pos = secInfo.findIndex((x) => x.id === info.id);
    showMenu(e, [
      { label: "Abschnitt umbenennen …", onClick: async () => { const v = await promptText("Abschnitt umbenennen", info.title, "Neuer Titel (leer = Originaltitel)", "Speichern"); if (v !== null) L((l) => renameSection(l, info.id, v)); } },
      { label: "Nach oben", onClick: () => L((l) => shiftSection(l, index, info.id, -1)), disabled: pos <= 0 },
      { label: "Nach unten", onClick: () => L((l) => shiftSection(l, index, info.id, 1)), disabled: pos >= secInfo.length - 1 },
      { label: "Neuen Abschnitt davor anlegen …", onClick: () => void newSection(info.id) },
      ...(single ? [{ sep: true }, ...docItems(single)] : []),
      { sep: true },
      { label: info.custom ? "Abschnitt löschen" : "Abschnitt aus der Zusammenfassung entfernen", onClick: () => L((l) => removeSection(l, info.id)) },
    ]);
  };
  const markFor = (e: React.DragEvent, key: string, allowInto: boolean) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    const f = (e.clientY - r.top) / Math.max(1, r.height);
    const pos = allowInto && f > 0.3 && f < 0.7 ? "into" : f < 0.5 ? "before" : "after";
    setDropMark((m) => (m?.key === key && m.pos === pos ? m : { key, pos }));
    return pos;
  };
  const dropClass = (key: string) => (dropMark?.key === key ? ` drop-${dropMark.pos}` : "");
  const endDrag = () => { dragRef.current = null; setDropMark(null); };
  const dropOnSection = (e: React.DragEvent, id: string) => {
    e.preventDefault(); const d = dragRef.current; const pos = dropMark?.pos ?? "into"; endDrag();
    if (!d || !index) return;
    const key = id.toLowerCase();
    if (d.kind === "sec") {
      if (d.id === key) return;
      const i = secInfo.findIndex((x) => x.id === key);
      const beforeID = pos === "after" ? (secInfo[i + 1]?.id ?? null) : key;
      if (beforeID === d.id) return;
      L((l) => moveSection(l, index, d.id, beforeID));
    } else if (sectionOfPath(d.id)?.id !== key) moveDocTo(d.id, key);
    else { const info = secInfo.find((x) => x.id === key)!; L((l) => moveDocument(l, index, d.id, key, pos === "before" ? info.paths[0] ?? null : null)); }
  };
  const dropOnDoc = (e: React.DragEvent, targetPath: string) => {
    e.preventDefault(); const d = dragRef.current; const pos = dropMark?.pos ?? "before"; endDrag();
    if (!d || d.kind !== "doc" || !index || d.id === targetPath) return;
    const sec = sectionOfPath(targetPath); if (!sec) return;
    const i = sec.paths.indexOf(targetPath);
    const before = pos === "after" ? (sec.paths.slice(i + 1).find((p) => p !== d.id) ?? null) : targetPath;
    L((l) => moveDocument(l, index, d.id, sec.id, before));
  };
  const hiddenCount = dAnn.hiddenTopics.length, renamedCount = Object.keys(dAnn.topicTitles).length + dAnn.customTopics.length;
  const markerFor = (r: OutlineRow): string => {
    const d = index?.documents.find((x) => x.id === r.documentID); if (!d) return "";
    const a = ann.ann.documents[d.relativePath]; if (!a) return "";
    let range: [number, number] = [0, d.pageCount];
    if (r.topicID) { const t = d.topics.flatMap(flattenTopic).find((x) => x.id === r.topicID); if (t) range = topicRange(t); }
    const c = countIn(a, range[0], range[1]);
    return `${c.bookmarks ? "🔖" : ""}${c.comments ? "💬" : ""}${c.handnotes ? "📎" : ""}`;
  };

  const renderRow = (r: OutlineRow, depth: number): React.ReactNode => {
    const key = r.id, kids = r.children;
    const selected = r.kind === "document" ? r.documentID === docID && !topicID : r.topicID === topicID;
    const closed = collapsed.has(key);
    return (
      <div key={key}>
        <div className={`row-item ${selected ? "sel" : ""}${r.kind === "document" ? dropClass(`d:${pathOf(r.documentID)}`) : ""}`} style={{ paddingLeft: 8 + depth * 14 }}
          draggable={r.kind === "document"}
          onDragStart={(e) => { const p = pathOf(r.documentID); if (r.kind !== "document" || !p) return; dragRef.current = { kind: "doc", id: p }; e.dataTransfer.effectAllowed = "move"; e.dataTransfer.setData("text/plain", p); }}
          onDragOver={(e) => { const p = pathOf(r.documentID); if (r.kind === "document" && p && dragRef.current?.kind === "doc" && dragRef.current.id !== p) { e.preventDefault(); markFor(e, `d:${p}`, false); } }}
          onDragLeave={() => setDropMark(null)}
          onDrop={(e) => { const p = pathOf(r.documentID); if (r.kind === "document" && p) dropOnDoc(e, p); }}
          onDragEnd={endDrag}
          onClick={() => goto(r.documentID, r.kind === "topic" ? r.pageIndex : null, r.topicID ?? null)}
          onDoubleClick={() => r.kind === "topic" && void renameTopic(index!.documents.find((d) => d.id === r.documentID)!.relativePath, r.topicID!, r.title)}
          onContextMenu={(e) => rowMenu(e, r)} title={r.kind === "topic" ? "Doppelklick: umbenennen · Rechtsklick: weitere Optionen" : undefined}>
          {kids.length ? <span onClick={(e) => { e.stopPropagation(); toggle(key); }} style={{ width: 12, opacity: .6 }}>{closed ? "▸" : "▾"}</span> : <span style={{ width: 12 }} />}
          <span style={{ flex: 1 }}>{r.title}</span>
          {markerFor(r) && <span className="mk">{markerFor(r)}</span>}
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
                <hr />
                <button onClick={() => { setSortMenu(false); void newSection(); }}>Neuen Abschnitt anlegen …</button>
                <button disabled={!layout || (!layout.sectionOrder.length && !Object.keys(layout.docOrder).length)} onClick={() => { setSortMenu(false); L((l) => resetOrder(l)); }}>Reihenfolge zurücksetzen</button>
                {(hidden.documents.length > 0 || hidden.sections.length > 0) && <button onClick={() => { setSortMenu(false); showMenu({ clientX: window.innerWidth / 2 - 100, clientY: 120 }, [
                  ...hidden.sections.map((h) => ({ label: `Abschnitt „${h.title}“ wieder einblenden`, onClick: () => L((l) => restoreSection(l, h.id)) })),
                  ...hidden.documents.map((h) => ({ label: `„${h.title}“ wieder einblenden`, onClick: () => L((l) => restoreDocument(l, h.path)) })),
                ]); }}>Entfernte Dateien & Abschnitte ({hidden.documents.length + hidden.sections.length}) …</button>}
                <button onClick={() => { setSortMenu(false); L((l) => setSplitSemesters(l, layout?.splitSemesters === false)); }}>{layout?.splitSemesters === false ? "Nach Semester trennen (automatisch)" : "Nicht nach Semester trennen"}</button>
                {!isEmptyLayout(layout) && <button onClick={async () => { setSortMenu(false); if (await confirmDialog("Anordnung zurücksetzen?", "Verschiebungen, eigene Abschnitte, Umbenennungen und entfernte Dateien dieses Moduls werden zurückgesetzt. Die Dateien selbst bleiben unverändert.", "Zurücksetzen", true)) L(() => emptyLayout()); }}>Gesamte Anordnung zurücksetzen</button>}
                <hr />
                <button disabled={!doc} onClick={() => { setSortMenu(false); if (doc) void addSection(doc.relativePath, page); }}>Themen-Abschnitt auf Seite {page + 1} anlegen …</button>
                {hiddenCount > 0 && <button onClick={() => { setSortMenu(false); ann.change(path, (x) => ({ ...x, hiddenTopics: [] })); }}>Ausgeblendete Abschnitte zeigen ({hiddenCount})</button>}
                {renamedCount > 0 && <button onClick={async () => { setSortMenu(false); if (await confirmDialog("Eigene Titel zurücksetzen?", "Umbenennungen, ausgeblendete und selbst angelegte Abschnitte dieser Datei werden entfernt.", "Zurücksetzen", true)) ann.change(path, (x) => ({ ...x, topicTitles: {}, hiddenTopics: [], customTopics: [] })); }}>Eigene Titel dieser Datei zurücksetzen</button>}
                <hr /><button onClick={() => { setSortMenu(false); void api.analyze(moduleID, true); }}>Neu analysieren</button>
              </div>)}
          </span>
        </div>
        {phase && <div className="small muted" style={{ padding: "0 14px 6px" }}>{phase.state === "running" ? `Analysiere ${phase.completed ?? 0}/${phase.total ?? "?"} …` : "Warteschlange …"}</div>}
        <div className="scroll">
          {secs.map((s) => (
            <div key={s.id}>
              <div className={`sec-title${dropClass(`s:${s.id.toLowerCase()}`)}`} draggable onClick={() => toggle(s.id)} onContextMenu={(e) => sectionMenu(e, s.id)}
                title="Ziehen: Abschnitt verschieben · Datei hierher ziehen: in den Abschnitt · Rechtsklick: weitere Optionen"
                onDragStart={(e) => { dragRef.current = { kind: "sec", id: s.id.toLowerCase() }; e.dataTransfer.effectAllowed = "move"; e.dataTransfer.setData("text/plain", s.title); }}
                onDragOver={(e) => { if (dragRef.current) { e.preventDefault(); markFor(e, `s:${s.id.toLowerCase()}`, dragRef.current.kind === "doc"); } }}
                onDragLeave={() => setDropMark(null)} onDrop={(e) => dropOnSection(e, s.id)} onDragEnd={endDrag}>
                <span style={{ width: 12, opacity: .6 }}>{collapsed.has(s.id) ? "▸" : "▾"}</span>{numbered(s.title, s.number)}
              </div>
              {s.custom && !s.rows.length && <div className="muted small" style={{ padding: "2px 14px 6px 26px" }}>Leer – Dateien hierher ziehen.</div>}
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
        {doc && isPdf && (
          <ViewerToolbar tool={tool} setTool={setTool} color={color} setColor={setColor} zoom={zoom} setZoom={(z) => setZoom(clampZoom(z))} fit={fit} setFit={setFit}
            page={page} pageCount={pageCount || doc.pageCount} goto={(p) => { pendingJump.current = p; setJump({ page: p, token: Date.now() }); }}
            bookmarked={dAnn.bookmarks.some((b) => b.pageIndex === page)} onBookmark={() => toggleBookmark(page)}
            onHandnote={() => void addHandnotes(page)} canUndo={ann.canUndo} onUndo={() => ann.undo()} />
        )}
        <div style={{ flex: 1, minHeight: 0, display: "flex", position: "relative" }}>
          <div style={{ flex: 1, minWidth: 0 }}>
            {doc && isPdf && (
              <ViewerPdf moduleID={moduleID} rel={doc.relativePath} jump={jump} onPage={onPage} onPageCount={setPageCount}
                zoom={zoom} onZoom={(z) => setZoom(clampZoom(z))} fit={fit} tool={tool} color={color} annotations={dAnn}
                onAddMark={(m) => ann.change(doc.relativePath, (x) => ({ ...x, marks: [...x.marks, m] }))}
                onRemoveMark={(id) => ann.change(doc.relativePath, (x) => ({ ...x, marks: x.marks.filter((m) => m.id !== id), handnotes: x.handnotes.map((h) => (h.markID === id ? { ...h, markID: undefined } : h)) }))}
                onSaveComment={saveComment}
                onDeleteComment={(id) => ann.change(doc.relativePath, (x) => ({ ...x, comments: x.comments.filter((c) => c.id !== id) }))}
                onOpenHandnote={setHandID} onBookmarkClick={bookmarkMenu} onContext={pageMenu}
                onFiles={(paths, p) => void addHandnotes(p, undefined, paths)} newComment={newComment} />
            )}
            {doc && doc.fileType === "image" && <ViewerImage moduleID={moduleID} rel={doc.relativePath} />}
            {doc && (doc.fileType === "docx" || doc.fileType === "pptx") && <div className="empty"><div><div>Diese Datei wird extern geöffnet (Word/PowerPoint).</div><div className="muted small">Themen und Stichpunkte stehen trotzdem links und rechts zur Verfügung.</div><button className="btn primary" onClick={() => void api.openFile(moduleID, doc.relativePath)}>Datei öffnen</button></div></div>}
          </div>
          {showCard && doc && (<><div className="divider" onPointerDown={dragDivider("card")} /><div style={{ width: `${cardFrac * 100}%`, minWidth: 260, padding: "10px 10px 10px 0" }}><KeyPointCard moduleID={moduleID} doc={doc} topic={topic} onJump={(p) => goto(doc.id, p, topicID)} /></div></>)}
          {doc && handID && dAnn.handnotes.length > 0 && (
            <HandnotePanel moduleID={moduleID} doc={dAnn} activeID={handID} setActive={setHandID} onClose={() => setHandID(null)} currentPage={page}
              onRename={handnoteActions.rename} onRelink={handnoteActions.relink} onDelete={handnoteActions.remove} />
          )}
        </div>
      </div>
    </div>
  );
}

function ViewerPdf({ moduleID, rel, ...rest }: { moduleID: string; rel: string } & Omit<React.ComponentProps<typeof PdfViewer>, "url" | "keyboard">) {
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => { let c = false; setUrl(null); api.fileURL(moduleID, rel).then((u) => !c && setUrl(u)); return () => { c = true; }; }, [moduleID, rel]);
  return url ? <PdfViewer url={url} keyboard {...rest} /> : null;
}
function ViewerImage({ moduleID, rel }: { moduleID: string; rel: string }) {
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => { let c = false; api.fileURL(moduleID, rel).then((u) => !c && setUrl(u)); return () => { c = true; }; }, [moduleID, rel]);
  return <div className="pdf-scroll" style={{ height: "100%" }}>{url && <img src={url} style={{ maxWidth: "100%", display: "block", margin: "0 auto" }} />}</div>;
}
