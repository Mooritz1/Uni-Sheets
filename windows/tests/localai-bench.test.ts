// Feinabstimmung, Modell-Einschätzung und Bewertung des Modell-Vergleichs (Spiegel: LocalAITests.swift).
import { describe, expect, it } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { extract } from "../src/main/extraction";
import { plainText } from "../src/core/analysis/extracted";
import { makePDF } from "./helpers";
import {
  DEFAULT_BUDGET, FIGURE_NOTE, needsImage, notesPrompt, planBatches,
  LocalAIClient, assessModel, bestResult, billions, budgetFor, defaultLocalAI, normalizeLocalAI, presetTuning, recommendedPreset,
  scoreBenchmark, tuningOf, verdictOf, type FetchLike,
} from "../src/core/localai";
import { benchmarkSlideJPEG } from "../src/main/benchmark-slide";

function fakeFetch(routes: Record<string, (body: any) => { status?: number; json?: unknown }>) {
  const calls: { url: string; body: any }[] = [];
  const f: FetchLike = async (url, init) => {
    const body = init?.body ? JSON.parse(init.body) : undefined;
    calls.push({ url, body });
    const key = Object.keys(routes).find((k) => url.endsWith(k));
    if (!key) throw Object.assign(new Error("fetch failed"), { cause: { code: "ECONNREFUSED" } });
    const r = routes[key](body);
    return { ok: (r.status ?? 200) < 400, status: r.status ?? 200, text: async () => JSON.stringify(r.json ?? {}) };
  };
  return { f, calls };
}
const ollama = { ...defaultLocalAI(), provider: "ollama" as const, model: "qwen3.5:4b" };

describe("Feinabstimmung", () => {
  it("Voreinstellungen, eigene Werte und Empfehlung", () => {
    expect(tuningOf(defaultLocalAI())).toEqual(presetTuning("balanced"));
    expect(presetTuning("thorough")).toMatchObject({ contextTokens: 32768, thinking: true });
    const custom = normalizeLocalAI({ preset: "custom", contextTokens: 999_999, imageMaxSide: 10, imagesPerCall: 4, thinking: true });
    expect(tuningOf(custom)).toEqual({ contextTokens: 131072, imageMaxSide: 512, imagesPerCall: 4, thinking: true });
    expect(normalizeLocalAI({ preset: "quatsch" }).preset).toBe("balanced");
    expect([recommendedPreset(8), recommendedPreset(24), recommendedPreset(64)]).toEqual(["fast", "balanced", "thorough"]);
    const b = budgetFor(presetTuning("fast"));
    expect(b.charsPerCall).toBe(Math.trunc(8192 * 0.55)); expect(b.imagesPerCall).toBe(2);
    expect(budgetFor(presetTuning("thorough")).sectionsPerCall).toBe(8);
  });
  it("Kontext und Nachdenken aus der Feinabstimmung, Tempo aus der Antwort", async () => {
    const { f, calls } = fakeFetch({
      "/api/show": () => ({ json: { capabilities: ["completion", "thinking"] } }),
      "/api/chat": () => ({ json: { message: { content: "x" }, eval_count: 100, eval_duration: 2e9 } }),
    });
    const r = await new LocalAIClient({ ...ollama, preset: "thorough" }, f).chatDetailed({ system: "S", prompt: "P", maxTokens: 100 });
    const body = calls.find((c) => c.url.endsWith("/api/chat"))!.body;
    expect(body.think).toBe(true); expect(body.options.num_ctx).toBe(32768); expect(body.options.num_predict).toBe(300);
    expect(r.outputTokens).toBe(100); expect(r.tokensPerSecond).toBeCloseTo(50);
  });
  it("Modell-Infos: lesbar, defekt, Server aus", async () => {
    const ok = fakeFetch({ "/api/show": () => ({ json: { capabilities: ["completion", "vision"], model_info: { "qwen35.context_length": 262144 } } }) });
    expect(await new LocalAIClient(ollama, ok.f).modelInfo("qwen3.5:4b")).toMatchObject({ readable: true, contextLength: 262144 });
    const broken = fakeFetch({ "/api/show": () => ({ status: 500, json: { error: "unable to load model" } }) });
    expect((await new LocalAIClient(ollama, broken.f).modelInfo("x"))?.readable).toBe(false);
    expect(await new LocalAIClient(ollama, fakeFetch({}).f).modelInfo("x")).toBeNull();
  });
});

describe("Modell-Einschätzung", () => {
  it("bewertet Größe, Packung, Fähigkeiten und Lesbarkeit", () => {
    expect(billions("1.73B")).toBeCloseTo(1.73); expect(billions("800M")).toBeCloseTo(0.8); expect(billions("")).toBeUndefined();
    const good = { name: "qwen3.5:4b", parameterSize: "4.7B", quantization: "Q4_K_M", sizeBytes: 3.4e9 };
    const info = { readable: true, capabilities: ["completion", "vision"] };
    expect(verdictOf(assessModel(good, info, 24), info)).toBe("suitable");
    const small = { name: "hf.co/x/lfm3-2b-vl-abliter8-gguf:BF16", parameterSize: "1.73B", quantization: "BF16", sizeBytes: 3.7e9 };
    const notes = assessModel(small, info, 24);
    expect(verdictOf(notes, info)).toBe("limited");
    expect(notes.filter((n) => n.level === "warn")).toHaveLength(3);
    const broken = { readable: false, capabilities: [], error: "x" };
    expect(verdictOf(assessModel({ name: "bonsai" }, broken, 24), broken)).toBe("unusable");
    expect(verdictOf(assessModel(good, undefined, 24), undefined)).toBe("unknown");
  });
});

describe("Modell-Vergleich", () => {
  const perfect = JSON.stringify({
    sections: [
      { n: 1, summary: "Das Ohmsche Gesetz verknüpft Spannung, Strom und Widerstand linear miteinander.", keyPoints: ["U = R · I", "Leistung P = U · I"] },
      { n: 2, summary: "Die Kirchhoffschen Regeln beschreiben Knoten und Maschen in jedem Netzwerk.", keyPoints: ["Knotenregel", "Maschenregel", "Reihenschaltung addiert Widerstände"] },
      { n: 3, summary: "Die Wheatstone-Brücke misst unbekannte Widerstände über den Abgleich der Brücke.", keyPoints: ["R1/R2 = R3/R4"] },
    ],
    terms: [{ term: "Masche", explanation: "geschlossener Umlauf", page: 2 }],
    overview: "Die Probe behandelt Gleichstromnetze: zuerst das Ohmsche Gesetz, dann die Kirchhoffschen Regeln und schließlich die Wheatstone-Brücke zur genauen Widerstandsmessung im Labor.",
    examFocus: ["Ohmsches Gesetz anwenden", "Abgleichbedingung"],
  });
  it("volle Punkte für eine vollständige, schnelle Antwort; ohne Bild keine Bildpunkte", () => {
    expect(scoreBenchmark(perfect, 20, true)).toEqual({ structure: 25, facts: 25, accuracy: 10, image: 20, speed: 20, total: 100 });
    const blind = scoreBenchmark(perfect, 120, false);
    expect(blind.image).toBe(0); expect(blind.speed).toBe(0);
    expect(scoreBenchmark("kein JSON", 10, true).total).toBe(20);
  });
  it("beste Wahl: Punkte, dann Tempo", () => {
    const s = (total: number) => ({ structure: 0, facts: 0, accuracy: 0, image: 0, speed: 0, total });
    const best = bestResult([{ model: "a", score: s(90), ms: 5000, vision: true }, { model: "b", score: s(95), ms: 9000, vision: true },
      { model: "c", score: s(95), ms: 4000, vision: true }, { model: "d", vision: true, error: "x" }]);
    expect(best?.model).toBe("c");
  });
  it("zeichnet das Probe-Seitenbild", async () => {
    const b64 = await benchmarkSlideJPEG();
    const buf = Buffer.from(b64, "base64");
    expect(buf[0]).toBe(0xff); expect(buf[1]).toBe(0xd8); expect(buf.length).toBeGreaterThan(10_000);
  });
});

describe("Abbildungen in PDFs erkennen", () => {
  const long = (t: string) => Array.from({ length: 12 }, (_, i) => ({ text: `${t} Zeile ${i + 1}: Dieser Text ist lang genug, damit die Seite als Textseite gilt.`, size: 12 }));
  it("misst Bildfläche und Pfade je Seite und schickt Seiten mit Abbildung als Bild", async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "us-fig-"));
    const file = path.join(dir, "VL.pdf");
    fs.writeFileSync(file, makePDF([
      { lines: long("Nur Text") },
      { lines: long("Mit Foto"), image: { x: 0.1, y: 0.1, w: 0.5, h: 0.4 } },
      { lines: long("Mit Diagramm"), lines2D: 60 },
      { lines: long("Mit Logo"), image: { x: 0.9, y: 0.9, w: 0.05, h: 0.05 } },
      { lines: long("Mit Hintergrund"), image: { x: 0, y: 0, w: 1, h: 1 } },
    ]));
    const ex = await extract(file, "pdf");
    const g = ex.pages.map((p) => p.graphics);
    expect(g[0]).toEqual({ imageArea: 0, paths: 0 });
    expect(g[1]!.imageArea).toBeCloseTo(0.2, 2);
    expect(g[2]!.paths).toBe(60);
    expect(g[3]!.imageArea).toBe(0);
    expect(g[4]!.imageArea).toBe(0);
    const pages = ex.pages.map((p) => ({ index: p.index, chars: plainText(p).length, imageArea: p.graphics?.imageArea, paths: p.graphics?.paths }));
    expect(pages.map(needsImage)).toEqual([false, true, true, false, false]);
    const sections = [0, 1, 2, 3, 4].map((i) => ({ title: `T${i}`, firstPage: i, lastPage: i, text: plainText(ex.pages[i]) }));
    const batches = planBatches(sections, pages, { vision: true, budget: { ...DEFAULT_BUDGET, imagesPerCall: 1 } });
    // Je Aufruf nur ein Bild erlaubt: die Abbildungen landen in getrennten Aufrufen statt verloren zu gehen.
    expect(batches.flatMap((b) => b.imagePages)).toEqual([1, 2]);
    expect(batches.every((b) => b.imagePages.length <= 1)).toBe(true);
    expect(planBatches(sections, pages, { vision: false }).flatMap((b) => b.imagePages)).toEqual([]);
    const prompt = notesPrompt({ documentTitle: "VL", kind: "lecture", batch: batches.find((b) => b.imagePages.length)!, part: 1, parts: 1 });
    expect(prompt).toContain(FIGURE_NOTE);
    fs.rmSync(dir, { recursive: true, force: true });
  });
  it("Scans zuerst, dann große Abbildungen, dann textarme Seiten", () => {
    const pages = [
      { index: 0, chars: 100 },
      { index: 1, chars: 900, imageArea: 0.1 },
      { index: 2, chars: 900, imageArea: 0.6 },
      { index: 3, chars: 0, ocr: true },
    ];
    const sections = [{ title: "A", firstPage: 0, lastPage: 3, text: "x" }];
    expect(planBatches(sections, pages, { vision: true, budget: { ...DEFAULT_BUDGET, imagesPerCall: 2 } })[0].imagePages).toEqual([2, 3]);
    expect(planBatches(sections, pages, { vision: true, budget: { ...DEFAULT_BUDGET, imagesPerCall: 3 } })[0].imagePages).toEqual([1, 2, 3]);
  });
});
