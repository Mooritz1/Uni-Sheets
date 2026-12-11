import React, { useEffect, useRef, useState } from "react";

// ---------- Kontextmenü ----------
export interface MenuItem { label?: string; onClick?: () => void; disabled?: boolean; sep?: boolean }
let showMenuFn: (x: number, y: number, items: MenuItem[]) => void = () => {};
export const showMenu = (e: { clientX: number; clientY: number; preventDefault?: () => void }, items: MenuItem[]) => { e.preventDefault?.(); showMenuFn(e.clientX, e.clientY, items); };

// ---------- Eingabe-/Bestätigungsdialoge ----------
type DialogReq =
  | { kind: "prompt"; title: string; label?: string; initial: string; ok: string; resolve: (v: string | null) => void }
  | { kind: "confirm"; title: string; message: string; ok: string; danger?: boolean; optOut?: string; resolve: (v: boolean | { ok: boolean; optOut: boolean }) => void };
let showDialogFn: (d: DialogReq) => void = () => {};
export const promptText = (title: string, initial = "", label?: string, ok = "OK") => new Promise<string | null>((resolve) => showDialogFn({ kind: "prompt", title, initial, label, ok, resolve }));
export const confirmDialog = (title: string, message: string, ok = "OK", danger = false) => new Promise<boolean>((resolve) => showDialogFn({ kind: "confirm", title, message, ok, danger, resolve: resolve as never }));

/** Bestätigung mit Kästchen „Nicht wieder anzeigen“. */
export const confirmWithOptOut = (title: string, message: string, ok: string, optOut = "Nicht wieder anzeigen") =>
  new Promise<{ ok: boolean; optOut: boolean }>((resolve) => showDialogFn({ kind: "confirm", title, message, ok, optOut, resolve: resolve as never }));

export function UIHost() {
  const [menu, setMenu] = useState<{ x: number; y: number; items: MenuItem[] } | null>(null);
  const [dlg, setDlg] = useState<DialogReq | null>(null);
  const [text, setText] = useState("");
  useEffect(() => {
    showMenuFn = (x, y, items) => setMenu({ x: Math.min(x, innerWidth - 250), y: Math.min(y, innerHeight - items.length * 34 - 20), items });
    showDialogFn = (d) => { setDlg(d); if (d.kind === "prompt") setText(d.initial); };
    const close = () => setMenu(null);
    window.addEventListener("click", close); window.addEventListener("blur", close);
    window.addEventListener("keydown", (e) => { if (e.key === "Escape") setMenu(null); });
    return () => { window.removeEventListener("click", close); window.removeEventListener("blur", close); };
  }, []);
  const [optOut, setOptOut] = useState(false);
  const done = (v: string | boolean | null) => {
    if (!dlg) return;
    const out = dlg.kind === "confirm" && dlg.optOut ? { ok: v === true, optOut: optOut && v === true } : v;
    (dlg.resolve as (x: unknown) => void)(out); setDlg(null); setOptOut(false);
  };
  return (
    <>
      {menu && (
        <div className="ctx" style={{ left: menu.x, top: menu.y }} onClick={(e) => e.stopPropagation()}>
          {menu.items.map((it, i) => it.sep ? <hr key={i} /> : <button key={i} disabled={it.disabled} onClick={() => { setMenu(null); it.onClick?.(); }}>{it.label}</button>)}
        </div>
      )}
      {dlg && (
        <div className="modal-back" onMouseDown={() => done(dlg.kind === "prompt" ? null : false)}>
          <div className="modal glass-card" onMouseDown={(e) => e.stopPropagation()} style={{ background: "var(--glass-strong)" }}>
            <h3>{dlg.title}</h3>
            {dlg.kind === "prompt" ? (
              <label className="field">{dlg.label}<input autoFocus value={text} onChange={(e) => setText(e.target.value)} onKeyDown={(e) => { if (e.key === "Enter") done(text); if (e.key === "Escape") done(null); }} /></label>
            ) : <div className="muted">{dlg.message}</div>}
            {dlg.kind === "confirm" && dlg.optOut && (
              <label className="small" style={{ display: "flex", gap: 8, alignItems: "center", marginTop: 10 }}>
                <input type="checkbox" checked={optOut} onChange={(e) => setOptOut(e.target.checked)} />{dlg.optOut}
              </label>
            )}
            <div className="row">
              <button className="btn" onClick={() => done(dlg.kind === "prompt" ? null : false)}>Abbrechen</button>
              <button className={`btn primary ${dlg.kind === "confirm" && dlg.danger ? "danger" : ""}`} onClick={() => done(dlg.kind === "prompt" ? text : true)}>{dlg.ok}</button>
            </div>
          </div>
        </div>
      )}
    </>
  );
}

export function useOutsideClose(onClose: () => void) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const h = (e: MouseEvent) => { if (ref.current && !ref.current.contains(e.target as Node)) onClose(); };
    const t = setTimeout(() => window.addEventListener("mousedown", h), 0);
    return () => { clearTimeout(t); window.removeEventListener("mousedown", h); };
  }, [onClose]);
  return ref;
}

export const Icon = {
  back: "‹", play: "▶", pause: "❚❚", skip: "⏭", close: "✕", plus: "＋", folder: "📁", gear: "⚙", search: "⌕",
};
