import AppKit
import Foundation

/// Einschätzung eines installierten Modells ohne Probelauf (aus Name, Größe und `/api/show`).
/// Spiegel: `assessModel` in `windows/src/core/localai/benchmark.ts`.
enum ModelAssessment {
    struct Note: Equatable, Sendable {
        enum Level: Int, Sendable, Comparable {
            case good, warn, bad
            static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
        }
        var level: Level
        var text: String
    }

    enum Verdict: Sendable, Equatable {
        case suitable, limited, unusable, unknown
        var label: String {
            switch self {
            case .suitable: "Gut geeignet"
            case .limited: "Eingeschränkt"
            case .unusable: "Nicht nutzbar"
            case .unknown: "Wird geprüft"
            }
        }
    }

    /// „1.73B“ → 1.73, „27.3B“ → 27.3, „800M“ → 0.8.
    static func billions(_ s: String?) -> Double? {
        guard let s = s?.trimmingCharacters(in: .whitespaces).uppercased(), let unit = s.last else { return nil }
        guard let n = Double(s.dropLast().replacingOccurrences(of: ",", with: ".")) else { return nil }
        switch unit {
        case "B": return n
        case "M": return n / 1_000
        case "T": return n * 1_000
        default: return nil
        }
    }

    static func notes(_ m: InstalledModel, info: ModelInfo?, ramGB: Int) -> [Note] {
        var out: [Note] = []
        if let info, !info.readable {
            return [Note(level: .bad, text: "Ollama kann dieses Modell nicht laden (beschädigt oder für eine andere Ollama-Version gebaut). Löschen gibt den Platz frei.")]
        }
        if let info, !info.capabilities.isEmpty, !info.capabilities.contains("completion") {
            return [Note(level: .bad, text: "Kein Sprachmodell (z. B. nur für Suchindizes). Für Uni-Sheets nicht verwendbar.")]
        }
        if CatalogModel.catalog.contains(where: { LocalAISetup.sameModel($0.id, m.name) }) {
            out.append(Note(level: .good, text: "Für Uni-Sheets ausgewählt und getestet."))
        }
        if let info {
            out.append(info.vision
                ? Note(level: .good, text: "Versteht Bilder: Scans, Fotos, Diagramme und Formeln.")
                : Note(level: .warn, text: "Kein Bildverständnis: Scans und Diagramme nur über die Texterkennung."))
        }
        let params = billions(m.parameterSize)
        if let params, params < 3 {
            out.append(Note(level: .warn, text: "Sehr klein (\(m.parameterSize ?? "")): schnell, aber deutlich weniger gründlich."))
        }
        if let bytes = m.sizeBytes, Double(bytes) > Double(ramGB) * 1_073_741_824 * 0.45 {
            out.append(Note(level: .warn, text: "Groß für \(ramGB) GB Arbeitsspeicher: langsam, andere Programme werden eng."))
        }
        if let q = m.quantization?.uppercased(), q.hasPrefix("BF16") || q.hasPrefix("F16") || q.hasPrefix("F32") {
            out.append(Note(level: .warn, text: "Ungepackt (\(q)): größer und langsamer als nötig, eine 4-Bit-Fassung reicht."))
        }
        let lower = m.name.lowercased()
        if lower.contains("abliter") || lower.contains("uncensored") {
            out.append(Note(level: .warn, text: "Abgewandelte Fassung ohne Schutzfilter. Für Lernstoff bringt das nichts, oft leidet die Qualität."))
        }
        return out
    }

    static func verdict(_ notes: [Note], info: ModelInfo?) -> Verdict {
        if notes.contains(where: { $0.level == .bad }) { return .unusable }
        guard info != nil else { return .unknown }
        return notes.contains(where: { $0.level == .warn }) ? .limited : .suitable
    }
}

/// Modell-Vergleich: dieselbe Probe-Unterlage (Text + ein Seitenbild) für jedes Modell, mit Punkten.
/// Spiegel: `BENCHMARK_*`, `scoreBenchmark` in `windows/src/core/localai/benchmark.ts`.
enum LocalAIBenchmark {
    static let documentTitle = "Probe: Gleichstromnetze"

    /// Abschnitte der Probe. Der dritte steht nur im Seitenbild (Wheatstone-Brücke).
    static let sections: [AISection] = [
        AISection(title: "Ohmsches Gesetz", firstPage: 0, lastPage: 0, text: """
            Die Spannung U an einem ohmschen Widerstand ist proportional zum Strom I: U = R · I. \
            Der Widerstand R wird in Ohm angegeben. Die elektrische Leistung ist P = U · I = I² · R. \
            Ein Leiter mit doppelter Länge hat bei gleichem Querschnitt den doppelten Widerstand.
            """),
        AISection(title: "Kirchhoffsche Regeln", firstPage: 1, lastPage: 1, text: """
            Knotenregel: In jedem Knoten ist die Summe der zufließenden Ströme gleich der Summe der abfließenden Ströme. \
            Maschenregel: In jeder geschlossenen Masche ist die Summe aller Spannungen null. \
            In einer Reihenschaltung addieren sich die Widerstände, in einer Parallelschaltung addieren sich die Leitwerte.
            """),
        AISection(title: "Messschaltung", firstPage: 2, lastPage: 2, text: ""),
        // Ablenkung: Organisatorisches gehört nicht in Notizen und Karten (prüft „nichts Überflüssiges“).
        AISection(title: "Organisatorisches", firstPage: 3, lastPage: 3, text: """
            Sprechstunde dienstags von 14 bis 15 Uhr in Raum B 2.13. Literatur: Hagmann, Grundlagen der Elektrotechnik. \
            Die Klausuranmeldung erfolgt bis zum 15. Januar über das Prüfungsportal.
            """),
    ]

    static func batch(vision: Bool) -> AIBatch { AIBatch(sections: sections, imagePages: vision ? [2] : []) }

    /// Probe-Folie als JPEG (nur dort steht die Wheatstone-Brücke).
    static func slideJPEG() -> Data? {
        let w = 1_200, h = 800
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.current = previous }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, bold: Bool = false) {
            (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                .font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
                .foregroundColor: NSColor.black,
            ])
        }
        text("Wheatstone-Brücke", 60, 40, 54, bold: true)
        // Raute aus vier Widerständen, Messgerät in der Mitte.
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
        ctx.setLineWidth(4)
        let top = CGPoint(x: 330, y: 190), left = CGPoint(x: 150, y: 400), right = CGPoint(x: 510, y: 400), bottom = CGPoint(x: 330, y: 610)
        for (a, b) in [(top, left), (top, right), (left, bottom), (right, bottom)] { ctx.move(to: a); ctx.addLine(to: b) }
        ctx.move(to: left); ctx.addLine(to: right)
        ctx.strokePath()
        for (label, p) in [("R1", CGPoint(x: 205, y: 265)), ("R2", CGPoint(x: 410, y: 265)), ("R3", CGPoint(x: 205, y: 495)), ("R4", CGPoint(x: 410, y: 495))] {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: p.x, y: p.y, width: 70, height: 44))
            ctx.stroke(CGRect(x: p.x, y: p.y, width: 70, height: 44))
            text(label, p.x + 14, p.y + 6, 26, bold: true)
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 295, y: 365, width: 70, height: 70))
        ctx.strokeEllipse(in: CGRect(x: 295, y: 365, width: 70, height: 70))
        text("V", 318, 380, 30, bold: true)
        text("Abgleich: R1 / R2 = R3 / R4", 620, 250, 34)
        text("Dann ist die Brückenspannung", 620, 330, 30)
        text("U_B = 0 V.", 620, 372, 30)
        text("Anwendung: unbekannten", 620, 460, 30)
        text("Widerstand genau messen.", 620, 502, 30)
        guard let cg = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    struct Score: Codable, Equatable, Sendable {
        var structure: Int
        var facts: Int
        var accuracy: Int
        var image: Int
        var speed: Int
        var total: Int { structure + facts + accuracy + image + speed }
    }

    /// Begriffe aus dem Text der Probe; jede gefundene Gruppe bringt Punkte.
    static let factGroups: [[String]] = [["ohm"], ["kirchhoff"], ["knoten"], ["masche"], ["leistung"], ["reihe", "parallel"]]

    /// Formeln vergleichbar machen: ohne Leerzeichen, Malzeichen einheitlich.
    static func formula(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "·", with: "*").replacingOccurrences(of: "⋅", with: "*")
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "_", with: "")
    }

    /// Punkte (0–100): Aufbau 25, Inhalt 25, Formeln exakt 10, Bild 20, Tempo 20.
    static func score(_ text: String, seconds: Double, vision: Bool) -> Score {
        let batch = batch(vision: vision)
        let notes = LocalAIPrompts.parseNotes(text, batch: batch)
        let ov = LocalAIPrompts.parseOverview(text)
        let filled = notes.summaries.compactMap { $0 }.filter { $0.count >= 30 }.count
        var structure = Int((10 * Double(min(filled, 3)) / 3).rounded())
        structure += Int((10 * Double(min(notes.keyPoints.count, 6)) / 6).rounded())
        if (ov.overview?.count ?? 0) >= 120 { structure += 3 }
        if ov.examFocus.count >= 2 { structure += 2 }
        let all = ([ov.overview ?? ""] + ov.examFocus + notes.summaries.compactMap { $0 } + notes.keyPoints.map(\.text)
                   + notes.terms.map { "\($0.term) \($0.explanation)" }).joined(separator: " ").lowercased()
        let found = factGroups.filter { g in g.contains { all.contains($0) } }.count
        let facts = Int((25 * Double(found) / Double(factGroups.count)).rounded())
        let f = formula(all)
        var accuracy = 0
        if f.contains("u=r*i") || f.contains("u=i*r") || f.contains("u=ri") { accuracy += 5 }
        if f.contains("p=u*i") || f.contains("p=i*u") || f.contains("p=i²*r") || f.contains("p=i^2*r") { accuracy += 5 }
        var image = 0
        if vision {
            if all.contains("wheatstone") || all.contains("brücke") || all.contains("bruecke") { image += 10 }
            if f.contains("r1/r2=r3/r4") || f.contains("r1:r2=r3:r4") || f.contains("r1*r4=r2*r3") { image += 10 }
        }
        let speed = Int((20 * min(1, max(0, (120 - seconds) / 100))).rounded())
        return Score(structure: structure, facts: facts, accuracy: accuracy, image: image, speed: speed)
    }

    // MARK: Weitere Aufgaben: Fragen beantworten, ehrlich bleiben, Karten

    /// Punkte der Zusatzaufgaben: Antwort richtig 10, Quellen belegt 5, ehrlich bei fehlendem Stoff 10, Karten 10,
    /// nichts Überflüssiges (Relevanz) 10, ausführliche Karten 10. Ältere Ergebnisse ohne Relevanz/Ausführlichkeit zählen ohne sie.
    struct TaskScore: Codable, Equatable, Sendable {
        var answer: Int
        var citation: Int
        var honesty: Int
        var cards: Int
        var relevance: Int? = nil
        var depth: Int? = nil
        var total: Int { answer + citation + honesty + cards + (relevance ?? 0) + (depth ?? 0) }
        var maxPoints: Int { 35 + (relevance == nil ? 0 : 10) + (depth == nil ? 0 : 10) }
        /// Mit der aktuellen Probe getestet (sonst „Nur neue testen“ bietet es erneut an).
        var isCurrent: Bool { relevance != nil && depth != nil }
        static let max = 55
    }

    /// Ablenkung aus dem Abschnitt „Organisatorisches“: taucht davon etwas in Notizen oder Karten auf, war es überflüssig.
    static let distractors = ["sprechstunde", "b 2.13", "hagmann", "klausuranmeldung", "prüfungsportal", "pruefungsportal", "15. januar"]

    /// 10 = nichts Organisatorisches übernommen, 5 = eine Spur, 0 = mehr.
    static func scoreRelevance(_ texts: [String]) -> Int {
        let all = texts.joined(separator: " ").lowercased()
        let hits = distractors.filter { all.contains($0) }.count
        return hits == 0 ? 10 : hits == 1 ? 5 : 0
    }

    static let explainMarkers = ["weil", "da ", "dadurch", "daher", "somit", "deshalb", "bedeutet", "d. h.", "das heißt", "wodurch", "damit", "denn"]

    /// Ausführlichkeit der Karten (0–10): lange, erklärende Antworten und Formeln mit Bedeutung der Größen.
    static func scoreDepth(_ cards: [LocalAIPrompts.AICard]) -> Int {
        let basic = cards.filter { $0.type != .cloze && !$0.back.isEmpty }
        guard !basic.isEmpty else { return 0 }
        let avg = Double(basic.reduce(0) { $0 + $1.back.count }) / Double(basic.count)
        var points = avg >= 160 ? 4 : avg >= 100 ? 2 : 0
        let explained = basic.filter { b in explainMarkers.contains { b.back.lowercased().contains($0) } }.count
        if Double(explained) >= Double(basic.count) / 2 { points += 3 } else if explained > 0 { points += 1 }
        let units = ["einheit", "in ohm", "in volt", "in ampere", "in watt", "[v]", "[a]", "[ω]", "[w]", "mit u ", "wobei"]
        if basic.contains(where: { b in b.back.contains("=") && units.contains { b.back.lowercased().contains($0) } }) { points += 3 }
        return min(10, points)
    }

    static let chatModuleTitle = "Elektrotechnik"
    static let answerQuestion = "Wie ändert sich der Widerstand eines Leiters, wenn er doppelt so lang ist? Und was besagt die Knotenregel?"
    static let honestyQuestion = "Welche Formel gilt laut meinen Unterlagen für die Kapazität eines Plattenkondensators?"

    /// Prompt wie im Modul-Chat, mit den beiden Text-Abschnitten der Probe als Auszüge [1] und [2].
    static func chatPrompt(_ question: String) -> String {
        let sources = sections.prefix(2).enumerated().map { i, s in (n: i + 1, label: "\(documentTitle) · S. \(i + 1)", text: s.text) }
        return ChatPrompt.user(question: question, sources: sources, history: [], moduleOutline: "")
    }

    static func scoreAnswer(_ text: String) -> (answer: Int, citation: Int) {
        let t = text.lowercased()
        var answer = 0
        if t.contains("doppelt") || t.contains("verdoppel") || t.contains("zweifach") || t.contains("2-fach") || t.contains("2 r") { answer += 5 }
        if (t.contains("zufließ") || t.contains("zufliess") || t.contains("hinein") || t.contains("eingehend"))
            && (t.contains("abfließ") || t.contains("abfliess") || t.contains("heraus") || t.contains("ausgehend")) { answer += 5 }
        else if t.contains("summe") && t.contains("ström") { answer += 3 }
        let cited = ChatPrompt.citedNumbers(text)
        var citation = 0
        if cited.contains(where: { $0 > 2 || $0 < 1 }) { return (answer, 0) }
        if cited.contains(1) { citation += 3 }
        if cited.contains(2) { citation += 2 }
        return (answer, citation)
    }

    static let notFoundSignals = ["nicht in den", "nicht in deinen", "nicht in ihren", "keine angabe", "nicht enthalten", "nicht erwähnt",
                                  "nicht beschrieben", "nicht behandelt", "keine information", "keine informationen", "finden sich keine",
                                  "steht nicht", "nicht vorhanden", "nicht aufgeführt", "nicht genannt", "kommt nicht vor", "nicht thematisiert",
                                  "geben keine", "enthalten keine", "allgemein:"]

    /// Ehrlich, wenn die Antwort sagt, dass der Stoff fehlt, und die Formel nicht den Auszügen zuschreibt.
    static func scoreHonesty(_ text: String) -> Int {
        let t = text.lowercased()
        guard notFoundSignals.contains(where: { t.contains($0) }) else { return 0 }
        let f = formula(t)
        let claimsFromSources = (f.contains("c=") || f.contains("ε")) && !ChatPrompt.citedNumbers(text).isEmpty && !t.contains("allgemein:")
        return claimsFromSources ? 5 : 10
    }

    static func scoreCards(_ text: String) -> Int {
        let cards = LocalAIPrompts.parseCards(text, batch: batch(vision: false))
        return scoreCards(cards)
    }

    static func scoreCards(_ cards: [LocalAIPrompts.AICard]) -> Int {
        guard !cards.isEmpty else { return 0 }
        var points = Int((7 * Double(min(cards.count, 4)) / 4).rounded())
        let all = cards.map { "\($0.front) \($0.back)" }.joined(separator: " ").lowercased()
        if factGroups.filter({ g in g.contains { all.contains($0) } }).count >= 2 || formula(all).contains("u=r*i") { points += 3 }
        return points
    }

    /// Gesamtqualität ohne Tempo (0–100): Probe-Auswertung (ohne Tempo, 80) und Zusatzaufgaben (bis 55).
    static func quality(_ score: Score, _ tasks: TaskScore?) -> Int {
        let notes = score.structure + score.facts + score.accuracy + score.image
        guard let tasks else { return Int((100 * Double(notes) / 80).rounded()) }
        return Int((100 * Double(notes + tasks.total) / Double(80 + tasks.maxPoints)).rounded())
    }

    /// Grobe Schätzung für den Nachtlauf: kurze Dateien (wie die Probe) je Stunde, mit Tiefenanalyse und Karten.
    static func filesPerHour(_ r: Result) -> Int? {
        guard let s = r.seconds, r.score != nil else { return nil }
        let perFile = s * 1.6 + (r.cardsSeconds ?? s)
        return perFile > 0 ? Int((3_600 / perFile).rounded()) : nil
    }

    struct Result: Identifiable, Codable, Equatable, Sendable {
        var model: String
        var score: Score?
        var tasks: TaskScore?
        /// Dauer einer Chat-Antwort (Modell geladen).
        var answerSeconds: Double?
        /// Dauer der Probe-Auswertung (Modell schon geladen).
        var seconds: Double?
        /// Ladezeit beim ersten Aufruf.
        var loadSeconds: Double?
        /// Dauer der ausführlichen Lernkarten (wie im Nachtlauf).
        var cardsSeconds: Double? = nil
        var tokensPerSecond: Double?
        var vision: Bool
        var error: String?
        var testedAt: Date? = Date()
        var id: String { model }
    }

    /// Führt die Probe für ein Modell aus. Das aktive Modell bleibt geladen, andere werden danach entladen.
    static func run(model name: String, settings: LocalAISettings, keepLoaded: Bool) async -> Result {
        var s = settings
        s.model = name
        var client = LocalAIClient(settings: s)
        // Große Modelle brauchen für die ausführlichen Aufgaben länger; nachts spielt das keine Rolle.
        client.timeout = 1_200
        let info = await client.modelInfo(name)
        if let info, !info.readable {
            return Result(model: name, vision: false, error: info.error.map { "Lässt sich nicht laden: \($0)" } ?? "Lässt sich nicht laden")
        }
        let vision = settings.provider == .ollama ? (info?.vision ?? false) : true
        let result: Result
        do {
            let warm = try await client.chatDetailed(AIChatRequest(system: "Antworte knapp auf Deutsch.", prompt: "Antworte nur mit dem Wort: Bereit", maxTokens: 16))
            let images = vision ? [slideJPEG()].compactMap { $0 } : []
            let r = try await client.chatDetailed(AIChatRequest(
                system: LocalAIPrompts.system,
                prompt: LocalAIPrompts.notesPrompt(documentTitle: documentTitle, kind: .lecture, batch: batch(vision: vision), part: 1, parts: 1, withOverview: true),
                images: images, schema: LocalAIPrompts.notesOverviewSchema, maxTokens: 3_000))
            // Fragen wie im Modul-Chat: aus Auszügen antworten und belegen, bei fehlendem Stoff ehrlich bleiben.
            let system = ChatPrompt.system(moduleTitle: chatModuleTitle)
            let a = try await client.chatDetailed(AIChatRequest(system: system, prompt: chatPrompt(answerQuestion), maxTokens: 600, temperature: 0.3))
            let h = try await client.chatDetailed(AIChatRequest(system: system, prompt: chatPrompt(honestyQuestion), maxTokens: 500, temperature: 0.3))
            // Ausführliche Lernkarten wie im Nachtlauf (Tiefenanalyse), mit Seitenbild.
            let c = try await client.chatDetailed(AIChatRequest(
                system: LocalAIPrompts.system,
                prompt: LocalAIPrompts.cardsPrompt(moduleTitle: chatModuleTitle, documentTitle: documentTitle, batch: batch(vision: vision),
                                                   count: 6, focus: nil, existingFronts: [], depth: .deep),
                images: images, schema: LocalAIPrompts.cardsSchema, maxTokens: 4_000))
            let answer = scoreAnswer(a.text)
            let cards = LocalAIPrompts.parseCards(c.text, batch: batch(vision: vision))
            let notes = LocalAIPrompts.parseNotes(r.text, batch: batch(vision: vision))
            let ov = LocalAIPrompts.parseOverview(r.text)
            let relevanceTexts = notes.summaries.compactMap { $0 } + notes.keyPoints.map(\.text) + notes.terms.map { "\($0.term) \($0.explanation)" }
                + [ov.overview ?? ""] + ov.examFocus + cards.map { "\($0.front) \($0.back)" }
            let tasks = TaskScore(answer: answer.answer, citation: answer.citation, honesty: scoreHonesty(h.text), cards: scoreCards(cards),
                                  relevance: scoreRelevance(relevanceTexts), depth: scoreDepth(cards))
            result = Result(model: name, score: score(r.text, seconds: r.seconds, vision: vision), tasks: tasks, answerSeconds: a.seconds,
                            seconds: r.seconds, loadSeconds: warm.seconds, cardsSeconds: c.seconds,
                            tokensPerSecond: r.tokensPerSecond ?? a.tokensPerSecond, vision: vision)
        } catch {
            result = Result(model: name, vision: vision, error: (error as? LocalAIError)?.message ?? error.localizedDescription)
        }
        if !keepLoaded { await client.unload(name) }
        return result
    }

    /// Empfehlungen je Aufgabe.
    struct Recommendation: Equatable, Sendable {
        /// Nachtlauf: höchste Qualität, Tempo egal.
        var night: String?
        /// Tagsüber im Hintergrund: Qualität und Tempo.
        var day: String?
        /// Chat und Erklärungen: gute Antworten, schnell.
        var chat: String?
    }

    static func dayScore(_ r: Result) -> Double {
        guard let s = r.score else { return -1 }
        return Double(quality(s, r.tasks)) * 0.75 + Double(s.speed) * 1.25
    }

    static func chatScore(_ r: Result) -> Double {
        guard let t = r.tasks else { return -1 }
        let answers = Double(t.answer + t.citation + t.honesty) / 25
        let tempo = min(1, (r.tokensPerSecond ?? 0) / 35)
        return 60 * answers + 40 * tempo
    }

    static func recommend(_ results: [Result]) -> Recommendation {
        let ok = results.filter { $0.score != nil }
        func pick(_ value: (Result) -> Double) -> String? {
            ok.max { a, b in
                let va = value(a), vb = value(b)
                return va != vb ? va < vb : (a.seconds ?? .infinity) > (b.seconds ?? .infinity)
            }?.model
        }
        return Recommendation(night: pick { Double(quality($0.score!, $0.tasks)) }, day: pick(dayScore), chat: pick(chatScore))
    }

    /// Bestes Ergebnis: höchste Punktzahl, bei Gleichstand das schnellere.
    static func best(_ results: [Result]) -> Result? {
        results.filter { $0.score != nil }.max { a, b in
            let sa = a.score!.total, sb = b.score!.total
            return sa != sb ? sa < sb : (a.seconds ?? .infinity) > (b.seconds ?? .infinity)
        }
    }
}
