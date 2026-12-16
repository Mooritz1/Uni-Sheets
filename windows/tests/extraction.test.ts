import { describe, expect, it, afterAll } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import JSZip from "jszip";
import { extract, renderForAI, shutdownOCR, setOcrLangDir } from "../src/main/extraction";
import { buildDocument } from "../src/core/analysis/analyzer";
import { analyzeFile } from "../src/main/extraction-client";
import { makePDF } from "./helpers";

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-ex-"));
setOcrLangDir(path.join(tmp, "ocr"));
afterAll(async () => { await shutdownOCR(); });

describe("Extraktion", () => {
  it("liest PDF-Text mit Schriftgrößen und findet Überschriften", async () => {
    const file = path.join(tmp, "VL2_Regelungstechnik.pdf");
    fs.writeFileSync(file, makePDF([
      [{ text: "1 Grundlagen der Regelung", size: 20, bold: true }, { text: "Ein Regelkreis ist ein geschlossener Wirkungskreis aus Strecke und Regler.", size: 11 },
       { text: "Die Regelabweichung ergibt sich aus Sollwert und Istwert des Systems.", size: 11 }, { text: "Der Regler bestimmt die Stellgroesse aus der Regelabweichung.", size: 11 }],
      [{ text: "2 PID-Regler", size: 20, bold: true }, { text: "Der PID-Regler kombiniert Proportional-, Integral- und Differentialanteil.", size: 11 },
       { text: "u = Kp * e", size: 11 }, { text: "Der Integralanteil beseitigt bleibende Regelabweichungen vollstaendig.", size: 11 }],
    ]));
    const ex = await extract(file, "pdf");
    expect(ex.pages).toHaveLength(2);
    expect(ex.pages[0].lines[0].fontSize).toBeCloseTo(20, 0);
    expect(ex.pages[0].lines[0].isBold).toBe(true);
    const doc = buildDocument({ extracted: ex, fileName: "VL2_Regelungstechnik.pdf", relativePath: "VL2_Regelungstechnik.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 } });
    expect(doc.title).toBe("1 Grundlagen der Regelung");
    expect(doc.topics.map((t) => t.title)).toContain("2 PID-Regler");
    expect(doc.notes?.definitions.some((d) => /Regelkreis/.test(d.term))).toBe(true);
    expect(doc.sequenceNumber).toBe(2);
  }, 30000);

  it("liest DOCX und PPTX", async () => {
    const z = new JSZip();
    z.file("word/document.xml", `<w:document><w:body><w:p><w:pPr><w:pStyle w:val="Title"/></w:pPr><w:r><w:t>Mein Titel</w:t></w:r></w:p><w:p><w:r><w:t>Ein Absatz Text.</w:t></w:r></w:p></w:body></w:document>`);
    const docx = path.join(tmp, "a.docx");
    fs.writeFileSync(docx, await z.generateAsync({ type: "nodebuffer" }));
    const d = await extract(docx, "docx");
    expect(d.pages[0].lines.map((l) => l.text)).toEqual(["Mein Titel", "Ein Absatz Text."]);
    const p = new JSZip();
    p.file("ppt/slides/slide1.xml", `<p:sld><p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><a:p><a:r><a:t>Folientitel</a:t></a:r></a:p></p:sp></p:sld>`);
    const pptx = path.join(tmp, "a.pptx");
    fs.writeFileSync(pptx, await p.generateAsync({ type: "nodebuffer" }));
    const s = await extract(pptx, "pptx");
    expect(s.pages[0].lines[0]).toMatchObject({ text: "Folientitel", isMarkedTitle: true });
  });

  it("OCR liest ein Bild offline", async () => {
    const { createCanvas } = await import("@napi-rs/canvas");
    const c = createCanvas(900, 200);
    const ctx = c.getContext("2d");
    ctx.fillStyle = "#fff"; ctx.fillRect(0, 0, 900, 200);
    ctx.fillStyle = "#000"; ctx.font = "48px sans-serif";
    ctx.fillText("Klausur am 12.02.2027", 40, 100);
    const f = path.join(tmp, "plan.png");
    fs.writeFileSync(f, c.toBuffer("image/png"));
    const ex = await extract(f, "image");
    const text = ex.pages[0].lines.map((l) => l.text).join(" ");
    expect(ex.pages[0].usedOCR).toBe(true);
    expect(text).toMatch(/Klausur/i);
    expect(text).toMatch(/12\.02\.2027/);
  }, 120000);

  it("analyzeFile liefert Dokument und Textzeilen (ohne Electron im selben Prozess)", async () => {
    const file = path.join(tmp, "Uebung1.pdf");
    fs.writeFileSync(file, makePDF([[{ text: "Uebungsblatt 1", size: 20, bold: true }, { text: "Klausur Regelungstechnik am 12.02.2027 um 10:00 Uhr", size: 12 }]]));
    const r = await analyzeFile({ filePath: file, type: "pdf", build: { fileName: "Uebung1.pdf", relativePath: "Uebung1.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 } } });
    expect(r.document.title).toBe("Uebungsblatt 1");
    expect(r.lines.some((l) => /12\.02\.2027/.test(l))).toBe(true);
  }, 30000);
  it("rendert Seitenbilder für die lokale KI mit sichtbarem Text (Standardschriften)", async () => {
    const file = path.join(tmp, "Seitenbild.pdf");
    fs.writeFileSync(file, makePDF([[{ text: "1 Ohmsches Gesetz", size: 20, bold: true }, { text: "Es gilt U = R * I.", size: 11 }]]));
    const [img] = await renderForAI(file, "pdf", [0]);
    expect(img.page).toBe(0);
    const { loadImage, createCanvas } = await import("@napi-rs/canvas");
    const im = await loadImage(Buffer.from(img.data, "base64"));
    expect(Math.max(im.width, im.height)).toBeLessThanOrEqual(1280);
    const c = createCanvas(im.width, im.height); const ctx = c.getContext("2d"); ctx.drawImage(im, 0, 0);
    const px = ctx.getImageData(0, 0, im.width, Math.round(im.height / 4)).data;
    let dark = 0; for (let k = 0; k < px.length; k += 4) if (px[k] < 100) dark++;
    expect(dark).toBeGreaterThan(200); // ohne geladene Schrift bliebe die Seite weiß
  });
});
