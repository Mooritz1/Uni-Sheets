// Minimaler PDF-Generator für Tests (keine Abhängigkeiten, keine Test-PDFs im Repo).
export interface PdfLine { text: string; size?: number; bold?: boolean }
export function makePDF(pages: PdfLine[][], landscape = false): Buffer {
  const objs: string[] = [];
  const add = (s: string) => { objs.push(s); return objs.length; };
  add("<< /Type /Catalog /Pages 2 0 R >>");
  add("PAGES");
  add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>");
  add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>");
  const W = landscape ? 792 : 612, H = landscape ? 612 : 792;
  const kids: number[] = [];
  for (const lines of pages) {
    let y = H - 60;
    let stream = "";
    for (const l of lines) {
      const size = l.size ?? 12;
      const t = l.text.replace(/[\\()]/g, "\\$&").replace(/[^\x20-\x7e]/g, (c) => "\\" + c.charCodeAt(0).toString(8).padStart(3, "0"));
      stream += `BT /${l.bold ? "F2" : "F1"} ${size} Tf 50 ${y} Td (${t}) Tj ET\n`;
      y -= size * 1.5;
    }
    const content = add(`<< /Length ${stream.length} >>\nstream\n${stream}endstream`);
    kids.push(add(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${W} ${H}] /Contents ${content} 0 R /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> >>`));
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
