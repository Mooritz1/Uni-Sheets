import { useEffect, useState } from "react";
import type { DocAnnotations, Handnote } from "../../core/annotations";
import { api } from "../lib/bridge";
import { PdfViewer } from "./PdfViewer";

/** Schwebende Ansicht einer handschriftlichen Mitschrift (Foto/Scan/PDF) neben der Vorlesungs-PDF. */
export function HandnotePanel({ moduleID, doc, activeID, setActive, onClose, onRename, onDelete, onRelink, currentPage }: {
  moduleID: string; doc: DocAnnotations; activeID: string; setActive: (id: string) => void; onClose: () => void;
  onRename: (h: Handnote) => void; onDelete: (h: Handnote) => void; onRelink: (h: Handnote) => void; currentPage: number;
}) {
  const note = doc.handnotes.find((h) => h.id === activeID) ?? doc.handnotes[0];
  const [url, setUrl] = useState<string | null>(null);
  const [zoom, setZoom] = useState(1);
  useEffect(() => { let c = false; setUrl(null); setZoom(1); if (note) api.handnoteURL(moduleID, note.fileName).then((u) => !c && setUrl(u)); return () => { c = true; }; }, [moduleID, note?.fileName]); // eslint-disable-line
  if (!note) return null;
  const sameSpot = doc.handnotes.filter((h) => h.pageIndex === note.pageIndex);
  return (
    <div className="handpanel glass-card" role="dialog" aria-label="Mitschrift">
      <div className="hd">
        <span className="t" title={note.title}>📎 {note.title}</span>
        {note.pageIndex !== null && <span className="small muted">zu S. {note.pageIndex + 1}</span>}
        <button className="icon-btn" title="Verkleinern" onClick={() => setZoom((z) => Math.max(0.4, z / 1.2))}>−</button>
        <button className="icon-btn" title="Vergrößern" onClick={() => setZoom((z) => Math.min(4, z * 1.2))}>+</button>
        <button className="icon-btn" title="Schließen" onClick={onClose}>✕</button>
      </div>
      {sameSpot.length > 1 && (
        <div className="tabs-s">{sameSpot.map((h) => <button key={h.id} className={`chip btn-chip ${h.id === note.id ? "on" : ""}`} onClick={() => setActive(h.id)}>{h.title}</button>)}</div>
      )}
      <div className="bd">
        {url && note.kind === "image" && <img src={url} style={{ width: `${zoom * 100}%` }} alt={note.title} />}
        {url && note.kind === "pdf" && <PdfViewer url={url} zoom={zoom} onZoom={setZoom} />}
      </div>
      <div className="viewer-head" style={{ borderTop: "1px solid var(--line)", borderBottom: 0, fontWeight: 400 }}>
        <button className="btn small" onClick={() => onRename(note)}>Umbenennen</button>
        <button className="btn small" onClick={() => onRelink(note)} title={`Mit Seite ${currentPage + 1} verknüpfen`}>Zu S. {currentPage + 1} verschieben</button>
        <span className="grow" />
        <button className="btn small danger" onClick={() => onDelete(note)}>Entfernen</button>
      </div>
    </div>
  );
}
