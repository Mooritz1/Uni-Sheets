import Foundation

/// Duale Sortierung eines Moduls für die Seitenleiste.
///
/// - **Strukturiert** (`VL1`, `Vorlesung 2`, …): eine Gruppe pro Vorlesungsnummer, chronologisch;
///   Dateien ohne Nummer landen in „Weitere Unterlagen“ am Ende.
/// - **Unstrukturiert**: Unterordner bilden eigene Gruppen (deutlichstes Signal des Nutzers);
///   lose Dateien werden inhaltlich geclustert (TF-IDF über die Schlüsselbegriffe,
///   agglomeratives Clustering mit Average-Linkage, Kosinus-Ähnlichkeit).
enum ModuleGrouper {
    static let otherFilesTitle = "Weitere Unterlagen"

    static let exercisesTitle = "Übungen"
    static let examsTitle = "Altklausuren"
    static let organisationalTitle = "Organisatorisches"

    static func groups(for documents: [IndexedDocument], mode: ModuleMode,
                       previous: [LectureGroup] = [], similarityThreshold: Double = 0.12) -> [LectureGroup] {
        // Übungen, Lösungen, Altklausuren und Orga-Unterlagen bekommen eigene Abschnitte – außer sie liegen
        // bewusst in einem nummerierten Vorlesungsordner („VL3/Übung3.pdf“), dann gehören sie zur Vorlesung.
        var main: [IndexedDocument] = []
        var practice: [IndexedDocument] = []
        var exams: [IndexedDocument] = []
        var organisational: [IndexedDocument] = []
        for document in documents {
            let components = document.relativePath.split(separator: "/")
            let inLectureFolder = mode == .structured && components.count > 1
                && FolderClassifier.lectureNumber(in: String(components[0])) != nil
            let kind = document.kind ?? .other
            if inLectureFolder {
                main.append(document)
            } else if kind == .exercise || kind == .solution {
                practice.append(document)
            } else if kind == .exam {
                exams.append(document)
            } else if kind == .organisational {
                organisational.append(document)
            } else {
                main.append(document)
            }
        }
        var raw = mode == .structured
            ? structuredGroups(main)
            : unstructuredGroups(main, threshold: similarityThreshold)
        if !practice.isEmpty {
            raw.append(LectureGroup(number: nil, title: exercisesTitle, documentIDs: sortedPractice(practice).map(\.id), kind: .exercise))
        }
        if !exams.isEmpty {
            raw.append(LectureGroup(number: nil, title: examsTitle, documentIDs: sortedNaturally(exams).map(\.id), kind: .exam))
        }
        if !organisational.isEmpty {
            raw.append(LectureGroup(number: nil, title: organisationalTitle, documentIDs: sortedNaturally(organisational).map(\.id),
                                    kind: .organisational))
        }
        return preservingIDs(raw, previous: previous)
    }

    /// Übungsblätter nach Nummer; die Lösung steht direkt hinter ihrem Blatt.
    static func sortedPractice(_ documents: [IndexedDocument]) -> [IndexedDocument] {
        documents.sorted { a, b in
            let na = a.sequenceNumber ?? Int.max, nb = b.sequenceNumber ?? Int.max
            if na != nb { return na < nb }
            let ka = a.kind == .solution ? 1 : 0, kb = b.kind == .solution ? 1 : 0
            if ka != kb { return ka < kb }
            return a.relativePath.localizedStandardCompare(b.relativePath) == .orderedAscending
        }
    }

    // MARK: Strukturiert

    static func structuredGroups(_ documents: [IndexedDocument]) -> [LectureGroup] {
        var numbered: [Int: [IndexedDocument]] = [:]
        var folderNames: [Int: String] = [:]
        var rest: [IndexedDocument] = []
        for document in documents {
            let components = document.relativePath.split(separator: "/").map(String.init)
            // Erst Ordner („VL3 – Sensoren/Folien.pdf“), dann Dateiname („VL3_Sensoren.pdf“).
            if components.count > 1, let number = FolderClassifier.lectureNumber(in: components[0]) {
                numbered[number, default: []].append(document)
                folderNames[number] = folderNames[number] ?? components[0]
            } else if let number = components.last.flatMap(FolderClassifier.lectureNumber(in:)) {
                numbered[number, default: []].append(document)
            } else {
                rest.append(document)
            }
        }
        var groups = numbered.keys.sorted().map { number -> LectureGroup in
            let docs = sortedNaturally(numbered[number] ?? [])
            return LectureGroup(number: number, title: lectureTitle(number: number, folder: folderNames[number], documents: docs),
                                documentIDs: docs.map(\.id))
        }
        if !rest.isEmpty {
            groups.append(LectureGroup(number: nil, title: otherFilesTitle, documentIDs: sortedNaturally(rest).map(\.id)))
        }
        return groups
    }

    /// Beschreibender Teil des Ordner-/Dateinamens („VL 3 - Sensoren“ → „Sensoren“), sonst der
    /// erkannte Titel des umfangreichsten Dokuments, sonst „Vorlesung 3“.
    static func lectureTitle(number: Int, folder: String?, documents: [IndexedDocument]) -> String {
        if let folder, let descriptive = descriptivePart(of: folder) { return descriptive }
        let main = documents.max { $0.pageCount < $1.pageCount }
        if let main {
            // Extrahierter Anzeigetitel (Dateiname bzw. Inhalt, bereinigt) hat Vorrang.
            if let display = main.displayTitle, !display.isEmpty { return display }
            if let descriptive = descriptivePart(of: (main.relativePath as NSString).lastPathComponent) {
                // Ein aussagekräftiger Dokumenttitel schlägt einen kurzen Dateinamen.
                if main.title.count > descriptive.count, FolderClassifier.lectureNumber(in: main.title) == nil,
                   main.title.split(separator: " ").count <= 10 {
                    return main.title
                }
                return descriptive
            }
            if FolderClassifier.lectureNumber(in: main.title) == nil, main.title.split(separator: " ").count <= 10 {
                return main.title
            }
        }
        return "Vorlesung \(number)"
    }

    /// Entfernt Vorlesungsnummer, Trennzeichen und Dateiendung. `nil`, wenn nichts Beschreibendes bleibt.
    static func descriptivePart(of name: String) -> String? {
        var base = (name as NSString).deletingPathExtension
        let patterns = [
            #"(?i)(?<![a-z])(?:vl|vorlesung|lecture|lec|kapitel|kap|chapter|woche|week|einheit|session|termin|teil)[\s_\-\.]*0*\d{1,3}(?!\d)"#,
            #"(?i)^l[\s_\-]?0*\d{1,3}(?!\d)"#,
            #"^0*\d{1,3}(?=[\s_\-\.]+\D)"#,
        ]
        for pattern in patterns {
            base = base.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        let cleaned = base
            .replacingOccurrences(of: #"[_]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"^[\s\-–—:.,]+|[\s\-–—:.,]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let letters = cleaned.filter(\.isLetter).count
        guard letters >= 3 else { return nil }
        let generic = ["folien", "skript", "slides", "handout", "präsentation", "praesentation", "vorlesungsfolien", "script"]
        if generic.contains(cleaned.lowercased()) { return nil }
        return cleaned
    }

    // MARK: Unstrukturiert

    static func unstructuredGroups(_ documents: [IndexedDocument], threshold: Double) -> [LectureGroup] {
        var byFolder: [String: [IndexedDocument]] = [:]
        var loose: [IndexedDocument] = []
        for document in documents {
            let components = document.relativePath.split(separator: "/")
            if components.count > 1 { byFolder[String(components[0]), default: []].append(document) } else { loose.append(document) }
        }
        var groups: [LectureGroup] = byFolder.keys
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { LectureGroup(number: nil, title: $0, documentIDs: sortedNaturally(byFolder[$0] ?? []).map(\.id)) }

        let clusters = cluster(loose, threshold: threshold)
        var singletons: [IndexedDocument] = []
        var clusterGroups: [LectureGroup] = []
        for members in clusters {
            if members.count == 1 {
                singletons.append(members[0])
            } else {
                clusterGroups.append(LectureGroup(number: nil, title: clusterTitle(members), documentIDs: sortedNaturally(members).map(\.id)))
            }
        }
        clusterGroups.sort { $0.documentIDs.count > $1.documentIDs.count || ($0.documentIDs.count == $1.documentIDs.count && $0.title < $1.title) }
        groups += clusterGroups
        // Einzelne Dateien: bei wenigen als eigene Gruppe (Titel = Dokumenttitel), sonst gesammelt.
        if singletons.count <= 3 && groups.count + singletons.count <= 8 {
            groups += sortedNaturally(singletons).map { LectureGroup(number: nil, title: $0.displayTitle ?? $0.title, documentIDs: [$0.id]) }
        } else if !singletons.isEmpty {
            groups.append(LectureGroup(number: nil, title: otherFilesTitle, documentIDs: sortedNaturally(singletons).map(\.id)))
        }
        return groups
    }

    /// Agglomeratives Clustering (Average-Linkage) über TF-IDF-Vektoren der Schlüsselbegriffe.
    static func cluster(_ documents: [IndexedDocument], threshold: Double) -> [[IndexedDocument]] {
        guard documents.count > 1 else { return documents.map { [$0] } }
        let vectors = keywordVectors(documents)
        var clusters: [[Int]] = documents.indices.map { [$0] }
        var similarity = Array(repeating: Array(repeating: 0.0, count: documents.count), count: documents.count)
        for i in documents.indices {
            for j in documents.indices where j > i {
                let s = Ranking.cosine(vectors[i], vectors[j])
                similarity[i][j] = s
                similarity[j][i] = s
            }
        }
        func linkage(_ a: [Int], _ b: [Int]) -> Double {
            var sum = 0.0
            for i in a { for j in b { sum += similarity[i][j] } }
            return sum / Double(a.count * b.count)
        }
        while clusters.count > 1 {
            var best = (i: -1, j: -1, score: threshold)
            for i in clusters.indices {
                for j in clusters.indices where j > i {
                    let score = linkage(clusters[i], clusters[j])
                    if score > best.score { best = (i: i, j: j, score: score) }
                }
            }
            guard best.i >= 0 else { break }
            clusters[best.i] += clusters[best.j]
            clusters.remove(at: best.j)
        }
        return clusters.map { $0.map { documents[$0] } }
    }

    /// Schlüsselbegriffe als gewichteter Vektor: Rang-Gewicht × IDF über das Modul.
    static func keywordVectors(_ documents: [IndexedDocument]) -> [TermVector] {
        let termSets = documents.map { Set($0.keywords.map { $0.lowercased() }) }
        let idf = Ranking.inverseDocumentFrequency(termSets)
        return documents.map { document in
            var vector: TermVector = [:]
            for (rank, keyword) in document.keywords.enumerated() {
                let term = keyword.lowercased()
                vector[term] = max(vector[term] ?? 0, (1 / Double(rank + 1).squareRoot()) * (idf[term] ?? 1))
                // Bestandteile von Mehrwort-Begriffen ebenfalls zählen (schwächer).
                for part in term.split(separator: " ") where part.count >= 3 && term.contains(" ") {
                    vector[String(part), default: 0] += 0.5 / Double(rank + 1).squareRoot()
                }
            }
            return vector
        }
    }

    /// Titel eines Clusters: die zwei Begriffe mit dem höchsten gemeinsamen Gewicht.
    static func clusterTitle(_ members: [IndexedDocument]) -> String {
        var weight: [String: (score: Double, surface: String, count: Int)] = [:]
        for document in members {
            for (rank, keyword) in document.keywords.enumerated() {
                let key = keyword.lowercased()
                let current = weight[key]
                weight[key] = (score: (current?.score ?? 0) + 1 / Double(rank + 1).squareRoot(),
                               surface: current?.surface ?? keyword, count: (current?.count ?? 0) + 1)
            }
        }
        let shared = weight.values.filter { $0.count >= 2 }
        let pool = shared.isEmpty ? Array(weight.values) : shared
        let top = pool.sorted { $0.score > $1.score || ($0.score == $1.score && $0.surface < $1.surface) }.prefix(2)
        guard !top.isEmpty else { return members.first.map { $0.displayTitle ?? $0.title } ?? otherFilesTitle }
        return top.map { $0.surface.prefix(1).uppercased() + $0.surface.dropFirst() }.joined(separator: " & ")
    }

    // MARK: Hilfen

    static func sortedNaturally(_ documents: [IndexedDocument]) -> [IndexedDocument] {
        documents.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    /// Übernimmt IDs bestehender Gruppen (gleiche Nummer bzw. gleicher Titel bzw. größte
    /// Dokument-Überschneidung), damit Auswahl/Aufklappzustand in der UI erhalten bleibt.
    static func preservingIDs(_ groups: [LectureGroup], previous: [LectureGroup]) -> [LectureGroup] {
        guard !previous.isEmpty else { return groups }
        var available = previous
        return groups.map { group in
            var result = group
            let match = available.firstIndex { old in
                if let number = group.number { return old.number == number }
                return old.number == nil && old.title == group.title
            } ?? available.indices.max { a, b in
                overlap(available[a], group) < overlap(available[b], group)
            }.flatMap { overlap(available[$0], group) * 2 > group.documentIDs.count ? $0 : nil }
            if let match {
                result.id = available[match].id
                available.remove(at: match)
            }
            return result
        }
    }

    private static func overlap(_ a: LectureGroup, _ b: LectureGroup) -> Int {
        Set(a.documentIDs).intersection(b.documentIDs).count
    }
}
