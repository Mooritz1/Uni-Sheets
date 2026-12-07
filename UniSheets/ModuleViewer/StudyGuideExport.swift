import Foundation

/// Exportiert den Lernzettel eines Moduls als Markdown (zum Ausdrucken, Teilen, in Notizen-Apps).
enum StudyGuideExport {
    static func markdown(_ guide: StudyGuide) -> String {
        var out: [String] = []
        out.append("# \(guide.moduleName) – Lernzettel")
        out.append("")
        if !guide.overview.isEmpty { out.append(guide.overview); out.append("") }

        if !guide.focus.isEmpty {
            out.append("## Klausur-Schwerpunkte")
            for topic in guide.focus { out.append("- **\(topic.term)** – \(focusDescription(topic))") }
            out.append("")
        }
        if !guide.hints.isEmpty {
            out.append("## Hinweise aus den Unterlagen")
            for hint in guide.hints { out.append("- \(hint.point.text) _(\(hint.document.title), S. \(hint.point.pageIndex + 1))_") }
            out.append("")
        }

        for chapter in guide.chapters {
            let heading = chapter.number.map { "VL \($0): \(chapter.title)" } ?? chapter.title
            out.append("## \(heading)")
            out.append("")
            for document in chapter.documents {
                if chapter.documents.count > 1 || chapter.kind != nil { out.append("### \(document.ref.title)"); out.append("") }
                if !document.overview.isEmpty { out.append(document.overview); out.append("") }
                if !document.digests.isEmpty {
                    for digest in document.digests {
                        out.append("- **\(digest.title)** (S. \(digest.pageIndex + 1)): \(digest.aiSummary ?? digest.summary)")
                    }
                    out.append("")
                }
                if !document.importantPoints.isEmpty {
                    out.append("**Wichtige Punkte**")
                    out.append("")
                    for point in document.importantPoints { out.append("- \(point.text) (S. \(point.pageIndex + 1))") }
                    out.append("")
                }
            }
        }

        if !guide.formulas.isEmpty {
            out.append("## Formelsammlung")
            out.append("")
            var lastChapter = ""
            for item in guide.formulas {
                if item.chapterTitle != lastChapter {
                    out.append("### \(item.chapterTitle)")
                    lastChapter = item.chapterTitle
                }
                let label = item.formula.label.map { "**\($0):** " } ?? ""
                out.append("- \(label)`\(item.formula.expression)` (S. \(item.formula.pageIndex + 1))")
                for symbol in item.formula.symbols { out.append("  - \(symbol)") }
            }
            out.append("")
        }

        if !guide.glossary.isEmpty {
            out.append("## Begriffe")
            out.append("")
            for item in guide.glossary {
                out.append("- **\(item.definition.term)**: \(item.definition.explanation)")
            }
            out.append("")
        }

        if !guide.practice.isEmpty {
            out.append("## Übungen & Altklausuren")
            out.append("")
            for sheet in guide.practice {
                out.append("### \(sheet.document.title)")
                if let related = sheet.relatedChapter { out.append("_Passt zu: \(related)_") }
                for task in sheet.tasks {
                    let parts = task.parts.isEmpty ? "" : " (\(task.parts.map { "\($0))" }.joined(separator: " ")))"
                    let title = task.title.isEmpty ? "" : ": \(task.title)"
                    out.append("- Aufgabe \(task.number)\(title)\(parts)")
                }
                out.append("")
            }
        }
        return out.joined(separator: "\n")
    }

    /// Kompakte Sammlung: Inhaltsverzeichnis (Kapitel → Themen mit Seite) plus Formelsammlung.
    static func collectionMarkdown(_ guide: StudyGuide) -> String {
        var out: [String] = ["# \(guide.moduleName) – Formeln & Inhalte", ""]
        out.append("## Inhalt")
        out.append("")
        for chapter in guide.contents {
            out.append("### \(chapter.title)")
            for entry in chapter.entries {
                out.append("- **\(entry.title)**")
                for topic in entry.topics {
                    out.append("  - \(topic.title) (S. \(topic.pageIndex + 1))")
                }
            }
            out.append("")
        }
        out.append("## Formelsammlung")
        out.append("")
        if guide.formulas.isEmpty { out.append("_Noch keine Formeln erkannt._") }
        var lastChapter: String?
        for item in guide.formulas {
            if item.chapterTitle != lastChapter {
                out.append("")
                out.append("### \(item.chapterTitle.isEmpty ? "Weitere" : item.chapterTitle)")
                lastChapter = item.chapterTitle
            }
            let label = item.formula.label.map { "**\($0):** " } ?? ""
            out.append("- \(label)`\(item.formula.expression)` (S. \(item.formula.pageIndex + 1))")
            for symbol in item.formula.symbols { out.append("  - \(symbol)") }
        }
        out.append("")
        return out.joined(separator: "\n")
    }

    static func focusDescription(_ topic: StudyGuide.FocusTopic) -> String {
        var parts: [String] = []
        if topic.lectureCount > 0 { parts.append(topic.lectureCount == 1 ? "1 Vorlesung" : "\(topic.lectureCount) Vorlesungen") }
        if topic.practiceCount > 0 { parts.append(topic.practiceCount == 1 ? "1 Übung" : "\(topic.practiceCount) Übungen") }
        if topic.examCount > 0 { parts.append(topic.examCount == 1 ? "1 Altklausur" : "\(topic.examCount) Altklausuren") }
        var text = "kommt vor in " + NotesBuilder.list(parts)
        if topic.hinted { text += ", als klausurrelevant markiert" }
        return text
    }
}
