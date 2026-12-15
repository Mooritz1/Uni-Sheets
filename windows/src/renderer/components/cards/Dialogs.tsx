import { useMemo, useRef, useState } from "react";
import { addAICards, ensureModuleDeck } from "../../../core/localai/cards";
import { AI_FORMAT, addNote, buildAIPrompt, createDeck, deckAndDescendants, deckPath, importCards, parseAIResponse, parseDelimitedText, parseTags, suggestionsFromGuide, syncModuleDeck, updateDeck, updateNote, type Card, type CardType, type Deck, type FlashStore } from "../../../core/cards";
import { api } from "../../lib/bridge";
import { useApp } from "../../store";
import { Modal } from "./Modal";
import { useFlash } from "./useFlash";

const setDecks = (s: FlashStore) => s.decks.filter((d) => d.kind === "set");
const groupDecks = (s: FlashStore) => s.decks.filter((d) => d.kind === "group");
const optionLabel = (s: FlashStore, d: Deck) => deckPath(s, d.id);

// ---------- Stapel / Gruppe anlegen oder bearbeiten ----------
export function DeckDialog({ deck, kind, parentID, onClose }: { deck?: Deck; kind?: "set" | "group"; parentID?: string | null; onClose: () => void }) {
  const { store, update } = useFlash();
  const k = deck?.kind ?? kind ?? "set";
  const [title, setTitle] = useState(deck?.title ?? "");
  const [parent, setParent] = useState<string>(deck?.parentID ?? parentID ?? "");
  const cfg = deck?.config;
  const [np, setNp] = useState(String(cfg?.newPerDay ?? 20)); const [rp, setRp] = useState(String(cfg?.reviewsPerDay ?? 200));
  const [steps, setSteps] = useState((cfg?.learningSteps ?? [1, 10]).join(" ")); const [relearn, setRelearn] = useState((cfg?.relearnSteps ?? [10]).join(" "));
  const [notify, setNotify] = useState(cfg?.notify.enabled ?? false);
  const [time, setTime] = useState(`${String(cfg?.notify.hour ?? 18).padStart(2, "0")}:${String(cfg?.notify.minute ?? 0).padStart(2, "0")}`);
  const nums = (t: string, d: number[]) => { const v = t.split(/[\s,;]+/).map(Number).filter((x) => x > 0); return v.length ? v : d; };
  const save = () => {
    const [h, m] = time.split(":").map(Number);
    const config = { ...(cfg ?? { newPerDay: 20, reviewsPerDay: 200, learningSteps: [1, 10], relearnSteps: [10], graduatingDays: 1, easyDays: 4, startEase: 2.5, leechThreshold: 8, notify: { enabled: false, hour: 18, minute: 0 } }),
      newPerDay: Math.max(0, Number(np) || 0), reviewsPerDay: Math.max(0, Number(rp) || 0), learningSteps: nums(steps, [1, 10]), relearnSteps: nums(relearn, [10]), notify: { enabled: notify, hour: h || 0, minute: m || 0 } };
    if (deck) update((s) => { let n = updateDeck(s, deck.id, { title, config }); if ((deck.parentID ?? "") !== parent) n = { ...n, decks: n.decks.map((d) => (d.id === deck.id ? { ...d, parentID: parent || null } : d)) }; return n; });
    else update((s) => { const r = createDeck(s, { title, kind: k, parentID: parent || null }, Date.now()); return updateDeck(r.store, r.deck.id, { config }); });
    onClose();
  };
  const blocked = deck ? new Set(deckAndDescendants(store, deck.id).map((d) => d.id)) : new Set<string>();
  return (
    <Modal title={deck ? (k === "group" ? "Gruppe bearbeiten" : "Stapel bearbeiten") : k === "group" ? "Neue Gruppe" : "Neuer Stapel"} onClose={onClose}>
      <label className="field">Titel<input autoFocus value={title} onChange={(e) => setTitle(e.target.value)} placeholder={k === "group" ? "z. B. 5. Semester" : "z. B. Sensorik – Begriffe"} onKeyDown={(e) => { if (e.key === "Enter" && title.trim()) save(); }} /></label>
      <label className="field">In Gruppe<select value={parent} onChange={(e) => setParent(e.target.value)}><option value="">(oberste Ebene)</option>{groupDecks(store).filter((g) => !blocked.has(g.id)).map((g) => <option key={g.id} value={g.id}>{optionLabel(store, g)}</option>)}</select></label>
      {k === "set" && <div className="cards-grid2">
        <label className="field">Neue Karten pro Tag<input type="number" min={0} value={np} onChange={(e) => setNp(e.target.value)} /></label>
        <label className="field">Wiederholungen pro Tag<input type="number" min={0} value={rp} onChange={(e) => setRp(e.target.value)} /></label>
        <label className="field">Lernschritte (Minuten)<input value={steps} onChange={(e) => setSteps(e.target.value)} /></label>
        <label className="field">Wiederlernschritte (Minuten)<input value={relearn} onChange={(e) => setRelearn(e.target.value)} /></label>
      </div>}
      <div className="cards-grid2">
        <label className="check"><input type="checkbox" checked={notify} onChange={(e) => setNotify(e.target.checked)} /> Täglich erinnern</label>
        <label className="field">Uhrzeit<input type="time" value={time} disabled={!notify} onChange={(e) => setTime(e.target.value)} /></label>
      </div>
      <div className="muted small">Erinnerungen erscheinen nur, wenn Karten fällig sind und Uni-Sheets läuft. {k === "group" ? "Eine Gruppe erinnert für alle Stapel darin gemeinsam." : ""}</div>
      <div className="row"><button className="btn" onClick={onClose}>Abbrechen</button><button className="btn primary" disabled={!title.trim()} onClick={save}>Speichern</button></div>
    </Modal>
  );
}

// ---------- Karte hinzufügen / bearbeiten ----------
export function CardDialog({ card, deckID, prefill, onClose }: { card?: Card; deckID?: string; prefill?: { front?: string; back?: string; source?: Card["source"] }; onClose: () => void }) {
  const { store, update } = useFlash();
  const sets = setDecks(store);
  const [deck, setDeck] = useState(card?.deckID ?? deckID ?? sets[0]?.id ?? "");
  const [type, setType] = useState<CardType>(card?.type ?? "basic");
  const [front, setFront] = useState(card?.front ?? prefill?.front ?? ""); const [back, setBack] = useState(card?.back ?? prefill?.back ?? ""); const [extra, setExtra] = useState(card?.extra ?? "");
  const [tags, setTags] = useState((card?.tags ?? []).join(" "));
  const [again, setAgain] = useState(false);
  const cloze = type === "cloze";
  const wrapCloze = () => { const ta = document.getElementById("card-front") as HTMLTextAreaElement | null; if (!ta) return; const a = ta.selectionStart, b = ta.selectionEnd; const n = (front.match(/\{\{c(\d+)::/g)?.length ?? 0) + 1; const sel = front.slice(a, b) || "Antwort"; setFront(front.slice(0, a) + `{{c${n}::${sel}}}` + front.slice(b)); };
  const valid = deck && front.trim() && (cloze || back.trim());
  const save = () => {
    if (card) update((s) => updateNote(s, card.noteID, { type, front, back: cloze ? "" : back, extra, tags: parseTags(tags) }, Date.now()));
    else update((s) => addNote(s, { deckID: deck, type, front, back: cloze ? "" : back, extra, tags: parseTags(tags), source: prefill?.source }, Date.now()).store);
    if (again && !card) { setFront(""); setBack(""); setExtra(""); setTimeout(() => document.getElementById("card-front")?.focus(), 0); } else onClose();
  };
  return (
    <Modal title={card ? "Karte bearbeiten" : "Karte hinzufügen"} onClose={onClose} wide>
      {!sets.length && <div className="muted">Lege zuerst einen Stapel an.</div>}
      <div className="cards-grid2">
        <label className="field">Stapel<select value={deck} disabled={!!card} onChange={(e) => setDeck(e.target.value)}>{sets.map((d) => <option key={d.id} value={d.id}>{optionLabel(store, d)}</option>)}</select></label>
        <label className="field">Kartentyp<select value={type} onChange={(e) => setType(e.target.value as CardType)}><option value="basic">Einfach (Vorder-/Rückseite)</option><option value="reversed">Einfach + umgekehrt</option><option value="cloze">Lückentext</option></select></label>
      </div>
      <label className="field">{cloze ? "Text mit Lücken" : "Vorderseite"}<textarea id="card-front" autoFocus rows={cloze ? 4 : 3} value={front} onChange={(e) => setFront(e.target.value)} placeholder={cloze ? "Die {{c1::Lorentzkraft}} wirkt senkrecht zur Bewegung." : "Frage oder Begriff"} /></label>
      {cloze ? <div><button className="btn small" onClick={wrapCloze}>Auswahl als Lücke [{"{{c…}}"}]</button> <span className="muted small">Markiere Text und klicke – oder tippe {"{{c1::Antwort}}"}.</span></div>
        : <label className="field">Rückseite<textarea rows={3} value={back} onChange={(e) => setBack(e.target.value)} placeholder="Antwort" /></label>}
      <label className="field">Zusatz (optional, wird nach dem Aufdecken gezeigt)<input value={extra} onChange={(e) => setExtra(e.target.value)} /></label>
      <label className="field">Tags (mit Leerzeichen getrennt)<input value={tags} onChange={(e) => setTags(e.target.value)} /></label>
      <div className="row" style={{ justifyContent: "space-between", alignItems: "center" }}>
        {!card ? <label className="check"><input type="checkbox" checked={again} onChange={(e) => setAgain(e.target.checked)} /> Danach weitere Karte</label> : <span />}
        <span style={{ display: "flex", gap: 8 }}><button className="btn" onClick={onClose}>Abbrechen</button><button className="btn primary" disabled={!valid} onClick={save}>{card ? "Speichern" : "Hinzufügen"}</button></span>
      </div>
    </Modal>
  );
}

// ---------- Datei importieren (Anki-Text, CSV) ----------
export function ImportDialog({ onClose, toast }: { onClose: () => void; toast: (t: string) => void }) {
  const { store, update } = useFlash();
  const sets = setDecks(store);
  const [deck, setDeck] = useState(sets[0]?.id ?? "new");
  const [name, setName] = useState("Import"); const [file, setFile] = useState<string>("");
  const [cards, setCards] = useState<ReturnType<typeof parseDelimitedText> | null>(null);
  const pick = async () => { const f = await api.readTextFile("Karten importieren (Anki-Textexport, CSV)"); if (!f) return; setFile(f.name); const c = parseDelimitedText(f.text); setCards(c); setName(f.name.replace(/\.[^.]+$/, "")); };
  const [note, setNote] = useState("");
  const pickApkg = async () => { const r = await api.readAnkiPackage(); if (!r) return; setFile(r.name); setCards(r.cards); setName(r.name.replace(/\.[^.]+$/, "")); setNote(r.withMedia ? `${r.withMedia} Karten enthalten Bilder oder Ton: sie werden als Text-Platzhalter „[Bild: …]“ importiert, die Medien selbst nicht.` : ""); };
  const run = () => {
    if (!cards) return; let added = 0, dup = 0;
    update((s) => { let st = s; let id = deck; if (deck === "new") { const r = createDeck(st, { title: name }, Date.now()); st = r.store; id = r.deck.id; } const r = importCards(st, id, cards, "imported", Date.now()); added = r.added; dup = r.duplicates; return r.store; });
    toast(`${added} Karten importiert${dup ? `, ${dup} Dubletten übersprungen` : ""}`); onClose();
  };
  return (
    <Modal title="Karten importieren" onClose={onClose}>
      <div className="muted small">Unterstützt Anki-Pakete (.apkg, Texte und Lückentext; Bilder als Platzhalter), Anki-Exporte „Notizen als Klartext“ (.txt), CSV und TSV: Spalte 1 = Vorderseite, 2 = Rückseite, 3 = Tags. Lückentext ({"{{c1::…}}"}) wird erkannt.</div>
      <div><button className="btn" onClick={() => void pick()}>Datei wählen …</button> <button className="btn" onClick={() => void pickApkg()}>Anki-Paket (.apkg) wählen …</button> <span className="muted small">{file}</span></div>
      {note && <div className="muted small">{note}</div>}
      {cards && <div className="small">{cards.length} Karten gefunden{cards[0] ? ` · z. B. „${cards[0].front.slice(0, 60)}“` : ""}</div>}
      <label className="field">Ziel<select value={deck} onChange={(e) => setDeck(e.target.value)}><option value="new">Neuer Stapel …</option>{sets.map((d) => <option key={d.id} value={d.id}>{optionLabel(store, d)}</option>)}</select></label>
      {deck === "new" && <label className="field">Name des neuen Stapels<input value={name} onChange={(e) => setName(e.target.value)} /></label>}
      <div className="row"><button className="btn" onClick={onClose}>Abbrechen</button><button className="btn primary" disabled={!cards?.length} onClick={run}>Importieren</button></div>
    </Modal>
  );
}

// ---------- Aus Unterlagen erzeugen (eingebaute Analyse oder lokale KI) ----------
export function GenerateDialog({ onClose, toast }: { onClose: () => void; toast: (t: string) => void }) {
  const app = useApp(); const { store, update } = useFlash();
  const modules = useMemo(() => Object.values(app.nodes).filter((n) => n.kind === "module").sort((a, b) => a.title.localeCompare(b.title, "de", { numeric: true })), [app.nodes]);
  const ai = app.settings.localAI;
  const aiReady = ai.provider !== "off" && !!ai.model && ai.cards;
  const [method, setMethod] = useState<"builtin" | "ai">(aiReady ? "ai" : "builtin");
  const [perFile, setPerFile] = useState("auto"); const [focus, setFocus] = useState("");
  const [sel, setSel] = useState<Set<string>>(new Set()); const [busy, setBusy] = useState(false);
  const [stopped, setStopped] = useState(false);
  const groupOf = (id: string) => { const node = app.nodes[id]; const p = node?.parentID ? app.nodes[node.parentID] : undefined; return p && (p.kind === "semester" || p.kind === "folder") ? p : undefined; };
  const runBuiltin = async () => {
    setBusy(true); let added = 0, removed = 0;
    for (const id of sel) {
      const g = await api.getStudyGuide(id); const node = app.nodes[id]; if (!g || !node) continue;
      const sg = suggestionsFromGuide(g, id);
      const parentNode = groupOf(id);
      update((s) => {
        let st = s; let parentID: string | null = null;
        if (parentNode) {
          let grp = st.decks.find((d) => d.kind === "group" && d.title === parentNode.title && !d.parentID);
          if (!grp) { const r = createDeck(st, { title: parentNode.title, kind: "group" }, Date.now()); st = r.store; grp = r.deck; }
          parentID = grp.id;
        }
        const r = syncModuleDeck(st, id, node.title, parentID, sg, Date.now()); added += r.added; removed += r.removed; return r.store;
      });
    }
    setBusy(false); toast(`${added} Karten erzeugt${removed ? `, ${removed} veraltete entfernt` : ""}`); onClose();
  };
  const runAI = async () => {
    setBusy(true); setStopped(false); let added = 0, dup = 0; const errors: string[] = [];
    for (const id of sel) {
      const node = app.nodes[id]; if (!node) continue;
      const deck = store.decks.find((d) => d.moduleID === id);
      const existingFronts = deck ? store.cards.filter((c) => c.deckID === deck.id).map((c) => c.front) : [];
      const r = await api.aiGenerateCards(id, { perDocument: perFile === "auto" ? undefined : Number(perFile), focus: focus.trim() || undefined, existingFronts });
      errors.push(...r.errors);
      if (r.cards.length) update((s) => {
        const d = ensureModuleDeck(s, id, node.title, groupOf(id)?.title ?? null, Date.now());
        const a = addAICards(d.store, r.cards, d.deckID, id, Date.now()); added += a.added; dup += a.duplicates; return a.store;
      });
      if (stoppedRef.current) break;
    }
    setBusy(false);
    toast(`${added} KI-Karten erzeugt${dup ? `, ${dup} doppelte übersprungen` : ""}${errors.length ? ` · ${errors[0]}` : ""}`);
    if (!errors.length || added) onClose();
  };
  const stoppedRef = useRef(false);
  const stop = () => { stoppedRef.current = true; setStopped(true); void api.aiCancelCards(); };
  const progress = app.aiCards;
  const openAISettings = () => { const t = Object.values(app.nodes).find((x) => x.kind === "settings"); app.updateSettings({ settingsTab: "ai" }); if (t) { onClose(); app.open(t.id); } };
  return (
    <Modal title="Karten aus Unterlagen erzeugen" onClose={() => { if (busy) stop(); onClose(); }}>
      <div className="seg" style={{ alignSelf: "flex-start" }}>
        <button className={method === "builtin" ? "on" : ""} onClick={() => setMethod("builtin")} disabled={busy}>Eingebaute Analyse</button>
        <button className={method === "ai" ? "on" : ""} onClick={() => setMethod("ai")} disabled={busy}>Lokale KI ✦</button>
      </div>
      {method === "builtin"
        ? <div className="muted small">Erzeugt pro Modul einen Stapel aus erkannten Begriffen mit vollständiger Erklärung und benannten Formeln. Unsinnige Funde wie „Abb. 1“ werden aussortiert. Gelernte und von dir gelöschte Karten bleiben unberührt; erneutes Erzeugen ergänzt nur Neues.</div>
        : aiReady ? <>
          <div className="muted small">Das Modell auf deinem Rechner ({ai.model}) liest die Unterlagen samt Seitenbildern und schreibt Frage-Antwort- und Lückentext-Karten zu den klausurrelevanten Inhalten, mit Seitenangabe. Vorhandene Fragen werden nicht wiederholt. Dauert je Datei etwa eine halbe bis eine Minute.</div>
          <div className="cards-grid2">
            <label className="field">Karten je Datei<select value={perFile} onChange={(e) => setPerFile(e.target.value)} disabled={busy}><option value="auto">Automatisch (nach Seitenzahl)</option>{[5, 10, 15, 20].map((n) => <option key={n} value={n}>ca. {n}</option>)}</select></label>
            <label className="field">Schwerpunkt (optional)<input value={focus} onChange={(e) => setFocus(e.target.value)} placeholder="z. B. Formeln und Herleitungen" disabled={busy} /></label>
          </div>
        </> : <div className="muted small">Die lokale KI ist noch nicht eingerichtet (oder Karteikarten mit KI sind ausgeschaltet). <button className="btn small" onClick={openAISettings}>Einrichten …</button></div>}
      <div className="cards-list" style={{ maxHeight: 240, overflow: "auto" }}>
        {!modules.length && <div className="muted">Keine Module vorhanden. Verknüpfe zuerst deinen Uni-Ordner.</div>}
        {modules.map((m) => <label key={m.id} className="check"><input type="checkbox" disabled={busy} checked={sel.has(m.id)} onChange={(e) => { const n = new Set(sel); if (e.target.checked) n.add(m.id); else n.delete(m.id); setSel(n); }} /> {m.title}</label>)}
      </div>
      {busy && method === "ai" && <div className="small">{progress ? `Datei ${Math.min(progress.done + 1, progress.total)} von ${progress.total}${progress.file ? ` · ${progress.file}` : ""}` : "Bereite vor …"}
        <div className="ai-bar" style={{ marginTop: 6 }}><div style={{ width: `${progress && progress.total ? Math.round((progress.done / progress.total) * 100) : 3}%` }} /></div></div>}
      <div className="row"><button className="btn small" disabled={busy} onClick={() => setSel(new Set(modules.map((m) => m.id)))}>Alle</button>
        {busy && method === "ai" ? <button className="btn" disabled={stopped} onClick={stop}>{stopped ? "Halte an …" : "Anhalten"}</button> : <button className="btn" onClick={onClose}>Abbrechen</button>}
        <button className="btn primary" disabled={!sel.size || busy || (method === "ai" && !aiReady)} onClick={() => void (method === "ai" ? runAI() : runBuiltin())}>{busy ? "Erzeuge …" : "Erzeugen"}</button></div>
    </Modal>
  );
}

// ---------- Import von KI-Dokumenten (versteckte Schaltfläche) ----------
export function AIDialog({ onClose, toast }: { onClose: () => void; toast: (t: string) => void }) {
  const app = useApp(); const { store, update } = useFlash();
  const modules = useMemo(() => Object.values(app.nodes).filter((n) => n.kind === "module").sort((a, b) => a.title.localeCompare(b.title, "de", { numeric: true })), [app.nodes]);
  const [moduleID, setModuleID] = useState(""); const [title, setTitle] = useState(""); const [count, setCount] = useState("40"); const [focus, setFocus] = useState("");
  const [files, setFiles] = useState<string[]>([]);
  const [resp, setResp] = useState(""); const [target, setTarget] = useState("new");
  const pickModule = async (id: string) => {
    setModuleID(id); const n = app.nodes[id]; if (n) setTitle(n.title);
    setFiles(id ? ((await api.getIndex(id))?.documents.map((d) => d.relativePath).sort((a, b) => a.localeCompare(b, "de", { numeric: true })) ?? []) : []);
  };
  const prompt = buildAIPrompt({ title: title || "Mein Thema", files, count: Number(count) || 40, focus: focus.trim() || undefined });
  const parsed = useMemo(() => (resp.trim() ? parseAIResponse(resp) : null), [resp]);
  const copy = async () => { try { await navigator.clipboard.writeText(prompt); toast("Prompt kopiert"); } catch { toast("Kopieren nicht möglich – Text markieren und mit Strg+C kopieren"); } };
  const load = async () => { const f = await api.readTextFile("Antwort der KI laden (.json oder .txt)"); if (f) setResp(f.text); };
  const run = () => {
    if (!parsed?.cards.length) return; let added = 0, dup = 0;
    update((s) => { let st = s; let id = target; if (target === "new") { const r = createDeck(st, { title: parsed.deckTitle || title || "KI-Karten", moduleID: undefined }, Date.now()); st = r.store; id = r.deck.id; } const r = importCards(st, id, parsed.cards, "ai", Date.now()); added = r.added; dup = r.duplicates; return r.store; });
    toast(`${added} Karten importiert${dup ? `, ${dup} Dubletten übersprungen` : ""}`); onClose();
  };
  return (
    <Modal title="Karten mit einer KI erstellen (Import)" onClose={onClose} wide>
      <div className="muted small"><b>1.</b> Prompt kopieren und zusammen mit den genannten Dateien in ChatGPT, Claude, Gemini o. Ä. geben. <b>2.</b> Die Antwort (JSON im Format <code>{AI_FORMAT}</code>) hier einfügen oder als Datei laden. Uni-Sheets schickt selbst nichts ins Netz.</div>
      <div className="cards-grid2">
        <label className="field">Modul (für die Dateiliste)<select value={moduleID} onChange={(e) => void pickModule(e.target.value)}><option value="">– keins –</option>{modules.map((m) => <option key={m.id} value={m.id}>{m.title}</option>)}</select></label>
        <label className="field">Thema / Stapelname<input value={title} onChange={(e) => setTitle(e.target.value)} /></label>
        <label className="field">Anzahl Karten (ca.)<input type="number" min={5} value={count} onChange={(e) => setCount(e.target.value)} /></label>
        <label className="field">Schwerpunkt (optional)<input value={focus} onChange={(e) => setFocus(e.target.value)} placeholder="z. B. nur Vorlesung 3–5" /></label>
      </div>
      {!!files.length && <details><summary className="small">{files.length} Dateien dieses Moduls (im Prompt genannt)</summary><div className="small muted" style={{ maxHeight: 110, overflow: "auto", whiteSpace: "pre-line" }}>{files.join("\n")}</div>{moduleID && <button className="btn small" onClick={() => void api.revealNode(moduleID)}>Ordner im Explorer zeigen</button>}</details>}
      <label className="field">Prompt<textarea readOnly rows={6} value={prompt} onFocus={(e) => e.currentTarget.select()} /></label>
      <div><button className="btn primary" onClick={() => void copy()}>Prompt kopieren</button></div>
      <label className="field">Antwort der KI<textarea rows={5} value={resp} onChange={(e) => setResp(e.target.value)} placeholder="JSON hier einfügen …" /></label>
      <div style={{ display: "flex", gap: 8, alignItems: "center" }}><button className="btn small" onClick={() => void load()}>Antwort aus Datei laden …</button>
        {parsed && <span className={`small ${parsed.error ? "danger-text" : ""}`}>{parsed.error ?? `${parsed.cards.length} Karten erkannt${parsed.skipped ? `, ${parsed.skipped} unbrauchbar übersprungen` : ""}`}</span>}</div>
      <label className="field">Ziel<select value={target} onChange={(e) => setTarget(e.target.value)}><option value="new">Neuer Stapel „{parsed?.deckTitle || title || "KI-Karten"}“</option>{setDecks(store).map((d) => <option key={d.id} value={d.id}>{optionLabel(store, d)}</option>)}</select></label>
      <div className="row"><button className="btn" onClick={onClose}>Abbrechen</button><button className="btn primary" disabled={!parsed?.cards.length} onClick={run}>Importieren</button></div>
    </Modal>
  );
}
