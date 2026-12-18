import Testing
@testable import UniSheets

/// Spiegel: `windows/tests/module-summary.test.ts`.
struct ModuleSummaryTests {
    @Test func readsReviewedSummary() throws {
        let s = try #require(ModuleSummary.parse("## Kurzbeschreibung\n<!-- keep:kurzbeschreibung -->\nWorum es geht.\n\n_Status: geprüft, X, 1.1.2027_\n<!-- /keep:kurzbeschreibung -->\n<!-- keep:zusammenfassung -->\n**Umfang:** VL 1–2\n\n**Themen:** A · B/C\n\n### VL 1 – Start\n- Punkt\n- U = R · I\n\n### Leer\n\n_Status: geprüft_\n<!-- /keep:zusammenfassung -->"))
        #expect(s.intro == "Worum es geht.")
        #expect(s.scope == "VL 1–2")
        #expect(s.topics == ["A", "B/C"])
        #expect(s.sections == [.init(title: "VL 1 – Start", body: "- Punkt\n- U = R · I")])
    }

    @Test func automaticDraftIsNotShown() {
        #expect(ModuleSummary.parse("<!-- keep:kurzbeschreibung -->\nEntwurf\n\n_Status: ungeprüft_\n<!-- /keep:kurzbeschreibung -->") == nil)
        #expect(ModuleSummary.parse("ohne Blöcke") == nil)
    }
}
