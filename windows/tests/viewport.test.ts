import { describe, expect, it } from "vitest";
import { clampZoom, fitView, IDENTITY, MAX_ZOOM, MIN_ZOOM, restoreView, storeView, toScreen, toWorld, zoomAt } from "../src/renderer/lib/viewport";

describe("Start-Canvas: Zoom", () => {
  it("begrenzt die Zoomstufe", () => {
    expect(clampZoom(10)).toBe(MAX_ZOOM);
    expect(clampZoom(0.01)).toBe(MIN_ZOOM);
    expect(clampZoom(Number.NaN)).toBe(1);
  });

  it("hält den Punkt unter der Maus fest", () => {
    const at = { x: 300, y: 200 };
    const before = toWorld(IDENTITY, at);
    const v = zoomAt(IDENTITY, 1.5, at);
    expect(v.zoom).toBeCloseTo(1.5);
    const after = toScreen(v, before);
    expect(after.x).toBeCloseTo(at.x);
    expect(after.y).toBeCloseTo(at.y);
  });

  it("Welt- und Bildschirmkoordinaten sind invers", () => {
    const v = { zoom: 0.7, panX: -40, panY: 25 };
    const p = toWorld(v, toScreen(v, { x: 123, y: 456 }));
    expect(p.x).toBeCloseTo(123);
    expect(p.y).toBeCloseTo(456);
  });

  it("„Alles zeigen“ passt alle Bubbles ein und vergrößert nie über 100 %", () => {
    const size = { w: 1000, h: 700 };
    const wide = fitView({ minX: -500, minY: 0, maxX: 1500, maxY: 600 }, size);
    expect(wide.zoom).toBeLessThan(1);
    const tl = toScreen(wide, { x: -500, y: 0 }), br = toScreen(wide, { x: 1500, y: 600 });
    expect(tl.x).toBeGreaterThanOrEqual(0);
    expect(br.x).toBeLessThanOrEqual(size.w);
    expect(tl.y).toBeGreaterThanOrEqual(56);
    expect(br.y).toBeLessThanOrEqual(size.h);
    expect(fitView({ minX: 400, minY: 300, maxX: 500, maxY: 400 }, size).zoom).toBe(1);
  });

  it("speichert die Ansicht unabhängig von der Fenstergröße", () => {
    const v = { zoom: 1.3, panX: 100, panY: -70 };
    const stored = storeView(v, { w: 1000, h: 700 });
    expect(restoreView(stored, { w: 1000, h: 700 })).toEqual({ zoom: 1.3, panX: 100, panY: -70 });
    expect(restoreView(stored, { w: 2000, h: 1400 }).panX).toBeCloseTo(200);
    expect(restoreView(null, { w: 1000, h: 700 })).toEqual(IDENTITY);
  });
});
