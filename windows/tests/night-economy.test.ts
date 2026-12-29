// Sparsamer Nachtlauf: Jede Datei wird nur einmal ausgewertet, Unterbrochenes geht weiter, ohne Arbeit lädt kein Modell,
// und wach (auch zugeklappt) bleibt der Rechner nur, solange etwas ansteht. Spiegel: `UniSheetsTests/NightEconomyTests.swift`.
import { afterEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { defaultLocalAI, defaultSchedule, hasGivenUp, startsSoon, type LocalAISettings } from "../src/core/localai";
import { defaultSettings, type DocumentNotes, type IndexedDocument, type ModuleIndex } from "../src/core/types";
import { AIService, type AIHost } from "../src/main/ai-service";
import { AppService } from "../src/main/app-service";
import { NightRun, parseLidAction } from "../src/main/night-run";
import { JSONStore } from "../src/main/store";
import { makePDF } from "./helpers";

const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), "us-eco-"));
const at = (day: number, h: number, m = 0) => new Date(2026, 11, day, h, m);
const notes = (extra: Partial<DocumentNotes> = {}): DocumentNotes => ({ overview: "", digests: [], importantPoints: [], definitions: [], formulas: [], tasks: [], examHints: [], ...extra });
const doc = (id: string, extra: Partial<DocumentNotes> = {}, pages = 1): IndexedDocument => ({ id, relativePath: `${id}.pdf`, fileType: "pdf", kind: "lecture", fingerprint: { size: 1, modifiedAt: 1 },
  contentHash: `hash-${id}`, pageCount: pages, title: id, usedOCR: false, keywords: [], topics: [], analyzedAt: "x", notes: notes(extra) });

function service(documents: IndexedDocument[], schedule: Partial<LocalAISettings["schedule"]> = {}, more: Partial<AIHost> = {}) {
  const dir = tmp(), store = new JSONStore(path.join(dir, "data"));
  const state = { index: { moduleNodeID: "m", documents } as unknown as ModuleIndex };
  const settings: LocalAISettings = { ...defaultLocalAI(), provider: "ollama", baseURL: "http://127.0.0.1:9", model: "tag", nightModel: "nacht", vision: false,
    schedule: { ...defaultSchedule(), prepareCards: false, improveKnowledge: false, ...schedule } };
  const make = () => new AIService({ settings: () => settings, resolveModule: () => ({ dir, name: "M" }), loadIndex: () => structuredClone(state.index), saveIndex: (i) => { state.index = i; },
    emitIndex: () => {}, emitActivity: () => {}, analysisBusy: () => false, currentModule: () => null, log: () => {}, store, ...more });
  return { dir, store, state, make, notesOf: (i = 0) => state.index.documents[i].notes! };
}
const idle = (ai: AIService) => vi.waitFor(() => expect(ai.busy).toBe(false), { timeout: 20_000 });

afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe("Nichts doppelt auswerten", () => {
  it("tagsüber Ausgewertetes bleibt nachts liegen, außer es ist ausdrücklich gewünscht", () => {
    const done = doc("a", { aiRefinedAt: "x", aiModel: "tag", aiSourceHash: "hash-a", aiCards: [] });
    expect(service([done]).make().hasNightWork(["m"])).toBe(false);
    expect(service([done], { improveDayFiles: true }).make().hasNightWork(["m"])).toBe(true);
    expect(service([done, doc("b")]).make().hasNightWork(["m"])).toBe(true);
    // Geänderter Inhalt zählt wieder als offen, fehlende Karten einmal auch.
    expect(service([{ ...done, contentHash: "neu" }]).make().hasNightWork(["m"])).toBe(true);
    const noCards = doc("a", { aiRefinedAt: "x", aiModel: "tag", aiSourceHash: "hash-a" });
    expect(service([noCards], { prepareCards: true }).make().hasNightWork(["m"])).toBe(true);
  });

  it("eine unterbrochene Datei macht bei der letzten offenen Anfrage weiter", async () => {
    const t = service([doc("a", {}, 12)]);
    const page = (n: number) => [{ text: `Thema ${n}`, size: 26, bold: true }, ...Array.from({ length: 24 }, (_, i) => ({ text: `Aussage ${n}.${i}: Der Regelkreis Nummer ${n} führt die Größe ${i} über einen Sensor zurück.`, size: 11 }))];
    fs.writeFileSync(path.join(t.dir, "a.pdf"), makePDF(Array.from({ length: 12 }, (_, n) => page(n))));
    const asked: string[] = []; let failAt = 2, abort = () => {};
    vi.stubGlobal("fetch", async (url: string, init: any) => {
      const reply = (body: unknown) => ({ ok: true, status: 200, text: async () => JSON.stringify(body), json: async () => body, body: null });
      if (!String(url).endsWith("/api/chat")) return reply({ models: [], capabilities: ["completion"] });
      if (asked.length + 1 === failAt) { abort(); throw Object.assign(new Error("abgebrochen"), { name: "AbortError" }); }
      asked.push(JSON.parse(init.body).messages.at(-1).content);
      return reply({ message: { content: JSON.stringify({ abschnitte: [], stichpunkte: [], begriffe: [], ueberblick: "Überblick über Regelkreise.", klausurfokus: [] }) }, done: true });
    });
    const first = t.make(); abort = () => first.stop();
    first.schedule("m"); await idle(first);
    expect(asked).toHaveLength(1);
    expect(t.notesOf().aiRefinedAt).toBeUndefined();
    expect(fs.existsSync(path.join(t.dir, "data", "Cache", "KI", "a.json"))).toBe(true);
    // Neustart der App: Die erste Anfrage kommt aus dem Zwischenstand.
    failAt = -1;
    const second = t.make(); second.schedule("m"); await idle(second);
    expect(t.notesOf().aiRefinedAt).toBeTruthy();
    expect(asked.length).toBeGreaterThan(1);
    expect(new Set(asked).size).toBe(asked.length);
    expect(fs.existsSync(path.join(t.dir, "data", "Cache", "KI", "a.json"))).toBe(false);
  }, 60_000);

  it("gibt eine Datei nach drei Fehlern auf, bis „Jetzt auswerten“ oder eine Änderung kommt", async () => {
    const t = service([doc("a")]); let tries = 0;
    const run = async (before: (ai: AIService) => void = () => {}) => {
      const ai = t.make(); vi.spyOn(ai, "refineDocument").mockImplementation(async () => { tries++; throw new Error("unlesbar"); });
      before(ai); ai.schedule("m"); await idle(ai); return ai;
    };
    for (let i = 0; i < 5; i++) await run();
    expect(tries).toBe(3); expect(hasGivenUp(t.state.index.documents[0])).toBe(true);
    expect(t.make().hasNightWork(["m"])).toBe(false);
    await run((ai) => ai.retryFailed(["m"]));
    expect(tries).toBe(4); expect(t.notesOf().aiFailures).toBe(1);
  });

  it("neues Datum bei gleichem Inhalt verwirft das Ergebnis nicht, neuer Inhalt schon", async () => {
    const t = service([doc("a")]), ai = t.make(); let calls = 0;
    vi.spyOn(ai, "refineDocument").mockImplementation(async (d) => {
      calls++;
      const now = t.state.index.documents[0];
      if (calls === 1) t.state.index = { ...t.state.index, documents: [{ ...now, contentHash: "neu", fingerprint: { size: 2, modifiedAt: 5 } }] };
      if (calls === 2) t.state.index = { ...t.state.index, documents: [{ ...now, relativePath: "b.pdf", fingerprint: { size: 2, modifiedAt: 9 } }] };
      return { ...d, notes: { ...d.notes!, aiRefinedAt: "x", aiModel: "tag", aiSourceHash: d.contentHash } };
    });
    ai.schedule("m"); await idle(ai);
    expect(calls).toBe(2);
    expect(t.state.index.documents[0]).toMatchObject({ relativePath: "b.pdf", fingerprint: { modifiedAt: 9 }, notes: { aiSourceHash: "neu" } });
  });

  it("Modul-Wissen nur, wenn sich an den Auswertungen etwas geändert hat", async () => {
    let text: string | null = null, chats = 0;
    const done = doc("a", { aiRefinedAt: "x", aiModel: "nacht", aiDepth: "deep", aiSourceHash: "hash-a", aiCards: [], aiOverview: "Regelkreise führen die Ausgangsgröße zurück und vergleichen sie mit dem Sollwert." });
    const t = service([done], { improveKnowledge: true }, { knowledge: { read: () => text, write: (_: string, v: string) => { text = v; } } as any });
    vi.stubGlobal("fetch", async (url: string) => {
      if (String(url).endsWith("/api/chat")) chats++;
      const body = { message: { content: JSON.stringify({ kurzbeschreibung: "", notizen: [] }) }, done: true };
      return { ok: true, status: 200, text: async () => JSON.stringify(body), json: async () => body, body: null };
    });
    const night = async () => { const ai = t.make(); ai.setScheduled(Date.now() + 3_600_000); ai.schedule("m"); await idle(ai); };
    expect(t.make().hasNightWork(["m"])).toBe(true);
    await night(); expect(chats).toBe(1);
    expect(t.make().hasNightWork(["m"])).toBe(false);
    await night(); expect(chats).toBe(1);
    t.state.index.documents[0].notes!.aiOverview = "Neu: Die Stabilität folgt aus den Polen der Übertragungsfunktion.";
    await night(); expect(chats).toBe(2);
  });
});

describe("Wach bleiben, nur solange etwas ansteht", () => {
  const app = (schedule: object, work: boolean) => {
    const root = tmp(), store = new JSONStore(root), d = defaultSettings(), power = { battery: false, open: true }, awake: boolean[] = [];
    store.write("settings.json", { ...d, localAI: { ...d.localAI, provider: "ollama", model: "m", schedule: { ...defaultSchedule(), enabled: true, onlyInWindow: true, ...schedule } } });
    const svc = new AppService(store, { notify: () => {}, keepAwake: (on: boolean) => awake.push(on), onBattery: () => power.battery, windowOpen: () => power.open } as any);
    (svc as any).linkedModuleIDs = () => ["m1"];
    vi.spyOn(svc.ai, "scheduleAll").mockImplementation(() => {});
    const model = vi.fn(async () => "m"); (svc as any).prepareNightModel = model;
    vi.spyOn(svc.ai, "hasNightWork").mockReturnValue(work);
    // `checkPower` fragt die echte Uhr ab.
    const tick = (now: Date) => { vi.useFakeTimers({ toFake: ["Date"], now }); try { svc.scheduleTick(now); } finally { vi.useRealTimers(); } };
    return { svc, power, awake, model, tick, log: () => svc.nightRun.lines().join("\n") };
  };

  it("ab sechs Stunden vor Beginn, nicht früher", () => {
    const s = { ...defaultSchedule(), enabled: true };
    expect(startsSoon(s, at(14, 18, 59))).toBe(false); expect(startsSoon(s, at(14, 19))).toBe(true); expect(startsSoon({ ...s, enabled: false }, at(14, 23))).toBe(false);
    const t = app({}, true);
    t.tick(at(14, 15)); expect(t.awake).toEqual([]);
    t.tick(at(14, 22)); expect(t.awake).toEqual([true]);
    t.power.battery = true; t.tick(at(14, 22, 1)); expect(t.awake).toEqual([true, false]);
    t.power.battery = false; t.tick(at(14, 22, 2)); t.power.open = false; t.tick(at(14, 22, 3)); expect(t.awake).toEqual([true, false, true, false]);
    t.svc.flush();
  });
  it("ohne Arbeit: nicht wach, kein Modell, Lauf sofort beendet", async () => {
    const t = app({}, false);
    t.tick(at(14, 22)); expect(t.awake).toEqual([]);
    t.tick(at(15, 2)); await vi.waitFor(() => expect(t.log()).toContain("Ende: Nichts Neues, kein Modell geladen"));
    t.tick(at(15, 2, 1)); expect(t.model).not.toHaveBeenCalled(); expect(t.awake.at(-1) ?? false).toBe(false);
    t.svc.flush();
  });
  it("abgeschaltet oder beim Beenden: gibt den Rechner frei", async () => {
    const off = app({ keepAwake: false }, true); off.tick(at(14, 22)); expect(off.awake).toEqual([]); off.svc.flush();
    const t = app({}, true); t.tick(at(14, 22)); await t.svc.stopAI(); expect(t.awake).toEqual([true, false]); t.svc.flush();
  });
});

describe("Zugeklappt weiterlaufen unter Windows", () => {
  const query = (ac: number) => `GUID der Energieeinstellung: 5ca83367-6e45-459f-a27b-476b1d01c936\n  Index: 003\n  Index der aktuellen Wechselstromeinstellung: 0x0000000${ac}\n  Index der aktuellen Gleichstromeinstellung: 0x00000001\n`;
  it("liest die Einstellung aus der übersetzten Ausgabe", () => {
    expect(parseLidAction(query(2))).toBe(2); expect(parseLidAction("Zugriff verweigert")).toBeNull();
  });
  it("schaltet „Beim Zuklappen“ um, sichert den alten Wert und stellt ihn zurück", async () => {
    const root = tmp(), calls: string[] = []; let ac = 2;
    const n = new NightRun(root, async (_f, args) => { calls.push(args.join(" ")); if (args[0] === "/setacvalueindex") ac = Number(args.at(-1)); return { stdout: args[0] === "/qh" ? query(ac) : "", code: 0 }; }, "win32");
    const file = path.join(root, "NightWake", "lid.json");
    await n.holdLid(); expect(ac).toBe(0); expect(JSON.parse(fs.readFileSync(file, "utf8"))).toEqual({ ac: 2 });
    await n.holdLid(); expect(JSON.parse(fs.readFileSync(file, "utf8"))).toEqual({ ac: 2 });
    await n.releaseLid(); expect(ac).toBe(2); expect(fs.existsSync(file)).toBe(false);
    // Schon auf „Nichts unternehmen“: nichts anfassen.
    ac = 0; calls.length = 0; await n.holdLid(); await n.releaseLid(); expect(calls).toHaveLength(1);
  });
});
