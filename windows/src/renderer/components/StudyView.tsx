import { useEffect, useMemo, useRef, useState } from "react";
import type { StudyGuide } from "../../core/studyguide";
import { renameProgressPaths, taskKey, topicKey, topicProgress } from "../../core/studyguide";
import { counts as cardCounts, createDeck, suggestionsFromGuide, syncModuleDeck } from "../../core/cards";
import { FlashProvider, tzMin, useFlash } from "./cards/useFlash";
import { flattenTopic, numbered } from "../../core/outline";
import { nextStatus } from "../../core/srs";
import type { StudyProgress, TopicStatus } from "../../core/types";
import { api, onEvent } from "../lib/bridge";
import { useApp } from "../store";
import { Markdown } from "./ModuleChat";

const PAGES = [["overview", "Überblick"], ["contents", "Inhaltsverzeichnis"], ["chapters", "Kapitel"], ["formulas", "Formelsammlung"], ["terms", "Begriffe"], ["focus", "Schwerpunkte"], ["practice", "Übungen & Klausuren"], ["cards", "Lernkarten"]] as const;
type PageID = (typeof PAGES)[number][0];
const STATUS_ICON: Record<TopicStatus, string> = { new: "○", review: "↻", understood: "●" };

export function StudyView({ moduleID }: { moduleID: string }) {
  const app = useApp();
  const [guide, setGuide] = useState<StudyGuide | null>(null);
  const [progress, setProgress] = useState<StudyProgress | null>(null);
  const [page, setPage] = useState<PageID>("overview");
  const saveTimer = useRef<NodeJS.Timeout | null>(null);
  const ver = app.indexVersion[moduleID];
  const showAI = app.settings.showAIContent !== false;
  useEffect(() => { void api.getStudyGuide(moduleID).then(setGuide); }, [moduleID, ver, showAI]);
  useEffect(() => { void api.getProgress(moduleID).then(setProgress); }, [moduleID]);
  const update = (fn: (p: StudyProgress) => StudyProgress) => setProgress((p) => {
    if (!p) return p;
    const n = fn(p);
    if (saveTimer.current) clearTimeout(saveTimer.current);
    saveTimer.current = setTimeout(() => void api.saveProgress(n), 500);
    return n;
  });
  // Dateien umbenannt/verschoben: Schlüssel nachziehen, sonst schriebe das nächste Speichern die alten Pfade zurück.
  useEffect(() => onEvent((e) => { if (e.type === "renamed" && e.moduleID === moduleID) update((p) => renameProgressPaths(p, e.renames)); }), [moduleID]);
  if (!guide || !progress) return <div className="empty"><div className="muted">Lernzettel wird erstellt …</div></div>;
  if (!guide.chapters.length) return <div className="empty"><div><div style={{ fontWeight: 600 }}>Noch keine Inhalte</div><div className="muted">Sobald das Modul analysiert ist, entsteht hier der Lernzettel.</div></div></div>;
  const tp = topicProgress(guide, progress);
  const pct = tp.total ? Math.round((tp.understood / tp.total) * 100) : 0;
  return (
    <div className="study">
      <div className="nav glass-card">
        {PAGES.map(([id, label]) => <button key={id} className={page === id ? "active" : ""} onClick={() => setPage(id)}>{label}</button>)}
        <div style={{ marginTop: "auto", padding: 8 }}>
          <div className="small muted">Fortschritt: {tp.understood} von {tp.total} Themen verstanden</div>
          <div className="progress" style={{ margin: "6px 0" }}><div style={{ width: `${pct}%` }} /></div>
          <button className="btn small" style={{ width: "100%", marginBottom: 6 }} onClick={() => void api.exportGuide(moduleID, "guide").then((ok) => ok && app.toast("Lernzettel gespeichert"))}>Lernzettel exportieren</button>
          <button className="btn small" style={{ width: "100%" }} onClick={() => void api.exportGuide(moduleID, "collection").then((ok) => ok && app.toast("Sammlung gespeichert"))}>Formeln & Inhalte</button>
          <button className="btn small" style={{ width: "100%", marginTop: 6 }} title="Legt „Formelsammlung <Modul>.md“ direkt im Modulordner ab" onClick={() => void api.saveGuideToModule(moduleID, "collection").then((n) => n && app.toast(`Im Modulordner abgelegt: ${n}`))}>Formelsammlung im Modulordner ablegen</button>
        </div>
      </div>
      <div className="page glass-card">
        {page === "overview" && <>
          <h2>{guide.moduleName}</h2>
          {guide.summary ? <>
            <Markdown text={guide.summary.intro} />
            {!!guide.summary.scope && <p className="small muted">{guide.summary.scope}</p>}
            {!!guide.summary.topics.length && <div className="chips">{guide.summary.topics.map((t) => <span className="chip" key={t}>{t}</span>)}</div>}
            {!!guide.summary.sections.length && <><h3>Zusammenfassung</h3>{guide.summary.sections.map((s, i) => <details key={i}><summary><b>{s.title}</b></summary><Markdown text={s.body} /></details>)}</>}
          </> : <p>{guide.overview}</p>}
          {!!guide.hints.length && <><h3>Klausurhinweise</h3>{guide.hints.map((h) => <div className="kp" key={h.point.id}><span>•</span><span>{h.point.text} <span className="muted small">({h.document.title}, S. {h.point.pageIndex + 1})</span></span></div>)}</>}
          {!!guide.focus.length && <><h3>Top-Schwerpunkte</h3><div className="chips">{guide.focus.slice(0, 8).map((f) => <span className="chip" key={f.key}>{f.term}</span>)}</div></>}
        </>}
        {page === "contents" && <>
          <h2>Inhaltsverzeichnis</h2>
          {guide.chapters.map((c) => <div key={c.id} style={{ marginBottom: 12 }}><b>{numbered(c.title, c.number)}</b>{c.documents.map((d) => <div key={d.ref.id} style={{ paddingLeft: 14 }}>{d.ref.title}{d.topics.flatMap(flattenTopic).map((t) => <div key={t.id} className="small muted" style={{ paddingLeft: 14 + t.level * 12 }}>{t.title} · S. {t.pageIndex + 1}</div>)}</div>)}</div>)}
        </>}
        {page === "chapters" && guide.chapters.map((c) => (
          <div key={c.id}><h2>{numbered(c.title, c.number)}</h2>
            {c.documents.map((d) => (
              <div key={d.ref.id} style={{ marginBottom: 18 }}>
                <h3>{d.ref.title} <span className="small muted">· {d.pageCount} Seiten</span></h3>
                {d.overview && <p>{d.overview}</p>}
                {d.topics.map((t) => { const key = topicKey(d.ref.relativePath, t.title), st = progress.topics[key] ?? "new";
                  return <div key={t.id} className="row-item" onClick={() => update((p) => ({ ...p, topics: { ...p.topics, [key]: nextStatus(st) } }))} title="Klicken: Status wechseln (offen → verstanden → wiederholen)"><span style={{ width: 16 }}>{STATUS_ICON[st]}</span><span>{t.title}</span><span className="page">S. {t.pageIndex + 1}</span></div>; })}
                {!!d.importantPoints.length && <><div className="sectionhead small muted">Wichtige Punkte</div>{d.importantPoints.map((p) => <div className="kp" key={p.id}><span>•</span><span>{p.text}</span><span className="jump small muted">S. {p.pageIndex + 1}</span></div>)}</>}
              </div>))}
          </div>))}
        {page === "formulas" && <><h2>Formelsammlung</h2>{!guide.formulas.length && <p className="muted">Keine Formeln erkannt.</p>}{guide.formulas.map((f) => <div key={f.formula.id} style={{ margin: "10px 0" }}>{f.formula.label && <b>{f.formula.label}: </b>}<span className="formula">{f.formula.expression}</span>{!!f.formula.symbols.length && <div className="small muted">{f.formula.symbols.join(" · ")}</div>}<div className="small muted">{f.chapterTitle} · {f.document.title} · S. {f.formula.pageIndex + 1}</div></div>)}</>}
        {page === "terms" && <><h2>Begriffe</h2>{!guide.glossary.length && <p className="muted">Keine Definitionen erkannt.</p>}{guide.glossary.map((g) => <div key={g.definition.id} className="def"><b>{g.definition.term}</b> – {g.definition.explanation}<div className="small muted">{g.document.title} · S. {g.definition.pageIndex + 1}{g.alsoIn ? ` · auch in ${g.alsoIn} weiteren` : ""}</div></div>)}</>}
        {page === "focus" && <><h2>Klausur-Schwerpunkte</h2>{guide.summary?.sections.filter((x) => /klausurschwerpunkte/i.test(x.title)).map((x) => <Markdown key={x.title} text={x.body} />)}<p className="muted small">Begriffe, die in Vorlesung (×1), Übung (×2) und Altklausur (×3) häufig vorkommen.</p>{guide.focus.map((f) => <div key={f.key} className="row-item"><b>{f.term}</b><span className="muted small">Vorlesung {f.lectureCount} · Übung {f.practiceCount} · Klausur {f.examCount}{f.hinted ? " · Hinweis" : ""}</span></div>)}{!guide.focus.length && <p className="muted">Noch keine Schwerpunkte.</p>}</>}
        {page === "practice" && <><h2>Übungen & Klausuren</h2>{!guide.practice.length && <p className="muted">Keine Übungen oder Altklausuren gefunden.</p>}
          {guide.practice.map((s) => <div key={s.document.id} style={{ marginBottom: 14 }}><h3>{s.document.title}</h3>{s.relatedChapter && <div className="small muted">Passt zu: {s.relatedChapter}</div>}
            {s.tasks.map((t) => { const key = taskKey(s.document.relativePath, t.number), done = progress.doneTasks.includes(key);
              return <label key={t.id} className="row-item"><input type="checkbox" checked={done} onChange={() => update((p) => ({ ...p, doneTasks: done ? p.doneTasks.filter((k) => k !== key) : [...p.doneTasks, key] }))} /><span>Aufgabe {t.number}{t.title ? `: ${t.title}` : ""}{t.points ? ` (${t.points} P.)` : ""}</span><span className="page">S. {t.pageIndex + 1}{t.parts.length ? ` · ${t.parts.join(", ")}` : ""}</span></label>; })}</div>)}</>}
        {page === "cards" && <Cards guide={guide} moduleID={moduleID} />}
      </div>
    </div>
  );
}

function Cards({ guide, moduleID }: { guide: StudyGuide; moduleID: string }) {
  return <FlashProvider><ModuleCards guide={guide} moduleID={moduleID} /></FlashProvider>;
}

/** Karten-Seite des Lernzettels: Vorschläge (nach Qualitätsfilter) in den Modul-Stapel übernehmen; gelernt wird im Lernkarten-Bereich wie in Anki. */
function ModuleCards({ guide, moduleID }: { guide: StudyGuide; moduleID: string }) {
  const app = useApp(); const { store, update } = useFlash();
  const [msg, setMsg] = useState("");
  const suggestions = useMemo(() => suggestionsFromGuide(guide, moduleID), [guide, moduleID]);
  const deck = store.decks.find((d) => d.moduleID === moduleID);
  const counts = deck ? cardCounts(store, deck.id, Date.now(), tzMin()) : null;
  const adopt = () => {
    const node = app.node(moduleID); const parent = node?.parentID ? app.node(node.parentID) : undefined; let res = { added: 0, removed: 0 };
    update((s) => {
      let st = s; let parentID: string | null = null;
      if (parent && (parent.kind === "semester" || parent.kind === "folder")) {
        let grp = st.decks.find((d) => d.kind === "group" && d.title === parent.title && !d.parentID);
        if (!grp) { const r = createDeck(st, { title: parent.title, kind: "group" }, Date.now()); st = r.store; grp = r.deck; }
        parentID = grp.id;
      }
      const r = syncModuleDeck(st, moduleID, node?.title ?? guide.moduleName, parentID, suggestions, Date.now()); res = r; return r.store;
    });
    setMsg(`${res.added} Karten ergänzt${res.removed ? `, ${res.removed} veraltete entfernt` : ""}.`);
  };
  const open = async () => { await api.setFlashcardsEnabled(true); const st = await api.getState(); const n = Object.values(st.graph.nodes).find((x) => x.kind === "flashcards"); if (n) app.open(n.id); };
  return <>
    <h2>Lernkarten</h2>
    <p className="muted">{suggestions.length} Kartenvorschläge aus deinen Unterlagen: Begriffe mit vollständiger Erklärung und benannte Formeln. Unsinnige Funde wie „Abb. 1“ werden aussortiert. Gelernt wird im Bereich „Lernkarten“ wie in Anki (Nochmal, Schwer, Gut, Leicht).</p>
    {deck && counts && <p><b>Stapel „{deck.title}“:</b> {counts.total} Karten · {counts.new} neu · {counts.learning} lernen · {counts.review} fällig</p>}
    <div style={{ display: "flex", gap: 8 }}><button className="btn primary" disabled={!suggestions.length} onClick={adopt}>{deck ? "Stapel aktualisieren" : "In Lernkarten übernehmen"}</button>{deck && <button className="btn" onClick={() => void open()}>Lernkarten öffnen</button>}</div>
    {msg && <p className="muted small">{msg}</p>}
    {!suggestions.length ? <p className="muted">Keine Vorschläge – es wurden keine Begriffe mit Erklärung oder benannten Formeln erkannt. Eigene Karten legst du im Bereich „Lernkarten“ an.</p>
      : <div className="glass-card" style={{ padding: 14 }}><div className="muted small">Vorschau</div>{suggestions.slice(0, 8).map((x) => <div key={x.genKey} style={{ padding: "5px 0" }}><b>{x.front}</b><div className="muted small" style={{ whiteSpace: "pre-line" }}>{x.back.slice(0, 160)}</div></div>)}</div>}
  </>;
}
