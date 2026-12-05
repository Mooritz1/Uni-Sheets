import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Schnittstelle der deterministischen Offline-Analyse (Implementierung in Phase 2:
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
