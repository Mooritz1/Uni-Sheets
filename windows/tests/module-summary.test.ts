// Spiegel: UniSheetsTests/ModuleSummaryTests.swift.
import { expect, it } from "vitest";
import { parseModuleSummary } from "../src/core/module-summary";

it("liest die geprüfte Modul-Zusammenfassung", () => {
  expect(parseModuleSummary("## Kurzbeschreibung\n<!-- keep:kurzbeschreibung -->\nWorum es geht.\n\n_Status: geprüft, X, 1.1.2027_\n<!-- /keep:kurzbeschreibung -->\n<!-- keep:zusammenfassung -->\n**Umfang:** VL 1–2\n\n**Themen:** A · B/C\n\n### VL 1 – Start\n- Punkt\n- U = R · I\n\n### Leer\n\n_Status: geprüft_\n<!-- /keep:zusammenfassung -->")).toEqual({
    intro: "Worum es geht.", scope: "VL 1–2", topics: ["A", "B/C"], sections: [{ title: "VL 1 – Start", body: "- Punkt\n- U = R · I" }],
  });
});

it("zeigt den automatischen Entwurf nicht", () => {
  expect(parseModuleSummary("<!-- keep:kurzbeschreibung -->\nEntwurf\n\n_Status: ungeprüft_\n<!-- /keep:kurzbeschreibung -->")).toBeNull();
  expect(parseModuleSummary("ohne Blöcke")).toBeNull();
});
