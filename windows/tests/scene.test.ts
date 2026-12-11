import { describe, expect, it } from "vitest";
import { buildScene, defaultMainPosition, defaultOffsets, MARGIN, MIN_TOP } from "../src/renderer/lib/scene";
import { BubbleGraph, makeNode } from "../src/core/graph";
import { defaultSettings } from "../src/core/types";

describe("Start-Canvas-Layout", () => {
  for (const [w, h] of [[980, 640], [1280, 820], [1920, 1080]]) {
    it(`hält Standard-Positionen im freien Bereich unter dem Titel (${w}×${h}, viele Ordner)`, () => {
      const g = BubbleGraph.createDefault();
      const docs = g.documentsNode;
      for (let i = 0; i < 14; i++) g.insert(makeNode({ title: `Ordner ${i}`, kind: "folder" }), docs.id);
      const f = makeNode({ title: "Tief", kind: "folder", showsOnCanvas: true });
      g.insert(f, g.children(docs.id)[0].id);
      const items = buildScene(g.nodes, g.rootID, defaultSettings());
      const size = { w, h }, m = defaultMainPosition(size), main = { x: m.x * w, y: m.y * h };
      const off = defaultOffsets(items, size, main);
      const abs = new Map<string, { x: number; y: number }>([[items.find((i) => i.main)!.key, main]]);
      for (const i of items) {
        if (!i.parentKey || i.fixed) continue;
        const p = abs.get(i.parentKey)!, o = off.get(i.key)!;
        const pos = { x: p.x + o.x, y: p.y + o.y };
        abs.set(i.key, pos);
        expect(pos.y - i.r, i.title).toBeGreaterThanOrEqual(MIN_TOP - 0.01);
        expect(pos.x - i.r, i.title).toBeGreaterThanOrEqual(MARGIN - 0.01);
        expect(pos.x + i.r, i.title).toBeLessThanOrEqual(w - MARGIN + 0.01);
        expect(pos.y + i.r, i.title).toBeLessThanOrEqual(h - MARGIN + 0.01);
      }
    });
  }
  it("Timer und Einstellungen sind feste Bubbles mit gleicher Größe", () => {
    const g = BubbleGraph.createDefault();
    const items = buildScene(g.nodes, g.rootID, defaultSettings());
    const t = items.find((i) => i.kind === "timer")!, s = items.find((i) => i.kind === "settings")!;
    expect(t.fixed && s.fixed).toBeTruthy();
    expect(t.r).toBe(s.r);
  });
});
