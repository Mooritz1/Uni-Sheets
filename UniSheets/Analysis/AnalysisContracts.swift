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

/// Optionaler Feinschliff der Lernnotizen durch Apples lokales Sprachmodell. Ergebnisse ergänzen
/// die deterministischen Notizen (`aiSummary`, `aiOverview`), ersetzen sie aber nie.
protocol LocalAINoteWriter: Sendable {
    /// Kurzfassung eines Themas (2–4 Sätze) aus dem Originaltext.
    func summarize(topicTitle: String, documentTitle: String, sourceText: String) async throws -> String
    /// Überblick über eine ganze Datei aus den Themen-Kurzfassungen.
    func overview(documentTitle: String, topicSummaries: [String]) async throws -> String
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

/// Liefert den lokalen Notizen-Schreiber, falls Apples On-Device-Modell verfügbar ist – sonst `nil`.
enum LocalAINoteWriterFactory {
    static func make() -> (any LocalAINoteWriter)? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let writer = FoundationModelsSummarizer()
            return writer.isAvailable ? writer : nil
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

@available(macOS 26.0, *)
extension FoundationModelsSummarizer: LocalAINoteWriter {
    private static let noteInstructions = """
        Du schreibst Lernzettel für Studierende zur Klausurvorbereitung. Antworte auf Deutsch, sachlich, \
        präzise und vollständig, aber knapp. Nutze ausschließlich den gegebenen Text. Erfinde keine Fakten, \
        Zahlen oder Formeln. Kein Markdown, keine Aufzählungszeichen, keine Einleitung wie „In diesem Text“.
        """

    func summarize(topicTitle: String, documentTitle: String, sourceText: String) async throws -> String {
        let session = LanguageModelSession(instructions: Self.noteInstructions)
        let prompt = """
            Fasse das Thema „\(topicTitle)“ aus der Unterlage „\(documentTitle)“ in 2 bis 4 Sätzen zusammen. \
            Nenne die zentrale Aussage, wichtige Zusammenhänge und – falls vorhanden – die wichtigste Formel in Worten.

            Text:
            \(sourceText.prefix(maxSourceCharacters))
            """
        let response = try await session.respond(to: prompt)
        return Self.clean(response.content)
    }

    func overview(documentTitle: String, topicSummaries: [String]) async throws -> String {
        let session = LanguageModelSession(instructions: Self.noteInstructions)
        let joined = topicSummaries.map { "- \($0)" }.joined(separator: "\n")
        let prompt = """
            Schreibe einen Überblick (4 bis 6 Sätze) über die Unterlage „\(documentTitle)“: \
            worum es geht, welche Themen aufeinander aufbauen und was man für die Klausur unbedingt können muss.

            Themen-Kurzfassungen:
            \(joined.prefix(maxSourceCharacters))
            """
        let response = try await session.respond(to: prompt)
        return Self.clean(response.content)
    }

    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: #"\*\*|__|^#+\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
