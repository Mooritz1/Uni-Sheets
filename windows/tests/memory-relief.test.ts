import { describe, expect, it } from "vitest";
import {
  candidates, decide, defaultMemoryRelief, defaultSchedule, neededBytes, normalizeLocalAI, normalizeMemoryRelief, offerable, type ClosedApp, type RunningApp,
} from "../src/core/localai";
import { MemoryReliefRunner, MAX_LOG_LINES, FileReliefStore, WindowsReliefSystem, SAFE_ID, type ReliefModels, type ReliefStore, type ReliefSystem } from "../src/main/memory-relief";
import type { LocalAISettings } from "../src/core/localai/settings";

// Spiegel von `UniSheetsTests/MemoryReliefTests.swift`.
const GIB = 1_073_741_824;
const app = (id: string, gb: number, launchPath?: string): RunningApp => ({ id, name: id, memoryBytes: gb * GIB, launchPath: launchPath ?? `C:/Programme/${id}.exe` });

class FakeSystem implements ReliefSystem {
  physical = 24 * GIB; available = 6 * GIB; idle = 3600; apps: RunningApp[] = [];
  stubborn = new Set<string>(); quitRequests: string[] = []; launched: string[] = [];
  physicalBytes() { return this.physical; }
  availableBytes() { return this.available; }
  idleSeconds() { return this.idle; }
  async runningApps() { return this.apps; }
  async isRunning(id: string) { return this.apps.some((a) => a.id === id); }
  async requestQuit(id: string) {
    this.quitRequests.push(id);
    const a = this.apps.find((x) => x.id === id);
    if (!a || this.stubborn.has(id)) return true;
    this.apps = this.apps.filter((x) => x.id !== id); this.available += a.memoryBytes; return true;
  }
  async launch(p: string) { this.launched.push(p); return true; }
}
class FakeModels implements ReliefModels {
  sizes: Record<string, number> = {}; loadedModels: Record<string, number> = {}; unloaded: string[] = []; system?: FakeSystem;
  async sizeBytes(m: string) { return this.sizes[m] ?? null; }
  async loaded() { return { ...this.loadedModels }; }
  async unload(m: string) { this.unloaded.push(m); const b = this.loadedModels[m]; delete this.loadedModels[m]; if (b && this.system) this.system.available += b; }
}
class MemStore implements ReliefStore {
  closed: ClosedApp[] = []; lines: string[] = [];
  loadClosed() { return [...this.closed]; }
  saveClosed(c: ClosedApp[]) { this.closed = [...c]; }
  append(l: string) { this.lines.push(l); }
  tail(n: number) { return this.lines.slice(-n); }
}
function settings(o: { allowed?: string[]; enabled?: boolean; unload?: boolean; restart?: boolean } = {}): LocalAISettings {
  const n = normalizeLocalAI({ provider: "ollama", model: "qwen3.5:4b", nightModel: "qwen3.5:9b" });
  n.schedule = { ...defaultSchedule(), enabled: true, freeMemory: { enabled: o.enabled ?? true, allowed: (o.allowed ?? []).map((id) => ({ id, name: id })), unloadOtherModels: o.unload ?? false, restartAfter: o.restart ?? true } };
  return n;
}
function setup(configure?: (s: FakeSystem, m: FakeModels) => void, now = () => 1_000_000) {
  const system = new FakeSystem(), models = new FakeModels(), store = new MemStore();
  models.system = system; models.sizes["qwen3.5:9b"] = 6 * GIB;
  configure?.(system, models);
  const runner = new MemoryReliefRunner(system, models, store, { pause: async () => {}, now });
  return { system, models, store, runner };
}

describe("Speicher für den Nachtlauf: Einstellungen", () => {
  it("standardmäßig aus, tolerant beim Lesen", () => {
    expect(defaultSchedule().freeMemory).toEqual({ enabled: false, allowed: [], unloadOtherModels: false, restartAfter: true });
    expect(normalizeLocalAI({ schedule: { enabled: true } }).schedule.freeMemory).toEqual(defaultMemoryRelief());
    const n = normalizeMemoryRelief({ enabled: true, allowed: [{ id: "a", name: "A" }, { id: "a", name: "Doppelt" }, { id: "", name: "leer" }, "x"], restartAfter: false });
    expect(n).toEqual({ enabled: true, allowed: [{ id: "a", name: "A" }], unloadOtherModels: false, restartAfter: false });
    expect(normalizeMemoryRelief({ enabled: "ja" }).enabled).toBe(false);
    expect(normalizeMemoryRelief(null)).toEqual(defaultMemoryRelief());
  });
});

describe("Speicher für den Nachtlauf: Schutz und Entscheidung", () => {
  it("System-, Uni-Sheets- und KI-Programme werden nie angeboten", () => {
    const all: RunningApp[] = [
      app("explorer", 0.4), app("dwm", 0.2), app("uni-sheets", 1), app("ollama", 0.5), { id: "ollama app", name: "Ollama", memoryBytes: 1, launchPath: undefined },
      { id: "lm studio", name: "LM Studio", memoryBytes: 2 }, { id: "svchost", name: "Host", memoryBytes: 1 },
      { id: "calc", name: "Rechner", memoryBytes: 1, launchPath: "C:\\Windows\\System32\\calc.exe" },
      { id: "chrome", name: "Google Chrome", memoryBytes: 3 * GIB, launchPath: "C:\\Program Files\\Google\\Chrome\\chrome.exe" }, app("obsidian", 0.5), app("code", 1),
    ];
    expect(offerable(all).map((a) => a.id)).toEqual(["chrome", "code", "obsidian"]);
    // Auch ausdrücklich erlaubte geschützte Kennungen werden nie Kandidaten.
    const r = { ...defaultMemoryRelief(), allowed: [{ id: "explorer", name: "Explorer" }, { id: "chrome", name: "Chrome" }] };
    expect(candidates(all, r).map((a) => a.id)).toEqual(["chrome"]);
  });

  it("Bedarf und Entscheidung", () => {
    expect(neededBytes(6 * GIB) / GIB).toBeCloseTo(6 * 1.15 + 2.5, 5);
    const big = app("a", 5), small = app("b", 2), huge = app("c", 8);
    expect(decide(10 * GIB, 12 * GIB, 0, 24 * GIB, [big]).kind).toBe("enough");
    expect(decide(22 * GIB, 2 * GIB, 0, 24 * GIB, [huge]).kind).toBe("tooBig");
    expect(decide(12 * GIB, 3 * GIB, 0, 24 * GIB, [big, small]).kind).toBe("insufficient");
    expect(decide(10 * GIB, 4 * GIB, 0, 24 * GIB, [huge, big, small])).toEqual({ kind: "free", order: [huge, big, small] });
    expect(decide(10 * GIB, 6 * GIB, 0, 24 * GIB, [huge, big, small])).toEqual({ kind: "free", order: [big, huge, small] });
    expect(decide(10 * GIB, 4 * GIB, 7 * GIB, 24 * GIB, [])).toEqual({ kind: "free", order: [] });
  });
});

describe("Speicher für den Nachtlauf: Ablauf", () => {
  it("aus: rührt nichts an", async () => {
    const { system, models, runner } = setup((s) => { s.apps = [app("big", 8)]; });
    expect(await runner.prepare(settings({ allowed: ["big"], enabled: false }))).toBe("proceed");
    expect(system.quitRequests).toEqual([]); expect(models.unloaded).toEqual([]);
  });

  it("genug Speicher: kein Eingriff", async () => {
    const { system, runner, store } = setup((s) => { s.available = 16 * GIB; s.apps = [app("big", 8)]; });
    expect(await runner.prepare(settings({ allowed: ["big"] }))).toBe("proceed");
    expect(system.quitRequests).toEqual([]); expect(runner.closed).toEqual([]);
    expect(store.lines.at(-1)).toContain("Speicher reicht");
  });

  it("beendet nur Erlaubtes, so wenig wie möglich, und holt es danach zurück", async () => {
    const { system, runner, store } = setup((s) => { s.available = 4 * GIB; s.apps = [app("big", 8), app("middle", 5), app("notAllowed", 9), app("small", 1)]; });
    const st = settings({ allowed: ["big", "middle", "small"] });
    expect(await runner.prepare(st)).toBe("proceed");
    expect(system.quitRequests).toEqual(["big"]);     // nötig ≈ 9,4 GiB, es fehlen 5,4: die kleinste App, die allein reicht
    expect(runner.closed.map((c) => c.id)).toEqual(["big"]);
    expect(store.closed.map((c) => c.id)).toEqual(["big"]);   // übersteht einen Neustart der App
    await runner.restore(st, "Test");
    expect(system.launched).toEqual(["C:/Programme/big.exe"]);
    expect(runner.closed).toEqual([]); expect(store.closed).toEqual([]);
  });

  it("Apps, die nachfragen, werden übersprungen und nie erzwungen", async () => {
    const { system, runner, store } = setup((s) => { s.available = 4 * GIB; s.apps = [app("editor", 6), app("browser", 9)]; s.stubborn.add("editor"); });
    await runner.prepare(settings({ allowed: ["editor", "browser"] }));
    expect(await system.isRunning("editor")).toBe(true);
    expect(runner.closed.map((c) => c.id)).toEqual(["browser"]);
    expect(store.lines.some((l) => l.includes("ungespeicherte"))).toBe(true);
  });

  it("aussichtslose Fälle bleiben unberührt", async () => {
    const { system, models, runner } = setup((s) => { s.available = 2 * GIB; s.apps = [app("tiny", 1)]; });
    await runner.prepare(settings({ allowed: ["tiny"] }));
    models.sizes["qwen3.5:9b"] = 20 * GIB;              // größer als 90 % des Speichers
    await runner.prepare(settings({ allowed: ["tiny"] }));
    delete models.sizes["qwen3.5:9b"];                  // Größe unbekannt
    await runner.prepare(settings({ allowed: ["tiny"] }));
    expect(system.quitRequests).toEqual([]);
  });

  it("wartet auf Ruhe, gibt nach 30 Minuten auf und greift erst bei Ruhe ein", async () => {
    let t = 1_000_000;
    const { system, runner } = setup((s) => { s.available = 4 * GIB; s.idle = 30; s.apps = [app("big", 8)]; }, () => t);
    const st = settings({ allowed: ["big"] });
    expect(await runner.prepare(st)).toBe("waitForIdle");
    t += 10 * 60_000; expect(await runner.prepare(st)).toBe("waitForIdle");
    expect(system.quitRequests).toEqual([]);
    t += 21 * 60_000; expect(await runner.prepare(st)).toBe("proceed");
    expect(system.quitRequests).toEqual([]);
    system.idle = 7200;
    await runner.prepare(st);
    expect(system.quitRequests).toEqual(["big"]);
  });

  it("entlädt andere Modelle nur auf Wunsch", async () => {
    const a = setup((s, m) => { s.available = 6 * GIB; s.apps = [app("big", 8)]; m.loadedModels = { "qwen3.5:4b": 4 * GIB, "meins:latest": 2 * GIB }; });
    await a.runner.prepare(settings({ unload: true }));
    expect(new Set(a.models.unloaded)).toEqual(new Set(["qwen3.5:4b", "meins:latest"]));
    expect(a.system.quitRequests).toEqual([]);          // 12 GiB reichen, keine App nötig
    const b = setup((s, m) => { s.available = 6 * GIB; m.loadedModels = { "qwen3.5:4b": 4 * GIB }; });
    await b.runner.prepare(settings({ unload: false }));
    expect(b.models.unloaded).toEqual([]);
  });

  it("Nachtmodell schon geladen: nichts zu tun", async () => {
    const { system, runner } = setup((s, m) => { s.available = 1 * GIB; s.apps = [app("big", 8)]; m.loadedModels = { "qwen3.5:9b": 7 * GIB }; });
    await runner.prepare(settings({ allowed: ["big"] }));
    expect(system.quitRequests).toEqual([]);
  });

  it("Neustart abschaltbar, bereits laufende Apps werden nicht doppelt gestartet", async () => {
    const a = setup((s) => { s.available = 4 * GIB; s.apps = [app("big", 9)]; });
    await a.runner.prepare(settings({ allowed: ["big"], restart: false }));
    expect(a.runner.closed.map((c) => c.id)).toEqual(["big"]);
    await a.runner.restore(settings({ allowed: ["big"], restart: false }), "Test");
    expect(a.system.launched).toEqual([]); expect(a.runner.closed).toEqual([]);
    const b = setup((s) => { s.available = 4 * GIB; s.apps = [app("big", 9)]; });
    await b.runner.prepare(settings({ allowed: ["big"] }));
    b.system.apps = [app("big", 9)];                    // vom Nutzer wieder geöffnet
    await b.runner.restore(settings({ allowed: ["big"] }), "Test");
    expect(b.system.launched).toEqual([]);
  });

  it("Protokoll und Zustand liegen als Dateien im Datenordner", async () => {
    const fs = await import("node:fs"), os = await import("node:os"), path = await import("node:path");
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "us-relief-"));
    const store = new FileReliefStore(dir);
    for (let i = 0; i < 450; i++) store.append(`Zeile ${i}`);
    expect(store.tail(1000)).toHaveLength(MAX_LOG_LINES);
    expect(store.tail(1)).toEqual(["Zeile 449"]);
    store.saveClosed([{ id: "x", name: "X", closedAt: 1 }]);
    expect(new FileReliefStore(dir).loadClosed()).toEqual([{ id: "x", name: "X", launchPath: undefined, closedAt: 1 }]);
    fs.rmSync(dir, { recursive: true, force: true });
  });
});

describe("Windows-Zugriff", () => {
  const procs = [
    { n: "Chrome", i: 10, w: 400e6, h: 1, p: "C:\\Program Files\\Google\\Chrome\\chrome.exe", d: "Google Chrome" },
    { n: "Chrome", i: 11, w: 300e6, h: 0, p: "C:\\Program Files\\Google\\Chrome\\chrome.exe", d: null },
    { n: "Explorer", i: 12, w: 100e6, h: 1, p: "C:\\Windows\\explorer.exe", d: "Windows-Explorer" },
    { n: "dienst", i: 13, w: 50e6, h: 0, p: null, d: null },
    { n: "App Store", i: 14, w: 10e6, h: 1, p: "C:\\Program Files\\WindowsApps\\x\\store.exe", d: null },
  ];
  it("gruppiert Prozesse zu Apps mit Fenster und summiert den Speicher", async () => {
    const sys = new WindowsReliefSystem(() => 0, async () => ({ stdout: JSON.stringify(procs), code: 0 }), "win32");
    const apps = await sys.runningApps();
    expect(offerable(apps).map((a) => [a.id, a.name, a.memoryBytes])).toEqual([["chrome", "Google Chrome", 700e6]]);
    expect(apps.find((a) => a.id === "chrome")?.launchPath).toBe("C:\\Program Files\\Google\\Chrome\\chrome.exe");
  });
  it("beendet nur mit taskkill ohne /F, nie geschützte Programme und nur sichere Kennungen", async () => {
    const calls: { file: string; args: string[] }[] = [];
    const sys = new WindowsReliefSystem(() => 0, async (file, args) => { calls.push({ file, args }); return { stdout: file.startsWith("powershell") ? JSON.stringify(procs) : "", code: 0 }; }, "win32");
    expect(await sys.requestQuit("chrome")).toBe(true);
    const kills = calls.filter((c) => c.file === "taskkill.exe");
    expect(kills.map((c) => c.args)).toEqual([["/PID", "10"]]);        // nur der Prozess mit Fenster
    expect(calls.every((c) => !c.args.some((a) => /^\/f$/i.test(a)) && !/Stop-Process|-Force/i.test(c.args.join(" ")))).toBe(true);
    calls.length = 0;
    expect(await sys.requestQuit("explorer")).toBe(false);              // geschützt
    expect(await sys.requestQuit("x'; Remove-Item *")).toBe(false);     // unsichere Kennung
    expect(calls).toEqual([]);
    expect(SAFE_ID.test("chrome") && !SAFE_ID.test("a;b") && !SAFE_ID.test("a'b")).toBe(true);
  });
  it("auf anderen Systemen: leere Liste, nichts wird ausgeführt", async () => {
    let called = false;
    const sys = new WindowsReliefSystem(() => 0, async () => { called = true; return { stdout: "", code: 0 }; }, "darwin");
    expect(await sys.runningApps()).toEqual([]); expect(await sys.isRunning("chrome")).toBe(false); expect(await sys.requestQuit("chrome")).toBe(false);
    expect(called).toBe(false);
  });
});

describe("Nachtlauf im Service mit Speicher freimachen", () => {
  it("wartet mit dem Auswerten, bis der Speicher bereit ist, und holt Apps am Ende zurück", async () => {
    const fs = await import("node:fs"), os = await import("node:os"), path = await import("node:path");
    const { vi } = await import("vitest");
    const { AppService } = await import("../src/main/app-service");
    const { JSONStore } = await import("../src/main/store");
    const { defaultSettings } = await import("../src/core/types");
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-relief-svc-"));
    const store = new JSONStore(tmp);
    const d = defaultSettings();
    const fakeSystem = new FakeSystem();
    fakeSystem.available = 4 * GIB; fakeSystem.apps = [app("big", 9)];
    store.write("settings.json", { ...d, localAI: { ...d.localAI, provider: "ollama", model: "qwen3.5:4b", nightModel: "qwen3.5:9b",
      schedule: { ...defaultSchedule(), enabled: true, freeMemory: { enabled: true, allowed: [{ id: "big", name: "big" }], unloadOtherModels: false, restartAfter: true } } } });
    const svc = new AppService(store, { notify: () => {}, reliefSystem: fakeSystem, onBattery: () => false, windowOpen: () => true } as any);
    // Ollama-Anbindung ersetzen.
    const models = new FakeModels(); models.sizes["qwen3.5:9b"] = 6 * GIB; models.system = fakeSystem;
    (svc as any).relief = new MemoryReliefRunner(fakeSystem, models, (svc as any).reliefStore, { pause: async () => {} });
    const ai = (svc as any).ai;
    const all = vi.spyOn(ai, "scheduleAll").mockImplementation(() => {});
    (svc as any).linkedModuleIDs = () => ["m1"];
    (svc as any).prepareNightModel = async () => "qwen3.5:9b";   // spricht sonst mit dem echten Ollama
    vi.spyOn(ai, "hasNightWork").mockReturnValue(true);
    const at = (day: number, h: number, m = 0) => new Date(2026, 11, day, h, m);
    svc.scheduleTick(at(15, 2));
    expect(all).not.toHaveBeenCalled();                 // erst Speicher freimachen
    await vi.waitFor(() => expect(all).toHaveBeenCalledWith(["m1"]));
    expect(fakeSystem.quitRequests).toEqual(["big"]);
    expect((await svc.memoryReliefStatus()).closed.map((c) => c.id)).toEqual(["big"]);
    expect((await svc.memoryReliefStatus()).log.length).toBeGreaterThan(0);
    // Ende des Zeitraums: App zurückholen.
    svc.scheduleTick(at(15, 8));
    await vi.waitFor(() => expect(fakeSystem.launched).toEqual(["C:/Programme/big.exe"]));
    expect((await svc.memoryReliefStatus()).closed).toEqual([]);
    svc.flush();
  });
});
