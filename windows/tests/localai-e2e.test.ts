// Echter Probelauf mit einem lokalen Ollama (nur mit UNISHEETS_AI_E2E=1). Spiegel: `endToEndWithOllama` (macOS).
import { describe, expect, it, afterAll } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { shutdownOCR, setOcrLangDir } from "../src/main/extraction";
import { analyzeFile } from "../src/main/extraction-client";
import { AIService, type AIActivity } from "../src/main/ai-service";
import { defaultLocalAI } from "../src/core/localai";
import type { ModuleIndex } from "../src/core/types";
import { makePDF } from "./helpers";

const on = process.env.UNISHEETS_AI_E2E === "1";
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "us-ai-"));
setOcrLangDir(path.join(tmp, "ocr"));
afterAll(async () => { await shutdownOCR(); });

describe.runIf(on)("Lokale KI – echter Probelauf", () => {
  it("wertet ein PDF aus und erzeugt Karten", async () => {
    const file = path.join(tmp, "VL1_Gleichstrom.pdf");
    fs.writeFileSync(file, makePDF([
      [{ text: "1 Ohmsches Gesetz", size: 20, bold: true }, { text: "Die Spannung U an einem Widerstand R ist proportional zum Strom I.", size: 11 },
       { text: "Es gilt U = R * I. Der Widerstand wird in Ohm angegeben.", size: 11 }, { text: "100 Ohm bei 2 A ergeben eine Spannung von 200 V.", size: 11 }],
      [{ text: "2 Kirchhoffsche Regeln", size: 20, bold: true }, { text: "Knotenregel: Die Summe aller Stroeme in einem Knoten ist null.", size: 11 },
       { text: "Maschenregel: Die Summe aller Spannungen in einer Masche ist null.", size: 11 }],
    ]));
    const { document: doc } = await analyzeFile({ filePath: file, type: "pdf", build: { fileName: "VL1_Gleichstrom.pdf", relativePath: "VL1_Gleichstrom.pdf", fileType: "pdf", fingerprint: { size: 1, modifiedAt: 1 }, moduleName: "Elektrotechnik" } });
    let idx: ModuleIndex = { moduleID: "m1", documents: [doc] } as never;
    const settings = { ...defaultLocalAI(), provider: "ollama" as const, model: process.env.UNISHEETS_AI_MODEL ?? "qwen3.5:4b", keepAliveMinutes: 1 };
    const acts: AIActivity[] = [];
    const ai = new AIService({
      settings: () => settings, resolveModule: () => ({ dir: tmp, name: "Elektrotechnik" }), loadIndex: () => idx, saveIndex: (i) => { idx = i; },
      emitIndex: () => {}, emitActivity: (a) => acts.push(a), analysisBusy: () => false, currentModule: () => null, log: () => {},
    });
    const t0 = Date.now();
    const refined = await ai.refineDocument(doc, tmp);
    console.log(`KI-Auswertung in ${Math.round((Date.now() - t0) / 1000)} s`);
    console.log("Überblick:", refined.notes?.aiOverview);
    console.log("Stichpunkte:", refined.notes?.aiKeyPoints?.map((k) => k.text));
    expect(refined.notes?.aiRefinedAt).toBeTruthy();
    expect((refined.notes?.aiOverview ?? "").length).toBeGreaterThan(40);
    const cards = await ai.generateCards("m1", { perDocument: 4 }, () => {});
    console.log("Karten:", cards.cards.map((c) => `${c.front} → ${c.back}`), cards.errors);
    expect(cards.cards.length).toBeGreaterThanOrEqual(2);
  }, 600_000);
});
