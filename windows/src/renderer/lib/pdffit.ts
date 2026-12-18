/** Anzeigemodus des PDF-Viewers: „Füllen“ (Breite füllt den Rahmen) oder „Ganze Seite“ (eine Seite, vollständig sichtbar). */
export type FitMode = "width" | "page";

export const FIT_KEY = "uni-sheets.viewerFit";

/** Unbekannte/fehlende Werte ergeben „Füllen“ (bisheriges Verhalten). */
export const parseFit = (raw: string | null | undefined): FitMode => (raw === "page" ? "page" : "width");

export interface Box { w: number; h: number }

/**
 * Breite einer Seite in Pixeln. `zoom` = 1 bedeutet: genau die Einpassung des Modus.
 * - „width“: alle Seiten so breit wie der Rahmen (Hoch- und Querformat einheitlich, ruhig).
 * - „page“: die ganze Seite passt in Breite UND Höhe in den Rahmen.
 */
export function pageWidthPx(page: Box, avail: Box, fit: FitMode, zoom: number): number {
  if (!(page.w > 0) || !(page.h > 0)) return 0;
  const scale = fit === "page" ? Math.min(avail.w / page.w, avail.h / page.h) : avail.w / page.w;
  return Math.floor(page.w * scale * zoom);
}

/** Ziel-Seite beim Blättern, begrenzt auf den gültigen Bereich. */
export const clampPage = (page: number, count: number): number => Math.min(Math.max(0, count - 1), Math.max(0, Math.floor(page)));
