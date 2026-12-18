import { describe, expect, it } from "vitest";
import { clampPage, pageWidthPx, parseFit } from "../src/renderer/lib/pdffit";

describe("PDF-Anzeigemodi", () => {
  const avail = { w: 800, h: 600 };
  it("Füllen: Breite füllt den Rahmen, unabhängig vom Format", () => {
    expect(pageWidthPx({ w: 595, h: 842 }, avail, "width", 1)).toBe(800); // Hochformat
    expect(pageWidthPx({ w: 960, h: 540 }, avail, "width", 1)).toBe(800); // Folie
  });
  it("Ganze Seite: Hochformat wird durch die Höhe begrenzt, Folie durch die Breite", () => {
    const w = pageWidthPx({ w: 595, h: 842 }, avail, "page", 1);
    expect(w).toBeLessThan(800);
    expect(Math.round((w * 842) / 595)).toBeLessThanOrEqual(600);
    expect(pageWidthPx({ w: 960, h: 540 }, avail, "page", 1)).toBe(800);
  });
  it("Zoom ist relativ zur Einpassung des Modus", () => {
    expect(pageWidthPx({ w: 960, h: 540 }, avail, "page", 1.5)).toBe(1200);
    expect(pageWidthPx({ w: 0, h: 10 }, avail, "page", 1)).toBe(0);
  });
  it("Gespeicherter Modus: unbekannt → Füllen", () => {
    expect(parseFit("page")).toBe("page");
    expect(parseFit("width")).toBe("width");
    expect(parseFit(null)).toBe("width");
    expect(parseFit("quatsch")).toBe("width");
  });
  it("Blättern bleibt im gültigen Bereich", () => {
    expect(clampPage(-3, 10)).toBe(0);
    expect(clampPage(99, 10)).toBe(9);
    expect(clampPage(4, 10)).toBe(4);
    expect(clampPage(2, 0)).toBe(0);
  });
});
