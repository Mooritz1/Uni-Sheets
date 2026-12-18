// Schwebendes, verschiebbares Chat-Fenster über dem Modul: Fragen an die lokale KI im Kontext des Moduls.
// Spiegel: UniSheets/Views/Module/ModuleChatPanel.swift.
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import type { ModuleIndex } from "../../core/types";
import { sortedChats, type ChatMessage, type ChatSource, type ModuleChatFile } from "../../core/localai";
import { api, onEvent } from "../lib/bridge";
import { Icon } from "../icons";

const POS_KEY = "unisheets.moduleChat.pos";
const W = 400, H = 540;

function loadPos(): { x: number; y: number } {
  try { const p = JSON.parse(localStorage.getItem(POS_KEY) ?? ""); if (typeof p?.x === "number" && typeof p?.y === "number") return p; } catch { /* Standard */ }
  return { x: 0, y: 0 };
}

/** Kleine Markdown-Teilmenge: **fett**, `Code`, Aufzählungen, Absätze. Quellen [n] werden hervorgehoben. */
function inline(text: string): ReactNode[] {
  const out: ReactNode[] = [];
  const re = /(\*\*[^*]+\*\*|`[^`]+`|\[\d+(?:[,;] ?\d+)*\])/g;
  let last = 0, k = 0;
  for (const m of text.matchAll(re)) {
    if (m.index! > last) out.push(text.slice(last, m.index));
    const t = m[0];
    if (t.startsWith("**")) out.push(<b key={k++}>{t.slice(2, -2)}</b>);
    else if (t.startsWith("`")) out.push(<code key={k++}>{t.slice(1, -1)}</code>);
    else out.push(<sup key={k++} className="cite">{t.slice(1, -1)}</sup>);
    last = m.index! + t.length;
  }
  if (last < text.length) out.push(text.slice(last));
  return out;
}

export function Markdown({ text }: { text: string }) {
  const blocks: ReactNode[] = [];
  let list: string[] = [];
  const flush = () => { if (list.length) { blocks.push(<ul key={blocks.length}>{list.map((l, i) => <li key={i}>{inline(l)}</li>)}</ul>); list = []; } };
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trimEnd();
    const bullet = line.match(/^\s*(?:[-*•]|\d+[.)])\s+(.*)$/);
    if (bullet) { list.push(bullet[1]); continue; }
    flush();
    if (!line.trim()) continue;
    const heading = line.match(/^#{1,4}\s+(.*)$/);
    blocks.push(heading ? <p key={blocks.length}><b>{inline(heading[1])}</b></p> : <p key={blocks.length}>{inline(line)}</p>);
  }
  flush();
  return <>{blocks}</>;
}

export function ModuleChat({ moduleID, index, focusPath, focusPage, onOpenSource, onClose }: {
  moduleID: string; index: ModuleIndex | null; focusPath: string | null; focusPage: number | null;
  onOpenSource: (path: string, page: number) => void; onClose: () => void;
}) {
  const [file, setFile] = useState<ModuleChatFile>({ version: 1, chats: [] });
  const [currentID, setCurrentID] = useState<string | null>(null);
  const [answering, setAnswering] = useState(false);
  const [status, setStatus] = useState<string | undefined>();
  const [preparing, setPreparing] = useState(false);
  const [draft, setDraft] = useState("");
  const [onlyFile, setOnlyFile] = useState(false);
  const [menu, setMenu] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [pos, setPos] = useState(loadPos);
  const drag = useRef<{ x: number; y: number; px: number; py: number; moved: boolean } | null>(null);
  const dragged = useRef(false);
  const listRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLTextAreaElement>(null);

  useEffect(() => {
    let cancelled = false;
    api.chatList(moduleID).then((r) => { if (cancelled) return; setFile(r.file); setCurrentID(sortedChats(r.file)[0]?.id ?? null); });
    const off = onEvent((e) => {
      if (e.type !== "aiChat" || e.moduleID !== moduleID) return;
      setFile(e.file); setAnswering(e.answering); setStatus(e.status); setPreparing(!!e.preparing);
    });
    inputRef.current?.focus();
    return () => { cancelled = true; off(); };
  }, [moduleID]);

  const chats = useMemo(() => sortedChats(file), [file]);
  const current = chats.find((c) => c.id === currentID) ?? null;
  const lastID = current?.messages[current.messages.length - 1]?.id;
  useEffect(() => { listRef.current?.scrollTo({ top: listRef.current.scrollHeight }); }, [current?.messages.length, current?.messages[current.messages.length - 1]?.text]);
  useEffect(() => { if (!focusPath) setOnlyFile(false); }, [focusPath]);
  useEffect(() => {
    const h = (e: KeyboardEvent) => { if (e.key === "Escape") onClose(); };
    window.addEventListener("keydown", h); return () => window.removeEventListener("keydown", h);
  }, [onClose]);

  const focus = { path: focusPath, page: focusPage, onlyFocus: onlyFile && !!focusPath };
  const ask = async (text: string) => {
    const q = text.trim();
    if (!q || answering) return;
    setDraft(""); setError(null);
    const r = await api.chatSend(moduleID, currentID, q, focus);
    if ("error" in r) setError(r.error); else setCurrentID(r.chatID);
  };
  const retry = async () => { if (!current) return; const r = await api.chatRetry(moduleID, current.id, focus); if ("error" in r) setError(r.error); };

  const suggestions = useMemo(() => {
    const out = ["Worum geht es in diesem Modul?", "Was ist für die Klausur besonders wichtig?"];
    const doc = focusPath ? index?.documents.find((d) => d.relativePath === focusPath) : null;
    if (doc) {
      out.push(`Fasse „${doc.displayTitle || doc.title}“ kurz zusammen.`);
      if (focusPage != null) out.push(`Erkläre den Inhalt von Seite ${focusPage + 1}.`);
    }
    const topic = index?.documents.flatMap((d) => d.topics).find((t) => t.level <= 1)?.title;
    if (topic) out.push(`Erkläre „${topic}“ mit einem Beispiel.`);
    return out.slice(0, 5);
  }, [index, focusPath, focusPage]);

  // Verschieben über die Kopfzeile; Position bleibt gespeichert (Versatz von oben rechts).
  const onDown = (e: React.PointerEvent) => {
    if ((e.target as HTMLElement).closest(".icon-btn, .chat-menu")) return;
    drag.current = { x: e.clientX, y: e.clientY, px: pos.x, py: pos.y, moved: false };
    dragged.current = false;
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
  };
  const clamp = (x: number, y: number) => ({
    x: Math.min(0, Math.max(-(window.innerWidth - W - 32), x)),
    y: Math.max(0, Math.min(window.innerHeight - H - 120, y)),
  });
  const onMove = (e: React.PointerEvent) => {
    const d = drag.current; if (!d) return;
    if (!d.moved && Math.hypot(e.clientX - d.x, e.clientY - d.y) < 4) return;
    d.moved = true; dragged.current = true;
    setPos(clamp(d.px + e.clientX - d.x, d.py + e.clientY - d.y));
  };
  const onUp = () => { if (drag.current) { drag.current = null; localStorage.setItem(POS_KEY, JSON.stringify(pos)); } };

  const bubble = (m: ChatMessage) => m.role === "user"
    ? <div key={m.id} className="chat-msg user"><div className="chat-bubble">{m.text}</div></div>
    : (
      <div key={m.id} className="chat-msg assistant">
        {!!m.text && <div className="chat-answer"><Markdown text={m.text} /></div>}
        {!!m.sources?.length && (
          <div className="chat-sources">
            {m.sources.map((s: ChatSource) => (
              <button key={s.n} className="chat-source" onClick={() => onOpenSource(s.documentPath, s.page)} title="Seite öffnen"><b>{s.n}</b> {s.label}</button>
            ))}
          </div>
        )}
        {m.error && (
          <div className="chat-error">{m.error}{m.id === lastID && <button className="chat-link" onClick={retry}>Erneut fragen</button>}</div>
        )}
        {!!m.text && !m.error && !(answering && m.id === lastID) && (
          <div className="chat-meta">
            <button className="chat-link" onClick={() => void navigator.clipboard.writeText(m.text)} title="Antwort kopieren">Kopieren</button>
            {m.role === "assistant" && current && (m.remembered
              ? <span>Gemerkt</span>
              : <button className="chat-link" onClick={async () => { const r = await api.chatRemember(moduleID, current.id, m.id); if (!r.ok) setError(r.error ?? "Notiz nicht gespeichert"); }}
                  title="Als belegte Notiz ins Modul-Wissen übernehmen (Kontext-Ordner im Datenordner von Uni-Sheets)">Merken</button>)}
            {m.model && <span>{m.model}</span>}
          </div>
        )}
      </div>
    );

  return (
    <div className="chat-panel" role="dialog" aria-label="KI-Chat zum Modul" style={{ transform: `translate(${pos.x}px, ${pos.y}px)` }}>
      <div className="chat-head" onPointerDown={onDown} onPointerMove={onMove} onPointerUp={onUp}>
        <Icon name="chat" size={15} />
        <button className="chat-title" onClick={() => { if (!dragged.current) setMenu((v) => !v); dragged.current = false; }} title="Chats dieses Moduls">{current?.title ?? "Neuer Chat"} ▾</button>
        <span style={{ flex: 1 }} />
        <button className="icon-btn" onClick={() => { setCurrentID(null); setMenu(false); inputRef.current?.focus(); }} title="Neuer Chat" aria-label="Neuer Chat">＋</button>
        <button className="icon-btn" onClick={onClose} title="Schließen (Esc)" aria-label="Schließen">✕</button>
        {menu && (
          <div className="chat-menu" onPointerDown={(e) => e.stopPropagation()}>
            <button onClick={() => { setCurrentID(null); setMenu(false); }}>Neuer Chat</button>
            {chats.map((c) => <button key={c.id} className={c.id === currentID ? "active" : ""} onClick={() => { setCurrentID(c.id); setMenu(false); }}>{c.title}</button>)}
            {current && <button className="danger" onClick={() => { void api.chatDelete(moduleID, current.id); setCurrentID(null); setMenu(false); }}>Diesen Chat löschen</button>}
            {!!chats.length && <button className="danger" onClick={() => { void api.chatDelete(moduleID, null); setCurrentID(null); setMenu(false); }}>Alle Chats dieses Moduls löschen</button>}
          </div>
        )}
      </div>
      <div className="chat-list" ref={listRef}>
        {current?.messages.length ? current.messages.map(bubble) : (
          <div className="chat-welcome">
            <b>Frag die KI zu diesem Modul</b>
            <p>Sie antwortet aus deinen Unterlagen und nennt die Stellen. Ein Klick auf eine Quelle öffnet die Seite. Die Chats bleiben auf deinem Rechner.</p>
            {suggestions.map((s) => <button key={s} className="chat-suggestion" onClick={() => void ask(s)}>{s}</button>)}
            {preparing && <p className="muted">Bereite die Unterlagen für den Chat vor …</p>}
          </div>
        )}
        {(status || (preparing && answering)) && <div className="chat-status"><span className="spinner" /> {status ?? "Bereite die Unterlagen vor …"}</div>}
        {error && <div className="chat-error">{error}</div>}
      </div>
      <div className="chat-compose">
        <div className="seg chat-scope">
          <button className={!onlyFile ? "on" : ""} onClick={() => setOnlyFile(false)}>Ganzes Modul</button>
          <button className={onlyFile ? "on" : ""} disabled={!focusPath} onClick={() => setOnlyFile(true)} title={focusPath ? "" : "Öffne eine Datei unter „Unterlagen“"}>Geöffnete Datei</button>
        </div>
        <div className="chat-input">
          <textarea ref={inputRef} rows={1} value={draft} placeholder="Frage stellen …" onChange={(e) => setDraft(e.target.value)}
            onKeyDown={(e) => { if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); void ask(draft); } }} />
          {answering
            ? <button className="btn primary" onClick={() => void api.chatStop()} title="Antwort abbrechen" aria-label="Antwort abbrechen">■</button>
            : <button className="btn primary" disabled={!draft.trim()} onClick={() => void ask(draft)} title="Senden (Enter)" aria-label="Senden">↑</button>}
        </div>
      </div>
    </div>
  );
}

