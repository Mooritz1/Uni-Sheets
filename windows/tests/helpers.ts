// Minimaler PDF-Generator für Tests (keine Abhängigkeiten, keine Test-PDFs im Repo).
export interface PdfLine { text: string; size?: number; bold?: boolean }
/** Seite mit Grafik: Rasterbild (Anteil der Seitenbreite/-höhe) und/oder gezeichnete Linien (Diagramm). */
export interface PdfPage { lines: PdfLine[]; image?: { x: number; y: number; w: number; h: number }; lines2D?: number }
export function makePDF(input: (PdfLine[] | PdfPage)[], landscape = false): Buffer {
  const pages: PdfPage[] = input.map((p) => (Array.isArray(p) ? { lines: p } : p));
  const objs: string[] = [];
  const add = (s: string) => { objs.push(s); return objs.length; };
  add("<< /Type /Catalog /Pages 2 0 R >>");
  add("PAGES");
  add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>");
  add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>");
  const W = landscape ? 792 : 612, H = landscape ? 612 : 792;
  const kids: number[] = [];
  // 2 × 2 Pixel RGB als Bild-XObject (für Seiten mit Abbildung).
  const img = add(`<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 12 >>\nstream\n${String.fromCharCode(255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 0)}\nendstream`);
  for (const { lines, image, lines2D } of pages) {
    let y = H - 60;
    let stream = "";
    if (image) stream += `q ${image.w * W} 0 0 ${image.h * H} ${image.x * W} ${image.y * H} cm /Im1 Do Q\n`;
    for (let i = 0; i < (lines2D ?? 0); i++) stream += `${50 + (i % 20) * 10} 100 m ${60 + (i % 20) * 10} ${150 + i} l S\n`;
    for (const l of lines) {
      const size = l.size ?? 12;
      const t = l.text.replace(/[\\()]/g, "\\$&").replace(/[^\x20-\x7e]/g, (c) => "\\" + c.charCodeAt(0).toString(8).padStart(3, "0"));
      stream += `BT /${l.bold ? "F2" : "F1"} ${size} Tf 50 ${y} Td (${t}) Tj ET\n`;
      y -= size * 1.5;
    }
    const content = add(`<< /Length ${stream.length} >>\nstream\n${stream}endstream`);
    kids.push(add(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${W} ${H}] /Contents ${content} 0 R /Resources << /Font << /F1 3 0 R /F2 4 0 R >> /XObject << /Im1 ${img} 0 R >> >> >>`));
  }
  objs[1] = `<< /Type /Pages /Kids [${kids.map((k) => `${k} 0 R`).join(" ")}] /Count ${kids.length} >>`;
  let out = "%PDF-1.4\n";
  const offsets: number[] = [];
  objs.forEach((o, i) => { offsets.push(out.length); out += `${i + 1} 0 obj\n${o}\nendobj\n`; });
  const xref = out.length;
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n` + offsets.map((o) => `${String(o).padStart(10, "0")} 00000 n \n`).join("");
  out += `trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF`;
  return Buffer.from(out, "latin1");
}
