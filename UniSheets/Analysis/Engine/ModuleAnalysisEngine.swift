import Foundation
import OSLog

/// Analysiert einen Modulordner inkrementell: nur neue oder geänderte Dateien werden neu gelesen, entfernte Dateien
/// fallen heraus. Größe + Änderungsdatum sind die schnelle Vorprüfung, bei Abweichung entscheidet der Inhalts-Hash. Danach werden
/// Modus (strukturiert/unstrukturiert), Gruppen und – falls noch keiner bekannt ist – der
/// Klausurtermin bestimmt.
struct ModuleAnalysisEngine: Sendable {
    var analyzer = DocumentAnalyzer()
    var examExtractor = ExamDateExtractor()
    /// Wie tief Unterordner eines Moduls nach Dokumenten durchsucht werden.
    var maxDepth = 6
    /// Mindest-Konfidenz für die automatische Übernahme eines gefundenen Klausurtermins.
    var examConfidenceThreshold = 0.6

    struct Progress: Sendable, Equatable {
        var completed: Int
        var total: Int
        var currentFile: String?
    }

    struct Result: Sendable {
        var index: ModuleIndex
        /// `false`, wenn sich nichts geändert hat (kein Speichern nötig).
        var changed: Bool
        var analyzedFiles: Int
        var failedFiles: [String]
        /// Seitentexte der neu gelesenen Dateien für den Modul-Chat (Schlüssel = relativer Pfad).
        var chatContexts: [String: DocumentChatContext] = [:]
        /// Dateien mit gleichem Inhalt, aber neuem Pfad bzw. Fingerabdruck: Chat-Kontext übernehmen statt neu lesen.
        var chatMoves: [ChatContextMove] = []
    }

    struct DocumentFile: Sendable, Hashable {
        var relativePath: String
        var url: URL
        var type: DocumentFileType
        var fingerprint: FileFingerprint?
    }

    private static let logger = Logger(subsystem: "de.unisheets.app", category: "Analysis")

    /// `force` („Modul neu analysieren“): alle Dateien neu lesen. KI-Felder einer Datei mit gleichem Inhalt
    /// (gleicher Inhalts-Hash) bleiben trotzdem erhalten (`LocalAIRefinement.carryAI`).
    func analyze(moduleURL: URL, moduleNodeID: UUID, moduleName: String, existing: ModuleIndex?, force: Bool = false,
                 progress: @Sendable (Progress) -> Void = { _ in }) async throws -> Result {
        let files = listDocuments(in: moduleURL)
        let topLevel = (try? FolderScanner(maxDepth: 1).scan(root: moduleURL).children) ?? []
        let detectedMode = FolderClassifier.detectMode(for: topLevel)

        var index = existing ?? ModuleIndex(moduleNodeID: moduleNodeID, mode: detectedMode)
        let previousMode = index.mode
        if !index.modeIsUserDefined { index.mode = detectedMode }

        let known = Dictionary(index.documents.map { ($0.relativePath, $0) }, uniquingKeysWith: { a, _ in a })
        let pending = force ? files : files.filter { file in
            guard let doc = known[file.relativePath] else { return true }
            return file.fingerprint == nil || doc.fingerprint != file.fingerprint
        }
        let pendingPaths = Set(pending.map(\.relativePath))
        // Ältere Indizes: Inhalts-Hash unveränderter Dateien einmalig nachrechnen (nur Hash, kein Neulesen des Inhalts).
        var backfilled: [String: String] = [:]
        for file in files where !pendingPaths.contains(file.relativePath) && known[file.relativePath]?.contentHash == nil {
            try Task.checkCancellation()
            backfilled[file.relativePath] = ContentHash.sha256(of: file.url)
        }
        let currentPaths = Set(files.map(\.relativePath))
        let removedCount = index.documents.filter { !currentPaths.contains($0.relativePath) }.count

        let needsRegroup = !pending.isEmpty || removedCount > 0 || index.mode != previousMode
            || (index.groups.isEmpty && !files.isEmpty)
        // Prüfungspläne liegen meist neben dem Modulordner (Semesterordner): nur neue/geänderte Dateien lesen.
        let unscannedPlans = index.examDate == nil ? Self.unscannedPlanFiles(near: moduleURL, scanned: index.examScan ?? []) : []
        guard needsRegroup || existing == nil || !unscannedPlans.isEmpty || !backfilled.isEmpty else {
            return Result(index: index, changed: false, analyzedFiles: 0, failedFiles: [])
        }

        var documents = known.filter { currentPaths.contains($0.key) }
        for (path, hash) in backfilled {
            documents[path]?.contentHash = hash
            if documents[path]?.notes?.aiRefinedAt != nil, documents[path]?.notes?.aiSourceHash == nil { documents[path]?.notes?.aiSourceHash = hash }
        }
        // Gleicher Inhalt? Zuerst am selben Pfad; sonst unter den Einträgen, deren Pfad fehlt oder jetzt anderen Inhalt hat
        // (Datei umbenannt oder verschoben): Dokument-ID, Notizen und KI-Felder ziehen mit um.
        var hashes: [String: String] = [:]
        for file in pending {
            try Task.checkCancellation()
            hashes[file.relativePath] = ContentHash.sha256(of: file.url)
        }
        var previous: [String: IndexedDocument] = [:]
        for file in pending {
            if let doc = known[file.relativePath], Self.sameContent(doc, hash: hashes[file.relativePath], fingerprint: file.fingerprint) {
                previous[file.relativePath] = doc
            }
        }
        var homeless = index.documents.filter {
            $0.contentHash != nil && (!currentPaths.contains($0.relativePath) || (pendingPaths.contains($0.relativePath) && previous[$0.relativePath] == nil))
        }
        var movedIDs = Set<UUID>()
        for file in pending where previous[file.relativePath] == nil {
            guard let hash = hashes[file.relativePath], let i = homeless.firstIndex(where: { $0.contentHash == hash }) else { continue }
            let doc = homeless.remove(at: i)
            previous[file.relativePath] = doc
            movedIDs.insert(doc.id)
        }
        var moves: [ChatContextMove] = []
        var examSources: [(lines: [String], source: ExamDate.Source, planFile: Bool)] = []
        var failed: [String] = []
        var chatContexts: [String: DocumentChatContext] = [:]
        progress(Progress(completed: 0, total: pending.count, currentFile: pending.first?.relativePath))
        var reused = 0
        for (offset, file) in pending.enumerated() {
            try Task.checkCancellation()
            progress(Progress(completed: offset, total: pending.count, currentFile: file.relativePath))
            let hash = hashes[file.relativePath]
            let old = previous[file.relativePath]
            if let old, old.relativePath != file.relativePath || old.fingerprint != file.fingerprint {
                moves.append(ChatContextMove(from: old.relativePath, to: file.relativePath, fingerprint: file.fingerprint ?? old.fingerprint))
            }
            // Gleicher Inhalt: nicht neu lesen, alles behalten. Dateien ohne Notizen (Lesefehler) bekommen einen neuen Versuch.
            if let old, !force, old.notes != nil {
                documents[file.relativePath] = Self.relocated(old, to: file, hash: hash, moduleName: moduleName)
                reused += 1
                continue
            }
            let documentID = old?.id ?? known[file.relativePath].flatMap { movedIDs.contains($0.id) ? nil : $0.id } ?? UUID()
            do {
                // Pool je Datei: Dokument, Bilder und OCR-Zwischenergebnisse nach jeder Datei freigeben.
                let detailed = try autoreleasepool {
                    try analyzer.analyzeDetailed(fileAt: file.url, relativePath: file.relativePath,
                                                 fileType: file.type, documentID: documentID, moduleName: moduleName)
                }
                var fresh = detailed.document
                fresh.contentHash = hash
                if let old { fresh = LocalAIRefinement.carryAI(from: old, to: fresh) }
                documents[file.relativePath] = fresh
                chatContexts[file.relativePath] = DocumentChatContext(fingerprint: detailed.document.fingerprint,
                                                                      pages: detailed.pages.map { ($0.index, $0.plainText) })
                let name = file.url.lastPathComponent
                let source: ExamDate.Source = (file.type == .image || detailed.document.usedOCR) ? .extractedFromImage : .extractedFromPDF
                examSources.append((lines: Self.examRelevantLines(detailed, fileName: name), source: source,
                                    planFile: ExamDateExtractor.isExamPlanName(name)))
            } catch {
                Self.logger.error("Analyse fehlgeschlagen: \(file.relativePath, privacy: .private) – \(error.localizedDescription, privacy: .public)")
                failed.append(file.relativePath)
                // Datei trotzdem anzeigen (ohne Themen); Fingerprint merken, damit sie nicht in
                // jeder Runde erneut scheitert – eine Änderung an der Datei löst einen neuen Versuch aus.
                documents[file.relativePath] = IndexedDocument(
                    id: documentID, relativePath: file.relativePath, fileType: file.type,
                    fingerprint: file.fingerprint ?? FileFingerprint(size: 0, modifiedAt: .distantPast), pageCount: 0,
                    title: DocumentStructurer.titleFromFileName(file.url.lastPathComponent), usedOCR: false,
                    keywords: [], topics: [], analyzedAt: Date(), contentHash: hash)
            }
        }
        progress(Progress(completed: pending.count, total: pending.count, currentFile: nil))

        index.documents = ModuleGrouper.sortedNaturally(Array(documents.values))
        index.groups = ModuleGrouper.groups(for: index.documents, mode: index.mode,
                                            previous: index.mode == previousMode ? index.groups : [])
        if index.examDate == nil {
            var best: ExamDateCandidate?
            for entry in examSources where !entry.lines.isEmpty {
                if let candidate = examExtractor.confidentCandidate(in: entry.lines, moduleName: moduleName, source: entry.source,
                                                                    planFile: entry.planFile, threshold: examConfidenceThreshold),
                   candidate.confidence > (best?.confidence ?? 0) {
                    best = candidate
                }
            }
            if best == nil, !unscannedPlans.isEmpty {
                var scanned = index.examScan ?? []
                for plan in unscannedPlans {
                    try Task.checkCancellation()
                    if let lines = PlanTextCache.shared.lines(for: plan, extract: Self.planLines) {
                        let source: ExamDate.Source = plan.type == .image ? .extractedFromImage : .extractedFromPDF
                        if let candidate = examExtractor.confidentCandidate(in: lines, moduleName: moduleName, source: source,
                                                                            planFile: true, threshold: examConfidenceThreshold),
                           candidate.confidence > (best?.confidence ?? 0) {
                            best = candidate
                        }
                    }
                    scanned.removeAll { $0.path == plan.url.path }
                    if let fingerprint = plan.fingerprint { scanned.append(ExamScanEntry(path: plan.url.path, fingerprint: fingerprint)) }
                }
                index.examScan = Array(scanned.suffix(24))
            }
            if let best { index.examDate = best.examDate }
        }
        index.lastAnalyzedAt = Date()
        index.schemaVersion = ModuleIndex.currentSchemaVersion
        return Result(index: index, changed: true, analyzedFiles: pending.count - failed.count - reused, failedFiles: failed,
                      chatContexts: chatContexts, chatMoves: moves)
    }

    /// Eintrag mit gleichem Inhalt unter neuem Pfad bzw. Fingerabdruck. Nach einer Umbenennung folgen Titel (soweit er aus
    /// dem Dateinamen stammt) und Nummer dem neuen Namen.
    /// shortcut: Die Art (Übung, Vorlesung …) bleibt; erst „Modul neu analysieren“ bestimmt sie nach einem Ordnerwechsel neu.
    static func relocated(_ old: IndexedDocument, to file: DocumentFile, hash: String?, moduleName: String) -> IndexedDocument {
        var doc = old
        doc.relativePath = file.relativePath
        doc.fingerprint = file.fingerprint ?? old.fingerprint
        doc.contentHash = hash ?? old.contentHash
        if doc.notes?.aiRefinedAt != nil, doc.notes?.aiSourceHash == nil { doc.notes?.aiSourceHash = doc.contentHash }
        let name = file.url.lastPathComponent
        guard name != (old.relativePath as NSString).lastPathComponent else { return doc }
        let title = DocumentTitleResolver.resolve(
            fileName: name, moduleName: moduleName, kind: old.resolvedKind, metadataTitle: nil, contentCandidates: [old.title],
            taskTitles: old.notes?.tasks.map(\.title) ?? [], topicTitles: NotesBuilder.overviewTopicTitles(old.topics), keywords: old.keywords)
        if title.source == .fileName || old.titleSource == .fileName {
            doc.displayTitle = title.title
            doc.titleSource = title.source
        }
        doc.sequenceNumber = DocumentKindClassifier.sequenceNumber(fileName: name, kind: old.resolvedKind)
        return doc
    }

    /// Gleicher Inhalt wie im Index? Mit Hash über den Hash, bei älteren Einträgen ohne Hash über den Fingerabdruck.
    static func sameContent(_ doc: IndexedDocument, hash: String?, fingerprint: FileFingerprint?) -> Bool {
        if let known = doc.contentHash { return known == hash }
        return fingerprint != nil && doc.fingerprint == fingerprint
    }

    /// Alle unterstützten Dokumente unterhalb des Modulordners (rekursiv, ohne versteckte Dateien,
    /// ohne Office-Sperrdateien „~$…“), natürlich sortiert.
    func listDocuments(in root: URL) -> [DocumentFile] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let rootComponents = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        var result: [DocumentFile] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name.hasPrefix("~$") || name == "__MACOSX" {
                enumerator.skipDescendants()
                continue
            }
            if enumerator.level > maxDepth { enumerator.skipDescendants(); continue }
            guard let type = DocumentFileType.from(url: url) else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true { continue }
            let components = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            let relative = components.count > rootComponents.count
                ? components[rootComponents.count...].joined(separator: "/")
                : name
            var fingerprint: FileFingerprint?
            if let size = values?.fileSize, let date = values?.contentModificationDate {
                fingerprint = FileFingerprint(size: Int64(size), modifiedAt: date)
            }
            result.append(DocumentFile(relativePath: relative, url: url, type: type, fingerprint: fingerprint))
        }
        return result.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    /// Plan-Kandidaten in den zwei Ordnern oberhalb des Moduls (nicht rekursiv): Dateien mit Prüfungsplan-Namen
    /// und Bilder (Screenshots). Höchstens 6 je Ordner, neueste zuerst; bereits gelesene, unveränderte fallen heraus.
    static func unscannedPlanFiles(near moduleURL: URL, scanned: [ExamScanEntry]) -> [DocumentFile] {
        var result: [DocumentFile] = []
        var directory = moduleURL.deletingLastPathComponent()
        for _ in 0..<2 {
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            var files: [DocumentFile] = []
            for url in urls {
                let name = url.lastPathComponent
                guard !name.hasPrefix("~$"), let type = DocumentFileType.from(url: url),
                      type == .image || ExamDateExtractor.isExamPlanName(name),
                      let values = try? url.resourceValues(forKeys: Set(keys)), values.isDirectory != true,
                      let size = values.fileSize, size <= 40_000_000, let date = values.contentModificationDate else { continue }
                files.append(DocumentFile(relativePath: name, url: url, type: type,
                                          fingerprint: FileFingerprint(size: Int64(size), modifiedAt: date)))
            }
            files.sort { ($0.fingerprint?.modifiedAt ?? .distantPast) > ($1.fingerprint?.modifiedAt ?? .distantPast) }
            result += files.prefix(6).filter { file in
                !scanned.contains { $0.path == file.url.path && $0.fingerprint == file.fingerprint }
            }
            let parent = directory.deletingLastPathComponent()
            if parent == directory { break }
            directory = parent
        }
        return result
    }

    /// Textzeilen einer Plan-Datei (PDF/Office per Text bzw. OCR, Bild per OCR).
    static func planLines(for file: DocumentFile) -> [String]? {
        guard let extracted = try? DocumentAnalyzer.extractor(for: file.type).extract(from: file.url) else { return nil }
        return extracted.pages.flatMap { $0.lines.map(\.text) }
    }

    /// Zeilen, in denen typischerweise der Klausurtermin steht: alle Seiten von Prüfungsplänen /
    /// Orga-Unterlagen, sonst die ersten drei Seiten (Orga-Folie der ersten Vorlesung).
    static func examRelevantLines(_ detailed: DocumentAnalyzer.Detailed, fileName: String) -> [String] {
        let isOrga = ICURegex.contains(
            #"(?i)(prüfung|pruefung|klausur|exam|termin|organisator|\borga\b|modulbeschreibung|syllabus|einführung|einfuehrung|info)"#,
            in: fileName)
        let pages = isOrga ? detailed.pages.prefix(30) : detailed.pages.prefix(3)
        return pages.flatMap { $0.lines.map(\.text) }
    }
}

/// Kleiner Zwischenspeicher, damit ein Prüfungsplan im Semesterordner nicht für jedes Modul erneut per OCR
/// gelesen wird (Schlüssel: Pfad + Größe + Änderungsdatum).
final class PlanTextCache: @unchecked Sendable {
    static let shared = PlanTextCache()
    private let lock = NSLock()
    private var entries: [(key: String, lines: [String])] = []

    func lines(for file: ModuleAnalysisEngine.DocumentFile,
               extract: (ModuleAnalysisEngine.DocumentFile) -> [String]?) -> [String]? {
        let key = "\(file.url.path)|\(file.fingerprint?.size ?? 0)|\(file.fingerprint?.modifiedAt.timeIntervalSince1970 ?? 0)"
        lock.lock()
        if let hit = entries.first(where: { $0.key == key }) { lock.unlock(); return hit.lines }
        lock.unlock()
        guard let lines = extract(file) else { return nil }
        lock.lock()
        entries.append((key, lines))
        if entries.count > 4 { entries.removeFirst() }
        lock.unlock()
        return lines
    }
}
