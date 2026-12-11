import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, expect, it, vi } from "vitest";

vi.mock("../src/main/extraction-client", () => ({ extract: async () => ({}), shutdownExtraction: async () => {}, setWorkerOcrDir: () => {} }));

import { AppService, type Platform } from "../src/main/app-service";
import { JSONStore } from "../src/main/store";

function platform(over: Partial<Platform>): Platform {
  return {
    version: "1.2.3", platform: "Windows", osVersion: "", userName: "t",
    pickFolder: async () => null, pickFile: async () => null, saveFile: async () => true, saveBinary: async () => true,
    confirm: async () => 0, openPath: async () => {}, reveal: async () => {}, openExternal: async () => {}, relaunch: () => {},
    confirmReport: async () => "no", notify: () => {}, ...over,
  } as Platform;
}

describe("Übertragung im Service", () => {
  it("exportiert, importiert in eine frische Instanz, verknüpft neuen Ordner und legt Sicherung an", async () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-transfer-"));
    const uni = path.join(tmp, "Uni"); fs.mkdirSync(path.join(uni, "Inhalt", "5. Semester", "Modul A"), { recursive: true });
    const a = new AppService(new JSONStore(path.join(tmp, "a")), platform({}));
    let saved: Buffer | null = null;
    (a.platform as Platform).saveBinary = async (_t, _n, data) => { saved = data; return true; };
    const docs = a.graph.documentsNode!;
    docs.link = { rootPath: uni, relativePath: "", target: "folder" }; docs.autoSyncEnabled = true;
    const mod = { ...docs, id: "abc00000-0000-4000-8000-000000000001", title: "Modul A", kind: "module" as const, parentID: docs.id, childIDs: [], autoSyncEnabled: false, link: { rootPath: uni, relativePath: "Inhalt/5. Semester/Modul A", target: "folder" as const } };
    a.graph.insert(mod, docs.id);
    a.store.write(`Progress/${mod.id}.json`, { moduleNodeID: mod.id, topics: { "x#y": "understood" }, cards: {}, doneTasks: [] });
    expect(await a.exportTransfer()).toBe(true);
    expect(saved).not.toBeNull();
    a.flush();

    const file = path.join(tmp, "t.unisheets"); fs.writeFileSync(file, saved!);
    const newUni = path.join(tmp, "NeuUni"); fs.mkdirSync(path.join(newUni, "Inhalt", "5. Semester", "Modul A"), { recursive: true });
    const b = new AppService(new JSONStore(path.join(tmp, "b")), platform({ pickFile: async () => [file], pickFolder: async () => newUni }));
    expect(await b.importTransfer()).toBe(true);
    const n = b.graph.get(mod.id)!;
    expect(n.title).toBe("Modul A");
    expect(n.link).toEqual({ rootPath: newUni, relativePath: "Inhalt/5. Semester/Modul A", target: "folder" });
    expect(b.store.read<any>(`Progress/${mod.id}.json`).topics["x#y"]).toBe("understood");
    expect(fs.existsSync(path.join(tmp, "b", "Backups"))).toBe(true);
    b.flush();
    fs.rmSync(tmp, { recursive: true, force: true });
  });
});
