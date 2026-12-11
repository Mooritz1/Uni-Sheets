import { describe, expect, it } from "vitest";
import { applyAnnotations, emptyAnnotations, normalizeAnnotations, updateLayout } from "../src/core/annotations";
import { OTHER_SECTION_ID, addCustomSection, applyLayout, emptyLayout, hideDocument, hiddenItems, moveDocument, moveSection, normalizeLayout, removeSection, renameDocument, renameSection, resetOrder, resolvedSections, restoreDocument, shiftDocument, shiftSection, setSplitSemesters, semesterOf } from "../src/core/layout";
import { sections } from "../src/core/outline";
import type { IndexedDocument, ModuleIndex } from "../src/core/types";

const doc = (n: number, path: string, title = `Datei ${n}`): IndexedDocument => ({
  id: `d${n}`, relativePath: path, fileType: "pdf", fingerprint: { size: 1, modified: "2026-01-01T00:00:00Z" } as never, pageCount: 4,
  title, usedOCR: false, keywords: [], topics: [], analyzedAt: "2026-01-01T00:00:00Z",
});
const index = (): ModuleIndex => ({
  schemaVersion: 3, moduleNodeID: "m1", mode: "structured", modeIsUserDefined: false, analyzedAt: "", groups: [
    { id: "G1", number: 1, title: "Einführung", documentIDs: ["d1"] },
    { id: "G2", number: 2, title: "Sensorik", documentIDs: ["d2", "d3"] },
  ], documents: [doc(1, "VL1.pdf"), doc(2, "VL2.pdf"), doc(3, "VL2b.pdf"), doc(4, "lose.pdf")],
} as unknown as ModuleIndex);
const paths = (i: ModuleIndex) => resolvedSections(i).map((s) => [s.title, s.paths]);

describe("Anordnung der Seitenleiste", () => {
  it("ohne Anordnung bleibt der Index unverändert", () => {
    const i = index();
    expect(applyLayout(i, undefined)).toBe(i);
    expect(applyLayout(i, emptyLayout())).toBe(i);
  });

  it("Datei verschieben, vor eine andere setzen und Reihenfolge bleibt", () => {
    const i = index();
    const l = moveDocument(undefined, i, "VL1.pdf", "g2", "VL2b.pdf");
    const a = applyLayout(i, l);
    expect(paths(a)).toEqual([["Sensorik", ["VL2.pdf", "VL1.pdf", "VL2b.pdf"]], ["Weitere Dateien", ["lose.pdf"]]]);
  });

  it("verschobene Datei: leerer Quellabschnitt verschwindet, eigener Abschnitt bleibt auch leer", () => {
    const i = index();
    const { layout, id } = addCustomSection(undefined, i, "Praktikum");
    const a = applyLayout(i, layout);
    expect(resolvedSections(a).find((s) => s.id === id)?.paths).toEqual([]);
    expect(sections(a).some((s) => s.title === "Praktikum" && s.custom)).toBe(true);
    const moved = applyLayout(i, moveDocument(layout, a, "lose.pdf", id, null));
    expect(paths(moved)).toContainEqual(["Praktikum", ["lose.pdf"]]);
    expect(paths(moved).some(([t]) => t === "Weitere Dateien")).toBe(false);
  });

  it("Abschnitte umordnen und Reihenfolge der Dateien verschieben", () => {
    const i = index();
    const l1 = moveSection(undefined, i, "g2", "g1");
    expect(resolvedSections(applyLayout(i, l1)).map((s) => s.title)).toEqual(["Sensorik", "Einführung", "Weitere Dateien"]);
    const l2 = shiftSection(l1, applyLayout(i, l1), "g2", 1);
    expect(resolvedSections(applyLayout(i, l2)).map((s) => s.title)).toEqual(["Einführung", "Sensorik", "Weitere Dateien"]);
    const l3 = shiftDocument(undefined, i, "VL2.pdf", 1);
    expect(paths(applyLayout(i, l3))[1]).toEqual(["Sensorik", ["VL2b.pdf", "VL2.pdf"]]);
  });

  it("Umbenennen und Entfernen betreffen nur die Anzeige", () => {
    const i = index();
    let l = renameSection(undefined, "G2", "Sensoren");
    l = renameDocument(l, "VL1.pdf", "Mein Titel");
    l = hideDocument(l, "VL2b.pdf");
    const a = applyLayout(i, l);
    expect(a.documents.map((d) => d.relativePath)).not.toContain("VL2b.pdf");
    expect(a.documents.find((d) => d.relativePath === "VL1.pdf")?.displayTitle).toBe("Mein Titel");
    expect(resolvedSections(a).map((s) => s.title)).toContain("Sensoren");
    expect(i.documents.length).toBe(4);
    expect(hiddenItems(i, l).documents.map((d) => d.path)).toEqual(["VL2b.pdf"]);
    expect(applyLayout(i, restoreDocument(l, "VL2b.pdf")).documents.length).toBe(4);
  });

  it("Abschnitt entfernen blendet ihn samt Dateien aus, eigener Abschnitt wird gelöscht", () => {
    const i = index();
    const a = applyLayout(i, removeSection(undefined, "g1"));
    expect(a.documents.map((d) => d.relativePath)).not.toContain("VL1.pdf");
    const { layout, id } = addCustomSection(undefined, i, "Temp");
    const moved = moveDocument(layout, applyLayout(i, layout), "VL1.pdf", id, null);
    const del = applyLayout(i, removeSection(moved, id));
    expect(paths(del)[0]).toEqual(["Einführung", ["VL1.pdf"]]);
  });

  it("überlebt eine Neuanalyse: neue Datei landet in ihrem Abschnitt, verschobene bleibt", () => {
    const i = index();
    const l = moveDocument(undefined, i, "VL1.pdf", "g2", null);
    const re = { ...i, documents: [...i.documents, doc(5, "VL3.pdf")], groups: [...i.groups, { id: "G3", number: 3, title: "Aktorik", documentIDs: ["d5"] }] } as ModuleIndex;
    const a = applyLayout(re, l);
    expect(paths(a).find(([t]) => t === "Sensorik")![1]).toEqual(["VL2.pdf", "VL2b.pdf", "VL1.pdf"]);
    expect(paths(a).some(([t]) => t === "Aktorik")).toBe(true);
    expect(resolvedSections(a).at(-1)?.id).toBe(OTHER_SECTION_ID);
  });

  it("wird tolerant gelesen und gespeichert, leer = entfernt", () => {
    expect(normalizeLayout({})).toBeUndefined();
    expect(normalizeLayout({ hiddenDocuments: ["a.pdf", 3], sectionOrder: ["ABC"] })?.sectionOrder).toEqual(["abc"]);
    let a = emptyAnnotations("m1");
    a = updateLayout(a, hideDocument(undefined, "a.pdf"));
    expect(normalizeAnnotations(JSON.parse(JSON.stringify(a)), "m1").layout?.hiddenDocuments).toEqual(["a.pdf"]);
    expect(updateLayout(a, resetOrder(emptyLayout())).layout).toBeUndefined();
    expect(applyAnnotations(index(), a).documents.length).toBe(4 - 0); // a.pdf existiert nicht
  });
});

describe("Trennung nach Semester", () => {
  const multi = (): ModuleIndex => ({
    schemaVersion: 3, moduleNodeID: "m1", mode: "structured", modeIsUserDefined: false, analyzedAt: "",
    groups: [{ id: "G1", number: 1, title: "Skript", documentIDs: ["d1", "d2"] }],
    documents: [doc(1, "3. Semester/Skript.pdf"), doc(2, "5. Semester/Skript.pdf"), doc(3, "5. Semester/Übung.pdf"), doc(4, "Formeln.pdf")],
  } as unknown as ModuleIndex);

  it("erkennt Semester nur in Ordnernamen", () => {
    expect(semesterOf("5. Semester/a.pdf")).toBe("5. Semester");
    expect(semesterOf("Semester 3.pdf")).toBeNull();
  });

  it("trennt ab zwei Semestern, auch ohne Anordnung, sortiert nach Semesternummer", () => {
    const a = applyLayout(multi(), undefined);
    expect(paths(a)).toEqual([["3. Semester · Skript", ["3. Semester/Skript.pdf"]], ["5. Semester · Skript", ["5. Semester/Skript.pdf"]], ["5. Semester · Weitere Dateien", ["5. Semester/Übung.pdf"]], ["Weitere Dateien", ["Formeln.pdf"]]]);
  });

  it("ein Semester allein löst keine Trennung aus; Ausschalten stellt den Original-Index her", () => {
    const one = index();
    expect(applyLayout(one, undefined)).toBe(one);
    const m = multi();
    expect(applyLayout(m, setSplitSemesters(undefined, false)).groups.map((g) => g.title)).toEqual(["Skript", "Weitere Dateien"]);
    expect(normalizeLayout(JSON.parse(JSON.stringify(setSplitSemesters(undefined, false))))?.splitSemesters).toBe(false);
  });
});
