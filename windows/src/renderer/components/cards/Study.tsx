import { useCallback, useEffect, useMemo, useState } from "react";
import { buryNote, counts, deckByID, deckPath, nextCard, previewLabels, renderCard, review, setFlag, setSuspended, undoReview, type Card, type Rating, type Seg, type UndoSnapshot } from "../../../core/cards";
import { useApp } from "../../store";
import { CardDialog } from "./Dialogs";
import { tzMin, useFlash } from "./useFlash";

export const SegView = ({ segs }: { segs: Seg[] }) => <>{segs.map((s, i) => <span key={i} className={s.kind === "hidden" ? "cloze-hidden" : s.kind === "revealed" ? "cloze-shown" : undefined}>{s.text}</span>)}</>;

export function Study({ deckID, onExit }: { deckID: string; onExit: () => void }) {
  const app = useApp(); const { store, update } = useFlash();
  const [revealed, setRevealed] = useState(false); const [undo, setUndo] = useState<UndoSnapshot[]>([]); const [edit, setEdit] = useState<Card | null>(null);
  const [now, setNow] = useState(Date.now()); const [done, setDone] = useState(0);
  useEffect(() => { const t = setInterval(() => setNow(Date.now()), 15_000); return () => clearInterval(t); }, []);
  const deck = deckByID(store, deckID); const tz = tzMin();
  const card = useMemo(() => nextCard(store, deckID, now, tz), [store, deckID, now, tz]);
  const c = useMemo(() => counts(store, deckID, now, tz), [store, deckID, now, tz]);
  const cfg = card ? deckByID(store, card.deckID)!.config : null;
  const labels = card && cfg ? previewLabels(card, now, cfg, tz) : null;

  const rate = useCallback((r: Rating) => {
    if (!card) return; const t = Date.now(); let snap: UndoSnapshot | null = null;
    update((s) => { const x = review(s, card.id, r, t, tz); if (!x) return s; snap = x.undo; return x.store; });
    if (snap) setUndo((u) => [...u.slice(-49), snap!]); setRevealed(false); setNow(t); setDone((d) => d + 1);
  }, [card, update, tz]);
  const undoLast = useCallback(() => { const u = undo[undo.length - 1]; if (!u) return; update((s) => undoReview(s, u)); setUndo((x) => x.slice(0, -1)); setRevealed(false); setDone((d) => Math.max(0, d - 1)); }, [undo, update]);

  useEffect(() => {
    const h = (e: KeyboardEvent) => {
      if (edit || (e.target as HTMLElement)?.tagName === "TEXTAREA" || (e.target as HTMLElement)?.tagName === "INPUT") return;
      if (e.key === "Escape") onExit();
      else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "z") { e.preventDefault(); undoLast(); }
      else if (!card) return;
      else if (e.key === " " || e.key === "Enter") { e.preventDefault(); if (!revealed) setRevealed(true); else rate(3); }
      else if (revealed && ["1", "2", "3", "4"].includes(e.key)) rate(Number(e.key) as Rating);
      else if (e.key.toLowerCase() === "e") setEdit(card);
      else if (e.key === "!") { update((s) => setSuspended(s, card.noteID, true)); setRevealed(false); }
      else if (e.key === "-") { update((s) => buryNote(s, card.noteID, Date.now(), tz)); setRevealed(false); }
      else if (e.key.toLowerCase() === "f") update((s) => setFlag(s, card.noteID, !card.flag));
    };
    window.addEventListener("keydown", h); return () => window.removeEventListener("keydown", h);
  }, [card, revealed, rate, undoLast, edit, onExit, update, tz]);

  const r = card ? renderCard(card) : null;
  const srcNode = card?.source?.moduleID ? app.nodes[card.source.moduleID] : undefined;
  return (
    <div className="cards-study">
      <div className="cards-study-top">
        <button className="btn small" onClick={onExit}>‹ Zurück</button>
        <div className="grow"><b>{deck ? deckPath(store, deckID) : ""}</b></div>
        <div className="counts"><span className="c-new" title="Neu">{c.new}</span><span className="c-learn" title="Lernen">{c.learning}</span><span className="c-rev" title="Wiederholen">{c.review}</span></div>
        <button className="btn small" disabled={!undo.length} onClick={undoLast} title="Rückgängig (Strg+Z)">↶ Rückgängig</button>
      </div>
      {!card || !r ? (
        <div className="cards-done glass-card"><h2>Fertig für heute 🎉</h2><p className="muted">{done ? `${done} Karten bearbeitet. ` : ""}Es sind gerade keine weiteren Karten fällig.</p><button className="btn primary" onClick={onExit}>Zur Übersicht</button></div>
      ) : (
        <>
          <div className="cards-card glass-card" onClick={() => !revealed && setRevealed(true)}>
            {card.flag && <span className="flag">⚑</span>}
            <div className="cards-face"><SegView segs={r.question} /></div>
            {revealed && <><hr /><div className="cards-face ans"><SegView segs={r.answer} /></div>{r.extra && <div className="muted small" style={{ whiteSpace: "pre-line", marginTop: 10 }}>{r.extra}</div>}</>}
            {revealed && card.source?.title && <div className="muted small" style={{ marginTop: 14 }}>{card.source.title}{card.source.pageIndex !== undefined ? ` · S. ${card.source.pageIndex + 1}` : ""}{srcNode && <> · <a href="#" onClick={(e) => { e.preventDefault(); app.open(srcNode.id); }}>zum Modul</a></>}</div>}
          </div>
          <div className="cards-actions">
            {!revealed ? <button className="btn primary big" onClick={() => setRevealed(true)}>Antwort zeigen <span className="kbd">Leertaste</span></button> : (
              <div className="rate">
                {(["Nochmal", "Schwer", "Gut", "Leicht"] as const).map((l, i) => (
                  <button key={l} className={`btn big r${i + 1}`} onClick={() => rate((i + 1) as Rating)}><span className="iv">{labels?.[i]}</span>{l}<span className="kbd">{i + 1}</span></button>
                ))}
              </div>)}
            <div className="cards-tools muted small">
              <button className="link" onClick={() => setEdit(card)}>Bearbeiten (E)</button>·
              <button className="link" onClick={() => { update((s) => buryNote(s, card.noteID, Date.now(), tz)); setRevealed(false); }}>Heute ausblenden (−)</button>·
              <button className="link" onClick={() => { update((s) => setSuspended(s, card.noteID, true)); setRevealed(false); }}>Pausieren (!)</button>·
              <button className="link" onClick={() => update((s) => setFlag(s, card.noteID, !card.flag))}>Markieren (F)</button>
            </div>
          </div>
        </>
      )}
      {edit && <CardDialog card={edit} onClose={() => setEdit(null)} />}
    </div>
  );
}
