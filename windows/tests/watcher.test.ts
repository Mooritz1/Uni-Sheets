import { describe, expect, it } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { FolderWatcher } from "../src/main/watcher";

describe("Live-Überwachung", () => {
  it("meldet neue Dateien gebündelt", async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "us-watch-"));
    const seen: string[][] = [];
    const w = new FolderWatcher((_root, changed) => seen.push(changed), 150);
    w.setRoots([dir]);
    await new Promise((r) => setTimeout(r, 200));
    fs.mkdirSync(path.join(dir, "Modul"));
    fs.writeFileSync(path.join(dir, "Modul", "neu.pdf"), "x");
    await new Promise((r) => setTimeout(r, 900));
    w.stop();
    expect(seen.length).toBe(1);
    expect(seen[0].join(",")).toContain("neu.pdf");
  });
});
