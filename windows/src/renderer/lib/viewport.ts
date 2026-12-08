// Zoom und Verschieben des Start-Canvas (reine Mathematik, Port-Gegenstück: CanvasViewport.swift).
// Welt = Koordinaten der Bubble-Physik in Pixeln bei 100 %. Bildschirm = Welt * zoom + pan.

export interface View { zoom: number; panX: number; panY: number }
export interface Point { x: number; y: number }

export const MIN_ZOOM = 0.3;
export const MAX_ZOOM = 2.5;
export const ZOOM_STEP = 1.2;
export const IDENTITY: View = { zoom: 1, panX: 0, panY: 0 };

export const clampZoom = (z: number) => Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, Number.isFinite(z) ? z : 1));

export const toWorld = (v: View, p: Point): Point => ({ x: (p.x - v.panX) / v.zoom, y: (p.y - v.panY) / v.zoom });
export const toScreen = (v: View, p: Point): Point => ({ x: p.x * v.zoom + v.panX, y: p.y * v.zoom + v.panY });

/** Zoomt um `factor`, wobei der Bildschirmpunkt `at` an derselben Weltstelle bleibt. */
export function zoomAt(v: View, factor: number, at: Point): View {
  const zoom = clampZoom(v.zoom * factor);
  const w = toWorld(v, at);
  return { zoom, panX: at.x - w.x * zoom, panY: at.y - w.y * zoom };
}

/** Passt ein Welt-Rechteck mit Rand in die Fläche ein (höchstens 100 %). */
export function fitView(bounds: { minX: number; minY: number; maxX: number; maxY: number }, size: { w: number; h: number }, margin = 40, top = 56): View {
  const bw = Math.max(1, bounds.maxX - bounds.minX), bh = Math.max(1, bounds.maxY - bounds.minY);
  const availW = Math.max(1, size.w - 2 * margin), availH = Math.max(1, size.h - top - 2 * margin);
  const zoom = clampZoom(Math.min(1, availW / bw, availH / bh));
  const cx = (bounds.minX + bounds.maxX) / 2, cy = (bounds.minY + bounds.maxY) / 2;
  return { zoom, panX: size.w / 2 - cx * zoom, panY: top + (size.h - top) / 2 - cy * zoom };
}

/** Gespeicherte Form: Verschiebung relativ zur Fenstergröße, damit sie andere Fenstergrößen übersteht. */
export interface StoredView { zoom: number; x: number; y: number }
export const storeView = (v: View, size: { w: number; h: number }): StoredView =>
  ({ zoom: v.zoom, x: v.panX / Math.max(1, size.w), y: v.panY / Math.max(1, size.h) });
export const restoreView = (s: StoredView | null | undefined, size: { w: number; h: number }): View =>
  s ? { zoom: clampZoom(s.zoom), panX: (Number.isFinite(s.x) ? s.x : 0) * size.w, panY: (Number.isFinite(s.y) ? s.y : 0) * size.h } : IDENTITY;
