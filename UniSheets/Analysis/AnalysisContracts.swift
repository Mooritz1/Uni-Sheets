import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Schnittstelle der deterministischen Offline-Analyse (Implementierung: `DocumentAnalyzer` –
/// PDFKit-Text + Schriftgrößen-Hierarchie, Vision-OCR, NaturalLanguage + TF-IDF/TextRank).
protocol DocumentAnalyzing: Sendable {
    /// Analysiert genau ein Dokument. Muss ohne Netzwerk und ohne KI funktionieren.
    func analyze(fileAt url: URL, relativePath: String, fileType: DocumentFileType) async throws -> IndexedDocument
}

/// Optionaler Hook für Apples lokales Sprachmodell. Die App funktioniert ohne ihn identisch;
/// ein Summarizer darf Ergebnisse nur *verfeinern*, nie voraussetzen.
protocol LocalAISummarizer: Sendable {
    var isAvailable: Bool { get }
    /// Formuliert eine kurze Erklärung zu einem Thema auf Basis der extrahierten Stichpunkte.
    func refine(topicTitle: String, keyPoints: [KeyPoint], sourceText: String) async throws -> String
}

/// Prüft, ob Apples On-Device-Modell (FoundationModels, macOS 26+) nutzbar ist.
enum LocalAIAvailability {
    static var isFoundationModelsAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }
}

/// Liefert den lokalen Summarizer, falls Apples On-Device-Modell verfügbar ist – sonst `nil`.
/// Aufrufer müssen mit `nil` identisch weiterarbeiten (deterministische Pipeline bleibt maßgeblich).
enum LocalAISummarizerFactory {
    static func make() -> (any LocalAISummarizer)? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let summarizer = FoundationModelsSummarizer()
            return summarizer.isAvailable ? summarizer : nil
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
/// Verfeinert Stichpunkt-Karten mit Apples lokalem Sprachmodell (läuft komplett auf dem Mac).
@available(macOS 26.0, *)
struct FoundationModelsSummarizer: LocalAISummarizer {
    /// Grobe Obergrenze, damit Prompt + Antwort ins Kontextfenster des On-Device-Modells passen.
    var maxSourceCharacters = 6_000

    var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    func refine(topicTitle: String, keyPoints: [KeyPoint], sourceText: String) async throws -> String {
        let session = LanguageModelSession(instructions: """
            Du hilfst Studierenden beim Lernen. Erkläre ein Vorlesungsthema knapp, korrekt und verständlich \
            auf Deutsch in 3 bis 5 Sätzen. Nutze ausschließlich die gegebenen Stichpunkte und den Quelltext. \
            Erfinde keine Fakten. Keine Einleitung, keine Aufzählung, kein Markdown.
            """)
        let points = keyPoints.map { "- \($0.text)" }.joined(separator: "\n")
        let prompt = """
            Thema: \(topicTitle)

            Stichpunkte:
            \(points)

            Quelltext (Auszug):
            \(sourceText.prefix(maxSourceCharacters))
            """
        let response = try await session.respond(to: prompt)
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
