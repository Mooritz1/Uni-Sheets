import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, expect, it, vi } from "vitest";
import { beginMinutes, defaultSchedule, lastNightRun, nightLaunchDecision, normalizeSchedule, parseLidAction, taskStatus, taskXML } from "../src/core/localai";
import { defaultSettings } from "../src/core/types";
import { AppService } from "../src/main/app-service";
import { NightWake } from "../src/main/night-wake";
import { JSONStore } from "../src/main/store";

// Spiegelt `UniSheetsTests/NightWakeTests.swift`. `schtasks` und `powercfg` sind Attrappen.
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), "us-wake-"));
const at = (day: number, h: number, m = 0) => new Date(2026, 11, day, h, m);
const EXE = 'C:\\Users\\A & B\\Uni-Sheets.exe';
const lidOutput = (ac: number, dc = 1) => `GUID des Energieschemas: 381b4222-f694-41f0-9685-ff5bb260df2e  (Ausbalanciert)\r\n  GUID der Untergruppe: 4f971e89-eebd-4455-a8de-9e59040e7347\r\n    Index der möglichen Einstellung: 000\r\n    Index der möglichen Einstellung: 001\r\n    Index der aktuellen Wechselstromeinstellung: 0x0000000${ac}\r\n    Index der aktuellen Gleichstromeinstellung: 0x0000000${dc}\r\n`;

/** Merkt sich Aufgabe und Deckel-Einstellung wie Windows. */
class FakeWindows {
  task: string | null = null; lid = 1; calls: string[] = [];
  exec = async (file: string, args: string[]) => {
    this.calls.push([file, ...args].join(" "));
    if (file === "schtasks.exe") {
      if (args[0] === "/Create") this.task = fs.readFileSync(args[args.indexOf("/XML") + 1], "utf16le");
      if (args[0] === "/Delete") this.task = null;
      if (args[0] === "/Query") return { stdout: this.task ?? "", code: this.task ? 0 : 1 };
    }
    if (args[0] === "/setacvalueindex") this.lid = Number(args[4]);
    if (args[0] === "/qh") return { stdout: lidOutput(this.lid), code: 0 };
    return { stdout: "", code: 0 };
  };
  wake(root: string) { return new NightWake(root, this.exec, "win32", EXE, "PC\\Anna & Bo"); }
}

describe("Nachtlauf wecken: Regeln", () => {
  it("Weckzeit über Mitternacht, robuste Einstellungen", () => {
    expect([beginMinutes(60, 0), beginMinutes(1, 0), beginMinutes(60, 180)]).toEqual([58, 1439, 1320]);
    expect(normalizeSchedule({ wake: { enabled: true, leadMinutes: 7, lidStaysAwake: "x" } }).wake).toEqual({ enabled: true, leadMinutes: 0, lidStaysAwake: false });
    expect(normalizeSchedule({}).wake).toEqual({ enabled: false, leadMinutes: 0, lidStaysAwake: false });
  });
  it("Aufgabe: weckt, nur am Netzteil, Pfad maskiert, Status erkennt Abweichungen", () => {
    const xml = taskXML({ exePath: EXE, begin: 1320, user: "PC\\<x>" });
    for (const part of ["<WakeToRun>true</WakeToRun>", "<DisallowStartIfOnBatteries>true", "T22:00:00", "A &amp; B", "PC\\&lt;x&gt;", "<Arguments>--nightrun</Arguments>", "<RunLevel>LeastPrivilege"]) expect(xml).toContain(part);
    expect(taskStatus(xml, { exePath: EXE, begin: 1320 })).toBe("current");
    expect(taskStatus(xml, { exePath: EXE, begin: 1319 })).toBe("outdated");
    expect(taskStatus(xml, { exePath: "C:\\x.exe", begin: 1320 })).toBe("outdated");
    expect(taskStatus(null, { exePath: EXE, begin: 1320 })).toBe("notInstalled");
    expect(() => taskXML({ exePath: EXE, begin: 1440 })).toThrow();
  });
  it("liest die Deckel-Einstellung unabhängig von der Sprache", () => {
    expect([parseLidAction(lidOutput(1)), parseLidAction(lidOutput(0, 2)), parseLidAction(""), parseLidAction("Fehler 0x1")]).toEqual([1, 0, null, null]);
  });
  it("Start mit --nightrun: auswerten, warten oder beenden", () => {
    expect(nightLaunchDecision(true, null, at(15, 2), 0)).toBe("run");
    expect(nightLaunchDecision(false, at(15, 1), at(15, 0, 58), 0)).toBe("wait");
    expect(nightLaunchDecision(false, at(15, 1), at(14, 22), 180)).toBe("wait");
    expect(nightLaunchDecision(false, at(16, 1), at(15, 9), 0)).toBe("quit");
    expect(nightLaunchDecision(false, null, at(15, 9), 0)).toBe("quit");
  });
  it("Protokoll zeigt den letzten Lauf", () => expect(lastNightRun(["a Nachtlauf beginnt", "b Ende", "c Nachtlauf beginnt", "d"])).toEqual(["c Nachtlauf beginnt", "d"]));
});

describe("Nachtlauf wecken: Ausführung", () => {
  it("legt die Aufgabe an, entfernt sie und räumt Zwischendateien weg", async () => {
    const w = new FakeWindows(), n = w.wake(tmp());
    expect(await n.status(58)).toBe("notInstalled");
    expect(await n.uninstall()).toBe(true);
    expect(w.calls.some((c) => c.includes("/Delete"))).toBe(false);
    expect(await n.install(58)).toBe(true);
    expect(w.task!.charCodeAt(0)).toBe(0xfeff);
    expect(await n.status(58)).toBe("current");
    const file = w.calls.find((c) => c.includes("/Create"))!.match(/\/XML (.*) \/F/)![1];
    expect(fs.existsSync(file)).toBe(false);
    expect(await n.uninstall()).toBe(true); expect(w.task).toBeNull();
  });
  it("stellt die Deckel-Einstellung wieder her, auch nach einem Absturz", async () => {
    const root = tmp(), w = new FakeWindows(); w.lid = 2;
    await w.wake(root).holdLid(); expect(w.lid).toBe(0);
    await w.wake(root).holdLid();
    await w.wake(root).releaseLid(); expect(w.lid).toBe(2);
    const before = w.calls.length;
    await w.wake(root).releaseLid(); expect(w.calls.length).toBe(before);
    w.lid = 0; await w.wake(root).holdLid(); await w.wake(root).releaseLid(); expect(w.lid).toBe(0);
  });
  it("tut auf anderen Systemen nichts", async () => {
    const w = new FakeWindows(), n = new NightWake(tmp(), w.exec, "darwin", EXE);
    await n.install(58); await n.holdLid(); await n.releaseLid(); await n.uninstall();
    expect([await n.status(58), w.calls]).toEqual(["notInstalled", []]);
  });
});

describe("Nachtlauf im Service", () => {
  const make = async (wake: object, chosen: string | null = "m") => {
    const root = tmp(), store = new JSONStore(root), d = defaultSettings(), w = new FakeWindows();
    store.write("settings.json", { ...d, localAI: { ...d.localAI, provider: "ollama", model: "m", schedule: { ...defaultSchedule(), enabled: true, redoAllNext: true, wake } } });
    const awake: boolean[] = [], quit = vi.fn(), power = { battery: false };
    const svc = new AppService(store, { notify: () => {}, keepAwake: (on: boolean) => awake.push(on), quit, onBattery: () => power.battery, nightWake: w.wake(root) } as any);
    const ai = (svc as any).ai;
    vi.spyOn(ai, "redo").mockImplementation(() => {}); vi.spyOn(ai, "scheduleAll").mockImplementation(() => {});
    (svc as any).linkedModuleIDs = () => ["m1"];
    (svc as any).prepareNightModel = async () => chosen;
    return { svc, ai, w, awake, quit, power, log: () => svc.nightWake.lines().join("\n") };
  };
  const on = { enabled: true, leadMinutes: 0, lidStaysAwake: true };

  it("geweckt gestartet: hält wach, wertet aus, protokolliert und beendet sich", async () => {
    const t = await make(on);
    await t.svc.nightRunTriggered(true, at(15, 0, 58));
    expect(t.awake).toEqual([true]);
    await vi.waitFor(() => expect(t.w.lid).toBe(0));
    t.svc.scheduleTick(at(15, 1));
    await vi.waitFor(() => expect(t.ai.redo).toHaveBeenCalledWith("m1"));
    t.ai.runStats = { refined: 5, failed: 1 };
    t.svc.scheduleTick(at(15, 1, 1)); expect(t.quit).not.toHaveBeenCalled();
    t.svc.scheduleTick(at(15, 1, 2));
    await vi.waitFor(() => expect(t.quit).toHaveBeenCalledTimes(1));
    expect([t.awake, t.w.lid]).toEqual([[true, false], 1]);
    expect(t.log()).toContain("Uni-Sheets dafür gestartet");
    expect(t.log()).toContain("Ende: Alles ausgewertet. 5 Datei(en) ausgewertet, 1 fehlgeschlagen.");
    t.svc.scheduleTick(at(15, 1, 3)); t.svc.scheduleTick(at(15, 7));
    expect(t.log().match(/Ende:/g)).toHaveLength(1);
    t.svc.flush();
  });
  it("lief schon: beendet sich nicht; Akkubetrieb gibt den Rechner frei", async () => {
    const t = await make(on);
    await t.svc.nightRunTriggered(false, at(15, 0, 58));
    await vi.waitFor(() => expect(t.w.lid).toBe(0));
    t.power.battery = true; await t.svc.nightOnBattery();
    expect([t.awake, t.w.lid]).toEqual([[true, false], 1]);
    t.svc.scheduleTick(at(15, 1)); t.svc.scheduleTick(at(15, 7));
    await vi.waitFor(() => expect(t.log()).toContain("Ende: Zeitraum beendet"));
    expect(t.quit).not.toHaveBeenCalled(); expect(t.awake).toEqual([true, false]);
    t.svc.flush();
  });
  it("verpasst: beendet sich gleich wieder", async () => {
    const t = await make(on);
    await t.svc.nightRunTriggered(true, at(15, 9));
    expect(t.quit).toHaveBeenCalled(); expect(t.log()).toContain("verpasst"); expect(t.awake).toEqual([]);
    t.svc.flush();
  });
  it("kein Modell lädt: verwirft nichts und merkt „alles neu“ wieder vor", async () => {
    const t = await make(on, null);
    t.svc.scheduleTick(at(15, 2));
    await vi.waitFor(() => expect(t.log()).toContain("Ende: Kein Modell verfügbar"));
    expect(t.ai.redo).not.toHaveBeenCalled(); expect(t.svc.settings.localAI.schedule.redoAllNext).toBe(true);
    t.svc.scheduleTick(at(15, 2, 1)); expect(t.ai.scheduleAll).not.toHaveBeenCalled();
    t.svc.flush();
  });
  it("versucht es nach einem Fehler zweimal neu", async () => {
    const t = await make({ enabled: false });
    let minute = 0;
    const tick = () => t.svc.scheduleTick(at(15, 2, minute++));
    for (let i = 1; i <= 3; i++) {
      tick(); await vi.waitFor(() => expect((t.svc as any).runStarted).toBe(true));
      t.ai.emit({ lastError: "Server weg." });
      tick(); tick();
      if (i === 1) tick();
      await new Promise((r) => setTimeout(r, 0));
    }
    await vi.waitFor(() => expect(t.log()).toContain("Ende: Nach Fehler beendet"));
    expect(t.log()).toContain("Neuer Versuch (2 von 2)"); expect(t.log()).not.toContain("3 von 2");
    t.svc.flush();
  });
  it("zieht die Aufgabe nach, wenn sich Uhrzeit oder Schalter ändern", async () => {
    const t = await make({ enabled: false });
    const set = (p: object) => t.svc.updateSettings({ localAI: { ...t.svc.settings.localAI, schedule: { ...t.svc.settings.localAI.schedule, ...p } } });
    await set({ wake: { ...on } }); expect((await t.svc.nightWakeStatus()).status).toBe("current");
    await set({ startMinutes: 1320 }); expect((await t.svc.nightWakeStatus()).status).toBe("current");
    expect(t.w.task).toContain("T21:58:00");
    await set({ enabled: false }); await t.svc.nightWakeStatus(); expect(t.w.task).toBeNull();
    t.svc.flush();
  });
});
