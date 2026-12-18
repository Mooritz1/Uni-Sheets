import Foundation

/// Modul-Zusammenfassung für den Überblick im Lernzettel, gelesen aus dem Modul-Wissen (`Modul.md`, Blöcke
/// `keep:kurzbeschreibung` und `keep:zusammenfassung`). Spiegel: `windows/src/core/module-summary.ts`.
struct ModuleSummary: Sendable, Equatable {
    struct Section: Sendable, Equatable {
        var title: String
        /// Markdown: Absätze und Aufzählungen.
        var body: String
    }

    var intro: String
    var scope: String
    var topics: [String]
    var sections: [Section]

    /// `nil`, wenn es noch keine geprüfte Beschreibung gibt (automatischer Entwurf) oder nichts drinsteht.
    static func parse(_ text: String) -> ModuleSummary? {
        func withoutStatus(_ s: String) -> String {
            s.components(separatedBy: "\n").filter { !$0.hasPrefix("_Status:") }.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var out = ModuleSummary(intro: "", scope: "", topics: [], sections: [])
        if let intro = ModuleKnowledge.keep("kurzbeschreibung", in: text), !intro.contains(ModuleKnowledge.statusUnchecked) {
            out.intro = withoutStatus(intro)
        }
        for line in withoutStatus(ModuleKnowledge.keep("zusammenfassung", in: text) ?? "").components(separatedBy: "\n") {
            if line.hasPrefix("### ") {
                out.sections.append(Section(title: String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces), body: ""))
            } else if let last = out.sections.indices.last {
                out.sections[last].body += line + "\n"
            } else if line.hasPrefix("**Umfang:**") {
                out.scope = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("**Themen:**") {
                out.topics = line.dropFirst(11).components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
        }
        for i in out.sections.indices { out.sections[i].body = out.sections[i].body.trimmingCharacters(in: .whitespacesAndNewlines) }
        out.sections.removeAll { $0.body.isEmpty }
        return out.intro.isEmpty && out.sections.isEmpty ? nil : out
    }
}
