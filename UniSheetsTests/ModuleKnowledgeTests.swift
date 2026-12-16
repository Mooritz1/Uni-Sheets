import Foundation
import Testing
@testable import UniSheets

/// Modul-Wissen (`Kontext/…/Modul.md`), Nachtlauf mit Tiefenanalyse und vorbereiteten Karten, erweiterter Modellvergleich.
/// Spiegel: `windows/tests/localai-knowledge.test.ts`. Nur Beispieltexte, keine echten Kontext-Dateien.
struct ModuleKnowledgeTests {
    static let sample = """
        ---
        typ: "modul"
        titel: "Regelungstechnik"
        modul_id: "abc"
        inhalte: "vollständig"
        ---

        # Regelungstechnik

        > **Für lokale KI-Modelle:** Ändere nur keep-Abschnitte.

        ## Eckdaten
        <!-- auto:eckdaten -->
        - 3 Dateien
        <!-- /auto:eckdaten -->

        ## Kurzbeschreibung
        <!-- keep:kurzbeschreibung -->
        _Entwurf aus der automatischen Analyse – bitte prüfen._

        Regelkreise und Stabilität.

        _Status: ungeprüft_
        <!-- /keep:kurzbeschreibung -->

        ## Notizen und Ergänzungen
        <!-- keep:notizen -->
        _Hier dürfen Moritz und lokale KI-Modelle Erkenntnisse ergänzen._
        - Der PID-Regler kombiniert P-, I- und D-Anteil (VL3.pdf, S. 4; Moritz, 2026-12-01)
        <!-- /keep:notizen -->
        """

    private func doc(_ path: String, pages: Int = 10, notes: DocumentNotes? = nil, kind: DocumentKind? = nil) -> IndexedDocument {
        var d = IndexedDocument(relativePath: path, fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast),
                                pageCount: pages, title: path, usedOCR: false, keywords: [], topics: [], analyzedAt: .distantPast)
        d.notes = notes
        if let kind { d.kind = kind }
        return d
    }

    @Test func parsesFrontmatterAndKeepBlocks() {
        let fm = ModuleKnowledge.frontmatter(Self.sample)
        #expect(fm["titel"] == "Regelungstechnik")
        #expect(fm["inhalte"] == "vollständig")
        #expect(!ModuleKnowledge.isLean(Self.sample))
        #expect(ModuleKnowledge.isLean(Self.sample.replacingOccurrences(of: "\"vollständig\"", with: "\"nur Dateiliste (Verwaltungsordner)\"")))
        #expect(ModuleKnowledge.keep("notizen", in: Self.sample)?.contains("PID-Regler") == true)
        #expect(ModuleKnowledge.summaryIsReplaceable(Self.sample))
    }

    @Test func digestDropsCommentsFrontmatterAndHints() {
        let d = ModuleKnowledge.digest(Self.sample)
        #expect(!d.contains("<!--"))
        #expect(!d.contains("typ:"))
        #expect(!d.contains("Für lokale KI-Modelle"))
        #expect(!d.contains("Entwurf aus"))
        #expect(d.contains("Regelkreise und Stabilität."))
        #expect(d.contains("PID-Regler"))
    }

    @Test func replaceOnlyTouchesKeepBlock() {
        let out = ModuleKnowledge.replacingKeep("kurzbeschreibung", with: "Neu.", in: Self.sample, heading: "Kurzbeschreibung")
        #expect(out.contains("<!-- keep:kurzbeschreibung -->\nNeu.\n<!-- /keep:kurzbeschreibung -->"))
        #expect(out.contains("<!-- auto:eckdaten -->\n- 3 Dateien\n<!-- /auto:eckdaten -->"))
        #expect(!out.contains("Status: ungeprüft"))
        let appended = ModuleKnowledge.replacingKeep("lernplan", with: "- Woche 1", in: Self.sample, heading: "Lernplan")
        #expect(appended.hasSuffix("## Lernplan\n<!-- keep:lernplan -->\n- Woche 1\n<!-- /keep:lernplan -->\n"))
    }

    @Test func appendingNotesSkipsDuplicates() {
        let dup = "- Der PID-Regler kombiniert P-, I- und D-Anteil (VL3.pdf, S. 5; qwen3.5:9b, 2026-12-15)"
        let new = "- Die Sprungantwort zeigt Überschwingen und Ausregelzeit (VL4.pdf, S. 2; qwen3.5:9b, 2026-12-15)"
        let r = ModuleKnowledge.appendingNotes([dup, new, new], to: Self.sample)
        #expect(r.added == 1)
        #expect(ModuleKnowledge.keep("notizen", in: r.text)?.hasSuffix(new) == true)
        #expect(ModuleKnowledge.appendingNotes([dup], to: Self.sample).text == Self.sample)
    }

    @Test func userSummaryIsNeverReplaced() {
        let own = ModuleKnowledge.replacingKeep("kurzbeschreibung", with: "Mein eigener Text.", in: Self.sample, heading: "Kurzbeschreibung")
        #expect(!ModuleKnowledge.summaryIsReplaceable(own))
        let imp = ModuleKnowledge.Improvement(summary: String(repeating: "Regelkreise werden analysiert. ", count: 4), notes: [])
        #expect(ModuleKnowledge.applying(imp, to: own, model: "m", date: "2026-12-15") == own)
        let applied = ModuleKnowledge.applying(imp, to: Self.sample, model: "qwen3.5:9b", date: "2026-12-15")
        #expect(applied.contains("_Status: von KI geprüft, qwen3.5:9b, 2026-12-15_"))
        #expect(ModuleKnowledge.summaryIsReplaceable(applied))
    }

    @Test func parseImprovementKeepsOnlySourcedNotes() {
        var index = ModuleIndex(moduleNodeID: UUID(), mode: .structured)
        index.documents = [doc("VL1/Regelkreis.pdf", pages: 12)]
        let reply = """
            {"kurzbeschreibung":"Das Modul behandelt Regelkreise, ihre Stabilität und den Entwurf von PID-Reglern anhand von Sprungantworten.",
             "notizen":[{"aussage":"Die Stabilität folgt aus den Polen der Übertragungsfunktion in der linken Halbebene.","datei":"Regelkreis.pdf","seite":7},
                        {"aussage":"Diese Aussage nennt eine Datei, die es im Modul nicht gibt.","datei":"Erfunden.pdf","seite":1},
                        {"aussage":"Seite außerhalb des Bereichs wird weggelassen, die Notiz bleibt.","datei":"Regelkreis","seite":99}]}
            """
        let imp = ModuleKnowledge.parseImprovement(reply, index: index, model: "m", date: "2026-12-15")
        #expect(imp.summary?.hasPrefix("Das Modul behandelt") == true)
        #expect(imp.notes.count == 2)
        #expect(imp.notes[0].hasSuffix("(Regelkreis.pdf, S. 7; m, 2026-12-15)"))
        #expect(imp.notes[1].hasSuffix("(Regelkreis.pdf; m, 2026-12-15)"))
    }

    @Test func locateUsesManifestThenGraphPath() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "uks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents))
        let sem = graph.insert(BubbleNode(title: "1. Semester", kind: .folder), under: docs.id)
        let mod = graph.insert(BubbleNode(title: "Mathe 1", kind: .folder), under: sem)
        let byPath = ModuleKnowledge.locate(base: base, moduleID: mod, graph: graph)
        #expect(byPath.path.hasSuffix("Kontext/1. Semester/Mathe 1/Modul.md"))

        let kontext = base.appending(path: "Kontext")
        try FileManager.default.createDirectory(at: kontext, withIntermediateDirectories: true)
        let manifest = #"{"eintraege":[{"nodeID":"\#(mod.uuidString.lowercased())","modul":"Inhalt/1. Semester/Mathe 1/Modul.md"}]}"#
        try Data(manifest.utf8).write(to: kontext.appending(path: "manifest.json"))
        #expect(ModuleKnowledge.locate(base: base, moduleID: mod, graph: graph).path.hasSuffix("Kontext/Inhalt/1. Semester/Mathe 1/Modul.md"))

        let skeleton = ModuleKnowledge.skeleton(title: "Mathe 1", moduleID: mod, date: "2026-12-15")
        let url = ModuleKnowledge.locate(base: base, moduleID: mod, graph: graph)
        try ModuleKnowledge.write(skeleton, to: url)
        #expect(ModuleKnowledge.summaryIsReplaceable(try #require(ModuleKnowledge.read(url))))
        #expect(ModuleKnowledge.frontmatter(skeleton)["titel"] == "Mathe 1")
    }

    @Test func chatPromptCarriesKnowledgeAndNoteText() {
        let prompt = ChatPrompt.user(question: "Was ist ein PID-Regler?", sources: [], history: [], moduleOutline: "", knowledge: "Regelkreise und Stabilität.")
        #expect(prompt.hasPrefix("Modul-Wissen"))
        #expect(ChatPrompt.noteText("**PID** kombiniert drei Anteile [1].\n- P sofort [2]") == "PID kombiniert drei Anteile. P sofort")
        let line = ModuleKnowledge.noteLine("PID kombiniert drei Anteile [1].", sources: ["VL3.pdf, S. 4"], model: "m", date: "2026-12-15")
        #expect(line == "- PID kombiniert drei Anteile. (VL3.pdf, S. 4; m, 2026-12-15)")
    }

    // MARK: Nachtlauf

    @Test func nightWorkCoversDepthCardsAndUpgrade() {
        var notes = DocumentNotes.empty
        notes.aiRefinedAt = .now
        notes.aiModel = "qwen3.5:4b"
        let d = doc("VL1.pdf", notes: notes)
        let plain = AnalysisCoordinator.NightPlan(model: "qwen3.5:4b", deep: false, cards: false, upgrade: false)
        #expect(!AnalysisCoordinator.needsNightWork(d, plain))
        #expect(!AnalysisCoordinator.needsNightWork(d, nil))
        #expect(AnalysisCoordinator.needsNightWork(d, .init(model: "qwen3.5:4b", deep: true, cards: false, upgrade: false)))
        #expect(AnalysisCoordinator.needsNightWork(d, .init(model: "qwen3.5:4b", deep: false, cards: true, upgrade: false)))
        #expect(AnalysisCoordinator.needsNightWork(d, .init(model: "qwen3.5:9b", deep: false, cards: false, upgrade: true)))
        var done = notes
        done.aiDepth = "deep"
        done.aiCards = []
        let full = AnalysisCoordinator.NightPlan(model: "qwen3.5:4b", deep: true, cards: true, upgrade: false)
        let finished = doc("VL1.pdf", notes: done)
        #expect(finished.notes?.aiDepth == "deep")
        #expect(finished.notes?.aiCards != nil)
        #expect(!AnalysisCoordinator.needsNightWork(finished, full))
        let orga = doc("Orga.pdf", notes: notes, kind: .organisational)
        #expect(orga.kind == .organisational)
        #expect(!AnalysisCoordinator.needsNightWork(orga, full))
    }

    @Test func preparedCardsAreReusedOnce() {
        var notes = DocumentNotes.empty
        notes.aiCards = [LocalAIPrompts.AICard(type: .basic, front: "Was ist ein Regelkreis?", back: "Rückführung …", extra: nil, tags: [], pageIndex: 0),
                         LocalAIPrompts.AICard(type: .basic, front: "Was ist Stabilität?", back: "Beschränkte Antwort …", extra: nil, tags: [], pageIndex: 1)]
        let d = doc("VL1.pdf", notes: notes)
        #expect(LocalAIEngine.unusedPrepared(d, existingFronts: [])?.count == 2)
        #expect(LocalAIEngine.unusedPrepared(d, existingFronts: ["was ist ein regelkreis?"])?.map(\.front) == ["Was ist Stabilität?"])
        #expect(LocalAIEngine.unusedPrepared(doc("VL2.pdf"), existingFronts: []) == nil)
        #expect(LocalAIEngine.preparedCardCount(doc("a.pdf", pages: 2)) == 6)
        #expect(LocalAIEngine.preparedCardCount(doc("b.pdf", pages: 200)) == 40)
    }

    @Test func deepPromptsAskForMoreAndSkipOrganisational() {
        let batch = LocalAIBenchmark.batch(vision: false)
        let standard = LocalAIPrompts.notesPrompt(documentTitle: "D", kind: .lecture, batch: batch, part: 1, parts: 1)
        let deep = LocalAIPrompts.notesPrompt(documentTitle: "D", kind: .lecture, batch: batch, part: 1, parts: 1, depth: .deep)
        #expect(deep != standard)
        #expect(deep.contains("3 bis 6") || deep.contains("3–6"))
        #expect(LocalAIPrompts.system.contains("Organisatorisches"))
        let cards = LocalAIPrompts.cardsPrompt(moduleTitle: "M", documentTitle: "D", batch: batch, count: 6, focus: nil, existingFronts: [], depth: .deep)
        #expect(cards.contains("Organisatorischem"))
    }

    // MARK: Modellvergleich

    @Test func relevanceAndDepthScores() {
        #expect(LocalAIBenchmark.scoreRelevance(["Regelkreis mit Rückführung"]) == 10)
        #expect(LocalAIBenchmark.scoreRelevance(["Sprechstunde dienstags"]) == 5)
        #expect(LocalAIBenchmark.scoreRelevance(["Sprechstunde in B 2.13, Hagmann"]) == 0)
        let shallow = [LocalAIPrompts.AICard(type: .basic, front: "U?", back: "U = R·I", extra: nil, tags: [], pageIndex: 0)]
        #expect(LocalAIBenchmark.scoreDepth(shallow) == 0)
        let rich = [LocalAIPrompts.AICard(type: .basic, front: "Wie hängen U, R und I zusammen?",
                                          back: "Nach dem ohmschen Gesetz gilt U = R·I, wobei U die Spannung in Volt, R der Widerstand in Ohm und I der Strom in Ampere ist. Steigt der Widerstand bei gleicher Spannung, sinkt der Strom, weil beide umgekehrt proportional sind.",
                                          extra: nil, tags: [], pageIndex: 0)]
        #expect(LocalAIBenchmark.scoreDepth(rich) == 10)
        let full = LocalAIBenchmark.Score(structure: 25, facts: 25, accuracy: 10, image: 20, speed: 20)
        let all = LocalAIBenchmark.TaskScore(answer: 10, citation: 5, honesty: 10, cards: 10, relevance: 10, depth: 10)
        #expect(all.isCurrent && all.maxPoints == 55)
        #expect(LocalAIBenchmark.quality(full, all) == 100)
        #expect(LocalAIBenchmark.quality(full, LocalAIBenchmark.TaskScore(answer: 10, citation: 5, honesty: 10, cards: 10, relevance: 0, depth: 0)) == 85)
    }
}
