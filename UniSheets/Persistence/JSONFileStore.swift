import Foundation
import OSLog

/// Atomares Lesen/Schreiben von Codable-Werten als JSON.
/// Ein Actor serialisiert Schreibzugriffe, damit sich parallele Saves nicht überschreiben.
actor JSONFileStore {
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let logger = Logger(subsystem: "de.unisheets.app", category: "Persistence")

    init() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    /// Liefert `nil`, wenn die Datei nicht existiert. Beschädigte Dateien werden
    /// als `.corrupt-<timestamp>` gesichert statt stillschweigend überschrieben.
    func load<Value: Decodable & Sendable>(_ type: Value.Type, from url: URL) -> Value? {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try decoder.decode(Value.self, from: data)
        } catch {
            logger.error("Konnte \(url.lastPathComponent, privacy: .public) nicht lesen: \(error.localizedDescription, privacy: .public)")
            let backup = url.deletingPathExtension()
                .appendingPathExtension("corrupt-\(Int(Date.now.timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            return nil
        }
    }

    func save<Value: Encodable & Sendable>(_ value: Value, to url: URL) throws {
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
    }

    func delete(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
