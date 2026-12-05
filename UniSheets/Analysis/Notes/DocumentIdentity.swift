import Foundation

/// Erkennt die Art einer Unterlage (Vorlesung, Übung, Lösung, Altklausur, …) aus Dateiname,
/// Ordnerpfad und Inhalt. Rein und deterministisch.
enum DocumentKindClassifier {
    static let solutionPattern = #"(?i)(?<![a-zäöü])(musterlösung|musterloesung|lösungsvorschlag|loesungsvorschlag|lösungen|loesungen|lösung|loesung|losung|solutions?|lsg)(?![a-zäöü])"#
    static let examPattern = #"(?i)(?<![a-zäöü])(altklausur|probeklausur|klausur|exam|prüfung|pruefung|pruefungsaufgaben)"#
    static let examExclusion = #"(?i)(termin|plan|ergebnis|anmeldung|info|einsicht|organisation|hinweise)"#
    static let organisationalPattern = #"(?i)(?<![a-zäöü])(orga|organisatorisch\w*|modulbeschreibung|modulhandbuch|syllabus|terminplan|prüfungsplan|pruefungsplan|semesterplan|zeitplan|ablaufplan|einführungsveranstaltung|kick-?off)(?![a-zäöüß])"#
    static let exercisePattern = #"(?i)(?<![a-zäöü])(übungsblatt|uebungsblatt|übungsaufgaben|uebungsaufgaben|übungen|uebungen|übung|uebung|ubung|aufgabenblatt|aufgaben|blatt|exercises?|sheet|tutorium|tutorial|hausaufgaben?|hausübung|praktikum|assignment|homework|worksheet)(?![a-zäöüß])|(?<![a-zäöü])(ü|ue)\s?\d"#
    static let scriptPattern = #"(?i)(?<![a-zäöü])(skript|script|lecture notes|vorlesungsskript|lehrbuch|buch)(?![a-zäöü])"#

    static func classify(relativePath: String, firstPagesText: String, taskCount: Int,
                         looksLikeSlides: Bool, pageCount: Int) -> DocumentKind {
        let components = relativePath.split(separator: "/").map(String.init)
        let fileName = ((components.last ?? relativePath) as NSString).deletingPathExtension
        let folders = components.dropLast().joined(separator: " ")

        // 1. Dateiname (stärkstes Signal), 2. Ordner („Übungen/Blatt 3.pdf“, „Lösungen/…“, „Altklausuren/…“).
        // Ein Lösungs- bzw. Klausurordner präzisiert ein neutrales „Blatt 3“.
        let nameKind = kind(fromName: fileName)
        let folderKind = folders.isEmpty ? nil : kind(fromName: folders)
        if nameKind == .exercise, let folderKind, folderKind == .solution || folderKind == .exam { return folderKind }
        if let nameKind { return nameKind }
        if let folderKind { return folderKind }
        // 3. Inhalt der ersten Seiten
        let head = String(firstPagesText.prefix(3_000))
        if ICURegex.contains(#"(?i)(musterlösung|musterloesung|lösungsvorschlag|loesungsvorschlag|lösungshinweise|solution)"#, in: head) {
            return .solution
        }
        if ICURegex.contains(#"(?i)(klausur|prüfung|pruefung|exam)"#, in: head),
           ICURegex.contains(#"(?i)(bearbeitungszeit|hilfsmittel|erreichbare punkte|gesamtpunkt|matrikelnummer|punkte\s*:|unterschrift)"#, in: head) {
            return .exam
        }
        if taskCount >= 2 && !looksLikeSlides { return .exercise }
        if ICURegex.contains(#"(?i)^\s*(übungsblatt|übung|uebung|exercise sheet|aufgabenblatt)\s*\d"#, in: head) { return .exercise }
        if looksLikeSlides { return .lecture }
        if pageCount >= 40 { return .script }
        if FolderClassifier.lectureNumber(in: fileName) != nil { return .lecture }
        return .other
    }

    /// Art aus einem Namen (Datei- oder Ordnername). `nil`, wenn der Name nichts verrät.
    static func kind(fromName name: String) -> DocumentKind? {
        if ICURegex.contains(solutionPattern, in: name) { return .solution }
        if ICURegex.contains(examPattern, in: name), !ICURegex.contains(examExclusion, in: name) { return .exam }
        if ICURegex.contains(organisationalPattern, in: name) { return .organisational }
        if ICURegex.contains(exercisePattern, in: name) { return .exercise }
        if ICURegex.contains(scriptPattern, in: name) { return .script }
        if FolderClassifier.lectureNumber(in: name) != nil
            || ICURegex.contains(#"(?i)(?<![a-zäöü])(vorlesung|vl|lecture|folien|slides)(?![a-zäöü])"#, in: name) {
            return .lecture
        }
        return nil
    }

    /// Nummer der Vorlesung bzw. des Übungsblatts aus dem Dateinamen.
    static func sequenceNumber(fileName: String, kind: DocumentKind) -> Int? {
        let base = (fileName as NSString).deletingPathExtension
        if kind.isPractice || kind == .other {
            if let match = ICURegex.firstMatch(
                #"(?i)(?<![a-zäöü])(?:übungsblatt|uebungsblatt|übung|uebung|ubung|blatt|sheet|exercise|tutorium|aufgabenblatt|lösung|loesung|solution|lsg|assignment|hausaufgabe|hausübung|ü|ue)[\s_\-\.]*(?:nr\.?|no\.?)?[\s_\-\.]*0*(\d{1,2})(?!\d)"#,
                in: base), let number = match.int(1) {
                return number
            }
        }
        if let number = FolderClassifier.lectureNumber(in: base) { return number }
        if kind.isPractice, kind != .exam {
            // Einzelne Zahl im Namen („Blatt_03“ ist oben erfasst; „EM 4.pdf“) – keine Jahreszahlen/Daten.
            let numbers = ICURegex.matches(#"(?<![\d.])0*(\d{1,2})(?![\d.])"#, in: base).compactMap { $0.int(1) }
            if numbers.count == 1 { return numbers[0] }
        }
        return nil
    }
}

/// Ermittelt einen aussagekräftigen Anzeigetitel: aus dem Dateinamen, wenn dort das Thema steht
/// (z. B. „VL3_Batteriesysteme.pdf“ → „Batteriesysteme“), sonst aus dem Inhalt (Titelfolie,
/// größte Überschrift der ersten Seite, Aufgabentitel), zuletzt aus den Schlüsselbegriffen.
enum DocumentTitleResolver {
    struct Resolution: Sendable, Equatable {
        var title: String
        var source: TitleSource
    }

    static func resolve(fileName: String, moduleName: String?, kind: DocumentKind,
                        metadataTitle: String?, contentCandidates: [String],
                        taskTitles: [String], topicTitles: [String], keywords: [String]) -> Resolution {
        // Altklausuren: Semester/Jahr ist die eigentliche Information.
        if kind == .exam {
            let base = (fileName as NSString).deletingPathExtension
            let term = examTerm(in: base)
            if let topic = topicPart(of: base, moduleName: moduleName) {
                return Resolution(title: term.map { "\(topic) (\($0))" } ?? topic, source: .fileName)
            }
            if let term { return Resolution(title: "Klausur \(term)", source: .fileName) }
        }
        if let fromName = topicPart(of: fileName, moduleName: moduleName) {
            return Resolution(title: fromName, source: .fileName)
        }
        if let meta = metadataTitle.flatMap({ topicPart(of: $0, moduleName: moduleName, isFileName: false) }) {
            return Resolution(title: meta, source: .metadata)
        }
        if kind.isPractice {
            let titled = taskTitles.filter { !$0.isEmpty }
            if !titled.isEmpty {
                return Resolution(title: titled.prefix(2).joined(separator: " · "), source: .content)
            }
        }
        for candidate in contentCandidates {
            if let cleaned = topicPart(of: candidate, moduleName: moduleName, isFileName: false), isPlausibleContentTitle(cleaned) {
                return Resolution(title: cleaned, source: .content)
            }
        }
        let topics = topicTitles.filter { $0 != "Einleitung" && isPlausibleContentTitle($0) }
        if !topics.isEmpty, !kind.isPractice {
            return Resolution(title: topics.prefix(2).joined(separator: " · "), source: .content)
        }
        let terms = keywords.prefix(2).map { $0.prefix(1).uppercased() + $0.dropFirst() }
        if !terms.isEmpty { return Resolution(title: terms.joined(separator: " · "), source: .keywords) }
        return Resolution(title: DocumentStructurer.titleFromFileName(fileName), source: .fileName)
    }

    /// Beschreibender Teil eines Namens ohne Nummern, Daten, Versionen, Art-Wörter und Modulnamen.
    /// `nil`, wenn nichts Aussagekräftiges übrig bleibt.
    static func topicPart(of raw: String, moduleName: String?, isFileName: Bool = true) -> String? {
        var text = isFileName ? (raw as NSString).deletingPathExtension : raw
        text = text.replacingOccurrences(of: #"[_]+"#, with: " ", options: .regularExpression)
        // CamelCase / zusammengeklebte Nummern („VL03Batterie“) trennen.
        text = text.replacingOccurrences(of: #"(\d)(\p{Lu}\p{Ll})"#, with: "$1 $2", options: .regularExpression)

        if let moduleName, moduleName.count >= 3 {
            let escaped = NSRegularExpression.escapedPattern(for: moduleName)
                .replacingOccurrences(of: #"\\? "#, with: #"[\\s_\\-]+"#, options: .regularExpression)
            text = text.replacingOccurrences(of: "(?i)" + escaped, with: " ", options: .regularExpression)
        }
        let removals = [
            // Vorlesungs-/Kapitelnummern
            #"(?i)(?<![a-zäöü])(?:vl|vorlesung|lecture|lec|kapitel|kap|chapter|woche|week|einheit|session|termin|teil|part|folie|foliensatz)(?:[\s\-\.]*(?:nr\.?\s*)?0*\d{1,3}(?!\d)|(?![\p{L}]))"#,
            // Übungen / Lösungen / Klausuren
            #"(?i)(?<![a-zäöü])(?:übungsblatt|uebungsblatt|übungsaufgaben|übungen|uebungen|übung|uebung|ubung|aufgabenblatt|aufgaben|blatt|exercises?|sheet|tutorium|tutorial|hausübung|hausaufgaben?|praktikum|assignment|homework|worksheet|musterlösung|musterloesung|lösungsvorschlag|lösungen|loesungen|lösung|loesung|solutions?|lsg|altklausur|probeklausur|klausur|exam|prüfung|pruefung)(?:[\s\-\.]*(?:nr\.?|no\.?)?[\s\-\.]*0*\d{1,3}(?!\d)|(?![\p{L}]))"#,
            // Daten, Semester, Jahre
            #"(?<!\d)\d{1,2}[.\-]\d{1,2}[.\-](?:\d{4}|\d{2})(?!\d)"#,
            #"(?<!\d)(?:19|20)\d{2}[.\-]?\d{2}[.\-]?\d{2}(?!\d)"#,
            #"(?i)(?<![a-zäöü])(?:ws|ss|wise|sose|sommersemester|wintersemester)[\s\-]*\d{2,4}(?:\s*/\s*\d{2,4})?"#,
            #"(?<!\d)(?:19|20)\d{2}(?!\d)"#,
            // Versionen und Rauschen
            #"(?i)(?<![a-zäöü])(?:v\d+(?:\.\d+)?|version\s*\d*|final|neu|new|korr|korrigiert|update|updated|druck|druckversion|print|handout|handzettel|kopie|copy|komprimiert|compressed|annotiert|annotated|ohne animationen?|mit notizen|notes?)(?![a-zäöü])"#,
            #"(?i)(?<![a-zäöü])(?:folien|slides|skript|script|präsentation|praesentation|presentation|vorlesungsfolien|unterlagen|dokument|document|scan|datei|file|pdf)(?![a-zäöü])"#,
            // Kurs-Codes mit Ziffern („ET2“, „MB-104“)
            #"(?<![\p{L}\d])\p{Lu}{1,5}[\-]?\d{1,4}(?![\p{L}\d])"#,
            // Einzelne Buchstaben/Zahlen als Reste („a“, „03“)
            #"(?<![\p{L}\d\-])(?:\d{1,3}|[a-zA-Z])(?![\p{L}\d\-])"#,
        ]
        for pattern in removals {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text
            .replacingOccurrences(of: #"\(\s*\)|\[\s*\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"^[\s\-–—:.,;+&|/]+|[\s\-–—:.,;+&|/]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*([\-–—:])\s*[\-–—:]+\s*"#, with: " $1 ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let words = text.split(separator: " ").filter { $0.contains(where: \.isLetter) }
        guard text.filter(\.isLetter).count >= 4, words.contains(where: { $0.filter(\.isLetter).count >= 4 }) else { return nil }
        if let moduleName, ModuleOutline.normalize(text) == ModuleOutline.normalize(moduleName) { return nil }
        // Durchgehend klein geschrieben („batteriesysteme“) → erster Buchstabe groß.
        if text == text.lowercased() { text = text.prefix(1).uppercased() + text.dropFirst() }
        return text
    }

    /// Ist eine Zeile der Titelseite ein plausibler Titel (kein Name, keine Uni, kein Datum)?
    static func isPlausibleContentTitle(_ text: String) -> Bool {
        let words = text.split(separator: " ").count
        guard (1...14).contains(words), text.count <= 110 else { return false }
        if ICURegex.contains(#"(?i)(prof\.|dr\.|dipl\.|m\.\s?sc|b\.\s?sc|universität|universitaet|university|hochschule|fakultät|fachbereich|institut|lehrstuhl|technische hochschule|@|www\.|https?:|©|copyright|semester|sommersemester|wintersemester|stand:|name:|matrikel)"#, in: text) {
            return false
        }
        if DocumentStructurer.isOrganisational(text) { return false }
        let letters = text.filter(\.isLetter).count
        return letters >= 4 && Double(letters) / Double(max(1, text.count)) >= 0.55
    }

    /// Zeilen der Titelseite(n), nach Schriftgröße sortiert (größte zuerst).
    static func contentCandidates(from pages: [ExtractedPage]) -> [String] {
        var lines: [(text: String, size: Double, order: Int)] = []
        var order = 0
        for page in pages.prefix(2) {
            for line in page.lines.prefix(14) {
                let text = line.trimmed
                guard !text.isEmpty, !DocumentStructurer.isPageArtifact(text) else { continue }
                lines.append((text, line.isMarkedTitle ? line.fontSize + 100 : line.fontSize, order))
                order += 1
            }
            if lines.count >= 3 { break }
        }
        return lines.sorted { $0.size > $1.size || ($0.size == $1.size && $0.order < $1.order) }.map(\.text)
    }

    /// „WS 22/23“, „SoSe 2024“, „2023“ aus einem Klausur-Dateinamen.
    static func examTerm(in name: String) -> String? {
        if let match = ICURegex.firstMatch(#"(?i)(?<![a-zäöü])(ws|ss|wise|sose|wintersemester|sommersemester)[\s_\-]*(\d{2,4}(?:\s*/\s*\d{2,4})?)"#, in: name),
           let season = match[1], let year = match[2] {
            let lower = season.lowercased()
            let label = lower.hasPrefix("w") ? "WS" : "SS"
            return "\(label) \(year.replacingOccurrences(of: " ", with: ""))"
        }
        if let year = ICURegex.firstMatch(#"(?<!\d)((?:19|20)\d{2})(?!\d)"#, in: name)?[1] { return year }
        return nil
    }
}
