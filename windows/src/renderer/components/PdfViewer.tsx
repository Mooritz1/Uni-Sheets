import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import * as pdfjs from "pdfjs-dist";
import workerUrl from "pdfjs-dist/build/pdf.worker.min.mjs?url";
import {
  COLOR_HEX, hitMark, mergeRects, newID, nowISO, simplifyStroke,
  type Comment, type DocAnnotations, type Handnote, type Mark, type MarkColor, type NPoint, type NRect,
} from "../../core/annotations";
import { pathForFile } from "../lib/bridge";
import { clampPage, pageWidthPx, type FitMode } from "../lib/pdffit";

pdfjs.GlobalWorkerOptions.workerSrc = workerUrl;

export interface PageJump { page: number; token: number }
export type Tool = "select" | "highlight" | "pen" | "eraser" | "comment";
export const ZOOM_MIN = 0.4, ZOOM_MAX = 4;
export const clampZoom = (z: number) => Math.min(ZOOM_MAX, Math.max(ZOOM_MIN, Math.round(z * 100) / 100));

export interface ContextInfo { pageIndex: number; x: number; y: number; clientX: number; clientY: number; markID?: string; commentID?: string }
export interface CommentDraft { id?: string; pageIndex: number; x: number; y: number; rects?: NRect[]; markID?: string }

export interface PdfViewerProps {
  url: string;
  jump?: PageJump;
  onPage?: (page: number) => void;
  onPageCount?: (count: number) => void;
  /** 1 = Seitenbreite. */
  zoom?: number;
  onZoom?: (zoom: number) => void;
  /** „width“ = Breite füllt den Rahmen (Standard), „page“ = immer genau eine Seite vollständig sichtbar. */
  fit?: FitMode;
  /** Pfeiltasten blättern, Strg +/−/0 zoomt. */
  keyboard?: boolean;
  tool?: Tool;
  color?: MarkColor;
  annotations?: DocAnnotations;
  onAddMark?: (mark: Mark) => void;
  onRemoveMark?: (id: string) => void;
  onSaveComment?: (draft: CommentDraft, text: string) => void;
  onDeleteComment?: (id: string) => void;
  onOpenHandnote?: (id: string) => void;
  onBookmarkClick?: (id: string, e: React.MouseEvent) => void;
  onContext?: (info: ContextInfo) => void;
  onFiles?: (paths: string[], pageIndex: number) => void;
  /** Von außen (Rechtsklick-Menü) angestoßener neuer Kommentar. */
  newComment?: { pageIndex: number; x: number; y: number; token: number };
}

interface Size { w: number; h: number }

function pointOf(e: { clientX: number; clientY: number }, el: HTMLElement): NPoint {
  const b = el.getBoundingClientRect();
  return [Math.min(1, Math.max(0, (e.clientX - b.left) / b.width)), Math.min(1, Math.max(0, (e.clientY - b.top) / b.height))];
}

/** Auswahl im Textlayer → Rechtecke je Seite (normiert). */
function selectionByPage(root: HTMLElement, pages: HTMLElement[]): { pageIndex: number; rects: NRect[]; text: string }[] {
  const sel = window.getSelection();
  if (!sel || sel.isCollapsed || !sel.rangeCount) return [];
  const range = sel.getRangeAt(0);
  if (!root.contains(range.commonAncestorContainer)) return [];
  const bounds = pages.map((p) => p.getBoundingClientRect());
  const per = new Map<number, NRect[]>();
  for (const cr of Array.from(range.getClientRects())) {
    if (cr.width < 1 || cr.height < 1) continue;
    const cx = cr.left + cr.width / 2, cy = cr.top + cr.height / 2;
    const idx = bounds.findIndex((b) => cx >= b.left && cx <= b.right && cy >= b.top && cy <= b.bottom);
    if (idx < 0) continue;
    const b = bounds[idx];
    // Rechtecke ganzer Blöcke (höher als eine Textzeile) überspringen
    if (cr.height > b.height * 0.2) continue;
    const list = per.get(idx) ?? [];
    list.push({ x: (cr.left - b.left) / b.width, y: (cr.top - b.top) / b.height, w: cr.width / b.width, h: cr.height / b.height });
    per.set(idx, list);
  }
  const text = sel.toString().replace(/\s+/g, " ").trim();
  const out = [...per.entries()].sort((a, b) => a[0] - b[0]).map(([pageIndex, rects], i) => ({ pageIndex, rects: mergeRects(rects), text: i === 0 ? text.slice(0, 400) : "" }));
  return out.filter((o) => o.rects.length);
}

const strokePath = (pts: NPoint[], W: number, H: number): string => {
  if (!pts.length) return "";
  if (pts.length === 1) return `M${pts[0][0] * W} ${pts[0][1] * H}l0.01 0`;
  let d = `M${pts[0][0] * W} ${pts[0][1] * H}`;
  for (let i = 1; i < pts.length - 1; i++) {
    const mx = ((pts[i][0] + pts[i + 1][0]) / 2) * W, my = ((pts[i][1] + pts[i + 1][1]) / 2) * H;
    d += `Q${pts[i][0] * W} ${pts[i][1] * H} ${mx} ${my}`;
  }
  const last = pts[pts.length - 1];
  return d + `L${last[0] * W} ${last[1] * H}`;
};

export function PdfViewer(props: PdfViewerProps) {
  const { url, jump, onPage, onPageCount, zoom = 1, onZoom, fit = "width", keyboard = false, tool = "select", color = "yellow", annotations } = props;
  const scroller = useRef<HTMLDivElement>(null);
  const [doc, setDoc] = useState<pdfjs.PDFDocumentProxy | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [base, setBase] = useState<Size[]>([]);
  const [fitWidth, setFitWidth] = useState(600);
  const [fitHeight, setFitHeight] = useState(500);
  /** Im Modus „Ganze Seite“ die einzig angezeigte Seite (0-basiert). */
  const [shown, setShown] = useState(0);
  const pageEls = useRef<HTMLElement[]>([]);
  const current = useRef(0);
  const anchor = useRef({ page: 0, frac: 0 });
  const [editing, setEditing] = useState<(CommentDraft & { text: string }) | null>(null);
  const p = useRef(props); p.current = props;

  // ---- Dokument laden ----
  useEffect(() => {
    let cancelled = false, loaded: pdfjs.PDFDocumentProxy | null = null;
    setDoc(null); setError(null); setBase([]); setEditing(null); setShown(0);
    pdfjs.getDocument({ url }).promise.then(async (d) => {
      if (cancelled) { void d.destroy(); return; }
      loaded = d;
      const sizes: Size[] = [];
      for (let n = 1; n <= d.numPages; n++) { const v = (await d.getPage(n)).getViewport({ scale: 1 }); sizes.push({ w: v.width, h: v.height }); if (cancelled) return; }
      setDoc(d); setBase(sizes); onPageCount?.(d.numPages);
    }).catch((e) => !cancelled && setError(String(e?.message ?? e)));
    return () => { cancelled = true; void loaded?.destroy(); };
  }, [url]); // eslint-disable-line react-hooks/exhaustive-deps

  // ---- Breite des Bereichs ----
  useLayoutEffect(() => {
    const el = scroller.current; if (!el) return;
    const measure = () => { setFitWidth(Math.max(300, el.clientWidth - 34)); setFitHeight(Math.max(200, el.clientHeight - 28)); };
    measure();
    const ro = new ResizeObserver(measure); ro.observe(el);
    return () => ro.disconnect();
  }, []);

  const widthPx = useCallback((i: number) => {
    const b = base[i]; if (!b) return 0;
    // „Füllen“: Hoch- und Querformat (Folien) nehmen dieselbe Breite – einheitlich und ruhig.
    // „Ganze Seite“: die Seite passt in Breite und Höhe in den Rahmen.
    return pageWidthPx(b, { w: fitWidth, h: fitHeight }, fit, zoom);
  }, [base, fitWidth, fitHeight, fit, zoom]);

  const pageTop = (i: number) => {
    const el = pageEls.current[i], sc = scroller.current;
    if (!el || !sc) return 0;
    return el.getBoundingClientRect().top - sc.getBoundingClientRect().top + sc.scrollTop;
  };
  const scrollToPage = useCallback((i: number, smooth = true) => {
    const sc = scroller.current; if (!sc || !pageEls.current[i]) return false;
    if (p.current.fit === "page") { setShown(clampPage(i, pageEls.current.length)); sc.scrollTop = 0; return true; }
    sc.scrollTo({ top: pageTop(i) - 14, behavior: smooth ? "smooth" : "auto" });
    return true;
  }, []);

  // ---- aktuelle Seite beim Scrollen ----
  useEffect(() => {
    const sc = scroller.current; if (!sc || fit === "page") return;
    const onScroll = () => {
      const mid = sc.scrollTop + sc.clientHeight * 0.3;
      let cur = 0;
      for (let i = 0; i < pageEls.current.length; i++) { if (pageTop(i) <= mid) cur = i; else break; }
      const top = pageTop(cur), h = pageEls.current[cur]?.offsetHeight || 1;
      anchor.current = { page: cur, frac: Math.max(0, (sc.scrollTop - top) / h) };
      if (cur !== current.current) { current.current = cur; onPage?.(cur); }
    };
    sc.addEventListener("scroll", onScroll, { passive: true });
    return () => sc.removeEventListener("scroll", onScroll);
  }, [doc, onPage, fit]);

  // ---- Zoom: Position halten ----
  useLayoutEffect(() => {
    const sc = scroller.current; if (!sc || !pageEls.current.length || fit === "page") return;
    const { page, frac } = anchor.current;
    const el = pageEls.current[page]; if (!el) return;
    sc.scrollTop = pageTop(page) + frac * el.offsetHeight;
  }, [zoom, fitWidth]); // eslint-disable-line react-hooks/exhaustive-deps

  // ---- Moduswechsel: dieselbe Seite bleibt stehen ----
  const lastFit = useRef(fit);
  useLayoutEffect(() => {
    if (lastFit.current === fit) return;
    lastFit.current = fit;
    const sc = scroller.current; if (!sc) return;
    if (fit === "page") { setShown(clampPage(current.current, pageEls.current.length)); sc.scrollTop = 0; }
    else requestAnimationFrame(() => scrollToPage(current.current, false));
  }, [fit, scrollToPage]);

  // ---- „Ganze Seite“: gezeigte Seite melden ----
  useEffect(() => {
    if (fit !== "page" || !doc) return;
    current.current = shown;
    onPage?.(shown);
  }, [fit, shown, doc]); // eslint-disable-line react-hooks/exhaustive-deps

  // ---- Sprung ----
  useEffect(() => {
    if (!jump || !doc) return;
    let n = 0;
    const tryJump = () => { if (!scrollToPage(jump.page) && n++ < 20) setTimeout(tryJump, 100); };
    tryJump();
  }, [jump?.token, doc]); // eslint-disable-line react-hooks/exhaustive-deps

  // ---- Tastatur: Pfeile blättern, Strg +/−/0 zoomt ----
  useEffect(() => {
    if (!keyboard) return;
    const h = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null;
      if (t && (t.closest("input, textarea, select, [contenteditable=true]") || t.isContentEditable)) return;
      if (!e.ctrlKey && !e.metaKey && !e.altKey && !e.shiftKey && (e.key === "ArrowRight" || e.key === "ArrowLeft")) {
        const total = pageEls.current.length; if (!total) return;
        e.preventDefault();
        scrollToPage(Math.min(total - 1, Math.max(0, current.current + (e.key === "ArrowRight" ? 1 : -1))));
      } else if ((e.ctrlKey || e.metaKey) && (e.key === "+" || e.key === "=")) { e.preventDefault(); onZoom?.(clampZoom(p.current.zoom! * 1.15)); }
      else if ((e.ctrlKey || e.metaKey) && (e.key === "-" || e.key === "_")) { e.preventDefault(); onZoom?.(clampZoom(p.current.zoom! / 1.15)); }
      else if ((e.ctrlKey || e.metaKey) && e.key === "0") { e.preventDefault(); onZoom?.(1); }
    };
    window.addEventListener("keydown", h);
    return () => window.removeEventListener("keydown", h);
  }, [keyboard, onZoom, scrollToPage]);

  // ---- Strg + Mausrad / Trackpad-Pinch zoomt ----
  useEffect(() => {
    const sc = scroller.current; if (!sc || !onZoom) return;
    const h = (e: WheelEvent) => {
      if (!e.ctrlKey) return;
      e.preventDefault();
      onZoom(clampZoom(p.current.zoom! * Math.exp(-e.deltaY * (e.deltaMode === 0 ? 0.0025 : 0.05))));
    };
    sc.addEventListener("wheel", h, { passive: false });
    return () => sc.removeEventListener("wheel", h);
  }, [onZoom, doc]);

  useEffect(() => { const n = props.newComment; if (n) setEditing({ pageIndex: n.pageIndex, x: n.x, y: n.y, text: "" }); }, [props.newComment?.token]); // eslint-disable-line react-hooks/exhaustive-deps

  // ---- Auswahl → Textmarker / Kommentar ----
  const onMouseUp = (e: React.MouseEvent) => {
    if (e.button !== 0) return;
    const host = scroller.current; if (!host) return;
    if (tool !== "highlight" && tool !== "comment") return;
    const parts = selectionByPage(host, pageEls.current);
    if (!parts.length) return;
    if (tool === "highlight") {
      for (const part of parts) props.onAddMark?.({ id: newID(), pageIndex: part.pageIndex, kind: "highlight", color, rects: part.rects, text: part.text || undefined, createdAt: nowISO() });
    } else {
      const first = parts[0], r = first.rects[0];
      setEditing({ pageIndex: first.pageIndex, x: Math.min(0.97, r.x + r.w), y: r.y, rects: first.rects, text: "" });
    }
    window.getSelection()?.removeAllRanges();
  };

  if (error) return <div className="empty"><div>PDF konnte nicht geladen werden.<div className="small muted">{error}</div></div></div>;
  return (
    <div className={`pdf-scroll tool-${tool}${fit === "page" ? " fit-page" : ""}`} ref={scroller} style={{ height: "100%" }} onMouseUp={onMouseUp}>
      {!doc && <div className="muted" style={{ textAlign: "center", padding: 30 }}>Lade …</div>}
      {doc && base.map((b, i) => (
        <PageView key={i} doc={doc} index={i} width={widthPx(i)} height={Math.floor(widthPx(i) * (b.h / b.w))} scroller={scroller}
          register={(el) => { if (el) pageEls.current[i] = el; }} hidden={fit === "page" && i !== shown}
          props={props} tool={tool} color={color} data={annotations} editing={editing} setEditing={setEditing} />
      ))}
    </div>
  );
}

// ---------------------------------------------------------------------------------------------

interface PageProps {
  doc: pdfjs.PDFDocumentProxy; index: number; width: number; height: number; scroller: React.RefObject<HTMLDivElement>;
  register: (el: HTMLElement | null) => void; hidden?: boolean; props: PdfViewerProps; tool: Tool; color: MarkColor; data?: DocAnnotations;
  editing: (CommentDraft & { text: string }) | null; setEditing: (e: (CommentDraft & { text: string }) | null) => void;
}

function PageView({ doc, index, width, height, scroller, register, hidden, props, tool, color, data, editing, setEditing }: PageProps) {
  const wrap = useRef<HTMLDivElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  const textHost = useRef<HTMLDivElement>(null);
  const [visible, setVisible] = useState(index < 2);
  const [stroke, setStroke] = useState<NPoint[] | null>(null);
  const strokeRef = useRef<NPoint[]>([]);
  const renderTask = useRef<pdfjs.RenderTask | null>(null);
  const downAt = useRef<{ x: number; y: number } | null>(null);
  const [drop, setDrop] = useState(false);
  const textTask = useRef<pdfjs.TextLayer | null>(null);

  useEffect(() => { register(wrap.current); }, [register]);
  useEffect(() => {
    const el = wrap.current, root = scroller.current; if (!el || !root) return;
    const io = new IntersectionObserver((es) => { for (const e of es) setVisible(e.isIntersecting); }, { root, rootMargin: "700px 0px" });
    io.observe(el);
    return () => io.disconnect();
  }, [scroller]);

  // Seite zeichnen (nur sichtbar; sonst Speicher freigeben)
  useEffect(() => {
    const c = canvas.current, host = textHost.current; if (!c || !host || !width) return;
    if (!visible) { renderTask.current?.cancel(); c.width = 1; c.height = 1; host.innerHTML = ""; textTask.current?.cancel(); return; }
    let cancelled = false;
    (async () => {
      const page = await doc.getPage(index + 1);
      if (cancelled) return;
      const base = page.getViewport({ scale: 1 });
      const scale = width / base.width;
      const dpr = Math.min(2, window.devicePixelRatio || 1);
      const vp = page.getViewport({ scale: scale * dpr });
      c.width = Math.floor(vp.width); c.height = Math.floor(vp.height);
      renderTask.current?.cancel();
      const task = page.render({ canvasContext: c.getContext("2d")!, viewport: vp });
      renderTask.current = task;
      task.promise.catch(() => { /* abgebrochen */ });
      // Textlayer (auswählbarer Text)
      host.innerHTML = "";
      host.style.setProperty("--scale-factor", String(scale));
      host.style.setProperty("--total-scale-factor", String(scale));
      try {
        const tl = new pdfjs.TextLayer({ textContentSource: page.streamTextContent(), container: host, viewport: page.getViewport({ scale }) });
        textTask.current = tl;
        await tl.render();
      } catch { /* Seite ohne Text */ }
    })();
    return () => { cancelled = true; renderTask.current?.cancel(); };
  }, [doc, index, width, visible]);

  const marks = useMemo(() => data?.marks.filter((m) => m.pageIndex === index) ?? [], [data, index]);
  const comments = useMemo(() => data?.comments.filter((c) => c.pageIndex === index) ?? [], [data, index]);
  const handnotes = useMemo(() => data?.handnotes.filter((h) => h.pageIndex === index) ?? [], [data, index]);
  const bookmarks = useMemo(() => data?.bookmarks.filter((b) => b.pageIndex === index) ?? [], [data, index]);

  const handnotePos = (h: Handnote, i: number): { x: number; y: number } => {
    const m = h.markID ? data?.marks.find((mk) => mk.id === h.markID && mk.rects?.length) : undefined;
    if (m?.rects) { const r = m.rects[m.rects.length - 1]; return { x: Math.min(0.975, r.x + r.w + 0.012), y: r.y }; }
    return { x: 0.972, y: 0.045 + i * 0.045 };
  };

  // ---- Zeigerwerkzeuge: Stift / Radierer ----
  const onPointerDown = (e: React.PointerEvent) => {
    if (e.button !== 0 || !wrap.current) return;
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    const pt = pointOf(e, wrap.current);
    if (tool === "pen") { strokeRef.current = [pt]; setStroke([pt]); }
    else if (tool === "eraser") eraseAt(pt);
  };
  const onPointerMove = (e: React.PointerEvent) => {
    if (!wrap.current || !(e.buttons & 1)) return;
    const pt = pointOf(e, wrap.current);
    if (tool === "pen" && strokeRef.current.length) { strokeRef.current.push(pt); setStroke([...strokeRef.current]); }
    else if (tool === "eraser") eraseAt(pt);
  };
  const onPointerUp = () => {
    if (tool === "pen" && strokeRef.current.length) {
      const pts = simplifyStroke(strokeRef.current);
      props.onAddMark?.({ id: newID(), pageIndex: index, kind: "pen", color, points: pts, width: 0.0034, createdAt: nowISO() });
    }
    strokeRef.current = []; setStroke(null);
  };
  const eraseAt = (pt: NPoint) => { const hit = marks.find((m) => hitMark(m, pt[0], pt[1])); if (hit) props.onRemoveMark?.(hit.id); };

  // ---- Kommentar per Klick (ohne Auswahl) ----
  const onMouseDown = (e: React.MouseEvent) => { downAt.current = { x: e.clientX, y: e.clientY }; };
  const onClick = (e: React.MouseEvent) => {
    if (tool !== "comment" || !wrap.current || !downAt.current) return;
    if ((e.target as HTMLElement).closest(".pin")) return;
    if (Math.hypot(e.clientX - downAt.current.x, e.clientY - downAt.current.y) > 4) return;
    if (window.getSelection() && !window.getSelection()!.isCollapsed) return;
    const [x, y] = pointOf(e, wrap.current);
    setEditing({ pageIndex: index, x, y, text: "" });
  };

  const onContextMenu = (e: React.MouseEvent) => {
    if (!wrap.current) return;
    e.preventDefault();
    const [x, y] = pointOf(e, wrap.current);
    const hit = [...marks].reverse().find((m) => hitMark(m, x, y));
    props.onContext?.({ pageIndex: index, x, y, clientX: e.clientX, clientY: e.clientY, markID: hit?.id });
  };

  const onDrop = (e: React.DragEvent) => {
    e.preventDefault(); setDrop(false);
    const paths = Array.from(e.dataTransfer.files).map((f) => pathForFile(f)).filter(Boolean);
    if (paths.length) props.onFiles?.(paths, index);
  };

  const isEditingHere = editing && editing.pageIndex === index;
  const commitComment = (text: string) => {
    if (!editing) return;
    const t = text.trim();
    if (!t && !editing.id) { setEditing(null); return; }
    if (!t && editing.id) props.onDeleteComment?.(editing.id); else props.onSaveComment?.(editing, t);
    setEditing(null);
  };

  return (
    <div ref={wrap} className={`pg${drop ? " drop" : ""}`} style={{ width, height, display: hidden ? "none" : undefined }} data-page={index}
      onMouseDown={onMouseDown} onClick={onClick} onContextMenu={onContextMenu}
      onDragOver={(e) => { if (props.onFiles && e.dataTransfer.types.includes("Files")) { e.preventDefault(); setDrop(true); } }}
      onDragLeave={() => setDrop(false)} onDrop={onDrop}>
      <canvas ref={canvas} className="pg-canvas" style={{ width, height }} />
      <svg className="pg-marks" width={width} height={height} viewBox={`0 0 ${width} ${height}`}>
        {marks.filter((m) => m.kind === "highlight").map((m) => (
          <g key={m.id} fill={COLOR_HEX[m.color]} className="hl">{m.rects?.map((r, i) => <rect key={i} x={r.x * width} y={r.y * height} width={r.w * width} height={r.h * height} rx={2} />)}</g>
        ))}
        {comments.filter((c) => c.rects?.length).map((c) => (
          <g key={c.id} className="cm-under">{c.rects!.map((r, i) => <line key={i} x1={r.x * width} x2={(r.x + r.w) * width} y1={(r.y + r.h) * height - 1} y2={(r.y + r.h) * height - 1} />)}</g>
        ))}
        {marks.filter((m) => m.kind === "pen").map((m) => (
          <path key={m.id} d={strokePath(m.points ?? [], width, height)} stroke={COLOR_HEX[m.color]} strokeWidth={(m.width ?? 0.0034) * width} fill="none" strokeLinecap="round" strokeLinejoin="round" />
        ))}
        {stroke && <path d={strokePath(stroke, width, height)} stroke={COLOR_HEX[color]} strokeWidth={0.0034 * width} fill="none" strokeLinecap="round" strokeLinejoin="round" />}
      </svg>
      <div ref={textHost} className="textLayer" />
      {(tool === "pen" || tool === "eraser") && <div className={`pg-capture ${tool}`} onPointerDown={onPointerDown} onPointerMove={onPointerMove} onPointerUp={onPointerUp} onPointerCancel={onPointerUp} />}
      {bookmarks.length > 0 && (
        <button className="pg-ribbon" title={bookmarks.map((b) => b.title).join(" · ")} onClick={(e) => props.onBookmarkClick?.(bookmarks[0].id, e)} aria-label="Lesezeichen">
          <svg width="18" height="26" viewBox="0 0 18 26"><path d="M1 1h16v23l-8-5.5L1 24z" fill="currentColor" /></svg>
        </button>
      )}
      {comments.map((c) => (
        <button key={c.id} className="pin comment" style={{ left: `${c.x * 100}%`, top: `${c.y * 100}%` }} title={c.text}
          onClick={(e) => { e.stopPropagation(); setEditing({ id: c.id, pageIndex: index, x: c.x, y: c.y, rects: c.rects, markID: c.markID, text: c.text }); }} aria-label="Kommentar">
          <svg width="12" height="12" viewBox="0 0 12 12"><path d="M1 1h10v7H5l-3 3V8H1z" fill="currentColor" /></svg>
        </button>
      ))}
      {handnotes.map((h, i) => {
        const pos = handnotePos(h, i);
        return (
          <button key={h.id} className="pin handnote" style={{ left: `${pos.x * 100}%`, top: `${pos.y * 100}%` }} title={`Mitschrift: ${h.title}`}
            onClick={(e) => { e.stopPropagation(); props.onOpenHandnote?.(h.id); }} aria-label="Mitschrift">
            <svg width="12" height="12" viewBox="0 0 12 12"><path d="M3 6.5l4.2-4.2a2 2 0 013 3L5.4 10.2A3.2 3.2 0 011 5.7l4.4-4.4" fill="none" stroke="currentColor" strokeWidth="1.2" strokeLinecap="round" /></svg>
          </button>
        );
      })}
      {isEditingHere && (
        <CommentEditor draft={editing!} onCommit={commitComment} onCancel={() => setEditing(null)}
          onDelete={editing!.id ? () => { props.onDeleteComment?.(editing!.id!); setEditing(null); } : undefined} />
      )}
    </div>
  );
}

function CommentEditor({ draft, onCommit, onCancel, onDelete }: { draft: CommentDraft & { text: string }; onCommit: (t: string) => void; onCancel: () => void; onDelete?: () => void }) {
  const [text, setText] = useState(draft.text);
  const ref = useRef<HTMLTextAreaElement>(null);
  useEffect(() => { ref.current?.focus(); }, []);
  const flip = draft.x > 0.62;
  return (
    <div className="cm-pop glass-card" style={{ left: `${draft.x * 100}%`, top: `calc(${draft.y * 100}% + 20px)`, transform: flip ? "translateX(-100%)" : undefined }}
      onMouseDown={(e) => e.stopPropagation()} onMouseUp={(e) => e.stopPropagation()} onClick={(e) => e.stopPropagation()} onContextMenu={(e) => e.stopPropagation()}>
      <textarea ref={ref} value={text} placeholder="Kommentar …" rows={3} onChange={(e) => setText(e.target.value)}
        onKeyDown={(e) => { if (e.key === "Escape") onCancel(); if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) onCommit(text); e.stopPropagation(); }} />
      <div className="cm-actions">
        {onDelete && <button className="btn small danger" onClick={onDelete}>Löschen</button>}
        <span className="grow" />
        <button className="btn small" onClick={onCancel}>Abbrechen</button>
        <button className="btn small primary" onClick={() => onCommit(text)}>Speichern</button>
      </div>
    </div>
  );
}

export type { Comment };
