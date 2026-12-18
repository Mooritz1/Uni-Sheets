import { describe, expect, it, vi } from "vitest";
import { LocalAIClient, LocalAIError, checkNightModel, defaultLocalAI, defaultSchedule, serverError, type InstalledModel, type ModelInfo } from "../src/core/localai";
import { AIService, needsNightWork, type AIHost } from "../src/main/ai-service";

// Spiegelt `NightModelTests` in `UniSheetsTests/NightWakeTests.swift`.
const ORIGINAL = "model requires 18.4 GiB but only 17.3 GiB are available (after 512.0 MiB overhead)";
const GB = 1e9;
const installed: InstalledModel[] = [
  { name: "qwen3.5:4b", sizeBytes: 3 * GB, parameterSize: "4B" }, { name: "qwen3.5:27b", sizeBytes: 17 * GB, parameterSize: "27B" }, { name: "qwen3.5:9b", sizeBytes: 6 * GB, parameterSize: "9B" },
  { name: "gpt-oss:120b-cloud", sizeBytes: 384, parameterSize: "120B" }, { name: "nomic-embed-text", sizeBytes: 5 * GB, parameterSize: "7B" }, { name: "text:8b", sizeBytes: 5 * GB, parameterSize: "8B" },
];
const infos: Record<string, ModelInfo> = Object.fromEntries(installed.map((m) => [m.name, { readable: true, capabilities: ["completion", "vision"] }]));
infos["nomic-embed-text"] = { readable: true, capabilities: ["embedding"] };
infos["text:8b"] = { readable: true, capabilities: ["completion"] };

describe("Ladefehler", () => {
  it("hält den Lauf an statt Dateien zu überspringen", () => {
    const e = serverError(500, ORIGINAL);
    expect([e.kind, e.outOfMemory]).toEqual(["model", true]);
    expect(e.message).toContain("nötig 18,4 GiB, frei 17,3 GiB");
    for (const t of ["model requires more system memory (18.4 GiB) than is available (17.3 GiB)", "insufficient memory"]) expect(serverError(500, t).outOfMemory).toBe(true);
    for (const t of ["llama: failed to load model", "Load failed", "unable to load model: /x/blob"]) { const x = serverError(500, t); expect([x.kind, x.outOfMemory]).toEqual(["model", false]); }
    expect(serverError(500, "unexpected EOF").kind).toBe("server");
    expect(serverError(404, "model not found").kind).toBe("model");
  });
  it("kommt so beim Aufrufer an", async () => {
    const c = new LocalAIClient({ ...defaultLocalAI(), provider: "ollama", model: "m" }, async () => ({ ok: false, status: 500, text: async () => JSON.stringify({ error: ORIGINAL }) }));
    await expect(c.chat({ system: "", prompt: "" })).rejects.toMatchObject({ kind: "model", outOfMemory: true });
    await expect(c.chatStream({ system: "", prompt: "" }, () => {})).rejects.toMatchObject({ kind: "model", outOfMemory: true });
  });
});

describe("Ersatz für das Nachtmodell", () => {
  const oom = serverError(500, ORIGINAL);
  const check = async (failing: Record<string, LocalAIError>, night = "qwen3.5:27b") => {
    const probed: string[] = [];
    const r = await checkNightModel({ night, day: "qwen3.5:4b", installed, infos, ramGB: 24 }, async (m) => { probed.push(m); return failing[m] ?? null; });
    return { ...r, probed };
  };
  it("nimmt das nächstkleinere geeignete Modell, zuletzt das Tagesmodell", async () => {
    expect(await check({})).toEqual({ model: "qwen3.5:27b", notes: [], probed: ["qwen3.5:27b"] });
    const a = await check({ "qwen3.5:27b": oom });
    expect(a.model).toBe("qwen3.5:9b");
    expect(a.notes[0]).toBe("„qwen3.5:27b“ passt nicht in den Speicher, stattdessen „qwen3.5:9b“ verwendet.");
    expect(a.notes[1]).toMatch(/^Empfehlung/);
    const b = await check({ "qwen3.5:27b": oom, "qwen3.5:9b": oom });
    expect([b.model, b.probed]).toEqual(["qwen3.5:4b", ["qwen3.5:27b", "qwen3.5:9b", "qwen3.5:4b"]]);
    const c = await check({ "qwen3.5:27b": oom, "qwen3.5:9b": oom, "qwen3.5:4b": oom });
    expect(c.model).toBeNull(); expect(c.notes[0]).toContain("Nichts ausgewertet");
    expect((await check({ "weg:30b": new LocalAIError("", "model") }, "weg:30b")).notes[0]).toContain("ist nicht installiert");
    const d = await check({ "qwen3.5:27b": new LocalAIError("aus", "unreachable") });
    expect([d.model, d.probed.length]).toEqual([null, 1]);
  });
  it("überschreibt nie Ergebnisse eines besseren Modells", () => {
    const doc = (aiModel: string) => ({ id: "d", relativePath: "a.pdf", pageCount: 5, topics: [], notes: { aiRefinedAt: 1, aiModel } }) as any;
    const plan = { model: "qwen3.5:9b", deep: false, cards: false, upgrade: true };
    expect(needsNightWork(doc("qwen3.5:27b"), plan)).toBe(true);
    expect(needsNightWork(doc("qwen3.5:27b"), { ...plan, upgradeOnlyFrom: "qwen3.5:4b" })).toBe(false);
    expect(needsNightWork(doc("qwen3.5:4b"), { ...plan, upgradeOnlyFrom: "qwen3.5:4b" })).toBe(true);
  });
});

describe("Nachtlauf im AIService", () => {
  it("hält beim Ladefehler nach der ersten Datei an und nutzt danach das Ersatzmodell", async () => {
    const docs = ["a.pdf", "b.pdf"].map((p) => ({ id: p, relativePath: p, title: p, fileType: "pdf", kind: "lecture", pageCount: 2, topics: [], keywords: [], fingerprint: { size: 1, modifiedAt: 1 }, notes: { overview: "", digests: [] } }));
    let idx: any = { moduleID: "m", documents: docs };
    const settings = { ...defaultLocalAI(), provider: "ollama" as const, baseURL: "http://127.0.0.1:9", model: "klein:4b", nightModel: "gross:27b",
      schedule: { ...defaultSchedule(), prepareCards: false, improveKnowledge: false } };
    const host: AIHost = { settings: () => settings, resolveModule: () => ({ dir: "/x", name: "M" }), loadIndex: () => idx, saveIndex: (i) => { idx = i; }, emitIndex: () => {}, emitActivity: () => {}, analysisBusy: () => false, currentModule: () => null, log: () => {} };
    const ai = new AIService(host);
    const used: string[] = [];
    vi.spyOn(ai, "refineDocument").mockImplementation(async (d: any) => {
      const model = (ai as any).nightSettings().model; used.push(model);
      if (model === "gross:27b") throw serverError(500, ORIGINAL);
      return { ...d, notes: { ...d.notes, aiRefinedAt: 1, aiModel: model, aiDepth: "deep" } };
    });
    ai.setScheduled(Date.now() + 3_600_000);
    ai.schedule("m");
    await vi.waitFor(() => expect(ai.busy).toBe(false));
    expect(used).toEqual(["gross:27b"]);
    expect(ai.runStats).toEqual({ refined: 0, failed: 0 });
    expect(ai.activity.lastError).toContain("passt nicht in den freien Arbeitsspeicher");
    ai.nightModelOverride = "mittel:9b";
    expect(ai.nightPlan).toMatchObject({ model: "mittel:9b", upgradeOnlyFrom: "klein:4b" });
    ai.clearErrors(); ai.schedule("m");
    await vi.waitFor(() => expect(ai.runStats).toEqual({ refined: 2, failed: 0 }));
    expect(used.slice(1)).toEqual(["mittel:9b", "mittel:9b"]);
  });
});
