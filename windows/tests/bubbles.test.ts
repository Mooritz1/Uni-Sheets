import { describe, expect, it } from "vitest";
import { BubbleGraph, makeNode, sortBubbles, tagLabel } from "../src/core/graph";
import { mergeScan } from "../src/core/sync";
import type { ScannedItem } from "../src/core/types";

function setup() {
  const g = BubbleGraph.createDefault();
  const docs = g.documentsNode!;
  const mk = (title: string, kind: "folder" | "file" | "module" | "semester", createdAt?: string) => {
    const n = makeNode({ title, kind, ...(createdAt ? { createdAt } : {}) });
    g.insert(n, docs.id);
    return n;
  };
  return { g, docs, mk };
}
const titles = (l: { title: string }[]) => l.map((n) => n.title);

describe("Sortierung der Bubbles", () => {
  it("alphabetisch natürlich, Dateien zuletzt; absteigend; nach Art; neueste zuerst", () => {
    const { g, docs, mk } = setup();
    mk("10. Semester", "semester", "2026-01-01"); mk("2. Semester", "semester", "2026-03-01"); mk("a.pdf", "file", "2026-05-01"); mk("Sonstiges", "folder", "2026-02-01");
    expect(titles(g.sortedChildren(docs.id))).toEqual(["2. Semester", "10. Semester", "Sonstiges", "a.pdf"]);
    docs.sortMode = "nameDescending";
    expect(titles(g.sortedChildren(docs.id))).toEqual(["Sonstiges", "10. Semester", "2. Semester", "a.pdf"]);
    docs.sortMode = "kind";
    expect(titles(g.sortedChildren(docs.id))).toEqual(["2. Semester", "10. Semester", "Sonstiges", "a.pdf"]);
    docs.sortMode = "newest";
    expect(titles(g.sortedChildren(docs.id))).toEqual(["2. Semester", "Sonstiges", "10. Semester", "a.pdf"]);
    expect(sortBubbles(g.children(docs.id), "manual").map((n) => n.title)).toEqual(["10. Semester", "2. Semester", "a.pdf", "Sonstiges"]);
  });

  it("manuelles Umsortieren übernimmt die Anzeige und schaltet auf „manuell“", () => {
    const { g, docs, mk } = setup();
    const a = mk("A", "folder"), b = mk("B", "folder"), c = mk("C", "folder");
    g.reorder(c.id, a.id, false);
    expect(docs.sortMode).toBe("manual");
    expect(titles(g.sortedChildren(docs.id))).toEqual(["C", "A", "B"]);
    g.reorder(a.id, b.id, true);
    expect(titles(g.sortedChildren(docs.id))).toEqual(["C", "B", "A"]);
  });
});

describe("Entfernen, Wiederholen, Verschieben", () => {
  it("entfernte Bubbles sind unsichtbar und wiederholbar, Reihenfolge der Sichtbaren bleibt", () => {
    const { g, docs, mk } = setup();
    const a = mk("A", "folder"), b = mk("B", "folder");
    g.setHidden(a.id, true);
    expect(titles(g.sortedChildren(docs.id))).toEqual(["B"]);
    expect(titles(g.hiddenChildren(docs.id))).toEqual(["A"]);
    g.setHidden(a.id, false);
    expect(titles(g.sortedChildren(docs.id))).toEqual(["A", "B"]);
    g.setHidden(docs.id, true);
    expect(docs.isHidden).toBeUndefined();
    void b;
  });

  it("canDropInto: nur Ordner/Semester, nie in sich selbst oder den eigenen Unterbaum", () => {
    const { g, mk } = setup();
    const f = mk("F", "folder"), s = mk("S", "semester"), m = mk("M", "module"), file = mk("x.pdf", "file");
    const sub = makeNode({ title: "Sub", kind: "folder" }); g.insert(sub, f.id);
    expect(g.canDropInto(file.id, f.id)).toBe(true);
    expect(g.canDropInto(f.id, s.id)).toBe(true);
    expect(g.canDropInto(file.id, m.id)).toBe(false);
    expect(g.canDropInto(f.id, sub.id)).toBe(false);
    expect(g.canDropInto(sub.id, f.id)).toBe(false); // liegt schon dort
  });

  it("Sync legt verschobene und entfernte Auto-Bubbles nicht erneut an", () => {
    const { g, docs } = setup();
    const file = (name: string): ScannedItem => ({ name, relativePath: name, isDirectory: false, fileType: "pdf", children: [] });
    const dir = (name: string, ch: ScannedItem[]): ScannedItem => ({ name, relativePath: name, isDirectory: true, fileType: null, children: ch });
    const scan = dir("", [dir("Sonstiges", []), file("a.pdf"), file("b.pdf")]);
    mergeScan(scan, docs.id, "C:/Uni", "", g);
    const byTitle = (t: string) => g.children(docs.id).find((n) => n.title === t)!;
    const sonst = byTitle("Sonstiges"), a = byTitle("a.pdf"), b = byTitle("b.pdf");
    g.move(a.id, sonst.id);
    g.setHidden(b.id, true);
    const report = mergeScan(scan, docs.id, "C:/Uni", "", g);
    expect(report.added).toEqual([]);
    expect(Object.values(g.nodes).filter((n) => n.title === "a.pdf")).toHaveLength(1);
    expect(g.get(a.id)!.parentID).toBe(sonst.id);
    expect(g.get(b.id)!.isHidden).toBe(true);
  });
});

describe("Nur diese Bubble zeigen", () => {
  it("blendet Geschwister aus und lässt sich per Wiederholen zurücknehmen", () => {
    const { g, docs, mk } = setup();
    const a = mk("Mercedes", "folder"), b = mk("Rest 1", "folder"), c = mk("Rest 2", "file");
    const ids = g.showOnly(a.id);
    expect(ids.sort()).toEqual([b.id, c.id].sort());
    expect(titles(g.sortedChildren(docs.id))).toEqual(["Mercedes"]);
    ids.forEach((i) => g.setHidden(i, false));
    expect(g.sortedChildren(docs.id)).toHaveLength(3);
  });
});

describe("Tags", () => {
  it("automatisch aus der Art, ausblendbar, eigener Text", () => {
    const m = makeNode({ title: "M", kind: "module" });
    expect(tagLabel(m)).toBe("Modul");
    expect(tagLabel({ ...m, tag: "" })).toBe("");
    expect(tagLabel({ ...m, tag: "Pflicht" })).toBe("Pflicht");
  });
});
