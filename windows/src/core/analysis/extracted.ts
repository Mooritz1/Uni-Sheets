export interface TextLine { text: string; fontSize: number; isBold: boolean; isMarkedTitle?: boolean; outlineLevel?: number }
/** Grafik auf einer PDF-Seite: Anteil der Seitenfläche mit Rasterbildern und Zahl gezeichneter Pfade (Diagramme, Schaltpläne, Tabellen). */
export interface PageGraphics { imageArea: number; paths: number }
export interface ExtractedPage { index: number; lines: TextLine[]; usedOCR: boolean; isLandscape: boolean; graphics?: PageGraphics }
export interface ExtractedDocument { pages: ExtractedPage[]; metadataTitle?: string | null }

export const trimmed = (l: TextLine) => l.text.trim();
export const plainText = (p: ExtractedPage) => p.lines.map((l) => l.text).join("\n");
export const looksLikeSlides = (d: ExtractedDocument) => d.pages.length > 0 && d.pages.filter((p) => p.isLandscape).length * 2 > d.pages.length;
export const usedOCR = (d: ExtractedDocument) => d.pages.some((p) => p.usedOCR);

export interface TextPosition { page: number; line: number }
export const posLess = (a: TextPosition, b: TextPosition) => a.page < b.page || (a.page === b.page && a.line < b.line);
export const posLE = (a: TextPosition, b: TextPosition) => !posLess(b, a);
export const posKey = (p: TextPosition) => `${p.page}:${p.line}`;
export const posEq = (a: TextPosition, b: TextPosition) => a.page === b.page && a.line === b.line;
