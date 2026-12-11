import { afterAll, describe, expect, it } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { AnalysisService } from "../src/main/analysis-service";
import { JSONStore } from "../src/main/store";
import type { ModuleIndex } from "../src/core/types";

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-plan-"));
afterAll(() => fs.rmSync(tmp, { recursive: true, force: true }));

describe("Klausurplan im Semesterordner", () => {
  it("findet den Termin eines Moduls in einem Screenshot neben dem Modulordner und liest ihn nur einmal", async () => {
    const { createCanvas } = await import("@napi-rs/canvas");
    const sem = path.join(tmp, "5. Semester");
    const mod = path.join(sem, "Regelungstechnik");
    fs.mkdirSync(mod, { recursive: true });
    const c = createCanvas(1300, 420);
    const ctx = c.getContext("2d");
    ctx.fillStyle = "#fff"; ctx.fillRect(0, 0, 1300, 420);
    ctx.fillStyle = "#000"; ctx.font = "40px sans-serif";
    ctx.fillText("Modul                         Datum            Zeit      Raum", 30, 60);
    ctx.fillText("Thermodynamik            09.02.2027     09:00     HS 1", 30, 150);
    ctx.fillText("Regelungstechnik         12.02.2027     14:00     HS 3", 30, 240);
    ctx.fillText("Maschinenelemente      15.02.2027     10:00     HS 2", 30, 330);
    fs.writeFileSync(path.join(sem, "Bildschirmfoto 2026-12-01.png"), c.toBuffer("image/png"));

    const store = new JSONStore(path.join(tmp, "data"));
    const svc = new AnalysisService(store, { resolveModule: () => ({ dir: mod, name: "Regelungstechnik" }), emitPhase() {}, emitIndex() {}, log() {}, aiNotes: false });
    svc.enqueue("m1");
    for (let i = 0; i < 400 && !svc.loadIndex("m1"); i++) await new Promise((r) => setTimeout(r, 250));
    const idx = svc.loadIndex("m1") as ModuleIndex;
    expect(idx.examDate).not.toBeNull();
    const d = new Date(idx.examDate!.date);
    expect([d.getFullYear(), d.getMonth() + 1, d.getDate(), d.getHours()]).toEqual([2027, 2, 12, 14]);
    expect(idx.examDate!.source).toBe("extractedFromImage");
    expect(idx.examScan?.length).toBe(1);
  }, 180000);
});
