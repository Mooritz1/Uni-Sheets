import { describe, expect, it } from "vitest";
import { allowsRefinement, defaultSchedule, isActive, nextStart, normalizeLocalAI, normalizeSchedule, parseClock, scheduleStatus, scheduleTransition, windowEnd, windowStart, type AISchedule } from "../src/core/localai";

// Lokale Zeit wie in der App (Spiegel des Swift-Tests `scheduledRunWindow`).
const at = (day: number, h: number, m = 0) => new Date(2026, 11, day, h, m);

describe("Geplanter Durchlauf", () => {
  it("Zeitraum, über Mitternacht, nächster Beginn, Status", () => {
    const s: AISchedule = defaultSchedule();
    expect(isActive(s, at(15, 2))).toBe(false);
    s.enabled = true; // 01:00–07:00
    expect(isActive(s, at(15, 2))).toBe(true);
    expect(isActive(s, at(15, 7))).toBe(false);
    expect(windowStart(s, at(15, 6, 59))).toEqual(at(15, 1));
    expect(nextStart(s, at(15, 12))).toEqual(at(16, 1));
    expect(scheduleStatus(s, at(15, 12))).toBe("Morgen, 01:00 bis 07:00");
    expect(scheduleStatus(s, at(15, 0, 30))).toBe("Heute, 01:00 bis 07:00");
    expect(scheduleStatus(s, at(15, 3))).toBe("Läuft gerade, bis 07:00");
    s.startMinutes = 22 * 60; s.endMinutes = 6 * 60;
    expect(isActive(s, at(15, 23))).toBe(true);
    expect(windowStart(s, at(16, 3))).toEqual(at(15, 22));
    expect(windowEnd(s, at(16, 3))).toEqual(at(16, 6));
    expect(isActive(s, at(16, 12))).toBe(false);
    expect(allowsRefinement(s, at(16, 12))).toBe(true);
    s.onlyInWindow = true;
    expect(allowsRefinement(s, at(16, 12))).toBe(false);
    expect(allowsRefinement(s, at(16, 23))).toBe(true);
  });

  it("Übergänge: Start einmal je Zeitraum, einmal alles neu, Ende", () => {
    const s = { ...defaultSchedule(), enabled: true };
    let w: number | null = null;
    let r = scheduleTransition(s, at(15, 0, 59), w); expect(r.action).toBe("none"); w = r.window;
    r = scheduleTransition(s, at(15, 1), w); expect(r.action).toBe("start"); w = r.window;
    r = scheduleTransition(s, at(15, 3), w); expect(r.action).toBe("none");
    r = scheduleTransition(s, at(15, 7), w); expect(r.action).toBe("end"); w = r.window;
    expect(w).toBeNull();
    r = scheduleTransition({ ...s, redoAllNext: true }, at(16, 1, 30), w); expect(r.action).toBe("startRedo");
    expect(scheduleTransition({ ...s, enabled: false }, at(16, 2), r.window).action).toBe("end");
  });

  it("Gespeicherte Werte tolerant übernehmen", () => {
    expect(normalizeLocalAI({ provider: "ollama" }).schedule).toEqual(defaultSchedule());
    const n = normalizeSchedule({ enabled: true, startMinutes: 9999, endMinutes: -5, keepAwake: "ja" });
    expect(n).toMatchObject({ enabled: true, startMinutes: 1439, endMinutes: 0, keepAwake: true });
    expect(parseClock("22:30")).toBe(1350);
    expect(parseClock("24:00")).toBeNull();
  });
});

describe("Geplanter Durchlauf im Service", () => {
  it("startet im Zeitraum (einmal alles neu), endet danach und erlaubt „Jetzt trotzdem auswerten“", async () => {
    const fs = await import("node:fs"), os = await import("node:os"), path = await import("node:path");
    const { vi } = await import("vitest");
    const { AppService } = await import("../src/main/app-service");
    const { JSONStore } = await import("../src/main/store");
    const { defaultSettings } = await import("../src/core/types");
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-sched-"));
    const store = new JSONStore(tmp);
    const d = defaultSettings();
    store.write("settings.json", { ...d, localAI: { ...d.localAI, provider: "ollama", model: "m", schedule: { ...defaultSchedule(), enabled: true, onlyInWindow: true, redoAllNext: true } } });
    const awake: boolean[] = [];
    const svc = new AppService(store, { notify: () => {}, keepAwake: (on: boolean) => awake.push(on), onBattery: () => false, windowOpen: () => true } as any);
    const ai = (svc as any).ai;
    const redo = vi.spyOn(ai, "redo").mockImplementation(() => {}), all = vi.spyOn(ai, "scheduleAll").mockImplementation(() => {}), stop = vi.spyOn(ai, "stop");
    (svc as any).linkedModuleIDs = () => ["m1"];
    (svc as any).prepareNightModel = async () => "m";   // spricht sonst mit dem echten Ollama
    vi.spyOn(ai, "hasNightWork").mockReturnValue(true);
    svc.scheduleTick(at(15, 2));
    expect(ai.activity.scheduledUntil).toBe(at(15, 7).getTime());
    await vi.waitFor(() => expect(redo).toHaveBeenCalledWith("m1"));
    expect(svc.settings.localAI.schedule.redoAllNext).toBe(false);
    svc.scheduleTick(at(15, 3));
    expect(redo).toHaveBeenCalledTimes(1);
    svc.scheduleTick(at(16, 1, 5));
    await vi.waitFor(() => expect(all).toHaveBeenCalledWith(["m1"]));
    svc.scheduleTick(at(16, 8));
    expect(ai.activity.scheduledUntil).toBeNull();
    expect(stop).toHaveBeenCalled();
    // Außerhalb des Zeitraums: „Jetzt trotzdem auswerten“ übergeht den Zeitplan.
    // Uhr feststellen: aiRefine fragt die echte Zeit ab, nachts (1–7 Uhr) schlug der Test sonst fehl.
    vi.useFakeTimers({ toFake: ["Date"], now: at(16, 12) });
    await svc.aiRefine(null, false);
    vi.useRealTimers();
    expect(ai.activity.manualRun).toBe(true);
    await svc.aiStop();
    expect(ai.activity.manualRun).toBe(false);
    // Wach nur im Zeitraum, danach darf der Rechner schlafen.
    expect(awake).toEqual([true, false]);
    svc.flush();
  });
});
