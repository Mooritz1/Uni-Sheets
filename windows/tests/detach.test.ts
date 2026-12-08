import { describe, expect, it } from "vitest";
import { BubbleGraph, makeNode } from "../src/core/graph";
import { detachableRoots, detachFolder, rememberDetached, rootKey } from "../src/core/detach";
import { mergeScan } from "../src/core/sync";
import type { ScannedItem } from "../src/core/types";

const dir = (name: string, rel: string, children: ScannedItem[] = []): ScannedItem => ({ name, relativePath: rel, isDirectory: true, fileType: null, children });
const pdf = (name: string, rel: string): ScannedItem => ({ name, relativePath: rel, isDirectory: false, fileType: "pdf", children: [] });

const scan = dir("Studium", "", [
  dir("1. Semester", "1. Semester", [dir("Mathe 1", "1. Semester/Mathe 1", [pdf("VL1.pdf", "1. Semester/Mathe 1/VL1.pdf")])]),
  dir("Regelungstechnik", "Regelungstechnik", [pdf("Skript.pdf", "Regelungstechnik/Skript.pdf")]),
]);

function linked() {
  const g = BubbleGraph.createDefault();
  const docs = g.documentsNode!;
  g.update(docs.id, { link: { rootPath: "C:\\Users\\x\\Studium", relativePath: "", target: "folder" }, autoSyncEnabled: true, title: "Studium" });
  mergeScan(scan, docs.id, "C:\\Users\\x\\Studium", "", g);
  return { g, docs: g.documentsNode! };
}

describe("Uni-Ordner trennen", () => {
  it("entfernt erzeugte Bubbles, behält eigene und löst die Verknüpfung", () => {
    const { g, docs } = linked();
    const own = makeNode({ title: "Eigene Notizen", kind: "folder" });
    g.insert(own, docs.id);
    const res = detachFolder(g, docs.id)!;
    expect(res.removed.length).toBeGreaterThan(0);
    expect(g.children(docs.id).map((n) => n.title)).toEqual(["Eigene Notizen"]);
    expect(g.documentsNode!.link).toBeNull();
    expect(g.documentsNode!.title).toBe("Unterlagen");
    expect(g.documentsNode!.autoSyncEnabled).toBe(false);
  });

  it("gibt Modulen beim erneuten Verknüpfen ihre alte ID zurück", () => {
    const { g, docs } = linked();
    const mathe = Object.values(g.nodes).find((n) => n.title === "Mathe 1")!;
    const regelung = Object.values(g.nodes).find((n) => n.title === "Regelungstechnik")!;
    const res = detachFolder(g, docs.id)!;
    expect(g.get(mathe.id)).toBeUndefined();
    const store = rememberDetached({}, res.remembered);
    g.update(docs.id, { link: { rootPath: "c:/users/x/Studium/", relativePath: "", target: "folder" } });
    mergeScan(scan, docs.id, "c:/users/x/Studium/", "", g, store[rootKey("c:/users/x/Studium/")]);
    expect(g.get(mathe.id)?.title).toBe("Mathe 1");
    expect(g.get(mathe.id)?.kind).toBe("module");
    expect(g.get(regelung.id)?.title).toBe("Regelungstechnik");
  });

  it("vergibt eine gemerkte ID nicht doppelt", () => {
    const { g, docs } = linked();
    const mathe = Object.values(g.nodes).find((n) => n.title === "Mathe 1")!;
    const before = Object.keys(g.nodes).length;
    mergeScan(scan, docs.id, "C:\\Users\\x\\Studium", "", g, { "1. Semester/Mathe 1": mathe.id, "Neu": mathe.id });
    expect(Object.keys(g.nodes).length).toBe(before);
  });

  it("trennt auch, wenn nur noch die erzeugten Bubbles am Ordner hängen (alter Stand)", () => {
    const { g, docs } = linked();
    const mathe = Object.values(g.nodes).find((n) => n.title === "Mathe 1")!;
    g.update(docs.id, { link: null, autoSyncEnabled: false });
    expect(detachableRoots(g.get(docs.id), g.children(docs.id))).toEqual(["C:\\Users\\x\\Studium"]);
    const res = detachFolder(g, docs.id)!;
    expect(g.children(docs.id)).toEqual([]);
    expect(rememberDetached({}, res.remembered)[rootKey("C:/Users/x/Studium")]["1. Semester/Mathe 1"]).toBe(mathe.id);
  });

  it("ignoriert Bubbles ohne Ordner-Verknüpfung", () => {
    const g = BubbleGraph.createDefault();
    expect(detachFolder(g, g.documentsNode!.id)).toBeNull();
  });
});
