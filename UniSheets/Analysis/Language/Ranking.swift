import Foundation

/// Sparse-Vektor Begriff → Gewicht.
typealias TermVector = [String: Double]

/// Deterministische Ranking-Verfahren: TF-IDF, Kosinus-Ähnlichkeit, TextRank (PageRank auf Graphen).
enum Ranking {
    /// Inverse Dokumenthäufigkeit (geglättet): `ln((1 + N) / (1 + df)) + 1`.
    static func inverseDocumentFrequency(_ documents: [Set<String>]) -> [String: Double] {
        var df: [String: Int] = [:]
        for terms in documents { for term in terms { df[term, default: 0] += 1 } }
        let n = Double(documents.count)
        return df.mapValues { log((1 + n) / (1 + Double($0))) + 1 }
    }

    /// TF-IDF-Vektor (logarithmische Termfrequenz).
    static func tfidf(terms: [String], idf: [String: Double]) -> TermVector {
        var tf: [String: Int] = [:]
        for term in terms { tf[term, default: 0] += 1 }
        var vector: TermVector = [:]
        for (term, count) in tf {
            vector[term] = (1 + log(Double(count))) * (idf[term] ?? 1)
        }
        return vector
    }

    static func cosine(_ a: TermVector, _ b: TermVector) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let (small, large) = a.count < b.count ? (a, b) : (b, a)
        var dot = 0.0
        for (term, weight) in small { if let other = large[term] { dot += weight * other } }
        guard dot > 0 else { return 0 }
        let normA = sqrt(a.values.reduce(0) { $0 + $1 * $1 })
        let normB = sqrt(b.values.reduce(0) { $0 + $1 * $1 })
        return dot / (normA * normB)
    }

    /// Gewichteter PageRank. `weights[i][j]` = Kantengewicht i→j (symmetrisch für TextRank).
    /// Liefert Scores, die zu 1 normiert sind (Maximum = 1).
    static func pageRank(weights: [[Double]], damping: Double = 0.85, iterations: Int = 40, tolerance: Double = 1e-6) -> [Double] {
        let n = weights.count
        guard n > 0 else { return [] }
        guard n > 1 else { return [1] }
        let outSums = weights.map { $0.reduce(0, +) }
        var scores = Array(repeating: 1.0 / Double(n), count: n)
        for _ in 0..<iterations {
            var next = Array(repeating: (1 - damping) / Double(n), count: n)
            // Knoten ohne Kanten verteilen ihren Score gleichmäßig (verhindert „Versickern“).
            var dangling = 0.0
            for i in 0..<n where outSums[i] == 0 { dangling += scores[i] }
            let danglingShare = damping * dangling / Double(n)
            for i in 0..<n {
                next[i] += danglingShare
                guard outSums[i] > 0 else { continue }
                let share = damping * scores[i] / outSums[i]
                let row = weights[i]
                for j in 0..<n where row[j] > 0 { next[j] += share * row[j] }
            }
            let delta = zip(scores, next).reduce(0) { $0 + abs($1.0 - $1.1) }
            scores = next
            if delta < tolerance { break }
        }
        let maxScore = scores.max() ?? 1
        return maxScore > 0 ? scores.map { $0 / maxScore } : scores
    }

    /// TextRank für Schlüsselbegriffe: Ko-Okkurrenz-Graph über Kandidatenwörter (Fenster `window`)
    /// innerhalb jeder Einheit. Liefert Begriffe mit Score (absteigend).
    static func keywordTextRank(_ units: [[WordToken]], window: Int = 4) -> [(term: String, score: Double)] {
        var index: [String: Int] = [:]
        var terms: [String] = []
        var frequency: [Int] = []
        for unit in units {
            for token in unit where token.isCandidate {
                if let i = index[token.term] {
                    frequency[i] += 1
                } else {
                    index[token.term] = terms.count
                    terms.append(token.term)
                    frequency.append(1)
                }
            }
        }
        guard !terms.isEmpty else { return [] }
        // Sehr große Vokabulare kappen (seltene Begriffe tragen kaum zum Ranking bei, kosten aber O(n²) Speicher).
        let limit = 1500
        var allowed = Set(0..<terms.count)
        if terms.count > limit {
            allowed = Set((0..<terms.count).sorted { frequency[$0] > frequency[$1] }.prefix(limit))
        }
        let ordered = allowed.sorted()
        var compact: [Int: Int] = [:]
        for (k, i) in ordered.enumerated() { compact[i] = k }

        var weights = Array(repeating: Array(repeating: 0.0, count: ordered.count), count: ordered.count)
        for unit in units {
            let ids = unit.filter(\.isCandidate).compactMap { index[$0.term].flatMap { compact[$0] } }
            for (p, a) in ids.enumerated() {
                for q in (p + 1)..<min(ids.count, p + window) {
                    let b = ids[q]
                    guard a != b else { continue }
                    weights[a][b] += 1
                    weights[b][a] += 1
                }
            }
        }
        let scores = pageRank(weights: weights)
        return ordered.enumerated()
            .map { (k, i) in (term: terms[i], score: scores[k] * (1 + log(Double(frequency[i])) * 0.15)) }
            .sorted { $0.1 > $1.1 || ($0.1 == $1.1 && $0.0 < $1.0) }
    }

    /// TextRank für Sätze/Stichpunkte: Ähnlichkeitsgraph über TF-IDF-Vektoren.
    static func sentenceTextRank(_ vectors: [TermVector]) -> [Double] {
        let n = vectors.count
        guard n > 1 else { return Array(repeating: 1, count: n) }
        var weights = Array(repeating: Array(repeating: 0.0, count: n), count: n)
        for i in 0..<n {
            for j in (i + 1)..<n {
                let similarity = cosine(vectors[i], vectors[j])
                if similarity > 0.05 {
                    weights[i][j] = similarity
                    weights[j][i] = similarity
                }
            }
        }
        return pageRank(weights: weights)
    }
}
