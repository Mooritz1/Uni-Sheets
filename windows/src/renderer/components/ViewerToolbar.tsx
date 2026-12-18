import { COLOR_HEX, COLOR_LABEL, HIGHLIGHT_COLORS, PEN_COLORS, type MarkColor } from "../../core/annotations";
import { clampZoom, type Tool } from "./PdfViewer";
import type { FitMode } from "../lib/pdffit";

const TOOLS: { id: Tool; label: string; icon: string; hint: string }[] = [
  { id: "select", label: "Auswahl", icon: "↖", hint: "Text auswählen und kopieren (Esc)" },
  { id: "highlight", label: "Textmarker", icon: "▮", hint: "Text markieren: Text auswählen, Markierung entsteht beim Loslassen" },
  { id: "pen", label: "Stift", icon: "✎", hint: "Frei zeichnen" },
  { id: "eraser", label: "Radierer", icon: "⌫", hint: "Markierungen und Striche wegwischen" },
  { id: "comment", label: "Kommentar", icon: "💬", hint: "Klicken oder Text auswählen, dann Kommentar schreiben" },
];

export interface ToolbarProps {
  tool: Tool; setTool: (t: Tool) => void;
  color: MarkColor; setColor: (c: MarkColor) => void;
  zoom: number; setZoom: (z: number) => void;
  fit: FitMode; setFit: (f: FitMode) => void;
  page: number; pageCount: number; goto: (page: number) => void;
  bookmarked: boolean; onBookmark: () => void;
  onHandnote: () => void;
  canUndo: boolean; onUndo: () => void;
  disabled?: boolean;
}

export function ViewerToolbar(p: ToolbarProps) {
  const colors = p.tool === "pen" ? PEN_COLORS : HIGHLIGHT_COLORS;
  const showColors = p.tool === "highlight" || p.tool === "pen";
  return (
    <div className="vtools" role="toolbar" aria-label="PDF-Werkzeuge">
      <div className="grp">
        <button className="tbtn" disabled={p.disabled || p.page <= 0} onClick={() => p.goto(p.page - 1)} title="Vorherige Seite (←)">‹</button>
        <span className="pageno">{p.pageCount ? `${p.page + 1} / ${p.pageCount}` : "–"}</span>
        <button className="tbtn" disabled={p.disabled || p.page >= p.pageCount - 1} onClick={() => p.goto(p.page + 1)} title="Nächste Seite (→)">›</button>
      </div>
      <div className="grp" role="group" aria-label="Seitenansicht">
        <button className={`tbtn ${p.fit === "width" ? "on" : ""}`} disabled={p.disabled} onClick={() => p.setFit("width")} aria-pressed={p.fit === "width"} title="Füllen: Die Seitenbreite füllt den Rahmen, nach unten scrollen">Füllen</button>
        <button className={`tbtn ${p.fit === "page" ? "on" : ""}`} disabled={p.disabled} onClick={() => p.setFit("page")} aria-pressed={p.fit === "page"} title="Ganze Seite: Immer eine Seite vollständig sichtbar, mit ←/→ blättern">Ganze Seite</button>
      </div>
      <div className="grp">
        <button className="tbtn" disabled={p.disabled} onClick={() => p.setZoom(clampZoom(p.zoom / 1.15))} title="Verkleinern (Strg −)">−</button>
        <button className="tbtn" disabled={p.disabled} onClick={() => p.setZoom(1)} title={p.fit === "page" ? "Ganze Seite einpassen (Strg 0)" : "Auf Seitenbreite (Strg 0)"} style={{ minWidth: 52 }}>{Math.round(p.zoom * 100)} %</button>
        <button className="tbtn" disabled={p.disabled} onClick={() => p.setZoom(clampZoom(p.zoom * 1.15))} title="Vergrößern (Strg +)">+</button>
      </div>
      <div className="grp">
        {TOOLS.map((t) => (
          <button key={t.id} className={`tbtn ${p.tool === t.id ? "on" : ""}`} disabled={p.disabled} onClick={() => { const next = p.tool === t.id && t.id !== "select" ? "select" : t.id; p.setTool(next); if (next === "pen" && !PEN_COLORS.includes(p.color)) p.setColor("black"); if (next === "highlight" && !HIGHLIGHT_COLORS.includes(p.color)) p.setColor("yellow"); }} title={`${t.label}: ${t.hint}`} aria-pressed={p.tool === t.id}>
            <span aria-hidden>{t.icon}</span><span className="small">{t.label}</span>
          </button>
        ))}
      </div>
      {showColors && (
        <div className="grp" style={{ padding: "5px 8px", gap: 6 }}>
          {colors.map((c) => <button key={c} className={`swatch ${p.color === c ? "on" : ""}`} style={{ background: COLOR_HEX[c] }} title={COLOR_LABEL[c]} onClick={() => p.setColor(c)} aria-label={COLOR_LABEL[c]} />)}
        </div>
      )}
      <span className="grow" />
      <div className="grp">
        <button className={`tbtn ${p.bookmarked ? "on" : ""}`} disabled={p.disabled} onClick={p.onBookmark} title="Lesezeichen auf dieser Seite setzen/entfernen">🔖<span className="small">Lesezeichen</span></button>
        <button className="tbtn" disabled={p.disabled} onClick={p.onHandnote} title="Handschriftliche Mitschrift (Foto, Scan, PDF) mit dieser Seite verknüpfen – oder Datei auf eine Seite ziehen">📎<span className="small">Mitschrift</span></button>
        <button className="tbtn" disabled={!p.canUndo} onClick={p.onUndo} title="Rückgängig (Strg Z)">↶</button>
      </div>
    </div>
  );
}
export { HIGHLIGHT_COLORS, PEN_COLORS };
