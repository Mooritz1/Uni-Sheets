import { describe, expect, it } from "vitest";
import { BubbleGraph, makeNode } from "../src/core/graph";
import { TransferError, buildTransfer, decodeTransfer, encodeTransfer, transferPlan, transferProgress, transferSettings, transferToNodes } from "../src/core/transfer";
import { defaultSettings, type ModuleIndex, type ModulePlan, type StudyProgress } from "../src/core/types";

function sample() {
  const g = BubbleGraph.createDefault();
  const docs = g.documentsNode!;
  docs.link = { rootPath: "C:\\Users\\x\\Köln Studium", relativePath: "", target: "folder" };
  docs.autoSyncEnabled = true;
  const mod = makeNode({ title: "Fahrzeugelektrik", kind: "module", parentID: docs.id });
  mod.link = { rootPath: "C:\\Users\\x\\Köln Studium", relativePath: "Inhalt/5. Semester/Fahrzeugelektrik", target: "folder" };
  g.insert(mod, docs.id);
  const idx: ModuleIndex = { schemaVersion: 2, moduleNodeID: mod.id, mode: "structured", modeIsUserDefined: true, documents: [], groups: [],
    examDate: { date: "2027-02-10T08:00:00.123Z", hasTime: true, durationMinutes: 90, source: "manual" }, lastAnalyzedAt: null };
  const progress: StudyProgress = { moduleNodeID: mod.id, topics: { "a#b": "review" }, cards: { k: { box: 2, due: 1_800_000_000_000, lastReviewed: 1_700_000_000_000, reviews: 3, lapses: 1 } }, doneTasks: ["t1"] };
  const plan: ModulePlan = { schemaVersion: 1, moduleNodeID: mod.id, notes: "Notiz", events: [{ id: "E1", title: "Abgabe", date: "2027-01-05T00:00:00.000Z", hasTime: false, note: "", createdAt: "2026-12-01T10:00:00.456Z" }] };
  return { g, mod, idx, progress, plan };
}

describe("Übertragungsdatei", () => {
  it("Roundtrip erhält Aufbau, Lernstand, Planung und Termine; keine absoluten Pfade", () => {
    const { g, mod, idx, progress, plan } = sample();
    const file = buildTransfer({ graph: g, settings: defaultSettings(), indexes: { [mod.id]: idx }, progress: { [mod.id]: progress }, plans: { [mod.id]: plan }, platform: "Windows", appVersion: "1.0.0" });
    expect(file.roots).toEqual([{ id: "r1", name: "Köln Studium", target: "folder" }]);
    const bytes = encodeTransfer(file);
    expect(bytes.toString("utf8", 0, 21)).toBe("UNISHEETS-TRANSFER 1\n");
    expect(bytes.toString("latin1")).not.toContain("C:\\\\Users");
    const back = decodeTransfer(bytes);
    const m = back.modules[mod.id.toLowerCase()];
    expect(m.mode).toBe("structured");
    expect(m.exam).toMatchObject({ date: "2027-02-10T08:00:00Z", durationMinutes: 90 });
    expect(m.plan!.events[0]).toMatchObject({ id: "e1", date: "2027-01-05T00:00:00Z", createdAt: "2026-12-01T10:00:00Z" });
    expect(transferProgress("x", m)!.cards.k).toMatchObject({ box: 2, due: 1_800_000_000_000 });
    expect(transferPlan("x", m)!.notes).toBe("Notiz");
    const nodes = transferToNodes(back, { r1: "/Users/y/Uni" });
    const n = nodes[mod.id.toLowerCase()];
    expect(n.link).toEqual({ rootPath: "/Users/y/Uni", relativePath: "Inhalt/5. Semester/Fahrzeugelektrik", target: "folder" });
    expect(transferToNodes(back, { r1: null })[n.id].link).toBeNull();
    expect(transferToNodes(back, { r1: null })[n.id].autoSyncEnabled).toBe(false);
  });
  it("übernimmt Einstellungen tolerant und lehnt fremde Dateien ab", () => {
    const { g } = sample();
    const s = defaultSettings(); s.accent = "teal"; s.timer.focusMinutes = 30;
    const file = buildTransfer({ graph: g, settings: s, indexes: {}, progress: {}, plans: {}, platform: "Windows", appVersion: "1" });
    const out = transferSettings(decodeTransfer(encodeTransfer(file)), defaultSettings());
    expect(out.accent).toBe("teal"); expect(out.timer.focusMinutes).toBe(30); expect(out.startScreen).toEqual({ type: "canvas" });
    expect(() => decodeTransfer(Buffer.from("hallo"))).toThrow(TransferError);
    expect(() => decodeTransfer(Buffer.from("UNISHEETS-TRANSFER 9\nxx"))).toThrow(/neueren/);
  });
});
