import { useMemo, useState } from "react";
import { deckPath, deleteNote, forgetCard, moveNote, plainFront, search, setFlag, setSuspended, type Card } from "../../../core/cards";
import { confirmDialog } from "../../ui";
import { CardDialog } from "./Dialogs";
import { tzMin, useFlash } from "./useFlash";

const PHASE: Record<Card["phase"], string> = { new: "neu", learning: "lernen", review: "fällig", relearning: "neu lernen" };
const dueText = (c: Card, now: number) => c.phase === "new" ? "–" : c.due <= now ? "jetzt" : c.phase === "review" ? new Date(c.due).toLocaleDateString("de-DE") : new Date(c.due).toLocaleTimeString("de-DE", { hour: "2-digit", minute: "2-digit" });

export function Browser({ initialDeck }: { initialDeck?: string }) {
  const { store, update } = useFlash();
  const [q, setQ] = useState(""); const [deck, setDeck] = useState(initialDeck ?? ""); const [sel, setSel] = useState<string | null>(null); const [edit, setEdit] = useState<Card | null>(null); const [add, setAdd] = useState(false);
  const now = Date.now();
  const rows = useMemo(() => search(store, q, now, tzMin(), deck || undefined).sort((a, b) => a.createdAt - b.createdAt || a.ord - b.ord).slice(0, 500), [store, q, deck]); // eslint-disable-line
  const card = store.cards.find((c) => c.id === sel);
  const sets = store.decks.filter((d) => d.kind === "set");
  return (
    <div className="cards-browser">
      <div className="cards-bar">
        <input className="grow" placeholder='Suchen … (z. B. Hall tag:sensorik is:due -is:suspended)' value={q} onChange={(e) => setQ(e.target.value)} />
        <select value={deck} onChange={(e) => setDeck(e.target.value)}><option value="">Alle Stapel</option>{store.decks.map((d) => <option key={d.id} value={d.id}>{deckPath(store, d.id)}</option>)}</select>
        <button className="btn primary" onClick={() => setAdd(true)}>＋ Karte</button>
      </div>
      <div className="cards-split">
        <div className="cards-table glass-card">
          {!rows.length && <div className="muted" style={{ padding: 16 }}>Keine Karten gefunden.</div>}
          {rows.map((c) => (
            <div key={c.id} className={`cards-row ${sel === c.id ? "sel" : ""} ${c.suspended ? "susp" : ""}`} onClick={() => setSel(c.id)} onDoubleClick={() => setEdit(c)}>
              <div className="t">{c.flag && "⚑ "}{c.type === "cloze" ? "[…] " : ""}{plainFront(c).slice(0, 90)}</div>
              <div className="m muted small">{deckPath(store, c.deckID)} · {c.suspended ? "pausiert" : PHASE[c.phase]} · {dueText(c, now)}</div>
            </div>))}
          {rows.length === 500 && <div className="muted small" style={{ padding: 10 }}>Nur die ersten 500 Treffer – Suche verfeinern.</div>}
        </div>
        <div className="cards-detail glass-card">
          {!card ? <div className="muted">Karte wählen. Doppelklick bearbeitet.</div> : (
            <>
              <div className="muted small">{deckPath(store, card.deckID)} · {card.type === "cloze" ? "Lückentext" : card.type === "reversed" ? "beidseitig" : "einfach"} · {card.origin === "generated" ? "aus Unterlagen" : card.origin === "ai" ? "KI-Import" : card.origin === "imported" ? "Import" : "manuell"}</div>
              <div className="cards-face small-face">{card.front}</div>
              {card.type !== "cloze" && <><hr /><div className="cards-face small-face">{card.back}</div></>}
              {card.extra && <div className="muted small" style={{ whiteSpace: "pre-line" }}>{card.extra}</div>}
              {!!card.tags.length && <div className="tags">{card.tags.map((t) => <span key={t} className="tag" onClick={() => setQ(`tag:${t}`)}>{t}</span>)}</div>}
              <div className="muted small">Wiederholungen {card.reps} · Fehlversuche {card.lapses} · Intervall {card.interval} T · Leichtigkeit {Math.round(card.ease * 100)} %</div>
              <div className="cards-btns">
                <button className="btn small" onClick={() => setEdit(card)}>Bearbeiten</button>
                <button className="btn small" onClick={() => update((s) => setSuspended(s, card.noteID, !card.suspended))}>{card.suspended ? "Fortsetzen" : "Pausieren"}</button>
                <button className="btn small" onClick={() => update((s) => setFlag(s, card.noteID, !card.flag))}>{card.flag ? "Markierung weg" : "Markieren"}</button>
                <button className="btn small" onClick={() => update((s) => forgetCard(s, card.id))}>Zurücksetzen</button>
                <select value={card.deckID} onChange={(e) => update((s) => moveNote(s, card.noteID, e.target.value))}>{sets.map((d) => <option key={d.id} value={d.id}>{deckPath(store, d.id)}</option>)}</select>
                <button className="btn small danger" onClick={async () => { if (await confirmDialog("Karte löschen?", "Die Karte und ihr Lernstand werden entfernt.", "Löschen", true)) { update((s) => deleteNote(s, card.noteID)); setSel(null); } }}>Löschen</button>
              </div>
            </>)}
        </div>
      </div>
      {edit && <CardDialog card={edit} onClose={() => setEdit(null)} />}
      {add && <CardDialog deckID={deck || undefined} onClose={() => setAdd(false)} />}
    </div>
  );
}
