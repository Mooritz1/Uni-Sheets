# PROGRESS – Uni-Sheets

> Externes Gedächtnis für alle Arbeits-Threads. **Zuerst lesen**, nach jedem abgeschlossenen
> Schritt kompakt ergänzen. Ziel: Folge-Threads arbeiten weiter, ohne die Codebasis neu einzulesen.

## Gesamtplan (4 Phasen)

| Phase | Inhalt | Status |
|---|---|---|
| 1 | Projekt-Setup, GitHub, Datenmodelle, Persistenz, Ordner-Sync (Bookmarks, Auto-Scan, FSEvents), Timer-Engine, Navigations-Grundgerüst | ✅ fertig, auf dem Mac gebaut (Xcode 27.2, macOS 27.2), 16/16 Tests grün |
| 2 | Offline-Analyse-Engine (PDFKit-Hierarchie, Vision-OCR, NaturalLanguage + TF-IDF/TextRank, Clustering), `LocalAISummarizer`-Hook, Klausurtermin-Extraktion + EventKit | ✅ fertig, auf dem Mac getestet (43 Tests, 9 Suites) |
| 3 | Design-Abstimmung & S/W-Liquid-Glass-UI (Start-Canvas, Bubbles, Animationen, Glow, Semester-Raster) | ⏳ bereit, Design-Entscheidungen siehe unten |
| 4 | Modul-Viewer (Themen-Seitenleiste, PDF-Sprung, Split-Screen Stichpunkt-Karte), Klausur-Header, Timer-Pill-Feinschliff, Installation | ⏳ offen |

## Design-Entscheidungen (Moritz, 2026-12-05) – verbindlich für Phase 3

1. **Bubble-Form:** Glas-**Pillen mit Text**, Breite passt sich der Titellänge an (keine Kreise).
2. **Verbindungen:** Linien mit **leichter Schwingung**, die sich mit den Bubble-Bewegungen mitbewegen
   (z. B. Feder-/Kurvenlinien statt starrer Geraden) → Gesamteindruck „leicht lebendig“.
3. **Öffnen:** **Zoom in die Bubble hinein**, danach öffnet sich die Zielansicht (kein bloßes Überblenden).
4. **Glow:** vorerst **dezenter Schatten-Halo**, gilt für **Titel und Bubbles**.
5. **Start-Canvas:** nur **ausgewählte Ordner** als Unter-Bubbles, **keine Dateien**. Lose Dateien bekommen
   eine **eigene Bubble** (Interpretation: eine Sammel-Bubble „Dateien“; bei Bedarf mit Moritz bestätigen).
6. **Physik:** Bubbles per **Klicken + Halten ziehbar**, fallen danach **langsam an ihre Position zurück**
   (Feder), können **sanft miteinander kollidieren**; Bewegungen leicht, weich, gedämpft.
7. **Timer-Signal visuell:** das **ganze Fenster hellt kurz auf**, nicht penetrant (zusätzlich zur Pill).

## Architektur-Entscheidungen

- **Keine App-Sandbox** (lokale Installation, Ad-hoc-Signatur `-`): Nur so landen Nutzerdaten wirklich unter
  `~/Library/Application Support/UniSheets/` (Sandbox → Container-Pfad). Bookmarks werden trotzdem erzeugt;
  `BookmarkRegistry` nutzt `.withSecurityScope` automatisch, falls die App doch sandboxed läuft.
- **Persistenz = JSON-Dateien** (kein SwiftData/CoreData): transparent, diff-bar, Swift-6-freundlich.
  `JSONFileStore` (actor, atomare Writes, beschädigte Dateien → `*.corrupt-<ts>.json`). Saves werden in
  `AppModel` 600 ms gebündelt; `flush()` beim Beenden.
- **Einstellungen nicht in UserDefaults**, sondern `settings.json` (alle Nutzerdaten an einem Ort).
- **Ein Bookmark pro Verknüpfungs-Wurzel** + `FinderLink.relativePath` für alle auto-gescannten Unterordner.
- **Graph als Wertetyp** (`BubbleGraph`, Dictionary `UUID → BubbleNode` + geordnete `childIDs`).
  Strukturänderungen nur über `insert/move/remove`; `update` darf parent/children nicht ändern.
- **Auto-Scan-Regeln** (`GraphSynchronizer`): Wiedererkennung über (bookmarkID, relativePath) → IDs stabil;
  manuelle/umbenannte Bubbles werden nie überschrieben; verschwundene Auto-Bubbles → `isMissing` (nicht löschen);
  **Module werden nicht in Bubbles aufgelöst** (Inhalt gehört dem Modul-Viewer).
- **Klassifizierung** (`FolderClassifier`): Semester per Regex („1. Semester“, „Semester 3“, „WS 23/24“);
  Modul = Ordner direkt im Semester oder ≥3 Dokumente ohne Semester-Unterordner;
  Modulmodus `structured`, wenn ≥50 % (mind. 2) der Einträge eine Vorlesungsnummer tragen
  (`VL1`, `Vorlesung 2`, `Lecture_03`, `Kapitel 4`, `07 - …`, `L08`).
- **Live-Sync**: `FileWatcher` (FSEvents, FileEvents-Flag, 1,5 s Latenz) pro Bookmark-Wurzel mit `autoSyncEnabled`;
  Änderungen → betroffene Module in `AppModel.pendingAnalysis` + gebündelter Re-Scan (2 s Debounce).
- **Timer** rechnet über Ziel-Zeitpunkt (`endDate`) → kein Drift; Uhr + Sound injizierbar (Tests).
  Visuelles Signal = `LearningTimer.lastSignal` (UI pulsiert), akustisch = `NSSound(named:)`.
- **Liquid Glass**: `glassSurface(_:)` nutzt `glassEffect` ab macOS 26 (`#if compiler(>=6.2)`), sonst
  `.ultraThinMaterial` + Hairline. Alle Tokens in `DesignSystem/Theme.swift`.
- **KI optional**: `LocalAIAvailability.isFoundationModelsAvailable` (macOS 26, `SystemLanguageModel.default`).

## Dateien (Phase 1)

```
project.yml                     xcodegen: App + Unit-Tests, Swift 6 strict, macOS 15, keine Sandbox
.gitignore                      streng: *.sqlite*, *.store*, UserData/, PDFs/Office/Bilder, build/, DerivedData/, *.xcodeproj
scripts/install_local.sh        xcodegen → xcodebuild → /Applications/Uni-Sheets.app  (--debug, --test, --no-open)
UniSheets/
  App/UniSheetsApp.swift        @main, Fenster, Menübefehle (⌘[ zurück, ⌥⌘T Timer), Settings-Scene, Flush beim Beenden
  App/AppModel.swift            @MainActor @Observable: Graph, Bookmarks, Settings, Navigation, Bubble-CRUD,
                                Verknüpfen/Entknüpfen, synchronize(nodeID:), Watcher, pendingAnalysis, gebündeltes Speichern
  Models/BubbleNode.swift       BubbleKind (root/timer/documents/settings/folder/semester/module/file), FinderLink, CanvasPoint
  Models/BubbleGraph.swift      Graph-Operationen, natürliche Sortierung, path(to:) für Breadcrumbs, repair()
  Models/ModuleIndex.swift      DocumentFileType, ModuleMode, FileFingerprint, KeyPoint, Topic, IndexedDocument,
                                LectureGroup, ExamDate, ModuleIndex  ← Phase 2 füllt diese Strukturen
  Models/AppSettings.swift      Appearance, Accent, Contrast, Glow, StartScreen, TimerSettings, tolerantes Decoding
  Persistence/                  AppSupportPaths, JSONFileStore (actor), ModuleIndexStore (Indexes/<moduleID>.json)
  Sync/                         BookmarkRegistry (+SecurityScopedAccess), FolderScanner + FolderClassifier,
                                GraphSynchronizer, FileWatcher (FSEvents → AsyncStream)
  Analysis/AnalysisContracts.swift  Protokolle DocumentAnalyzing, LocalAISummarizer; LocalAIAvailability
  Timer/LearningTimer.swift     Fokus/Pause/lange Pause, start/pause/resume/skip/reset, Signale
  DesignSystem/                 Theme (Tokens), GlassSurface (Liquid Glass + Fallback), AmbientGlow
  Views/RootView.swift          Hintergrund, Breadcrumbs, Routing nach BubbleKind, Alerts, Bubble-Dialoge
  Views/Components/             BreadcrumbBar, BubbleView, BubbleContextMenu + Dialoge, FinderPicker, TimerPill
  Views/Canvas/                 StartCanvasView (vorläufiges Layout), TimerOptionsView
  Views/Semester/BubbleGridView 5er-Raster alphabetisch, Settings-Bubble unten links, Leerzustand mit „Ordner verknüpfen“
  Views/Module/                 ModuleView (Phase-1: Dateiliste + PDFView/QuickLook), PDFKitView, DocumentPreviewView
  Views/Settings/SettingsView   Alle Einstellungen inkl. Startbildschirm, Live-Sync, KI-Hook-Schalter
UniSheetsTests/                 Swift Testing: Graph, Klassifizierung, Scan+Merge (Referenzstruktur), Timer, Settings
```

## Offene Punkte / Übergaben

- [x] **Phase 1 – Build-Verifikation**: `./scripts/install_local.sh --test` grün (Xcode 27.2). Auf Moritz' Mac zeigt
      `xcode-select` auf die CommandLineTools → Skript setzt `DEVELOPER_DIR` automatisch auf Xcode.app.
      `UniSheets.entitlements` wird von xcodegen generiert und ist in `.gitignore`.
- [x] **Phase 2**: Analyse-Engine, duale Sortierung, inkrementelle Analyse, Klausurtermin + EventKit (siehe Abschnitt Phase 2).
- [ ] **Phase 3**: Design-Entscheidungen oben umsetzen: `BubbleView` → Pille, `StartCanvasView` mit Feder-Physik
      (Drag, Rückfederung, Kollision, schwingende Verbindungen), Zoom-Übergang in `RootView`, Halo in `AmbientGlow`,
      Fenster-Aufhellung bei `LearningTimer.lastSignal`. Ausgewählte Ordner für den Canvas über `BubbleNode` markieren.
- [ ] **Phase 4**: `ModuleView` auf `ModuleIndex` umstellen (Seitenleiste Vorlesungen/Themen, Sprung via `PDFKitView.pageIndex`,
      Split-Screen-Stichpunkt-Karte, Klausur-Header mit Countdown). API dafür: siehe „Phase 2 – Schnittstellen für die UI“.
      Der alte Hinweis „Analyse ausstehend“ in `ModuleView` (liest `pendingAnalysis`) durch `model.analysis.phases[id]` ersetzen.
- [x] App-Icon: offenes Buch als schwarze Outline auf Weiß, minimaler Glow (Quelle `Design/AppIcon.svg`, PNGs 16–1024 px im AppIcon.appiconset).

## Phase 2 – Analyse-Engine (fertig)

```
UniSheets/Analysis/
  AnalysisContracts.swift        DocumentAnalyzing, LocalAISummarizer, LocalAISummarizerFactory, FoundationModelsSummarizer (macOS 26)
  Extraction/                    TextLine/ExtractedPage/ExtractedDocument; PDFTextExtractor (PDFKit, Schriftgröße+Fett je Zeile,
                                 OCR-Fallback < 25 Zeichen/Seite), ImageTextExtractor + OCRRecognizer (Vision, Zeilen-Rekonstruktion
                                 für Tabellen), DOCX (NSAttributedString officeOpenXML), PPTX (/usr/bin/unzip + XMLParser, Titelplatzhalter)
  Language/                      TextProcessor (NLTagger: Lemma, Wortart; NLTokenizer), StopWords (de/en + Vorlesungs-Rauschen),
                                 Ranking (TF-IDF, Kosinus, PageRank, Keyword-/Satz-TextRank), ICURegex (NSRegularExpression-Hülle)
  Structure/                     DocumentStructurer (Körpergröße, Überschriften-Ebenen, Folien-Modus, Fortsetzungsfolien, Kopf-/Fußzeilen,
                                 Orga-Überschriften ignoriert), KeyPointClassifier (Definition/Formel/Merksatz), ModuleGrouper (duale Sortierung)
  Exam/ExamDateExtractor.swift   Datum/Uhrzeit/Dauer/Raum, Scoring (Schlüsselwort, Modulname in Zeile, Fristen-Malus, Zukunft)
  Engine/DocumentAnalyzer        Pipeline → IndexedDocument (Themenbaum, Stichpunkte mit Seite, Keywords)
  Engine/ModuleAnalysisEngine    inkrementell per FileFingerprint, Modus-Erkennung, Gruppen, Auto-Klausurtermin (Konfidenz ≥ 0,6)
  Engine/AnalysisCoordinator     @MainActor @Observable, Warteschlange (offenes Modul zuerst), Cache, Speichern, Klausur-API, KI-Hook
UniSheets/Calendar/ExamCalendarExporter.swift   EventKit (Vollzugriff, Update per Identifier), ExamEventDraft (testbar)
```

**Entscheidungen**
- Regex-Literale nur ohne Lookbehind; sonst `ICURegex` (Swift Regex kann kein Lookbehind).
- Folien (Mehrheit Querformat): pro Folie max. ein Titel; Trennfolien → Ebene 0; gleiche Titel/„(Forts.)“ → ein Thema;
  Titelfolie = Dokumenttitel, kein Thema. Fließtext: Größen-Cluster bzw. Nummerierung („2.3“) → Ebene 0–2.
- Ohne Überschriften: Seitenabschnitte (≤ 10), benannt nach Top-Begriffen.
- Stichpunkte: Satz-TextRank (65 %) + Schlüsselbegriff-Abdeckung (35 %) + Definitions-Bonus; bis 2 Definitionen garantiert;
  ab 6 Einheiten zusätzlich `.summary`-Stichpunkt (Top-2-Sätze). Ausgabe in Lesereihenfolge, Score 0…1.
- Unstrukturiert: Unterordner = Gruppen, lose Dateien geclustert (Average-Linkage, Schwelle 0,12), Einzeldateien gesammelt.
- Gruppen-/Dokument-IDs bleiben bei Neuanalyse stabil. Fehlerhafte Dateien erscheinen ohne Themen (kein Endlos-Retry).
- Klausurtermin wird automatisch nur gesetzt, wenn noch keiner existiert; manuelle Termine werden nie überschrieben.
- KI nur auf Abruf (`aiExplanation(for:in:)`), nur wenn `settings.useLocalAIIfAvailable` und Modell verfügbar; Ergebnis in `Topic.aiExplanation`.
- `Topic` hat neu `endPageIndex`, `aiExplanation` (optional, alte Indizes bleiben lesbar).

**Phase 2 – Schnittstellen für die UI (`model.analysis`)**
- `phases[moduleID]`: `.queued` / `.running(completed,total,currentFile)` / `.failed(msg)` / nil = fertig
- `index(for:)`, `loadIndex(for:)` → `ModuleIndex` (documents, groups, examDate, mode)
- `setMode(_:for:)` (nil = automatisch), `reanalyzeCompletely(_:)`
- `examCandidates(fromFileAt:for:)` → `[ExamDateCandidate]` (Datei per Drop/Panel), `setExamDate(_:for:removeCalendarEvent:)`,
  `exportExamToCalendar(for:)`; `ModuleIndex.topic(withID:)`, `aiExplanation(for:in:)`

## Log

- **2026-12-05 – Phase 1**: Grundgerüst, Datenmodelle, Persistenz, Ordner-Sync, Timer, Views (vorläufig), Tests angelegt.
- **2026-12-05 – Design-Antworten** für Phase 3 eingetragen.
- **2026-12-05 – Phase 1 verifiziert**: Build + 16 Tests auf dem Mac grün, ohne Warnungen; App in /Applications installiert.
- **2026-12-05 – Phase 2**: Analyse-Engine, Sortierung, Klausurtermin + Kalender; auf dem Mac 43 Tests (1 PPTX-Fix nachgezogen).
