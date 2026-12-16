import fs from "node:fs";
import path from "node:path";
import JSZip from "jszip";
import type { ExtractedDocument, ExtractedPage, PageGraphics, TextLine } from "../core/analysis/extracted";
import type { DocumentFileType } from "../core/types";

// pdfjs-dist 4.x ist ESM: nativer dynamischer Import (Node16-Modulmodus erhält `import()` in CommonJS).
const dynamicImport = (s: string): Promise<any> => import(s);
let pdfjsPromise: Promise<any> | null = null;
export function resolveModuleDir(name: string): string {
  let dir = path.dirname(require.resolve(`${name}/package.json`));
  return dir.replace("app.asar" + path.sep, "app.asar.unpacked" + path.sep).replace("app.asar/", "app.asar.unpacked/");
}
async function pdfjs() {
  pdfjsPromise ??= dynamicImport("file://" + path.join(resolveModuleDir("pdfjs-dist"), "legacy/build/pdf.mjs").replace(/\\/g, "/"));
  return pdfjsPromise;
}

const MIN_CHARS_FOR_TEXT = 25;

export interface ExtractOptions { ocr: boolean }

export async function extract(filePath: string, type: DocumentFileType, opts: ExtractOptions = { ocr: true }): Promise<ExtractedDocument> {
  switch (type) {
    case "pdf": return extractPDF(filePath, opts);
    case "docx": return extractDOCX(filePath);
    case "pptx": return extractPPTX(filePath);
    case "image": return extractImage(filePath, opts);
  }
}

// ---------- PDF ----------
interface Item { str: string; x: number; y: number; size: number; bold: boolean; width: number }

export function groupItemsIntoLines(items: Item[]): TextLine[] {
  const sorted = [...items].filter((i) => i.str.trim() !== "" || i.str === " ").sort((a, b) => b.y - a.y || a.x - b.x);
  const rows: Item[][] = [];
  for (const it of sorted) {
    const row = rows.find((r) => Math.abs(r[0].y - it.y) <= Math.max(2, it.size * 0.35));
    if (row) row.push(it); else rows.push([it]);
  }
  rows.sort((a, b) => b[0].y - a[0].y);
  const lines: TextLine[] = [];
  for (const row of rows) {
    row.sort((a, b) => a.x - b.x);
    let text = "";
    let prevEnd = -1;
    for (const it of row) {
      if (prevEnd >= 0 && it.x - prevEnd > it.size * 0.2 && !text.endsWith(" ") && !it.str.startsWith(" ")) text += " ";
      text += it.str;
      prevEnd = it.x + it.width;
    }
    text = text.replace(/\s+/g, " ").trim();
    if (!text) continue;
    const weight = new Map<number, number>();
    let boldChars = 0, chars = 0;
    for (const it of row) { const k = Math.round(it.size * 2) / 2; weight.set(k, (weight.get(k) ?? 0) + it.str.length); chars += it.str.length; if (it.bold) boldChars += it.str.length; }
    const size = [...weight].sort((a, b) => b[1] - a[1])[0][0];
    lines.push({ text, fontSize: size, isBold: chars > 0 && boldChars / chars >= 0.6 });
  }
  return lines;
}

/**
 * Wie viel Grafik eine Seite enthält (Spiegel: `PDFGraphicsScanner` auf dem Mac): Fläche der Rasterbilder als Anteil
 * der Seite (Bilder unter 4 % = Logos zählen nicht, seitenfüllende Hintergründe über 85 % auch nicht) und Zahl der
 * gezeichneten Pfade (Linien und Flächen von Diagrammen, Schaltplänen, Tabellen).
 */
export function pageGraphics(opList: { fnArray: number[]; argsArray: any[] }, OPS: Record<string, number>, view: number[]): PageGraphics {
  const pageArea = Math.abs((view[2] - view[0]) * (view[3] - view[1])) || 1;
  type M = [number, number, number, number, number, number];
  const mul = (m: M, t: number[]): M => [
    t[0] * m[0] + t[1] * m[2], t[0] * m[1] + t[1] * m[3], t[2] * m[0] + t[3] * m[2], t[2] * m[1] + t[3] * m[3],
    t[4] * m[0] + t[5] * m[2] + m[4], t[4] * m[1] + t[5] * m[3] + m[5]];
  let ctm: M = [1, 0, 0, 1, 0, 0];
  const stack: M[] = [];
  const images = new Set([OPS.paintImageXObject, OPS.paintInlineImageXObject, OPS.paintImageMaskXObject, OPS.paintImageXObjectRepeat, OPS.paintInlineImageXObjectGroup].filter((x) => x != null));
  const paints = new Set([OPS.stroke, OPS.closeStroke, OPS.fill, OPS.eoFill, OPS.fillStroke, OPS.eoFillStroke, OPS.closeFillStroke, OPS.closeEOFillStroke].filter((x) => x != null));
  let imageArea = 0, paths = 0;
  for (let i = 0; i < opList.fnArray.length; i++) {
    const fn = opList.fnArray[i], args = opList.argsArray[i];
    if (fn === OPS.save) stack.push(ctm);
    else if (fn === OPS.restore) ctm = stack.pop() ?? ctm;
    else if (fn === OPS.transform && args) ctm = mul(ctm, args);
    else if (fn === OPS.paintFormXObjectBegin) { stack.push(ctm); if (Array.isArray(args?.[0]) && args[0].length === 6) ctm = mul(ctm, args[0]); }
    else if (fn === OPS.paintFormXObjectEnd) ctm = stack.pop() ?? ctm;
    else if (images.has(fn)) {
      const a = Math.abs(ctm[0] * ctm[3] - ctm[1] * ctm[2]) / pageArea;
      if (a >= 0.04 && a <= 0.85) imageArea += a;
    } else if (paints.has(fn)) paths++;
  }
  return { imageArea: Math.min(1, imageArea), paths };
}

async function extractPDF(filePath: string, opts: ExtractOptions): Promise<ExtractedDocument> {
  const lib = await pdfjs();
  const data = new Uint8Array(fs.readFileSync(filePath));
  const doc = await lib.getDocument({
    data, useSystemFonts: true, disableFontFace: true, isEvalSupported: false,
    standardFontDataUrl: path.join(resolveModuleDir("pdfjs-dist"), "standard_fonts") + path.sep,
    cMapUrl: path.join(resolveModuleDir("pdfjs-dist"), "cmaps") + path.sep, cMapPacked: true,
  }).promise;
  const pages: ExtractedPage[] = [];
  let metadataTitle: string | null = null;
  try { const meta = await doc.getMetadata(); metadataTitle = meta?.info?.Title ?? null; } catch { /* ignore */ }
  for (let n = 1; n <= doc.numPages; n++) {
    const page = await doc.getPage(n);
    const viewport = page.getViewport({ scale: 1 });
    let graphics: PageGraphics | undefined;
    try { graphics = pageGraphics(await page.getOperatorList(), lib.OPS, page.view); } catch { /* Schriftinfos optional */ }
    const content = await page.getTextContent();
    const fontCache = new Map<string, string>();
    const realFontName = (id: string): string => {
      let n = fontCache.get(id);
      if (n === undefined) {
        try { const f = page.commonObjs.get(id); n = `${f?.name ?? ""} ${f?.bold ? "bold" : ""}`; } catch { n = ""; }
        fontCache.set(id, n);
      }
      return n;
    };
    const styles = content.styles ?? {};
    const items: Item[] = [];
    for (const it of content.items) {
      if (!("str" in it)) continue;
      const t = it.transform as number[];
      const size = Math.hypot(t[0], t[1]) || it.height || 12;
      const fam: string = styles[it.fontName]?.fontFamily ?? "";
      const name: string = realFontName(it.fontName ?? "") + " " + fam;
      items.push({ str: it.str, x: t[4], y: t[5], size, width: it.width ?? 0, bold: /bold|black|heavy|semibold|demi/i.test(name) });
    }
    let lines = groupItemsIntoLines(items);
    let usedOCR = false;
    const chars = lines.reduce((s, l) => s + l.text.length, 0);
    if (chars < MIN_CHARS_FOR_TEXT && opts.ocr) {
      const ocr = await ocrPDFPage(doc, page).catch(() => null);
      if (ocr?.length) { lines = ocr; usedOCR = true; }
    }
    pages.push({ index: n - 1, lines, usedOCR, isLandscape: viewport.width > viewport.height, ...(graphics ? { graphics } : {}) });
    page.cleanup();
  }
  try { await markOutline(doc, pages); } catch { /* optional */ }
  await doc.destroy();
  return { pages, metadataTitle };
}

async function markOutline(doc: any, pages: ExtractedPage[]) {
  const outline = await doc.getOutline();
  if (!outline) return;
  const visit = async (nodes: any[], depth: number) => {
    for (const node of nodes) {
      try {
        let dest = node.dest;
        if (typeof dest === "string") dest = await doc.getDestination(dest);
        if (Array.isArray(dest) && dest[0]) {
          const pi = await doc.getPageIndex(dest[0]);
          const title = String(node.title ?? "").replace(/\s+/g, " ").trim().toLowerCase();
          const line = pages[pi]?.lines.find((l) => l.text.toLowerCase() === title);
          if (line && title) line.outlineLevel = Math.min(2, depth);
        }
      } catch { /* ignore broken destination */ }
      if (node.items?.length) await visit(node.items, depth + 1);
    }
  };
  await visit(outline, 0);
}

// ---------- OCR ----------
let workerPromise: Promise<any> | null = null;
let ocrLangDir = path.join(require("node:os").tmpdir(), "unisheets-ocr");
export function setOcrLangDir(dir: string) { ocrLangDir = dir; }
function prepareLangDir(): string {
  fs.mkdirSync(ocrLangDir, { recursive: true });
  for (const lang of ["deu", "eng"]) {
    // Als Cache-Datei ablegen (Inhalt bleibt gzip, tesseract entpackt anhand der Magic Bytes).
    // Unter Electron hält tesseract.js jeden `langPath` für eine URL (env "electron" ≠ "node")
    // und scheitert an Windows-Pfaden mit "Only absolute URLs are supported". Der Cache wird
    // dagegen immer per fs gelesen.
    const target = path.join(ocrLangDir, `${lang}.traineddata`);
    if (!fs.existsSync(target)) fs.copyFileSync(path.join(resolveModuleDir(`@tesseract.js-data/${lang === "eng" ? "eng" : "deu"}`), "4.0.0_best_int", `${lang}.traineddata.gz`), target);
  }
  return ocrLangDir;
}
async function ocrWorker() {
  workerPromise ??= (async () => {
    const { createWorker } = await import("tesseract.js");
    // Sprachdaten liegen lokal im Paket (offline); gemeinsames Verzeichnis für deu + eng.
    const dir = prepareLangDir().replace(/\\/g, "/");
    // errorHandler: ohne ihn wirft tesseract.js bei jedem fehlgeschlagenen Job zusätzlich eine
    // unbehandelte Exception, die den ganzen Hauptprozess beendet. Der Fehler kommt ohnehin
    // als abgelehntes Promise beim Aufrufer an.
    return createWorker(["deu", "eng"], 1, { cachePath: dir, langPath: dir, cacheMethod: "readOnly", gzip: true, errorHandler: () => {} } as any);
  })();
  workerPromise.catch(() => { workerPromise = null; });
  return workerPromise;
}
export async function shutdownOCR() { if (workerPromise) { const w = await workerPromise.catch(() => null); await w?.terminate(); workerPromise = null; } }

/** Höchstdauer für eine OCR-Seite (ms). */
export const OCR_TIMEOUT_MS = 90_000;

async function recognize(png: Buffer, width: number, height: number): Promise<TextLine[]> {
  const worker = await ocrWorker();
  // Höchstdauer je Seite: bei einem Hänger Worker beenden (wird beim nächsten Aufruf neu gestartet) und Seite überspringen.
  let timer: NodeJS.Timeout | undefined;
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => { void shutdownOCR(); reject(new Error("OCR-Zeitüberschreitung")); }, OCR_TIMEOUT_MS);
  });
  const { data } = await Promise.race([worker.recognize(png, {}, { blocks: true }), timeout]).finally(() => clearTimeout(timer));
  const lines: TextLine[] = [];
  for (const block of data.blocks ?? []) for (const para of block.paragraphs ?? []) for (const line of para.lines ?? []) {
    const text = String(line.text ?? "").replace(/\s+/g, " ").trim();
    if (!text) continue;
    const h = (line.bbox?.y1 ?? 0) - (line.bbox?.y0 ?? 0);
    lines.push({ text, fontSize: Math.max(6, h * (792 / Math.max(height, 1)) * 0.75), isBold: false });
  }
  void width;
  return lines;
}

async function ocrPDFPage(doc: any, page: any): Promise<TextLine[]> {
  // Canvas über die Factory von pdf.js anlegen. Ein selbst erzeugter @napi-rs/canvas mit
  // `canvasContext` führt unter Windows/Electron reproduzierbar zu Heap-Beschädigung
  // (0xC0000374) und reißt den ganzen Prozess mit.
  const viewport = page.getViewport({ scale: 2 });
  const factory = doc.canvasFactory;
  const cc = factory.create(Math.ceil(viewport.width), Math.ceil(viewport.height));
  try {
    await page.render({ canvasContext: cc.context, viewport }).promise;
    return await recognize(cc.canvas.toBuffer("image/png"), cc.canvas.width, cc.canvas.height);
  } finally {
    factory.destroy(cc);
  }
}

// ---------- Lokale KI: Seitenbilder ----------
/** Längste Kante der Seitenbilder für die KI (Pixel). Groß genug für Formeln, klein genug für schnelle Modelle. */
export const AI_IMAGE_MAX_SIDE = 1280;

/** JPEG aus einem Canvas (@napi-rs/canvas: `encode`, sonst `toBuffer`). */
async function jpeg(canvas: any): Promise<Buffer> {
  if (typeof canvas.encode === "function") return Buffer.from(await canvas.encode("jpeg", 78));
  return canvas.toBuffer("image/jpeg", 78);
}

/** Rendert die angegebenen Seiten (0-basiert) einer PDF bzw. eine Bilddatei als JPEG (Base64) für die lokale KI. */
export async function renderForAI(filePath: string, type: DocumentFileType, pageIndexes: number[], maxSide = AI_IMAGE_MAX_SIDE): Promise<{ page: number; data: string }[]> {
  if (type === "image") {
    const { loadImage, createCanvas } = await import("@napi-rs/canvas");
    const img = await loadImage(fs.readFileSync(filePath));
    const scale = Math.min(1, maxSide / Math.max(img.width, img.height));
    const c = createCanvas(Math.max(1, Math.round(img.width * scale)), Math.max(1, Math.round(img.height * scale)));
    const ctx = c.getContext("2d");
    ctx.fillStyle = "#fff"; ctx.fillRect(0, 0, c.width, c.height);
    ctx.drawImage(img, 0, 0, c.width, c.height);
    return [{ page: 0, data: (await jpeg(c)).toString("base64") }];
  }
  if (type !== "pdf" || !pageIndexes.length) return [];
  const lib = await pdfjs();
  const doc = await lib.getDocument({
    data: new Uint8Array(fs.readFileSync(filePath)), useSystemFonts: false, disableFontFace: true, isEvalSupported: false,
    standardFontDataUrl: path.join(resolveModuleDir("pdfjs-dist"), "standard_fonts") + path.sep,
    cMapUrl: path.join(resolveModuleDir("pdfjs-dist"), "cmaps") + path.sep, cMapPacked: true,
  }).promise;
  const out: { page: number; data: string }[] = [];
  try {
    for (const pi of pageIndexes) {
      if (pi < 0 || pi >= doc.numPages) continue;
      const page = await doc.getPage(pi + 1);
      const base = page.getViewport({ scale: 1 });
      const viewport = page.getViewport({ scale: Math.min(3, maxSide / Math.max(base.width, base.height)) });
      // Canvas über die Factory von pdf.js (siehe ocrPDFPage).
      const factory = doc.canvasFactory;
      const cc = factory.create(Math.ceil(viewport.width), Math.ceil(viewport.height));
      try {
        cc.context.fillStyle = "#fff"; cc.context.fillRect(0, 0, cc.canvas.width, cc.canvas.height);
        await page.render({ canvasContext: cc.context, viewport }).promise;
        out.push({ page: pi, data: (await jpeg(cc.canvas)).toString("base64") });
      } catch { /* Seite überspringen */ } finally { factory.destroy(cc); page.cleanup(); }
    }
  } finally { await doc.destroy(); }
  return out;
}

async function extractImage(filePath: string, opts: ExtractOptions): Promise<ExtractedDocument> {
  if (!opts.ocr) return { pages: [{ index: 0, lines: [], usedOCR: false, isLandscape: true }] };
  const buf = fs.readFileSync(filePath);
  const { loadImage } = await import("@napi-rs/canvas");
  const img = await loadImage(buf);
  const lines = await recognize(buf, img.width, img.height);
  return { pages: [{ index: 0, lines, usedOCR: true, isLandscape: img.width >= img.height }] };
}

// ---------- Office ----------
const decode = (s: string) => s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, "&");

async function extractDOCX(filePath: string): Promise<ExtractedDocument> {
  const zip = await JSZip.loadAsync(fs.readFileSync(filePath));
  const xml = await zip.file("word/document.xml")?.async("string");
  if (!xml) throw new Error("DOCX ohne Inhalt");
  const stylesXml = (await zip.file("word/styles.xml")?.async("string")) ?? "";
  const headingStyles = new Map<string, number>();
  for (const m of stylesXml.matchAll(/<w:style [^>]*w:styleId="([^"]+)"[^>]*>[\s\S]*?<w:name w:val="([^"]+)"/g)) {
    const h = /^(?:heading|überschrift)\s*(\d)$/i.exec(m[2]); if (h) headingStyles.set(m[1], parseInt(h[1], 10) - 1);
  }
  const lines: TextLine[] = [];
  for (const p of xml.matchAll(/<w:p[ >][\s\S]*?<\/w:p>/g)) {
    const para = p[0];
    const text = decode([...para.matchAll(/<w:t[^>]*>([^<]*)<\/w:t>/g)].map((t) => t[1]).join("")).trim();
    if (!text) continue;
    const style = /<w:pStyle w:val="([^"]+)"/.exec(para)?.[1];
    const level = style !== undefined ? headingStyles.get(style) ?? (/^(title|titel)$/i.test(style) ? 0 : undefined) : undefined;
    const sz = /<w:sz w:val="(\d+)"/.exec(para);
    const size = level !== undefined ? 20 - level * 2 : sz ? parseInt(sz[1], 10) / 2 : 11;
    lines.push({ text, fontSize: size, isBold: /<w:b\/>|<w:b w:val="1"/.test(para), outlineLevel: level, isMarkedTitle: style !== undefined && /^(title|titel)$/i.test(style) });
  }
  // Seiten à 45 Zeilen (DOCX hat keine festen Seiten).
  const pages: ExtractedPage[] = [];
  for (let i = 0; i < lines.length; i += 45) pages.push({ index: pages.length, lines: lines.slice(i, i + 45), usedOCR: false, isLandscape: false });
  return { pages: pages.length ? pages : [{ index: 0, lines: [], usedOCR: false, isLandscape: false }], metadataTitle: null };
}

async function extractPPTX(filePath: string): Promise<ExtractedDocument> {
  const zip = await JSZip.loadAsync(fs.readFileSync(filePath));
  const slideFiles = Object.keys(zip.files).filter((f) => /^ppt\/slides\/slide\d+\.xml$/.test(f))
    .sort((a, b) => parseInt(a.match(/(\d+)/)![1], 10) - parseInt(b.match(/(\d+)/)![1], 10));
  const pages: ExtractedPage[] = [];
  for (const f of slideFiles) {
    const xml = await zip.file(f)!.async("string");
    const lines: TextLine[] = [];
    for (const sp of xml.matchAll(/<p:sp>[\s\S]*?<\/p:sp>/g)) {
      const isTitle = /<p:ph[^>]*type="(title|ctrTitle)"/.test(sp[0]);
      for (const para of sp[0].matchAll(/<a:p>[\s\S]*?<\/a:p>/g)) {
        const text = decode([...para[0].matchAll(/<a:t>([^<]*)<\/a:t>/g)].map((t) => t[1]).join("")).trim();
        if (!text) continue;
        lines.push({ text, fontSize: isTitle ? 28 : 16, isBold: isTitle, isMarkedTitle: isTitle });
      }
    }
    pages.push({ index: pages.length, lines, usedOCR: false, isLandscape: true });
  }
  return { pages: pages.length ? pages : [{ index: 0, lines: [], usedOCR: false, isLandscape: true }], metadataTitle: null };
}
