import Foundation

/// Abschnitt einer Unterlage für die KI (Seiten 0-basiert). Spiegel: `AISection` in `prompts.ts`.
struct AISection: Sendable, Equatable {
    var title: String
    var firstPage: Int
    var lastPage: Int
    var text: String
    var topicID: UUID?
    /// Markierungen und Kommentare des Nutzers auf diesen Seiten (`AnnotationHints.attach`).
    var hints = ""
}

/// Ein Aufruf: Abschnitte plus Seiten, die als Bild mitgehen.
struct AIBatch: Sendable, Equatable {
    var sections: [AISection]
    var imagePages: [Int]
}

struct AIBudget: Sendable {
    var charsPerCall = 9_000
    var charsPerSection = 3_200
    var sectionsPerCall = 6
    var imagesPerCall = 3
}

/// Seiten-Infos für die Bildauswahl: Textmenge, Scan, und wie viel Grafik die Seite enthält
/// (`imageArea` = Anteil der Seite mit Bildern, `paths` = gezeichnete Linien/Flächen von Diagrammen und Schaltplänen).
struct AIPageInfo: Sendable {
    var index: Int
    var chars: Int
    var ocr: Bool
    var imageArea: Double = 0
    var paths: Int = 0

    /// Mindestgröße eines Bildes (Anteil der Seite), damit es als Abbildung zählt; kleiner = Logo oder Symbol.
    static let figureMinImageArea = 0.04
    /// Ab so vielen gezeichneten Pfaden gilt eine Seite als Diagramm, Schaltplan oder Tabelle.
    static let figureMinPaths = 40

    var hasFigure: Bool { imageArea >= Self.figureMinImageArea || paths >= Self.figureMinPaths }
    /// Inhalt, der nicht (vollständig) im Text steht: Scan, textarm oder mit Abbildung/Diagramm.
    var needsImage: Bool { ocr || chars < 350 || hasFigure }
    /// Reihenfolge, wenn nicht alle Seiten als Bild mitgehen können: Scans, dann Abbildungen (größte zuerst), dann textarme Seiten.
    var imageRank: Double {
        let base = ocr ? 0.0 : hasFigure ? 10 : 20
        return base - (hasFigure ? min(1, imageArea + Double(min(paths, 200)) / 400) : 0)
    }
}

/// Prompts, Schemas und Auswertung der Antworten. Spiegel: `windows/src/core/localai/prompts.ts`.
enum LocalAIPrompts {
    static let system = """
        Du bist ein sorgfältiger Tutor an einer Hochschule und erstellst Lernmaterial für Studierende zur Klausurvorbereitung.
        Regeln:
        - Schreibe auf Deutsch, sachlich, präzise und knapp. Fachbegriffe wie in den Unterlagen.
        - Nutze ausschließlich die gelieferten Unterlagen (Text und Seitenbilder). Erfinde keine Fakten, Zahlen oder Formeln.
        - Formeln in Klartext, z. B. U = R · I oder F = m · a.
        - Keine Verweise wie „siehe Abbildung“, „Folie 12“ oder „im Skript“. Kein Markdown.
        - Nur Belegtes: Jede Aussage muss in den Unterlagen stehen. Bist du unsicher, lass sie weg. Lieber wenige gute Punkte als viele schwache.
        - Lass Überflüssiges weg: Organisatorisches (vergangene Termine und Fristen, Räume, Sprechstunden, Anmeldung, Kontakt, Impressum), Bildunterschriften, Bild- und Quellenangaben, Copyright-Hinweise, Fußzeilen, Logos, Literaturlisten, Inhaltsverzeichnisse, Agenda- und Gliederungsfolien, Wiederholungsfolien, Lernziel-Listen und Folientitel ohne Inhalt. Hat ein Abschnitt keinen Lernstoff, lass "summary" und "keyPoints" leer.
        - Antworte ausschließlich mit JSON im verlangten Format.
        """

    /// Wie `system`, aber für Fließtext-Antworten (Erklärungen).
    static var systemPlain: String { system.replacingOccurrences(of: "\n- Antworte ausschließlich mit JSON im verlangten Format.", with: "") }

    static func kindLabel(_ kind: DocumentKind) -> String {
        switch kind {
        case .lecture: "Vorlesung"
        case .script: "Skript"
        case .exercise: "Übungsblatt"
        case .solution: "Lösung"
        case .exam: "Altklausur"
        case .organisational: "Organisatorisches"
        case .other: "Unterlage"
        }
    }

    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Damit das Modell vergangene Termine erkennt.
    private static func todayLine(_ today: String) -> String {
        "Heute ist der \(today) (JJJJ-MM-TT). Termine und Fristen davor sind vorbei und gehören nicht ins Ergebnis; künftige Klausur- und Abgabetermine dürfen in den Notizen stehen."
    }

    /// Text eines Abschnitts samt Hinweisen des Nutzers.
    private static func body(_ s: AISection) -> String {
        (s.text.isEmpty ? "(kein Text – siehe Seitenbild)" : s.text) + (s.hints.isEmpty ? "" : "\nHinweise des Nutzers:\n\(s.hints)")
    }

    private static func hintRule(_ batch: AIBatch) -> String {
        batch.sections.contains { !$0.hints.isEmpty } ? AnnotationHints.rule + "\n" : ""
    }

    private static func pages(_ s: AISection) -> String {
        "Seite \(s.firstPage + 1)" + (s.lastPage > s.firstPage ? "–\(s.lastPage + 1)" : "")
    }

    // MARK: Planung

    /// Teilt Abschnitte in Aufrufe auf und wählt gescannte bzw. textarme Seiten als Bild.
    static func planBatches(_ sections: [AISection], pages: [AIPageInfo], vision: Bool, budget: AIBudget = AIBudget()) -> [AIBatch] {
        let info = Dictionary(pages.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        func imagePages(_ s: AISection) -> [Int] {
            guard vision, s.lastPage >= s.firstPage else { return [] }
            return (s.firstPage...s.lastPage).filter { info[$0]?.needsImage == true }
        }
        var batches: [AIBatch] = []
        var current: [AISection] = []
        var chars = 0
        var images = Set<Int>()
        func flush() {
            if !current.isEmpty { batches.append(AIBatch(sections: current, imagePages: [])) }
            current = []; chars = 0; images = []
        }
        for s in sections {
            var sec = s
            sec.text = String(clean(s.text).prefix(budget.charsPerSection))
            let own = imagePages(s)
            // Auch nach Bildern aufteilen, damit Abbildungen nicht wegen des Bild-Limits je Aufruf verloren gehen.
            let more = own.filter { !images.contains($0) }.count
            if !current.isEmpty && (chars + sec.text.count > budget.charsPerCall || current.count >= budget.sectionsPerCall
                                    || (more > 0 && images.count + more > budget.imagesPerCall)) { flush() }
            current.append(sec); chars += sec.text.count; images.formUnion(own)
        }
        flush()
        guard vision else { return batches }
        for i in batches.indices {
            let candidates = Set(batches[i].sections.flatMap(imagePages)).compactMap { info[$0] }
            batches[i].imagePages = candidates
                .sorted { ($0.imageRank, $0.chars, $0.index) < ($1.imageRank, $1.chars, $1.index) }
                .prefix(budget.imagesPerCall).map(\.index).sorted()
        }
        return batches
    }

    // MARK: Lernnotizen

    static let notesSchema = """
        {"type":"object","properties":{"sections":{"type":"array","items":{"type":"object","properties":{"n":{"type":"integer"},"summary":{"type":"string"},"keyPoints":{"type":"array","items":{"type":"string"}}},"required":["n","summary","keyPoints"]}},"terms":{"type":"array","items":{"type":"object","properties":{"term":{"type":"string"},"explanation":{"type":"string"},"page":{"type":"integer"}},"required":["term","explanation"]}},"formulas":{"type":"array","items":{"type":"object","properties":{"expression":{"type":"string"},"label":{"type":"string"},"symbols":{"type":"array","items":{"type":"string"}},"page":{"type":"integer"}},"required":["expression","label","symbols","page"]}}},"required":["sections","terms","formulas"]}
        """

    /// Notizen samt Überblick in einem Aufruf (Unterlagen, die in einen Aufruf passen: spart eine Anfrage).
    static let notesOverviewSchema = """
        {"type":"object","properties":{"sections":{"type":"array","items":{"type":"object","properties":{"n":{"type":"integer"},"summary":{"type":"string"},"keyPoints":{"type":"array","items":{"type":"string"}}},"required":["n","summary","keyPoints"]}},"terms":{"type":"array","items":{"type":"object","properties":{"term":{"type":"string"},"explanation":{"type":"string"},"page":{"type":"integer"}},"required":["term","explanation"]}},"formulas":{"type":"array","items":{"type":"object","properties":{"expression":{"type":"string"},"label":{"type":"string"},"symbols":{"type":"array","items":{"type":"string"}},"page":{"type":"integer"}},"required":["expression","label","symbols","page"]}},"overview":{"type":"string"},"examFocus":{"type":"array","items":{"type":"string"}}},"required":["sections","terms","formulas","overview","examFocus"]}
        """

    /// Wie ausführlich die KI auswertet: `standard` tagsüber, `deep` im Nachtlauf (größeres Modell, Zeit egal).
    enum Depth: Sendable, Equatable { case standard, deep }

    private static func overviewTask(_ depth: Depth) -> String {
        depth == .deep ? """
            Außerdem "overview": 5 bis 8 Sätze, worum es in der ganzen Unterlage geht, wie die Themen aufeinander aufbauen, welche Methoden und Formeln zentral sind und was man für die Klausur sicher können muss.
            Und "examFocus": 4 bis 8 konkrete Punkte (je höchstens 160 Zeichen), was in einer Klausur am wahrscheinlichsten abgefragt wird (Rechnung, Herleitung, Definition, Vergleich).
            """ : """
            Außerdem "overview": 4 bis 6 Sätze, worum es in der ganzen Unterlage geht, wie die Themen aufeinander aufbauen und was man für die Klausur unbedingt können muss.
            Und "examFocus": 3 bis 6 kurze Punkte (je höchstens 140 Zeichen), was in einer Klausur am wahrscheinlichsten abgefragt wird.
            """
    }

    static func notesPrompt(documentTitle: String, kind: DocumentKind, batch: AIBatch, part: Int, parts: Int, withOverview: Bool = false,
                            depth: Depth = .standard, today: String = ModuleKnowledge.today()) -> String {
        let secs = batch.sections.enumerated().map { i, s in
            "[\(i + 1)] \(s.title) (\(pages(s)))\n\(body(s))"
        }.joined(separator: "\n\n")
        let imgs = batch.imagePages.isEmpty ? "" : "\nBeigefügt sind Bilder der Seiten \(batch.imagePages.map { String($0 + 1) }.joined(separator: ", ")) (in dieser Reihenfolge). \(figureNote)\n"
        return """
            Unterlage: „\(documentTitle)“ (\(kindLabel(kind)))\(parts > 1 ? ", Teil \(part) von \(parts)" : "").
            \(todayLine(today))
            \(imgs)
            Aufgabe für jeden Abschnitt [n] mit Lernstoff:
            \(depth == .deep ? deepSectionTask : sectionTask)
            \(withOverview ? overviewTask(depth) + "\n" : "")\(hintRule(batch))
            Format: {"sections":[{"n":1,"summary":"…","keyPoints":["…"]}],"terms":[{"term":"…","explanation":"…","page":3}],"formulas":[{"expression":"…","label":"…","symbols":["…"],"page":3}]\(withOverview ? #","overview":"…","examFocus":["…"]"# : "")}

            Abschnitte:
            \(secs)
            """
    }

    /// Neue Markierungen/Kommentare in einer schon ausgewerteten Datei: nur ergänzen, was dazu noch fehlt. Antwort wie `notesSchema`.
    static func supplementPrompt(documentTitle: String, kind: DocumentKind, batch: AIBatch, existing: [String]) -> String {
        let secs = batch.sections.enumerated().map { i, s in "[\(i + 1)] \(s.title) (\(pages(s)))\n\(body(s))" }.joined(separator: "\n\n")
        let imgs = batch.imagePages.isEmpty ? "" : "\nBeigefügt sind Bilder der Seiten \(batch.imagePages.map { String($0 + 1) }.joined(separator: ", ")) (in dieser Reihenfolge).\n"
        let known = existing.isEmpty ? "" : "\nDas steht schon in den Notizen (nicht wiederholen):\n\(existing.prefix(40).map { "- \($0)" }.joined(separator: "\n"))\n"
        return """
            Unterlage: „\(documentTitle)“ (\(kindLabel(kind))). Sie ist schon ausgewertet; neu sind Hinweise des Nutzers.
            \(imgs)
            Ergänze je Abschnitt [n] nur, was zu den Hinweisen des Nutzers noch fehlt:
            - "keyPoints": höchstens 3 Stichpunkte, je höchstens 220 Zeichen: Kernaussage der markierten Stelle oder Antwort auf die Frage im Kommentar. Fehlt nichts, leer lassen.
            - "summary": immer leer ("").
            Außerdem "terms": Fachbegriffe aus den markierten Stellen mit Erklärung in 1 bis 2 Sätzen und Seite ("page"), sonst leer.
            \(AnnotationHints.rule)
            \(known)
            Format: {"sections":[{"n":1,"summary":"","keyPoints":["…"]}],"terms":[{"term":"…","explanation":"…","page":3}],"formulas":[]}

            Abschnitte:
            \(secs)
            """
    }

    private static let sectionTask = """
        - "summary": 2 bis 4 Sätze. Kernaussage, wichtige Zusammenhänge und – falls vorhanden – die wichtigste Formel samt Bedeutung.
        - "keyPoints": 3 bis 6 prüfungsrelevante Stichpunkte, je höchstens 160 Zeichen, ohne Aufzählungszeichen.
        Außerdem "terms": die wichtigsten Fachbegriffe dieses Teils mit Erklärung in 1 bis 2 Sätzen und der Seite ("page", wie oben gezählt). Höchstens 8, nur echte Fachbegriffe, deren Erklärung in den Unterlagen steht; im Zweifel weglassen.
        Außerdem "formulas": die Formeln dieses Teils ("expression" genau wie in den Unterlagen, "label" kurze Bezeichnung, "symbols" je Größe „Zeichen: Bedeutung [Einheit]“, "page"). Keine Zahlenbeispiele; ohne Formeln leer.
        """

    /// Nachtlauf: gründlicher und ausführlicher, aber weiterhin nur Lernstoff.
    private static let deepSectionTask = """
        - "summary": 3 bis 6 Sätze. Kernaussage, Begründung oder Herleitung, Zusammenhang mit den anderen Abschnitten und – falls vorhanden – die wichtigsten Formeln mit Bedeutung und Einheit jeder Größe.
        - "keyPoints": 4 bis 8 prüfungsrelevante Stichpunkte, je höchstens 220 Zeichen, ohne Aufzählungszeichen: Definitionen, Bedingungen, Vorgehen, typische Fehler, Grenzfälle.
        Außerdem "terms": alle wichtigen Fachbegriffe dieses Teils mit Erklärung in 1 bis 3 Sätzen und der Seite ("page", wie oben gezählt). Höchstens 12, nur echte Fachbegriffe, deren Erklärung in den Unterlagen steht, keine Allgemeinwörter; im Zweifel weglassen.
        Außerdem "formulas": die Formeln dieses Teils ("expression" genau wie in den Unterlagen, "label" kurze Bezeichnung, "symbols" je Größe „Zeichen: Bedeutung [Einheit]“, "page"). Keine Zahlenbeispiele; ohne Formeln leer.
        """

    static let overviewSchema = """
        {"type":"object","properties":{"overview":{"type":"string"},"examFocus":{"type":"array","items":{"type":"string"}}},"required":["overview","examFocus"]}
        """

    static func overviewPrompt(documentTitle: String, kind: DocumentKind, summaries: [(title: String, summary: String)], depth: Depth = .standard,
                               today: String = ModuleKnowledge.today()) -> String {
        let list = String(summaries.map { "- \($0.title): \($0.summary)" }.joined(separator: "\n").prefix(depth == .deep ? 16_000 : 9_000))
        return """
            Unterlage: „\(documentTitle)“ (\(kindLabel(kind))).
            \(todayLine(today))
            \(overviewTask(depth).replacingOccurrences(of: "Außerdem \"overview\"", with: "Schreibe \"overview\""))

            Format: {"overview":"…","examFocus":["…"]}

            Themen-Kurzfassungen:
            \(list)
            """
    }

    // MARK: Bilder

    static let imageSchema = """
        {"type":"object","properties":{"title":{"type":"string"},"overview":{"type":"string"},"keyPoints":{"type":"array","items":{"type":"string"}},"terms":{"type":"array","items":{"type":"object","properties":{"term":{"type":"string"},"explanation":{"type":"string"}},"required":["term","explanation"]}}},"required":["title","overview","keyPoints","terms"]}
        """

    static func imagePrompt(fileTitle: String, ocrText: String, hints: String = "", today: String = ModuleKnowledge.today()) -> String {
        let ocr = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
            Das Bild „\(fileTitle)“ stammt aus Uni-Unterlagen (z. B. Foto eines Tafelbilds, Screenshot, Scan, Diagramm).
            \(todayLine(today))
            \(ocr.isEmpty ? "" : "Automatisch erkannter Text (kann Fehler enthalten):\n\(ocr.prefix(3_000))\n")\(hints.isEmpty ? "" : "\(AnnotationHints.rule)\nHinweise des Nutzers:\n\(hints)\n")
            Erstelle:
            - "title": kurzer, aussagekräftiger Titel (höchstens 60 Zeichen).
            - "overview": 2 bis 5 Sätze, was das Bild zeigt und was man daraus lernen soll (Diagramme, Formeln, Tabellen erklären).
            - "keyPoints": 2 bis 6 prüfungsrelevante Stichpunkte (je höchstens 160 Zeichen).
            - "terms": wichtige Fachbegriffe mit Erklärung (höchstens 6, sonst leer).

            Format: {"title":"…","overview":"…","keyPoints":["…"],"terms":[{"term":"…","explanation":"…"}]}
            """
    }

    // MARK: Erklärung

    /// Hinweis an das Modell zu den Seitenbildern (Spiegel: `FIGURE_NOTE` in prompts.ts).
    static let figureNote = "Sie zeigen Abbildungen, Diagramme, Schaltpläne, Tabellen, Formeln, Handschrift oder Scans, die im Text oben fehlen oder nur unvollständig stehen. Werte sie genau aus und nimm ihre Aussagen (was dargestellt ist, Werte, Achsen, Zusammenhänge, Formeln) in Zusammenfassung, Stichpunkte und Begriffe des passenden Abschnitts auf."
    static let figureCardsNote = "Abbildungen, Diagramme, Tabellen und Formeln darauf sind Lernstoff wie der Text: mache auch dazu Karten."

    static func explanationPrompt(topicTitle: String, keyPoints: [String], sourceText: String, imagePages: [Int] = [],
                                  hints: String = "") -> String {
        """
        Erkläre das Vorlesungsthema „\(topicTitle)“ verständlich in 3 bis 6 Sätzen, so dass man es für die Klausur wirklich versteht (Idee, Zusammenhang, ggf. Formel mit Bedeutung der Größen, typischer Fehler).
        Antworte nur mit dem Erklärungstext, ohne JSON, ohne Einleitung.\(imagePages.isEmpty ? "" : "\nBeigefügt sind Bilder der Seiten \(imagePages.map { String($0 + 1) }.joined(separator: ", ")); beziehe Abbildungen, Diagramme und Formeln darauf ein.")\(hints.isEmpty ? "" : "\n\(AnnotationHints.rule)\n\nHinweise des Nutzers:\n\(hints)")

        Stichpunkte:
        \(keyPoints.isEmpty ? "- (keine)" : keyPoints.map { "- \($0)" }.joined(separator: "\n"))

        Quelltext (Auszug):
        \(clean(sourceText).prefix(7_000))
        """
    }

    // MARK: Lernkarten

    static let cardsSchema = """
        {"type":"object","properties":{"cards":{"type":"array","items":{"type":"object","properties":{"type":{"type":"string","enum":["basic","reversed","cloze"]},"front":{"type":"string"},"back":{"type":"string"},"tags":{"type":"array","items":{"type":"string"}},"page":{"type":"integer"}},"required":["type","front","back","tags","page"]}}},"required":["cards"]}
        """

    static func cardsPrompt(moduleTitle: String, documentTitle: String, batch: AIBatch, count: Int, focus: String?, existingFronts: [String],
                            depth: Depth = .standard, today: String = ModuleKnowledge.today()) -> String {
        let secs = batch.sections.map { s in
            "### \(s.title) (\(pages(s)))\n\(body(s))"
        }.joined(separator: "\n\n")
        let imgs = batch.imagePages.isEmpty ? "" : "Beigefügt sind Bilder der Seiten \(batch.imagePages.map { String($0 + 1) }.joined(separator: ", ")). \(figureCardsNote)\n"
        let focusLine = focus.map { $0.isEmpty ? "" : "Schwerpunkt: \($0)\n" } ?? ""
        let avoid = existingFronts.isEmpty ? "" : "\nDiese Fragen gibt es schon (nicht wiederholen):\n\(existingFronts.prefix(40).map { "- \($0)" }.joined(separator: "\n"))\n"
        return """
            Modul: „\(moduleTitle)“, Unterlage: „\(documentTitle)“.
            \(todayLine(today))
            \(imgs)\(focusLine)
            Erstelle etwa \(count) hochwertige Lernkarten (Spaced Repetition wie Anki) ausschließlich aus diesem Inhalt.
            - Jede Karte prüft genau EINEN klausurrelevanten Gedanken: Definition, Zusammenhang, Formel samt Bedeutung der Größen, Unterschied, Vorgehen, typischer Fehler.
            \(depth == .deep ? deepCardRules : "- Antworten vollständig, aber knapp (1 bis 3 Sätze).")
            - Fragen im Stil einer Klausur und ohne die Folie verständlich: „Erklären Sie …“, „Berechnen Sie …“, „Nennen Sie …“, „Worin unterscheiden sich …?“. Nie „Was zeigt die Folie?“ oder Fragen, deren Antwort schon in der Frage steht.
            - Formeln in Klartext mit Bedeutung und Einheit jeder Größe. Rechenfragen enthalten alle nötigen Werte, die Antwort den Rechenweg.
            - Frage und Antwort müssen durch den Inhalt unten belegt sein. Gibt er weniger her, mach weniger Karten.
            - Keine Karten zu Organisatorischem, Terminen, Gliederung, Lernzielen ohne Inhalt, Folientiteln, Bildunterschriften oder Quellenangaben.
            - "type": "basic" für Frage/Antwort, "cloze" für einen Satz mit zentralem Begriff als Lücke ({{c1::Begriff}} in "front", "back" leer). Jede Karte braucht "front", "back", "tags" und "page".
            - "page": Seite, auf der die Antwort steht (wie unten gezählt). "tags": 1 bis 2 kurze Themen-Schlagwörter.
            \(hintRule(batch))\(avoid)
            Format: {"format":"\(CardIO.aiFormat)","cards":[{"type":"basic","front":"Frage","back":"Antwort","tags":["Thema"],"page":3},{"type":"cloze","front":"Die {{c1::Lorentzkraft}} wirkt senkrecht zur Bewegungsrichtung.","back":"","tags":["Thema"],"page":5}]}

            Inhalt:
            \(secs)
            """
    }

    /// Nachtlauf: ausführliche Antworten, die erklären statt nur zu nennen.
    static let deepCardRules = """
        - Antworten vollständig, aber ohne Füllsätze (2 bis 5 Sätze): die Aussage, warum sie gilt oder wie man vorgeht, und – wenn die Unterlagen es hergeben – ein kurzes Beispiel oder typischer Fehler.
        - Mische Verständnis-, Rechen- und Vergleichsfragen; Lückentext nur für zentrale Begriffe.
        """

    // MARK: Antworten auswerten

    /// Erstes JSON-Objekt einer Antwort (Markdown-Zäune, Text drumherum, abgeschnittene Antworten).
    static func extractJSON(_ text: String) -> Any? {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = body.range(of: #"```(?:json)?\s*([\s\S]*?)(```|$)"#, options: [.regularExpression, .caseInsensitive]) {
            let inner = String(body[r]).replacingOccurrences(of: #"^```(?:json)?"#, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "```", with: "")
            if inner.contains("{") { body = inner.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        guard let start = body.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        let tail = String(body[start...])
        if let end = tail.lastIndex(where: { $0 == "}" || $0 == "]" }),
           let obj = try? JSONSerialization.jsonObject(with: Data(tail[...end].utf8)) {
            return obj
        }
        return repairTruncated(tail)
    }

    /// Rettet eine abgeschnittene JSON-Antwort: offene Zeichenkette und Klammern schließen, notfalls kürzen.
    static func repairTruncated(_ s: String) -> Any? {
        let chars = Array(s)
        var cut = chars.count
        var attempts = 0
        while cut > 0, attempts < 200 {
            attempts += 1
            let part = chars[0..<cut]
            var stack: [Character] = []
            var inString = false, escaped = false
            for ch in part {
                if inString {
                    if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
                    continue
                }
                switch ch {
                case "\"": inString = true
                case "{", "[": stack.append(ch)
                case "}", "]": _ = stack.popLast()
                default: break
                }
            }
            let closing = String(stack.reversed().map { $0 == "{" ? "}" : "]" })
            let candidate = String(part) + (inString ? "\"" : "") + closing
            if let obj = try? JSONSerialization.jsonObject(with: Data(candidate.utf8)) { return obj }
            guard let comma = part.lastIndex(of: ","), comma > 0 else { return nil }
            cut = comma
        }
        return nil
    }

    private static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func int(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    /// Entfernt Markdown und Aufzählungszeichen, kürzt auf `max` Zeichen (an Wortgrenze).
    static func tidy(_ s: String, max: Int = 1_200) -> String {
        var t = s.replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^\s*(#+|[-*•–]|\d+[.)])\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count > max {
            let prefix = String(t.prefix(max))
            if let space = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: space) > Int(Double(max) * 0.6) {
                t = String(prefix[..<space]).trimmingCharacters(in: .whitespaces) + " …"
            } else {
                t = prefix + " …"
            }
        }
        return t
    }

    struct NotesResult: Sendable, Equatable {
        var summaries: [String?]
        var keyPoints: [(text: String, pageIndex: Int)]
        var terms: [(term: String, explanation: String, pageIndex: Int)]
        var formulas: [FormulaEntry] = []

        static func == (a: NotesResult, b: NotesResult) -> Bool {
            a.summaries == b.summaries && a.keyPoints.map(\.text) == b.keyPoints.map(\.text) && a.keyPoints.map(\.pageIndex) == b.keyPoints.map(\.pageIndex)
                && a.terms.map(\.term) == b.terms.map(\.term)
        }
    }

    static func parseNotes(_ text: String, batch: AIBatch) -> NotesResult {
        var out = NotesResult(summaries: Array(repeating: nil, count: batch.sections.count), keyPoints: [], terms: [])
        guard let j = extractJSON(text) as? [String: Any] else { return out }
        for (i, s) in ((j["sections"] as? [[String: Any]]) ?? []).enumerated() {
            var n = i
            if let k = int(s["n"]), k >= 1, k <= batch.sections.count { n = k - 1 }
            guard n < batch.sections.count else { continue }
            let sec = batch.sections[n]
            let summary = tidy(str(s["summary"]), max: 900)
            if summary.count >= 20, out.summaries[n] == nil { out.summaries[n] = summary }
            for k in ((s["keyPoints"] as? [Any]) ?? []).prefix(8) {
                let t = tidy(str(k), max: 220)
                if t.count >= 8 { out.keyPoints.append((t, sec.firstPage)) }
            }
        }
        let first = batch.sections.first?.firstPage ?? 0
        let last = batch.sections.last?.lastPage ?? first
        for t in ((j["terms"] as? [[String: Any]]) ?? []).prefix(12) {
            var term = tidy(str(t["term"]), max: 80)
            while let c = term.last, c == ":" || c == "：" { term.removeLast() }
            let explanation = tidy(str(t["explanation"]), max: 400)
            guard term.count >= 2, explanation.count >= 12, explanation.lowercased() != term.lowercased() else { continue }
            var page = first
            if let p = int(t["page"]), p - 1 >= first, p - 1 <= last { page = p - 1 }
            out.terms.append((term, explanation, page))
        }
        for f in ((j["formulas"] as? [[String: Any]]) ?? []).prefix(15) {
            let expression = tidy(str(f["expression"]), max: 180), label = tidy(str(f["label"]), max: 80)
            guard expression.count >= 3, expression.contains(where: { "=≈≤≥≠∝<>".contains($0) }) else { continue }
            let symbols = ((f["symbols"] as? [Any]) ?? []).map { tidy(str($0), max: 120) }.filter { $0.count >= 3 }.prefix(10)
            var page = first
            if let p = int(f["page"]), p - 1 >= first, p - 1 <= last { page = p - 1 }
            out.formulas.append(FormulaEntry(expression: expression, label: label.isEmpty ? nil : label, symbols: Array(symbols), pageIndex: page,
                                             topicTitle: batch.sections.last { $0.firstPage <= page && page <= $0.lastPage }?.title))
        }
        return out
    }

    static func parseOverview(_ text: String) -> (overview: String?, examFocus: [String]) {
        guard let j = extractJSON(text) as? [String: Any] else {
            let t = tidy(text, max: 1_400)
            return (t.count >= 40 && !t.contains("{") ? t : nil, [])
        }
        let overview = tidy(str(j["overview"]), max: 1_400)
        let focus = ((j["examFocus"] as? [Any]) ?? []).map { tidy(str($0), max: 200) }.filter { $0.count >= 8 }.prefix(8)
        return (overview.count >= 40 ? overview : nil, Array(focus))
    }

    static func parseImage(_ text: String) -> (title: String?, overview: String?, keyPoints: [String], terms: [(term: String, explanation: String)]) {
        let j = (extractJSON(text) as? [String: Any]) ?? [:]
        let title = tidy(str(j["title"]), max: 80)
        let overview = tidy(str(j["overview"]), max: 1_200)
        let kps = ((j["keyPoints"] as? [Any]) ?? []).map { tidy(str($0), max: 220) }.filter { $0.count >= 8 }.prefix(8)
        let terms = ((j["terms"] as? [[String: Any]]) ?? []).map { (tidy(str($0["term"]), max: 80), tidy(str($0["explanation"]), max: 400)) }
            .filter { $0.0.count >= 2 && $0.1.count >= 12 }.prefix(8)
        return (title.count >= 3 ? title : nil, overview.count >= 20 ? overview : nil, Array(kps), terms.map { (term: $0.0, explanation: $0.1) })
    }

    /// Karte aus einer KI-Antwort samt Seite.
    struct AICard: Codable, Sendable, Hashable {
        var type: FlashCardType
        var front: String
        var back: String
        var extra: String?
        var tags: [String]
        var pageIndex: Int
    }

    static func parseCards(_ text: String, batch: AIBatch) -> [AICard] {
        let j = extractJSON(text)
        let list = (j as? [[String: Any]]) ?? ((j as? [String: Any])?["cards"] as? [[String: Any]]) ?? []
        let first = batch.sections.first?.firstPage ?? 0
        let last = batch.sections.last?.lastPage ?? first
        var out: [AICard] = []
        for c in list {
            let type = str(c["type"]).lowercased()
            var page = first
            if let p = int(c["page"]), p - 1 >= first, p - 1 <= last { page = p - 1 }
            let rawTags: [String] = (c["tags"] as? [Any])?.map { str($0) } ?? (c["tags"] as? String).map { [$0] } ?? []
            let tags = Array(rawTags.flatMap(FlashStore.parseTags).prefix(3))
            let extraText = tidy(str(c["extra"]), max: 300)
            let extra = extraText.isEmpty ? nil : extraText
            var clozeText = str(c["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if clozeText.isEmpty, type == "cloze" { clozeText = str(c["front"]).trimmingCharacters(in: .whitespacesAndNewlines) }
            if type == "cloze" || clozeText.range(of: #"\{\{c\d+::"#, options: .regularExpression) != nil {
                if !Cloze.numbers(clozeText).isEmpty {
                    let collapsed = clozeText.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    out.append(AICard(type: .cloze, front: collapsed, back: "", extra: extra, tags: tags, pageIndex: page))
                }
                continue
            }
            let front = tidy(str(c["front"] ?? c["question"] ?? c["frage"]), max: 300)
            let back = tidy(str(c["back"] ?? c["answer"] ?? c["antwort"]), max: 1_000)
            if front.count >= 6, back.count >= 2, front.lowercased() != back.lowercased() {
                out.append(AICard(type: type == "reversed" ? .reversed : .basic, front: front, back: back, extra: extra, tags: tags, pageIndex: page))
            }
        }
        return out
    }
}
