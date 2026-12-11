import Foundation

/// Stoppwörter (Deutsch + Englisch), klein geschrieben. Werden bei Schlüsselbegriffen und
/// Satzvektoren ignoriert. Enthält zusätzlich typisches Vorlesungs-„Rauschen“
/// (Folie, Seite, Abbildung, …), das sonst als wichtiger Begriff erscheinen würde.
enum StopWords {
    static func contains(_ word: String) -> Bool { all.contains(word.lowercased()) }

    static let all: Set<String> = german.union(english).union(lectureNoise)

    static let german: Set<String> = [
        "aber", "alle", "allem", "allen", "aller", "alles", "als", "also", "am", "an", "ander", "andere", "anderem",
        "anderen", "anderer", "anderes", "auch", "auf", "aus", "bei", "beim", "bereits", "bin", "bis", "bist", "bzw",
        "da", "dabei", "dadurch", "dafür", "dagegen", "daher", "damit", "dann", "dar", "daran", "darauf", "daraus",
        "darf", "darin", "darum", "das", "dass", "daß", "davon", "dazu", "dem", "den", "denen", "denn", "der", "deren",
        "des", "dessen", "deshalb", "die", "dies", "diese", "diesem", "diesen", "dieser", "dieses", "doch", "dort",
        "du", "durch", "eben", "ebenfalls", "ein", "eine", "einem", "einen", "einer", "eines", "einige", "einigen",
        "einmal", "er", "es", "etwa", "etwas", "euch", "euer", "für", "gab", "ganz", "gar", "gegen", "geht",
        "gemäß", "gibt", "habe", "haben", "hat", "hatte", "hätte", "hier", "hin", "hinter", "ich", "ihm", "ihn",
        "ihnen", "ihr", "ihre", "ihrem", "ihren", "ihrer", "im", "immer", "in", "indem", "ins", "ist", "ja", "je",
        "jede", "jedem", "jeden", "jeder", "jedes", "jedoch", "jetzt", "kann", "kein", "keine", "keinem", "keinen",
        "keiner", "können", "könnte", "lässt", "man", "manche", "mehr", "mein", "meist", "mit", "muss", "müssen",
        "nach", "nicht", "nichts", "noch", "nun", "nur", "ob", "oder", "ohne", "oft", "per", "sehr", "sein",
        "seine", "seinem", "seinen", "seiner", "seit", "selbst", "sich", "sie", "sind", "so", "sodass", "solche",
        "soll", "sollen", "sollte", "sondern", "sowie", "sowohl", "statt", "über", "um", "und", "uns", "unser",
        "unter", "usw", "viel", "viele", "vom", "von", "vor", "während", "war", "waren", "was", "weil", "weiter",
        "welche", "welchem", "welchen", "welcher", "welches", "wenn", "wer", "werden", "wie", "wieder", "will",
        "wir", "wird", "wo", "wobei", "wurde", "wurden", "z", "zb", "zu", "zum", "zur", "zwar", "zwischen",
        "ca", "dh", "ggf", "inkl", "evtl", "bsp", "vgl", "s", "u", "a", "o", "sog", "bzgl",
    ]

    static let english: Set<String> = [
        "a", "about", "above", "after", "again", "all", "also", "am", "an", "and", "any", "are", "as", "at", "be",
        "because", "been", "before", "being", "below", "between", "both", "but", "by", "can", "could", "did", "do",
        "does", "doing", "down", "during", "each", "e.g", "eg", "etc", "few", "for", "from", "further", "had", "has",
        "have", "having", "he", "her", "here", "hers", "him", "his", "how", "i", "ie", "if", "in", "into", "is",
        "it", "its", "itself", "just", "may", "more", "most", "must", "my", "no", "nor", "not", "now", "of", "off",
        "on", "once", "only", "or", "other", "our", "out", "over", "own", "same", "she", "should", "so", "some",
        "such", "than", "that", "the", "their", "them", "then", "there", "these", "they", "this", "those", "through",
        "to", "too", "under", "until", "up", "use", "used", "using", "very", "via", "was", "we", "were", "what",
        "when", "where", "which", "while", "who", "whom", "why", "will", "with", "would", "you", "your",
    ]

    static let lectureNoise: Set<String> = [
        "folie", "folien", "seite", "seiten", "abbildung", "abb", "bild", "tabelle", "tab", "kapitel", "vorlesung",
        "vl", "übung", "beispiel", "beispiele", "hinweis", "hinweise", "quelle", "quellen", "literatur", "prof",
        "dr", "uni", "universität", "hochschule", "slide", "slides", "page", "figure", "fig", "table", "lecture",
        "example", "source", "chapter", "sose", "wise", "ws", "ss", "semester", "teil", "fortsetzung", "forts",
        "inhalt", "inhalte", "gliederung", "agenda", "überblick", "übersicht", "zusammenfassung", "outline",
        "hinweis", "hinweise", "quellen", "fortsetzung", "sources", "summary", "overview", "contents", "ergebnis", "beispielsweise",
    ]
}
