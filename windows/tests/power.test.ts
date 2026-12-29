import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import { defaultLocalAI, defaultSchedule, lastNightRun, overrideWarning, pausedText, powerBlock, powerInfo, type PowerState } from "../src/core/localai";
import { defaultSettings } from "../src/core/types";
import { AIService } from "../src/main/ai-service";
import { AppService } from "../src/main/app-service";
import { NightRun } from "../src/main/night-run";
import { JSONStore } from "../src/main/store";

// Spiegelt `UniSheetsTests/AIPowerTests.swift`.
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), "us-power-"));
const at = (day: number, h: number, m = 0) => new Date(2026, 11, day, h, m);
const p = (onAC: boolean | null, percent: number | null, charging = false): PowerState => ({ onAC, percent, charging });

describe("Stromschutz: Regeln", () => {
  it("läuft nur bei offener App am Netzteil", () => {
    expect(powerBlock(p(true, 80, true), true, false)).toBeNull();
    expect(powerBlock(p(true, null), true, false)).toBeNull();            // Rechner ohne Akku
    expect(powerBlock(p(true, 80, true), false, false)).toBe("appClosed");
    expect(powerBlock(p(false, 80), true, false)).toBe("battery");
    expect(powerBlock(p(null, 80), true, false)).toBe("battery");          // Stromquelle nicht lesbar: nicht starten
  });
  it("Override erlaubt Akku, aber nie bei 20 % oder weniger, geschlossener App oder unbekanntem Stand", () => {
    expect(powerBlock(p(false, 21), true, true)).toBeNull();
    expect(powerBlock(p(false, 20), true, true)).toBe("lowBattery");
    expect(powerBlock(p(false, 3), true, true)).toBe("lowBattery");
    expect(powerBlock(p(false, null), true, true)).toBe("unknownLevel");
    expect(powerBlock(p(false, 90), false, true)).toBe("appClosed");
  });
  it("am Netzteil gilt die 20-%-Grenze nur, wenn der Akku nicht lädt", () => {
    expect(powerBlock(p(true, 5, true), true, false)).toBeNull();
    expect(powerBlock(p(true, 20, false), true, false)).toBe("lowBattery");
    expect(powerInfo(p(true, 20, false), true, null).canOverride).toBe(false);
  });
  it("Texte nennen Akkustand, Grenze und dass es nur einmal gilt", () => {
    expect(powerInfo(p(false, 57), true, null)).toEqual({ block: "battery", override: null, canOverride: true, percent: 57 });
    expect(overrideWarning(57)).toContain("Akku 57 %"); expect(overrideWarning(57)).toContain("nur für diesen einen Lauf"); expect(overrideWarning(null)).toContain("20 %");
    expect(pausedText("battery", 57)).toContain("läuft auf Akku (57 %)");
  });
  it("Protokoll zeigt den letzten Lauf", () => expect(lastNightRun(["a Nachtlauf beginnt", "b Ende", "c Nachtlauf beginnt", "d"])).toEqual(["c Nachtlauf beginnt", "d"]));
});

const make = (schedule: object = {}) => {
  const root = tmp(), store = new JSONStore(root), d = defaultSettings();
  store.write("settings.json", { ...d, localAI: { ...d.localAI, provider: "ollama", model: "m", schedule: { ...defaultSchedule(), ...schedule } } });
  const power = { battery: false, open: true }, awake: boolean[] = [];
  const svc = new AppService(store, { notify: () => {}, keepAwake: (on: boolean) => awake.push(on), onBattery: () => power.battery, windowOpen: () => power.open } as any);
  const ai = svc.ai;
  const spies = {
    redo: vi.spyOn(ai, "redo").mockImplementation(() => {}), all: vi.spyOn(ai, "scheduleAll").mockImplementation(() => {}),
    one: vi.spyOn(ai, "schedule").mockImplementation(() => {}), pause: vi.spyOn(ai, "pauseForPower").mockResolvedValue(undefined),
  };
  (svc as any).linkedModuleIDs = () => ["m1"];
  (svc as any).prepareNightModel = async () => "m";
  const work = vi.spyOn(ai, "hasNightWork").mockReturnValue(true);
  const busy = (on: boolean) => { (ai as any).running = on; };
  return { svc, ai, power, awake, work, busy, log: () => svc.nightRun.lines().join("\n"), ...spies };
};

describe("Stromschutz im Service", () => {
  it("pausiert sofort bei Akku oder geschlossenem Fenster und macht danach von selbst weiter", () => {
    const t = make();
    t.svc.powerChanged(); expect(t.all).toHaveBeenCalledTimes(1);
    t.power.battery = true; t.svc.powerChanged();
    expect(t.pause).toHaveBeenCalledTimes(1); expect((t.ai as any).enabled).toBe(false);
    expect(t.ai.activity.power).toMatchObject({ block: "battery", override: null });
    t.power.battery = false; t.svc.powerChanged();
    expect(t.all).toHaveBeenCalledTimes(2); expect((t.ai as any).enabled).toBe(true);
    t.power.open = false; t.svc.powerChanged();
    expect(t.pause).toHaveBeenCalledTimes(2); expect(t.ai.activity.power.block).toBe("appClosed");
    t.svc.flush();
  });
  it("auf Akku startet und verwirft ein Klick ohne Bestätigung nichts", async () => {
    const t = make(); t.power.battery = true; await t.svc.reportBattery(80, false);
    expect(await t.svc.aiRefine(null, true)).toBe(false);
    expect(t.redo).not.toHaveBeenCalled(); expect(t.one).not.toHaveBeenCalled();
    t.svc.flush();
  });
  it("Override gilt für einen Lauf, stoppt bei 20 % und wird nicht gespeichert", async () => {
    const t = make(); t.power.battery = true; t.busy(true);
    // Ohne lesbaren Akkustand kein Override.
    expect(await t.svc.aiRefine(null, false, true)).toBe(false);
    await t.svc.reportBattery(80, false);
    expect(await t.svc.aiRefine(null, false, true)).toBe(true);
    expect(t.one).toHaveBeenCalledWith("m1"); expect(t.ai.activity.power.override).toBe("analysis");
    expect(t.awake).toEqual([]);
    // Gilt nur für die Auswertung, nicht für den Modell-Vergleich.
    expect((t.svc as any).powerBlock("benchmark")).toBe("battery");
    await t.svc.reportBattery(21, false); expect(t.pause).not.toHaveBeenCalled();
    await t.svc.reportBattery(20, false);
    expect(t.pause).toHaveBeenCalledTimes(1); expect(t.ai.activity.power).toMatchObject({ block: "lowBattery", override: null, canOverride: false });
    // Wieder über 20 %, aber weiter auf Akku: startet nicht von selbst.
    await t.svc.reportBattery(30, false); expect((t.ai as any).enabled).toBe(false);
    t.svc.flush();
    expect(JSON.stringify(t.svc.settings)).not.toContain("override");
  });
  it("Override endet mit dem Lauf und beim Anschließen des Netzteils", async () => {
    const t = make(); t.power.battery = true; t.busy(true); await t.svc.reportBattery(80, false);
    await t.svc.aiRefine(null, false, true);
    (t.ai as any).host.runFinished("analysis"); expect(t.ai.activity.power.override).toBeNull();
    await t.svc.aiRefine(null, false, true);
    t.power.battery = false; t.svc.powerChanged(); t.power.battery = true; t.svc.powerChanged();
    expect((t.ai as any).enabled).toBe(false);
    t.svc.flush();
  });
  it("veralteter Akkustand gilt als unbekannt und beendet den Override", async () => {
    const t = make(); t.power.battery = true; t.busy(true); await t.svc.reportBattery(80, false);
    await t.svc.aiRefine(null, false, true);
    (t.svc as any).battery.at -= 6 * 60_000; t.svc.scheduleTick();
    expect(t.pause).toHaveBeenCalled(); expect((t.ai as any).enabled).toBe(false);
    t.svc.flush();
  });
  it("Nachtlauf wartet auf das Netzteil, pausiert beim Abziehen, hält nur am Netzteil wach und behält „alles neu“", async () => {
    const t = make({ enabled: true, onlyInWindow: true, redoAllNext: true });
    t.power.battery = true;
    t.svc.scheduleTick(at(15, 2));
    await new Promise((r) => setTimeout(r, 0));
    expect(t.redo).not.toHaveBeenCalled(); expect(t.ai.activity.scheduledUntil).toBeNull();
    expect(t.svc.settings.localAI.schedule.redoAllNext).toBe(true); expect(t.log()).toContain("Pausiert: Der Rechner läuft auf Akku");
    t.power.battery = false; t.svc.scheduleTick(at(15, 2, 1));
    await vi.waitFor(() => expect(t.redo).toHaveBeenCalledWith("m1"));
    expect(t.svc.settings.localAI.schedule.redoAllNext).toBe(false); expect(t.ai.activity.scheduledUntil).toBe(at(15, 7).getTime());
    t.busy(true); t.svc.scheduleTick(at(15, 2, 2)); expect(t.awake).toEqual([true]);
    t.power.battery = true; t.svc.scheduleTick(at(15, 2, 3));
    expect(t.awake).toEqual([true, false]); expect(t.pause).toHaveBeenCalled(); expect(t.ai.activity.scheduledUntil).toBeNull();
    t.power.battery = false; t.busy(false); t.all.mockClear(); t.svc.scheduleTick(at(15, 2, 4));
    await vi.waitFor(() => expect(t.all).toHaveBeenCalledWith(["m1"]));
    expect(t.redo).toHaveBeenCalledTimes(1); expect(t.log()).toContain("es geht weiter");
    t.svc.scheduleTick(at(15, 8)); await vi.waitFor(() => expect(t.log()).toContain("Ende: Zeitraum beendet"));
    t.svc.flush();
  });
  it("Netzteil beim Laden des Nachtmodells abgezogen: beginnt nicht", async () => {
    const t = make({ enabled: true, onlyInWindow: true });
    let release = (_: string) => {}; (t.svc as any).prepareNightModel = (_s: unknown, signal: AbortSignal) => new Promise<string>((r) => { release = r; signal.addEventListener("abort", () => r("m")); });
    t.svc.scheduleTick(at(15, 2));
    t.power.battery = true; t.svc.scheduleTick(at(15, 2, 1)); release("m");
    await new Promise((r) => setTimeout(r, 0));
    expect(t.all).not.toHaveBeenCalled(); expect(t.log()).not.toContain("Ende:");
    t.svc.flush();
  });
  it("kein Modell lädt: verwirft nichts und merkt „alles neu“ weiter vor", async () => {
    const t = make({ enabled: true, onlyInWindow: true, redoAllNext: true }); (t.svc as any).prepareNightModel = async () => null;
    t.svc.scheduleTick(at(15, 2));
    await vi.waitFor(() => expect(t.log()).toContain("Ende: Kein Modell verfügbar"));
    expect(t.redo).not.toHaveBeenCalled(); expect(t.svc.settings.localAI.schedule.redoAllNext).toBe(true);
    t.svc.flush();
  });
  it("versucht es nach einem Fehler zweimal neu", async () => {
    const t = make({ enabled: true, onlyInWindow: true });
    let minute = 0;
    const tick = () => t.svc.scheduleTick(at(15, 2, minute++));
    for (let i = 1; i <= 3; i++) {
      tick(); await vi.waitFor(() => expect((t.svc as any).runStarted).toBe(true));
      (t.ai as any).emit({ lastError: "Server weg." });
      tick(); tick();
      if (i === 1) tick();
      await new Promise((r) => setTimeout(r, 0));
    }
    await vi.waitFor(() => expect(t.log()).toContain("Ende: Nach Fehler beendet"));
    expect(t.log()).toContain("Neuer Versuch (2 von 2)"); expect(t.log()).not.toContain("3 von 2");
    t.svc.flush();
  });
  it("Karten auf Akku: neue nur nach Bestätigung, vorbereitete immer", async () => {
    const t = make(); t.power.battery = true; await t.svc.reportBattery(80, false);
    vi.spyOn(t.ai as any, "client").mockReturnValue({ capabilities: async () => [], unload: async () => {} });
    (t.ai as any).host.loadIndex = () => ({ documents: [] }); (t.ai as any).host.resolveModule = () => ({ dir: "/x", name: "M" });
    expect((await t.svc.aiGenerateCards("m1", {})).errors[0]).toContain("Der Rechner läuft auf Akku (80 %)");
    expect((await t.svc.aiGenerateCards("m1", { onlyPrepared: true })).errors).toEqual([]);
    expect((await t.svc.aiGenerateCards("m1", { onBattery: true })).errors).toEqual([]);
    expect(t.ai.activity.power.override).toBeNull();
    t.svc.flush();
  });
});

describe("Stromschutz: laufende Auswertung", () => {
  afterEach(() => vi.unstubAllGlobals());
  it("bricht die Anfrage ab, entlädt das Modell, behält Fertiges und wertet die Datei später erneut aus", async () => {
    const dir = tmp();
    const doc = (id: string) => ({ id, relativePath: `${id}.txt`, fileType: "text", fingerprint: { size: 1, modifiedAt: 1 }, pageCount: 1, title: id, topics: [], keywords: [],
      notes: { overview: "", digests: [], keyTerms: [], formulas: [], tasks: [], examHints: [] } });
    const index: any = { moduleNodeID: "m1", documents: [doc("a"), doc("b")] };
    const unloads: string[] = [];
    vi.stubGlobal("fetch", async (url: string, init: any) => {
      if (String(url).endsWith("/api/generate")) unloads.push(JSON.parse(init.body).model);
      return { ok: true, status: 200, text: async () => "{}" };
    });
    let blocked = false; const finished: string[] = [];
    const ai = new AIService({
      settings: () => ({ ...defaultLocalAI(), provider: "ollama", model: "m", notes: true }), resolveModule: () => ({ dir, name: "M" }),
      loadIndex: () => structuredClone(index), saveIndex: (i: any) => { index.documents = i.documents; }, emitIndex: () => {}, emitActivity: () => {}, analysisBusy: () => false,
      currentModule: () => null, log: () => {}, powerBlock: () => (blocked ? "battery" : null), runFinished: (s: string) => finished.push(s),
    } as any);
    // Datei „a“ ist sofort fertig, „b“ hängt in der Anfrage, bis sie abgebrochen wird.
    const seen: string[] = []; let hang = true;
    (ai as any).refineDocument = async (d: any) => {
      seen.push(d.id); const ctrl = (ai as any).beginRequest(); (ai as any).refineClient();
      if (d.id === "b" && hang) await new Promise((_, no) => ctrl.signal.addEventListener("abort", async () => { const { LocalAIError } = await import("../src/core/localai"); no(new LocalAIError("Abgebrochen", "cancelled")); }));
      return { ...d, notes: { ...d.notes, aiRefinedAt: 1, aiModel: "m" } };
    };
    const { needsAIRefinement } = await import("../src/core/localai");
    expect(index.documents.every((d: any) => needsAIRefinement(d))).toBe(true);
    ai.schedule("m1");
    await vi.waitFor(() => expect(seen).toEqual(["a", "b"]));
    blocked = true; await ai.pauseForPower();
    await vi.waitFor(() => expect(ai.busy).toBe(false));
    expect(unloads).toContain("m"); expect(finished).toEqual(["analysis"]);
    expect(index.documents.map((d: any) => !!d.notes.aiRefinedAt)).toEqual([true, false]);
    expect(ai.runStats).toEqual({ refined: 1, failed: 0 });
    // Gesperrt: Vormerken startet nichts.
    ai.schedule("m1"); expect(ai.busy).toBe(false);
    blocked = false; hang = false; ai.schedule("m1");
    await vi.waitFor(() => expect(index.documents[1].notes.aiRefinedAt).toBe(1));
    expect(seen).toEqual(["a", "b", "b"]);
  });
});

describe("Früheres Wecken aufräumen", () => {
  it("löscht die Aufgabe und stellt die Deckel-Einstellung zurück, sonst passiert nichts", async () => {
    const root = tmp(), calls: string[] = []; let task = true;
    const exec = async (file: string, args: string[]) => {
      calls.push([file, ...args].join(" "));
      if (args[0] === "/Query") return { stdout: "", code: task ? 0 : 1 };
      if (args[0] === "/Delete") task = false;
      return { stdout: "", code: 0 };
    };
    fs.mkdirSync(path.join(root, "NightWake")); fs.writeFileSync(path.join(root, "NightWake", "lid.json"), '{"ac":2}');
    const n = new NightRun(root, exec, "win32");
    expect(await n.removeLegacyWake()).toBe(true);
    expect(task).toBe(false); expect(fs.existsSync(path.join(root, "NightWake", "lid.json"))).toBe(false);
    expect(calls).toContain("powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 2");
    calls.length = 0; expect(await n.removeLegacyWake()).toBe(true); expect(calls).toHaveLength(1);
    calls.length = 0; await new NightRun(root, exec, "darwin").removeLegacyWake(); expect(calls).toEqual([]);
  });
});
