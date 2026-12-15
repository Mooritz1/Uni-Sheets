# PROGRESS – Uni-Sheets

> Externes Gedächtnis für alle Arbeits-Threads. **Zuerst lesen**, nach jedem abgeschlossenen
> Schritt kompakt ergänzen. Ziel: Folge-Threads arbeiten weiter, ohne die Codebasis neu einzulesen.

## Verbindliche Arbeitsregeln (Moritz, 2026-12-07)

> Vollständige Anweisungen für alle KIs: [AGENTS.md](AGENTS.md). **Alle Arbeiten und Features simultan auf macOS und Windows, keine Ausnahmen**, jeden Schritt hier im Log protokollieren.

1. **Windows-Parität:** Jede neue oder geänderte Funktion wird **auch in der Windows-App** (`windows/`, Electron) umgesetzt – gleicher Funktionsumfang wie macOS. Ein Feature-PR ist erst fertig, wenn beide Apps es haben (Ausnahme nur bei reinen Apple-APIs, dann Ersatz wie bei Kalender → `.ics`).
2. **README aktuell halten:** Bei jeder neuen Funktion die Funktionsliste in `README.md` ergänzen (Ziel, Erklärung, Funktionen, Download).
3. **Alles in `main`:** macOS und Windows leben im selben Repo und immer auf `main`, kein langlebiger Windows-Branch (außer Moritz sagt anderes). PRs mergt Claude selbst.
4. **Releases:** Ein veröffentlichtes GitHub-Release baut automatisch macOS-`.dmg`/`.zip` und Windows-Installer/Portable (unsigniert) samt Release Notes (`.github/workflows/release.yml`, `.github/release.yml`).
5. **Fehlerberichte:** Beide Apps erstellen bei Fehlern nur **nach Rückfrage** einen **anonymen** Bericht (ohne Pfade/Dateinamen/Mails), als vorbefülltes GitHub-Issue oder lokale Datei. Kein Server, nichts automatisch.

## Übergaben zwischen Mac und Windows

- [ ] **An Moritz (macOS), 2026-12-11:** Modul-Seitenleiste anpassbar (Thread „Modulansicht manuell anpassbar“) ist in Swift **ohne lokalen Compiler** geschrieben (nur die CI baut). Neu: `UniSheets/ModuleViewer/ModuleLayout.swift`, `Views/Module/LayoutActions.swift`, Änderungen in `ModuleSidebar.swift`, `ModuleView.swift`, `ModuleOutline.swift`, `Annotations.swift`, `AnnotationLogic.swift`, `AnnotationsController.swift`, `StudyGuideView.swift`, `FlashSheets.swift`; Tests `ModuleLayoutTests`. Bitte `./scripts/install_local.sh --test` und in der App prüfen: Datei in der Seitenleiste auf einen anderen Abschnitt ziehen / vor oder hinter eine Datei, Abschnitt ziehen (oberes/unteres Drittel = davor/danach, Mitte = hinein), Rechtsklick auf Abschnitt und Datei (umbenennen, „Verschieben nach …“, entfernen), Optionen-Menü (Neuer Abschnitt, Entfernte einblenden, Reihenfolge/Anordnung zurücksetzen), ⌘Z, Lernzettel zeigt entfernte Dateien nicht mehr, Lernzettel › „Formelsammlung im Modulordner ablegen“. Mögliche Stolpersteine: `.draggable`/`.dropDestination` (macOS 15) in `ModuleSidebar` (`ReorderDropModifier`), `onGeometryChange`.
- [ ] **An Moritz (macOS), 2026-12-11:** „Struktur von null“, „Organisieren“ und Semester-Trennung sind in Swift **ohne lokalen Compiler** geschrieben (CI baut). Neu: `Sync/StructurePlan.swift`, `App/AppModel+Structure.swift`, `Views/Components/OrganizeSheet.swift`, Änderungen in `BubbleEditing.swift` (Rechtsklick: „Neuen Ordner auf der Festplatte anlegen…“, „Dateien in diesen Ordner einspielen…“, „Organisieren / Struktur anlegen…“), `ModuleViewer/ModuleLayout.swift` (`splitBySemester`, `splitSemesters`), `LayoutActions.swift` (Menüpunkt „Nicht nach Semester trennen“); Tests `StructurePlanTests`, `ModuleLayoutTests.semesterSplit`. Bitte von Hand prüfen: Rechtsklick auf die Haupt-Bubble › „Organisieren…“ › Beispiel einfügen › „Struktur anlegen“ (legt echte Ordner im Uni-Ordner an, Reihenfolge wie im Entwurf), „+ Ordner“, „Dateien …“ (kopiert, überschreibt nie), Art/Canvas/sichtbar-Schalter; Modul mit Dateien aus mehreren Semester-Ordnern (z. B. Fahrzeugelektrik und Elektronik) zeigt Abschnitte „3. Semester · …“.
- [ ] **An Moritz (macOS), 2026-12-12:** Neu in Swift **ohne lokalen Compiler** (CI baut): `Analysis/Extraction/OCRRecognizer.swift` (OCR-Zeitlimit 90 s), `Analysis/Engine/AnalysisCoordinator.swift` (Speicher-Anzeige: `memoryFootprint`), `Flashcards/AnkiPackage.swift` + `FlashSheets.swift` (.apkg-Import über `/usr/bin/unzip` und SQLite3), `Sync/GraphSynchronizer.swift` + `AppModel.swift` + `SettingsView.swift` (Dateiendungen ausblenden); Tests `AnkiPackageTests`, `FileExtensionTitleTests`. Bitte prüfen: Lernkarten › Importieren › „Anki-Paket (.apkg) wählen …“ mit einem echten Paket (Export mit „Support older Anki versions“); Einstellungen › Bubbles › „Dateiendungen ausblenden“ schaltet Titel von „Skript.pdf“ zu „Skript“ und zurück; während der Analyse: zeigt die Pille oben rechts Fortschritt und Speicher (ab 4 GB orange)?
- [ ] **An Timo (Windows), 2026-12-15:** Lokale KI (Ollama/LM Studio) ist unter macOS im echten Electron mit Ollama + `qwen3.5:4b` geprüft (`windows/e2e/localai.cjs`, `tests/localai-e2e.test.ts` mit `UNISHEETS_AI_E2E=1`), aber **nicht unter echtem Windows**. Bitte prüfen: Ollama für Windows installieren (`winget install Ollama.Ollama`), Einstellungen › Lokale KI › Ollama, Schritt 1 wird von selbst grün, Modell herunterladen (Fortschritt, Abbrechen), „Test starten“, Hintergrund-Auswertung (Pille „✦ KI wertet aus“), Stichpunkt-Karte mit KI/Original-Umschalter und „In eigenen Worten erklären“, Lernkarten › Karten erzeugen › „Lokale KI ✦“, Modelle verwalten (Freigeben, Löschen mit Rückfrage). Stolperstein: Seitenbilder in `renderForAI` brauchen `useSystemFonts: false`, sonst kommen leere weiße Bilder (unter macOS so behoben; bitte unter Windows auf Textinhalt der Bilder achten).
- [ ] **An Timo (Windows), 2026-12-15 (2):** Neu und nur unter macOS (Electron) geprüft: Tab „Lokale KI“ › **Feinabstimmung** (Schnell/Ausgewogen/Gründlich/Eigene), **Bestes Modell finden** (Vergleich mit Probe-Unterlage, Seitenbild per `@napi-rs/canvas` in `main/benchmark-slide.ts`), Einschätzung je Modell in „Modelle verwalten“, Hinweise „Ollama-Einstellungen“, **Abbildungen in PDFs** (`pageGraphics` in `main/extraction.ts` aus der pdf.js-Operatorliste). Probelauf: `npm run build && node e2e/localai-models.cjs` (mit `BENCH=1` auch der Vergleich). Bitte unter echtem Windows prüfen, ob das Probe-Seitenbild Schrift zeigt (Schriftart Arial/Segoe UI) und der Vergleich durchläuft.
- [ ] **An Timo (Windows), 2026-12-11:** Tray-Verhalten ist nur im Code/unter xvfb geprüft: Schließen des Fensters blendet die App in den Infobereich aus, solange ein Lernkarten-Stapel „Täglich erinnern“ an hat (`main.ts`, `ensureTray`); bitte unter echtem Windows prüfen (Icon, Klick öffnet, „Beenden“ beendet, Erinnerung kommt). Icon ist `build/icon.png` (jetzt in `files` der Paketierung).
- [ ] **An Moritz (macOS), 2026-12-11:** Viewer-Werkzeuge (Phase 6) bauen und testen grün, aber die Bedienung ist nur per Test, nicht von Hand geprüft. Bitte in der App ausprobieren: Textmarker, Stift, Kommentar, Lesezeichen, Mitschrift per Drag & Drop, ←/→, Zoom, Rechtsklick-Menüs in Seitenleiste und PDF, Cursor in Suchfeld/Notizen. Siehe Log 2026-12-11.
> Kommunikationskanal zwischen Moritz' KI (macOS) und Timos KI (Windows), siehe AGENTS.md §8. Offene Punkte für die jeweils andere Seite hier eintragen, Erledigtes abhaken (mit Datum).

- [ ] **An Moritz (macOS), 2026-12-11:** Lernkarten-Überarbeitung (`UniSheets/Flashcards/`, `UniSheets/Views/Flashcards/`, Tests `UniSheetsTests/FlashcardsTests.swift`) ist in Swift **ohne lokalen Compiler** entstanden (nur die CI baut). Bitte `./scripts/install_local.sh --test` laufen lassen und in der App prüfen: Rechtsklick auf freie Fläche › „Lernkarten“ (Haken) erzeugt die Bubble unten links neben den Einstellungen; Stapel/Gruppe anlegen, Karte (einfach/beidseitig/Lückentext) anlegen, Lernen (Leertaste, 1–4, ⌘Z, E/F/−/!), Karten-Browser, Anki-Import (.txt/CSV), „Aus Unterlagen …“, kleines ✦ oben rechts (KI-Prompt kopieren, Antwort importieren), Erinnerung (Stapel › Optionen › „Täglich erinnern“, Mitteilungs-Erlaubnis), Modul › Lernzettel › Lernkarten › „In Lernkarten übernehmen“. Windows ist im echten Electron per E2E (`windows/e2e/cards.cjs`) geprüft.
- [ ] **An den Viewer-Thread (Lesezeichen), 2026-12-11:** Der Lesezeichen-Tab in „Lernkarten“ liest `marks.json` im Datenordner (beide Plattformen, nur lesend): `{ "version": 1, "items": [ { "id": "…", "moduleID": "<Modul-Bubble-ID, kleingeschrieben>", "documentPath": "relativer/Pfad.pdf", "pageIndex": 0, "title": "…", "note": "…optional", "createdAt": <Epoch-ms> } ] }`. Wer Lesezeichen im Viewer baut, schreibt genau dieses Format (Windows: `AppService.getBookmarks` liest es, macOS: `FlashMarksFile` in `Views/Flashcards/FlashExtras.swift`). Abweichungen bitte hier eintragen und beide Leser anpassen.
- [ ] **An Moritz (macOS), 2026-12-08:** Zoom auf dem Start-Canvas und „Uni-Ordner trennen“ / „App komplett zurücksetzen“ sind in Swift **ohne Compiler** geschrieben (Windows-PC). Bitte `./scripts/install_local.sh --test` laufen lassen, Kompilierfehler beheben und in der App prüfen: Mausrad zoomt zur Maus, Trackpad-Wischen verschiebt, Pinch zoomt, ⌘+/⌘−/⌘0, Leiste unten rechts, Ziehen auf freier Fläche verschiebt, Zoomstufe bleibt nach Neustart; Rechtsklick Haupt-Bubble › „Uni-Ordner trennen …“, danach denselben Ordner neu verknüpfen (Analysen und Lernstand müssen wieder da sein); Einstellungen › Zurücksetzen › „App komplett zurücksetzen“ (**nur mit Kopie des Datenordners testen**, löscht alles in `~/Library/Application Support/UniSheets`). Details im Log-Eintrag vom 2026-12-08.
  - **Stand 2026-12-08 (Mac):** baut ohne Fehler, 114/114 Tests grün, App installiert. In der Oberfläche geprüft: Leiste (30 %-Grenze, 144 %, 100 %, „Alles zeigen“), Ziehen auf freier Fläche, Scrollen mit Pixel-Deltas (wie Trackpad) verschiebt, Zoomstufe bleibt nach Neustart, beide Rückfragen (abgebrochen). **Noch von Hand zu prüfen:** Mausrad-Zoom, Pinch, ⌘+/⌘−/⌘0, Rechtsklick-Menüs, Trennen und Neuverknüpfen.
- [ ] **An Moritz, 2026-12-08:** Das Ruleset auf `main` (Regel „update“) blockiert Merges durch Timo. Bitte PR #17 (OCR-Absturz) und den PR „Zoom, Uni-Ordner trennen, App zurücksetzen“ mergen oder Timo auf die Bypass-Liste setzen.
  - Stand 2026-12-08 (Mac): PR #17 ist in `main` (535ee87). Der Zoom-Branch ist noch offen; das Ruleset wurde nicht geändert.
- [ ] **An Moritz, 2026-12-08:** Das Repo war ohne Anmeldung über die GitHub-API lesbar und klonbar, obwohl es laut AGENTS.md privat ist. Bitte Sichtbarkeit in den Repo-Einstellungen prüfen.
  - Stand 2026-12-08 (Mac): bestätigt. Die GitHub-API meldet ohne Anmeldung `"visibility": "public"`. Sichtbarkeit nur durch Moritz änderbar.

- [ ] **An Moritz (macOS), 2026-12-09:** Fenster-Verhalten, Übertragungsdatei und Feedback-Eintrag sind in Swift **ohne Compiler** geschrieben (Cloud-Container). Bitte `./scripts/install_local.sh --test` laufen lassen, Kompilierfehler beheben (neue Datei `Models/TransferFile.swift`, `App/AppModel+Transfer.swift`, Test `TransferFileTests`; Annahme: `Data.compressed(using: .zlib)` ist Raw-Deflate wie `zlib.inflateRawSync` in Node) und prüfen: Fenster schließen → App läuft weiter, Dock-Klick öffnet das Fenster; Einstellungen › „Übertragen“: Export, Import der Datei (auch eine von Windows), Ordnerauswahl je Wurzel, Sicherung unter `Backups/`; „Vorschlagen …“ öffnet das GitHub-Formular.
- [ ] **An Moritz (macOS), 2026-12-08:** Ordnerhierarchie (versteckte Einträge) und obere Leiste in der Ebenen-Ansicht sind in Swift **ohne Compiler** geschrieben. Bitte `./scripts/install_local.sh --test` laufen lassen und prüfen: neuer Test `FolderSyncTests.hiddenLinksStayHiddenAndOldFlatBubblesAreRemoved` (nutzt `lchflags(UF_HIDDEN)` am Symlink; unklar ist, ob `URLResourceValues.isHidden` auf einem Symlink das Flag des Links oder des Ziels liest; falls der Test daran scheitert, im Scanner das Flag per `lstat`/`st_flags` lesen). In der App: Ebenen-Ansicht mit vielen Bubbles scrollen, die erste Reihe darf nicht mehr unter Pfad-Pille/Timer laufen. Details im Log-Eintrag „Ordnerhierarchie“ vom 2026-12-08.
- [ ] **An Moritz (macOS), 2026-12-11:** Klausurplan-Erkennung und Begriffsfilter sind in Swift **ohne Compiler** geschrieben (Cloud-Container). Bitte `./scripts/install_local.sh --test` laufen lassen (neue Suite `ExamPlanAndTermsTests`, bestehende `ExamDateTests`/`AnalysisTests` müssen grün bleiben), Kompilierfehler beheben und in der App prüfen: Modul „Fahrzeugelektrik und Elektronik“ o. Ä. im 5. Semester öffnen, der Klausurplan (PDF oder Screenshot) liegt im Semesterordner → Termin muss automatisch erscheinen (Index wird wegen Schema 3 einmal neu aufgebaut); „Abb. 1“ & Co. dürfen weder bei Schlüsselbegriffen noch bei Begriffen/Lernkarten auftauchen. Details im Log-Eintrag vom 2026-12-11.

- [ ] **An Moritz (macOS), 2026-12-11:** Bubble-Verwaltung (PR „Bubbles verwalten“) ist in Swift **ohne Compiler** geschrieben (Cloud-Container). Bitte `./scripts/install_local.sh --test` laufen lassen (neue Suite `BubbleManagementTests`) und prüfen: Raster gleich große Bubbles mit Tag; Ziehen in die Mitte eines Ordners verschiebt, Ziehen an den Rand sortiert ein; Rechtsklick auf freie Fläche › Sortieren / „Entfernte Bubbles wiederholen“; „Aus Uni-Sheets entfernen…“ mit „Nicht wieder anzeigen“; Tag-Menü. Mögliche Compiler-Stolpersteine: `.draggable`/`.dropDestination` mit `location` (macOS 15), `@ViewBuilder` mit `let` in `BubbleContextMenu.sortAndRestoreMenu`.

## Windows-App (`windows/`, Electron + React + TypeScript)

- Aufbau: `src/core` (reines TS, Port der Swift-Logik: Analyse, Struktur, Gruppierung, Klausurtermin, Lernzettel, Leitner, Sync, Bugreport), `src/main` (Electron-Hauptprozess: `app-service.ts` = komplette Api, Store, Watcher, Extraktion mit pdfjs/tesseract/jszip, Planner; Extraktion und Datei-Analyse laufen in einem eigenen `utilityProcess`: `extraction-client.ts` → `extraction-worker.ts` → `extraction-jobs.ts`), `src/renderer` (React-UI), `src/shared/api.ts` (typisierte IPC-Schnittstelle, ein Kanal `api`).
- Ersatz für macOS-Spezifika: EventKit → `.ics`-Export, FSEvents → `fs.watch`, Bookmarks → absoluter `rootPath`, Systemklänge → WebAudio. Daten unter `%APPDATA%/UniSheets` (Override `UNISHEETS_DATA_DIR`).
- Befehle (in `windows/`): `npm ci`, `npm test` (vitest), `npm run build`, `npm run dist:win` (nur auf Windows), E2E: `npm run build && SHOTS=/tmp/shots xvfb-run -a node e2e/smoke.cjs`.
- Fehlerberichte: `core/bugreport.ts` (`sanitize`, `buildReport`, `issueURL`), macOS: `Diagnostics/ErrorReporter.swift`; Einstellung „Bei Fehlern nach Fehlerbericht fragen“.
- CI: `.github/workflows/ci.yml` (Tests), `release.yml` (Release-Assets).
- Stand: Windows-App läuft im Container End-to-End unter xvfb, 15+ vitest-Tests grün. **Nicht verifiziert:** native Windows-Ausführung, electron-builder-Paketierung, Workflows (noch nie gelaufen), macOS-Swift-Änderungen der Fehlerberichte (ohne Compiler geschrieben).

## Gesamtplan (4 Phasen)

| Phase | Inhalt | Status |
|---|---|---|
| 1 | Projekt-Setup, GitHub, Datenmodelle, Persistenz, Ordner-Sync (Bookmarks, Auto-Scan, FSEvents), Timer-Engine, Navigations-Grundgerüst | ✅ fertig, auf dem Mac gebaut (Xcode 27.2, macOS 27.2), 16/16 Tests grün |
| 2 | Offline-Analyse-Engine (PDFKit-Hierarchie, Vision-OCR, NaturalLanguage + TF-IDF/TextRank, Clustering), `LocalAISummarizer`-Hook, Klausurtermin-Extraktion + EventKit | ✅ fertig, auf dem Mac getestet (nach Merge mit Phase 3: 60/60 Tests, 12 Suites) |
| 3 | Design-Abstimmung & S/W-Liquid-Glass-UI (Start-Canvas, Bubbles, Animationen, Glow, Semester-Raster) | ✅ fertig, auf dem Mac gebaut, 32/32 Tests grün, App installiert |
| 4 | Modul-Viewer (Themen-Seitenleiste, PDF-Sprung, Split-Screen Stichpunkt-Karte), Klausur-Header, Timer-Pill-Feinschliff, Installation | ✅ fertig, auf dem Mac gebaut, 72/72 Tests grün, App installiert |
| 5 | Klausurvorbereitung: Lernnotizen je Datei, Titel-Extraktion, Dateiarten + Aufgaben-Gliederung, Lernzettel je Modul (Schwerpunkte, Formelsammlung, Begriffe, Übungen, Lernkarten, Fortschritt, Export), KI-Feinschliff | ✅ fertig, auf dem Mac gebaut, 99/99 Tests grün, App installiert |

## Design-Entscheidungen (Moritz, 2026-12-05) – verbindlich für Phase 3

1. **Bubble-Form:** Glas-**Pillen mit Text**, Breite passt sich der Titellänge an (keine Kreise).
2. **Verbindungen:** Linien mit **leichter Schwingung**, die sich mit den Bubble-Bewegungen mitbewegen
   (z. B. Feder-/Kurvenlinien statt starrer Geraden) → Gesamteindruck „leicht lebendig“.
3. **Öffnen:** **Zoom in die Bubble hinein**, danach öffnet sich die Zielansicht (kein bloßes Überblenden).
4. **Glow:** vorerst **dezenter Schatten-Halo**, gilt für **Titel und Bubbles**.
5. **Start-Canvas (aktualisiert nach Test):** Ordner direkt im Uni-Ordner (Inhalt, Praxissemester …) sind
   **standardmäßig sichtbar**, per Rechtsklick ausblendbar; tiefere Ordner manuell dazuholbar. **Keine Dateien**.
   Auf dem Canvas sind die Bubbles **rund** (`GlassOrb`), in den Ebenen-Ansichten Pillen (`GlassPill`).
   Lose Dateien direkt im Uni-Ordner → **Sammel-Bubble „Dateien“** (Popover-Liste, abschaltbar).
   **Haupt-Bubble = verknüpfter Uni-Ordner selbst** (z. B. „Köln Studium“), größer als die Unter-Bubbles, umbenennbar.
6. **Physik (nach Moritz' Test geändert):** Bubbles per Klicken + Halten **frei verschiebbar und bleiben, wo man sie
   ablegt** (gespeichert). Ziehen der Eltern-Bubble **zieht die Unter-Bubbles federnd mit**. Sanfte Kollisionen,
   Bewegungen leicht, weich, gedämpft. Timer-Bubble **klein, oben links auf Titelhöhe**; Netzwerk **mittig**.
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
- **Versteckte Einträge** (seit 2026-12-08): Scanner überspringt Punkt-Dateien und Einträge mit Attribut „versteckt“ (Windows: ein `cmd /u /c dir /s /b /a:h` je Teilbaum in `core/scanner.ts`, `HiddenCheck` injizierbar; macOS: `isHiddenKey`) und meldet sie in `ScannedItem.hiddenPaths`. Sichtbare Links/Junctions werden verfolgt (macOS: Symlinks, Finder-Aliasse nicht). Der Sync entfernt Auto-Bubbles, deren Pfad jetzt versteckt ist, wenn ihr Unterbaum nur unveränderte Auto-Bubbles enthält (`SyncReport.removed`); Analysen/Lernstand bleiben als Dateien liegen.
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

## Phase 3 – Dateien & Architektur

```
UniSheets/Canvas/BubblePhysics.swift     Generische Feder-Physik (Wertetyp, testbar): Anker-Federn, Eltern-relative Anker
                                         (Kinder folgen), Drag (unendliche Masse, auf bounds begrenzt, Ablage = neuer Anker),
                                         weiche AABB-Kollisionen, schwingende Kanten-Kontrollpunkte, capsuleBoundary()
UniSheets/Canvas/CanvasScene.swift       CanvasKey (.node/.looseFiles), CanvasScene.make(graph:…) = Auswahl-Regeln,
                                         CanvasLayout.targets() = Standard-Layout + gespeicherte Positionen
UniSheets/Canvas/CanvasSimulation.swift  @MainActor-Treiber: 60 Hz in Bewegung, 30 Hz beim Schweben, pausiert in Ruhe
Views/Canvas/StartCanvasView.swift       Canvas-UI, Drag/Tap, ConnectionLayer (Kurven), TimerStartButton, LooseFilesList,
                                         CanvasSelectionMenu, LinkFolderPrompt (verknüpft die Haupt-Bubble selbst)
Views/Components/BubbleView.swift        GlassPill (visuell) + BubbleView (Button, Zoom-Ursprung via onGeometryChange)
Views/RootView.swift                     Zoom-Übergang (ZoomEffect), displayedNodeID 1 Runloop verzögert, WindowSignalGlow
DesignSystem/                            PillSize, HaloStyle/Theme.Halo, SoftHalo (`softHalo()`, `ambientGlow()`)
```

- **Positionen**: `BubbleNode.canvasPosition` = ohne Eltern normalisiert (0…1), mit Eltern Versatz in pt zur Eltern-Bubble.
  „Dateien“-Bubble: `AppSettings.canvasLooseFilesOffset`. Zurücksetzen per Rechtsklick oder Einstellungen.
- **Auswahl**: `BubbleNode.showsOnCanvas: Bool?` – `nil` = Standard (`CanvasScene.isShown`: Ordner/Semester direkt im
  Uni-Ordner sichtbar), `true`/`false` = manuell. Tiefer gewählte Ordner hängen am nächsten sichtbaren Vorfahren.
- **Runde Bubbles**: Physik nutzt Kreis-Kollision, wenn beide Halbgrößen quadratisch sind (sonst AABB).
- **Migration**: `BubbleGraph.adoptSoleLinkedRootIntoDocuments()` beim Laden: ein einzeln unter „Unterlagen“
  verknüpfter Wurzelordner wird zur Haupt-Bubble (IDs/Pfade bleiben). `AppModel.link` auf `.documents` übernimmt den Ordnernamen.
- **Navigation**: `AppModel.open(_:from:)` + `lastTransition` (Richtung über Vorfahren-Prüfung, Ursprung je Bubble gemerkt).
- **Raster**: Reihen zu 5, jede Reihe zentriert; Ordner/Semester/Module vor Dateien (natürlich sortiert).
- **Neue Settings**: `canvasIdleMotion`, `canvasShowsLooseFiles`, `canvasLooseFilesOffset` (tolerantes Decoding).

## Offene Punkte / Übergaben

- [x] **Phase 1 – Build-Verifikation**: `./scripts/install_local.sh --test` grün (Xcode 27.2). Auf Moritz' Mac zeigt
      `xcode-select` auf die CommandLineTools → Skript setzt `DEVELOPER_DIR` automatisch auf Xcode.app.
      `UniSheets.entitlements` wird von xcodegen generiert und ist in `.gitignore`.
- [x] **Phase 2**: Analyse-Engine, duale Sortierung, inkrementelle Analyse, Klausurtermin + EventKit (siehe Abschnitt Phase 2).
- [x] **Phase 3**: umgesetzt (siehe „Phase 3 – Dateien & Architektur“).
- [ ] **Phase 3 – Feinschliff nach Moritz' nächstem Test** (Abstände, Federhärte in `SpringParameters`, Pillengrößen in `PillSize`).
- [x] **Phase 4**: Modul-Viewer auf `ModuleIndex` umgestellt (siehe „Phase 4 – Modul-Viewer“).
- [ ] **Phase 4 – Feinschliff nach Moritz' Test** (Design-Vorschläge 1–5 im Abschnitt Phase 4 hat er noch nicht bestätigt).
- [x] App-Icon: offenes Buch als schwarze Outline auf Weiß, minimaler Glow (Quelle `Design/AppIcon.svg`, PNGs 16–1024 px im AppIcon.appiconset).

## Lernkarten (Anki-artig, umgesetzt 2026-12-11)

```
Daten        flashcards.json im Datenordner (beide Plattformen, gleiches JSON, Zeiten in Epoch-ms): decks[] (kind set|group, parentID, config, moduleID?, suppressed?),
             cards[] (noteID, ord, type basic|reversed|cloze, phase new|learning|review|relearning, due, interval, ease, reps, lapses, step, suspended, buriedUntil, flag, genKey, source),
             log[] (Wiederholungsprotokoll, max. 20 000), notified{} (Erinnerungen, nicht übertragen). Auch Teil der Übertragungsdatei (`flashcards`, optional).
Windows      src/core/cards/{model,scheduler,cloze,store,cardgen,cardio,notify}.ts (rein, Tests windows/tests/cards.test.ts), Renderer components/cards/*, AppService.getCards/saveCards/
             setFlashcardsEnabled/readTextFile/saveTextFile/getBookmarks/checkCardReminders, Hauptprozess prüft Erinnerungen jede Minute (Electron Notification)
macOS        UniSheets/Flashcards/{FlashModel,FlashScheduler(+Cloze),FlashStoreOps,CardGeneration,CardIO(+FlashReminders),FlashcardsController}.swift,
             Views/Flashcards/*, Tests UniSheetsTests/FlashcardsTests.swift (spiegeln die TS-Tests), Erinnerungen über UNUserNotificationCenter
```

**Entscheidungen**
- Verfahren wie Anki v2 (SM-2): Lernschritte 1/10 Min, Wiederlernen 10 Min, Abschluss 1 Tag, „Leicht“ 4 Tage, Start-Leichtigkeit 250 %, Schwer ×1,2, Leicht ×1,3, Leichtigkeit −20 % bei Fehlversuch, Lerntag wechselt um 4 Uhr, Tageslimits je Stapel (neu 20, Wiederholungen 200), Leech nach 8 Fehlversuchen (pausiert + Tag), Lern-Vorgriff 20 Min, Rückgängig, Pausieren, Heute ausblenden, Markieren, „Vergessen“. Reihenfolge: Lernen → Wiederholen → Neu.
- Stapel (`set`) enthalten Karten, Gruppen (`group`) bündeln Stapel (z. B. je Semester) und lernen deren Karten gemeinsam; Limits gelten je Stapel. Erinnerung (täglich, Uhrzeit) je Stapel oder Gruppe, nur bei fälligen Karten, einmal pro Tag, **nur solange die App läuft** (macOS-Fenster bleibt jetzt offen; Windows beendet sich beim Schließen, Tray wäre eine eigene Entscheidung).
- Kartentypen: einfach, beidseitig (2 Karten), Lückentext `{{c1::Antwort::Hinweis}}` (eine Karte je Lücke). Notiz bearbeiten ändert alle Geschwisterkarten.
- Qualität erzeugter Karten: `isGoodTerm/isGoodExplanation/isGoodFormula` (TS `cardgen.ts`, Swift `CardQuality`) verwerfen „Abb. 1“, „Tab. 3“, „Aufgabe 4“, Zahlen, Satzfragmente, zu kurze/lange Erklärungen und unbenannte Formeln. Modul-Stapel (`moduleID`) wird per `genKey` fortgeschrieben: Neues kommt dazu, vom Nutzer Gelöschtes (`suppressed`) und Gelerntes bleibt, veraltete ungelernte Karten verschwinden. Gruppe je Semester-/Ordner-Elternbubble.
- Alter Leitner-Lernstand der Module (`Progress/*.json › cards`) bleibt unberührt, wird aber nicht mehr angezeigt; die Lernzettel-Seite „Lernkarten“ übernimmt Vorschläge in den Modul-Stapel.
- Import: Anki „Notizen als Klartext“ (.txt, Kopfzeilen `#separator`, `#tags column`), CSV/TSV (Spalte 1 Vorderseite, 2 Rückseite, 3 Tags), Dubletten je Stapel übersprungen; Export als Anki-Text. KI-Import: kleine Schaltfläche ✦ im Lernkarten-Kopf; erzeugt Prompt (Aufgabe, Qualitätsregeln, Dateiliste des Moduls, Format `unisheets-cards/1`) und liest die JSON-Antwort tolerant. Es geht nichts ins Netz.
- Bubble „Lernkarten“ (`BubbleKind.flashcards`, Systembubble) per Rechtsklick auf freie Canvas-Fläche ein-/ausschaltbar, unten links neben den Einstellungen.
- Offen: Anki-`.apkg`-Import (nur Textformat), Medien in Karten, Anki-Sync, Kartenvorlagen, Lesezeichen selbst (Viewer-Thread, Format siehe Übergaben), Zeitzone-Wechsel der Lerntagsgrenze.

## Phase 4 – Modul-Viewer (umgesetzt)

```
UniSheets/ModuleViewer/ModuleOutline.swift     Reine Logik Seitenleiste: OutlineSection/OutlineRow aus ModuleIndex, Filter
                                               (Titel + Stichpunkte, case-/akzent-insensitiv), topic(containing:page) für Scroll-Folgen
UniSheets/ModuleViewer/ExamCountdown.swift     „in 15 Tagen“/„morgen“/„in 30 min“, Dringlichkeit (calm/soon/imminent/past), Datumstext
UniSheets/ModuleViewer/KeyPointCardText.swift  Seitenbereich, Schlüsselbegriffe je Thema, Lead-Stichpunkt, Vorschau-Stichpunkte
Views/Module/ModuleView.swift                  Header (Titel + ExamDatePill + Zusammenfassung), Timer-Pill oben rechts (Breadcrumb-Höhe),
                                               Seitenleiste | Trenner | Viewer-Header + PDF | Trenner | Stichpunkt-Karte; Rückfall-Dateiliste
Views/Module/ModuleSidebar.swift               Suchfeld, Sortier-Menü (auto/Vorlesungen/Themen, neu analysieren), AnalysisStatusRow, Abschnitte/Zeilen
Views/Module/KeyPointCard.swift                Kurzfassung, Definitionen (Akzentstrich), Formeln, Stichpunkte mit „S. n“-Sprung, Unterthemen,
                                               Schlüsselbegriff-Chips (FlowLayout), optional KI-Erklärung; ohne Thema: Dokument-Überblick
Views/Module/ExamDateHeader.swift              ExamDatePill (Live-Countdown, Drop einer Prüfungsplan-Datei) + ExamDateEditor (Popover)
Views/Module/PDFKitView.swift                  PageJump(pageIndex, token) für wiederholte Sprünge, onPageChange beim Scrollen
```

**Design-Vorschläge (Moritz am 2026-12-05 geschickt, gebaut, Bestätigung offen)**
1. Seitenleiste: Vorlesungen/Gruppen ausklappbar; eine Datei → Themen direkt, mehrere → Datei-Zeilen mit Themen; Suchfeld oben.
2. Split-Screen: Karte rechts, Standard 40 %, Trenner verschiebbar (25–65 %), Umschalter „Stichpunkte“ im Viewer-Header (⌘K).
3. Karte: Titel + Seitenbereich, Definitionen hervorgehoben, Stichpunkte springen per Klick zur Seite, Schlüsselbegriffe als Chips.
4. Klausur-Pill unter dem Modulnamen; Popover mit Datum/Uhrzeit/Dauer/Raum, „Aus Prüfungsplan erkennen…“, Kalender, Entfernen.
5. Timer-Pill oben rechts in der freien Fläche (Höhe der Breadcrumbs); Rechtsklick: Zurücksetzen, Timer-Optionen.

**Entscheidungen**
- Auswahl folgt beim Scrollen der sichtbaren Seite (tiefstes Thema; ein angeklicktes Oberthema bleibt, solange es die Seite abdeckt).
  Das Seitenereignis des eigenen Sprungs wird ignoriert (`pendingJumpPage`), damit der Dokument-Überblick nicht sofort verschwindet.
- Neue Settings (tolerant dekodiert): `moduleShowsKeyPointCard` (Standard aus), `moduleCardFraction` 0,4, `moduleSidebarWidth` 290.
  Trenner speichern erst beim Loslassen.
- Nicht-PDF-Dateien: Quick Look, Seitenangaben in der Karte nur als Text (kein Sprung möglich).
- Ohne Index (Analyse läuft noch): Dateiliste aus dem Finder als Rückfall, `AnalysisStatusRow` zeigt Fortschritt.

## Phase 5 – Klausurvorbereitung (umgesetzt)

```
Models/StudyNotes.swift                DocumentKind (lecture/script/exercise/solution/exam/organisational/other), TitleSource,
                                       FormulaEntry, DefinitionEntry, ExerciseTask, TopicDigest, DocumentNotes (+ aiOverview/aiRefinedAt)
Models/StudyProgress.swift             TopicStatus (offen/verstanden/wiederholen), CardState (Leitner, Fächer 0–5: 0/1/3/7/16/35 Tage),
                                       StudyProgress (Schlüssel stabil: „Pfad#normalisierter Titel“), tolerantes Decoding
Analysis/Notes/DocumentIdentity.swift  DocumentKindClassifier (Dateiname > Ordner > Inhalt), sequenceNumber, DocumentTitleResolver
                                       (Dateiname bereinigt um VL-/Übungsnummern, Daten, Semester, Versionen, Modulname → sonst Metadaten →
                                       Aufgabentitel → Titelseite → Themen → Schlüsselbegriffe)
Analysis/Notes/ExerciseStructurer.swift  „Aufgabe 2 (8 Punkte): Titel“, „A1:“, Teilaufgaben a)/(b), Fortsetzungs-Kopfzeilen ignoriert
Analysis/Notes/FormulaExtractor.swift  Formeln aus Rohzeilen (Bezeichnung aus „Name: Formel“ oder Vorzeile, Formelzeichen aus „mit U: …“),
                                       DefinitionExtractor (Begriff + Erklärung)
Analysis/Notes/NotesBuilder.swift      Überblick, Themen-Kurzfassungen, wichtige Punkte (Merksätze + reihum je Thema), Klausurhinweise, Begriffe
ModuleViewer/StudyGuide.swift          Lernzettel je Modul (rein): Kapitel, Formelsammlung (dedupliziert), Glossar, Schwerpunkte
                                       (Begriffe über Vorlesung ×1 / Übung ×2 / Altklausur ×3 + Hinweise), Übungen → passende VL, Lernkarten
ModuleViewer/StudyGuideExport.swift    Markdown-Export
Study/StudyController.swift            @MainActor @Observable, `model.study`, Progress/<moduleID>.json, 500 ms gebündelt
Views/Study/NoteComponents.swift       DocumentNotesView (Karte + Lernzettel), DigestRow, TaskRow, FormulaEntryView, DefinitionEntryView, Status-Schalter
Views/Study/StudyGuideView.swift       Bereich „Lernzettel“: Gliederung links, Seiten Überblick/Kapitel/Formeln/Begriffe/Übungen/Lernkarten
```

**Entscheidungen**
- `ModuleIndex.currentSchemaVersion = 2` → alte Indizes werden beim Laden einmal komplett neu analysiert (Klausurtermin bleibt).
- Übungen/Lösungen/Altklausuren/Orga bekommen eigene Seitenleisten-Abschnitte (`LectureGroup.kind`), außer sie liegen in einem
  nummerierten Vorlesungsordner. Lösung steht direkt hinter ihrem Blatt. Übungsartige Dateien werden nach Aufgaben gegliedert (Themen = Aufgaben).
- Seitenleiste zeigt `IndexedDocument.displayTitle` + Marke („Ü 3“, „Lösung 3“, „Klausur“).
- KI: `settings.aiNotesEnabled` (Standard an). Nach allen Analysen verfeinert `AnalysisCoordinator` Datei für Datei Themen-Kurzfassungen
  (`TopicDigest.aiSummary`) und Überblick (`aiOverview`) mit FoundationModels; Analyse hat immer Vorrang. Ohne KI identische Funktion.
- Modul-Header: Umschalter „Unterlagen | Lernzettel“ (⌘1/⌘2), darunter Fortschritt des KI-Feinschliffs.
- Moritz' Wahl auf die Karte „Wo soll die Klausurvorbereitung erscheinen“ steht noch aus; umgesetzt ist die Empfehlung „Beides“.

## Phase 6 – Viewer-Ergänzungen: Titel, Lesezeichen, Markierungen, Kommentare, Mitschriften (2026-12-11)

**Datenmodell (gemeinsam für macOS und Windows, gleiche JSON-Datei, damit die Verzeichnis-Übertragung funktioniert):**
`Annotations/<moduleID>.json` (Windows: `%APPDATA%/UniSheets/Annotations/`, Mac: `~/Library/Application Support/UniSheets/Annotations/`),
Mitschrift-Kopien unter `Handnotes/<moduleID>/<id>.<ext>`.

```
ModuleAnnotations { schemaVersion: 1, moduleNodeID, documents: { "<relativePath der Datei>": DocAnnotations } }
DocAnnotations {
  topicTitles: { "<seite>|<erkannter Titel>": "eigener Titel" }   // topicKey = pageIndex + "|" + Originaltitel (IDs ändern sich bei Neuanalyse)
  hiddenTopics: [topicKey]                                        // ausgeblendete erkannte Themen
  customTopics: [{ id, title, pageIndex, endPageIndex?, parentKey? }]  // parentKey fehlt = automatisch einordnen, null = oberste Ebene, sonst topicKey/ID
  bookmarks: [{ id, pageIndex, title, note?, color?, markID?, createdAt }]
  marks:     [{ id, pageIndex, kind: "highlight"|"pen", color, rects?: [{x,y,w,h}], points?: [[x,y]], width?, text?, createdAt }]
  comments:  [{ id, pageIndex, x, y, text, rects?, markID?, createdAt }]
  handnotes: [{ id, title, fileName, kind: "image"|"pdf", pageIndex|null, markID?, createdAt }]
}
```
Koordinaten sind normiert (0…1, Ursprung links oben der Seite), Farben als Schlüssel (`yellow green blue pink orange red black`),
Zeitstempel als `toISOString()`-Strings (Swift liest sie als `String`, nicht als `Date`). Alles ist nur **Anzeige-Ebene**: der Analyse-Index
(`Indexes/`) bleibt unverändert, `applyAnnotations` (TS) bzw. `AnnotationLogic.apply` (Swift) setzt Umbenennungen, Ausblendungen und eigene Abschnitte erst
beim Anzeigen ein. Die PDF-Dateien selbst werden nie verändert.

**Für den Lernkarten-Thread:** Lesezeichen/Markierungen/Kommentare lassen sich über `collect` (TS `core/annotations.ts`) bzw.
`AnnotationLogic.collect` (Swift) pro Modul listen (`CollectionItem { kind, id, documentPath, pageIndex, title, detail?, color?, createdAt }`).
Ein Lesezeichen-Tab für Lernkarten kann dieselbe Struktur nutzen; Karten aus markierten Stellen: `marks[].text` (Textmarker speichert den markierten Text, max. 400 Zeichen).
Neue Dateien: Windows `core/annotations.ts`, `renderer/lib/useAnnotations.ts`, `renderer/components/{PdfViewer,ViewerToolbar,HandnotePanel,BookmarksView}.tsx`, API `getAnnotations/saveAnnotations/importHandnotes/deleteHandnoteFile/handnoteURL`;
macOS `Models/Annotations.swift`, `ModuleViewer/AnnotationLogic.swift`, `Study/AnnotationsController.swift`, `Views/Module/{PDFKitView,PDFAnnotationSupport,AnnotatedPDFArea,ViewerToolbar,HandnotePanel,BookmarksPane,AnnotationActions,TextPrompt}.swift`, `DesignSystem/CaretFix.swift`.

**Entscheidungen:** Textmarker = Text auswählen, Markierung entsteht beim Loslassen (Zeilen-Rechtecke, auch auf Scans nur mit Textebene); Kommentare nur als kleines Symbol
mit Popover/Popup (keine Seitenleiste); Mitschriften werden kopiert (Original bleibt), Pin auf der Seite bzw. an der verknüpften Markierung; Rechtsklick-Menüs statt vieler Knöpfe;
⌘Z macht die letzten 40 Änderungen rückgängig (Mitschrift löschen nicht); Pfeiltasten blättern nur, wenn kein Textfeld den Fokus hat; Tabs: Strg/⌘ 1 Unterlagen, 2 Lernzettel, 3 Lesezeichen, 4 Planung.
**Cursor-Bug (macOS):** Akzent „Monochrom“ ist `.primary` (dynamisch/teiltransparent) und wird als Cursorfarbe auf Glasflächen unsichtbar; `CaretFix` setzt bei jeder Auswahländerung eine deckende Cursorfarbe (schwarz/weiß je Erscheinungsbild) und zeichnet die Marke neu. Windows: `caret-color` explizit gesetzt.

## Lokale KI (umgesetzt 2026-12-15)

Optional, beide Plattformen. Entscheidungen Moritz (2026-12-15): Standardmodell **Qwen 3.5 · 4B** (klein, Bildverständnis, stark bei PDFs/Scans), KI darf Inhalte erzeugen und ersetzen, wenn deutlich besser; ausführliche Auswertung im Hintergrund; Einstellungen als Tabs; Ollama-App auf seinem Mac installiert (Menüleisten-Symbol zur Überwachung), Modellverwaltung in Uni-Sheets statt Ollama-CLI.

- **Anbieter:** `off` · `apple` (nur Mac, FoundationModels wie bisher) · `ollama` (native API, empfohlen) · `openAI` (LM Studio u. a., `/v1/chat/completions` mit `json_schema`, Rückfall ohne Schema). Einstellungen `AppSettings.localAI` (Mac `LocalAISettings`, Windows `core/localai/settings.ts`), alte Felder `aiNotesEnabled`/`useLocalAIIfAvailable` werden migriert. Standard-Adresse `127.0.0.1`, andere Adressen nur über „Erweitert“ mit Warnung.
- **Ablauf:** eingebaute Analyse wie immer → danach je Datei `LocalAIEngine.refine` (Mac) / `AIService.refineDocument` (Windows): Abschnitte in Stapel (`planBatches`, Textbudget, Seitenbilder für Seiten mit wenig Text, max. 1280 px JPEG) → Notizen je Abschnitt (summary, keyPoints, terms mit Seite) → Überblick + Klausur-Schwerpunkte. Passt die Datei in **einen** Stapel, kommen Überblick und Schwerpunkte im selben Aufruf mit (`NOTES_OVERVIEW_SCHEMA`), sonst ein zweiter Aufruf. Bilder-Dateien: `imagePrompt`. Ergebnisse additiv in `notes.aiOverview`, `digest.aiSummary/aiKeyPoints`, `aiTerms`, `aiExamFocus`, `aiModel`, `aiRefinedAt` (`applyRefinement`/`clearRefinement`). Ergebnisse von Apple Intelligence (ohne `aiModel` oder `"Apple Intelligence"`) gelten bei Ollama/LM Studio als offen und werden ersetzt (`needsRefinement(_, replacingApple:)`).
- **Koordination Mac:** `AnalysisCoordinator` (`scheduleAllRefinements`, `redoRefinement`, `stopRefinement`, `aiProgress`, `refiningFile`, `aiLastError`; geöffnetes Modul zuerst; Server weg/Modell fehlt → anhalten statt jede Datei scheitern). Windows: `main/ai-service.ts` + Events `ai`/`aiCards` an den Renderer.
- **Oberfläche:** Einstellungen in Tabs (Mac `SettingsTab` + `SettingsTabBar`, Windows `SETTINGS_TABS`). Tab „Lokale KI“ (Mac `Views/Settings/LocalAISettingsTab.swift` + Zustand `LocalAI/LocalAISetup.swift`, Windows `renderer/components/settings/LocalAITab.tsx`): Quelle, 3 Schritte (Programm, Modell aus Katalog mit Empfehlung nach RAM und Link canirun.ai, Download + Probelauf), Schalter (Analyse, Seitenbilder, Karten, Erklärungen, KI-Fassung anzeigen, Modell im Speicher halten), Auswertung mit Fortschritt/Anhalten/Neu auswerten, **Modelle verwalten** (`/api/tags`, `/api/ps`, `DELETE /api/delete`, Entladen per `keep_alive: 0`), Erweitert, Datenschutz-Hinweis. Wird auf einen Server umgeschaltet und ist schon ein Modell installiert, wird es von selbst gewählt (`autoChoice`/`autoModelChoice`).
- **Nutzung:** Stichpunkt-Karte und Lernzettel zeigen die KI-Fassung (Umschalter KI/Original, Einstellung `showAIContent`), „✦ In eigenen Worten erklären“, Pille „✦ KI wertet aus · n/gesamt · Datei“. Lernkarten: GenerateSheet/GenerateDialog Modus „Lokale KI ✦“ (`cardsPrompt`, Schema verlangt `type, front, back, tags, page`; Lückentext in `front`, `back` leer), Stapel je Modul (`ensureModuleDeck`), Doppelte über `genKey "ai|…"`.
- **Tests:** Mac `UniSheetsTests/LocalAITests.swift` (14, davon 1 Probelauf gegen Ollama nur mit `TEST_RUNNER_UNISHEETS_AI_E2E=1`, Modell `TEST_RUNNER_UNISHEETS_AI_MODEL`), Windows `tests/localai.test.ts`, `tests/localai-e2e.test.ts` (`UNISHEETS_AI_E2E=1`), `tests/extraction.test.ts` (Seitenbilder nicht leer), Electron-Probelauf `e2e/localai.cjs` (braucht `playwright`, Ollama mit Modell).
- **Abbildungen in PDFs (2026-12-15):** Seiten mit Inhalt, der nicht als Text vorliegt, gehen mit Bildverständnis als Seitenbild an das Modell: Scans/textarme Seiten (wie bisher) **und** Seiten mit Abbildung oder Diagramm, auch wenn sie Text haben. Erkennung ohne Rendern aus den Zeichenbefehlen: Mac `LocalAI/PDFGraphicsScanner.swift` (`CGPDFScanner`, `Do`/`BI`, `cm`, `q`/`Q`, Formulare rekursiv), Windows `pageGraphics` in `main/extraction.ts` (pdf.js-Operatorliste) → `PageGraphics { imageArea, paths }` → `AIPageInfo`/`PageInfo`. Abbildung = Bilder ≥ 4 % der Seite (kleiner = Logo; Bilder > 85 % = Hintergrund zählen nicht) oder ≥ 40 gezeichnete Pfade (Diagramm, Schaltplan, Plot, Tabelle). Reihenfolge bei zu vielen Bildern: Scans, große Abbildungen, textarme Seiten. `planBatches` teilt Aufrufe zusätzlich nach dem Bild-Limit, damit keine Abbildung wegfällt. Prompt-Hinweise `figureNote`/`FIGURE_NOTE` (Notizen), `figureCardsNote` (Karten); Erklärungen auf Abruf bekommen die Bilder der Themen-Seiten mit. An 10 echten Vorlesungen gemessen: 30–70 % der Seiten gelten als Abbildungsseiten, Mac und Windows liefern dieselben Seiten. Bereits ausgewertete Dateien profitieren erst nach „Neu auswerten …“.
- **Feinabstimmung (2026-12-15):** `AIPreset` (Schnell 8k/1024 px/2 Bilder, Ausgewogen 16k/1280/3, Gründlich 32k/1600/5 + Nachdenken, Eigene) in `LocalAISettings` bzw. `settings.ts` (`presetTuning`, `tuningOf`, `recommendedPreset` nach RAM). Textbudget je Aufruf aus der Kontextlänge (`AITuning.budget` / `budgetFor`). `num_ctx`, `think` und Bildauflösung kommen aus der Feinabstimmung.
- **Bestes Modell finden (2026-12-15):** `LocalAIBenchmark.swift` / `core/localai/benchmark.ts`: feste Probe-Unterlage (Ohmsches Gesetz, Kirchhoff, Seitenbild „Wheatstone-Brücke“, die nur im Bild steht), Bewertung 0–100 (Aufbau 25, Inhalt 25, Formeln exakt 10, Bild 20, Tempo 20), Aufwärmanfrage misst die Ladezeit, Token/s aus `eval_count/eval_duration`. Hintergrund-Auswertung pausiert, das verwendete Modell kommt zuletzt, andere werden danach entladen. `ModelAssessment` / `assessModel`: Einschätzung je installiertem Modell (nicht lesbar, kein Sprachmodell, Bildverständnis, < 3 Mrd. Parameter, groß für den RAM, ungepackt BF16/F16, „abliterated“/„uncensored“) → Gut geeignet / Eingeschränkt / Nicht nutzbar. Hinweise „Ollama-Einstellungen“ (Kontext-Regler unnötig, Netzwerkfreigabe aus).
- **Messwerte (M5, 24 GB, qwen3.5:4b, MLX):** ~30 Token/s; kurze Vorlesung (3–4 Folien) 12–50 s je Datei, Karten-Erzeugung ~20 s. Bei 1.700 Dateien dauert die erste Komplett-Auswertung viele Stunden (läuft im Hintergrund, anhaltbar).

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

- **2026-12-15 – Modelle vergleichen, Feinabstimmung, Abbildungen in PDFs (Mac + Windows)**: siehe Abschnitt „Lokale KI“.
  - Vergleich auf Moritz' Mac (M5, 24 GB): qwen3.5:4b 98 Punkte (Probe 29 s, 30 Token/s), LFM3 2B BF16 abliterated 95 Punkte (43 s, 17 Token/s, Ladezeit 12 s). Bonsai-2-27B (PTQ1_0) kann Ollama 0.40.22 nicht lesen („Nicht nutzbar“); Moritz hat es danach in der App gelöscht. qwen3.5:4b bleibt.
  - CI: Der macOS-Job hing seit Tagen jeweils bis zum 6-Stunden-Limit (letzter Test vor dem Abbruch: `reloadedIndexIsNotReanalyzed`), deshalb „cancelled“ bzw. tagelang „in_progress“. Jetzt `timeout-minutes: 40` und Test-Zeitlimits (`-test-timeouts-enabled`). Lokal laufen alle Tests grün. Ein Lauf scheiterte zusätzlich am Checkout (Fehler beim Holen des Branches, Ursache außerhalb des Codes).
  - Verifiziert: Mac `./scripts/install_local.sh --test` grün und installiert, `LocalAITests` 20/20 (u. a. `figuresInPDFsAreDetected`), Vergleich in der App; Windows `npm run typecheck`, `npm test` (144 grün), `npm run build`, Vergleich gegen Ollama über `AIService.benchmark`, Electron-Probelauf `e2e/localai-models.cjs`. **Nicht verifiziert:** echtes Windows.
- **2026-12-15 – Lokale KI (Mac + Windows)**: Optionale Anbindung lokaler Modelle über Ollama oder LM Studio, siehe Abschnitt „Lokale KI“.
  - Einstellungen in Tabs (Allgemein, Darstellung, Lokale KI, Daten, Datenschutz) auf beiden Plattformen.
  - Einrichtung in 3 Schritten mit Anleitung, Modellkatalog (Qwen 3.5 2B/4B/9B, Gemma 4 E4B), Empfehlung nach Arbeitsspeicher, Links canirun.ai und Ollama-Vision-Modelle, Download mit Fortschritt, Probelauf; Modellverwaltung ohne Terminal.
  - Hintergrund-Auswertung mit Seitenbildern, KI/Original-Umschalter, Erklärungen auf Abruf, KI-Lernkarten; Apple-Intelligence-Ergebnisse werden durch das lokale Modell ersetzt.
  - Behoben (Windows): Seitenbilder für die KI waren leer (pdfjs mit Systemschriften), jetzt `useSystemFonts: false`.
  - Auf Moritz' Mac: Ollama-App 0.40.22 per `brew install --cask ollama-app` installiert, `qwen3.5:4b` geladen, Uni-Sheets auf Ollama + qwen3.5:4b umgestellt, Auswertung läuft im Hintergrund.
  - Verifiziert: Mac alle Tests grün (`./scripts/install_local.sh --test`, App installiert), `LocalAITests` inkl. Probelauf gegen Ollama (Überblick, Stichpunkte, 5 Karten); Windows `npm run typecheck`, `npm test` (135 grün), Probelauf gegen Ollama (vitest) und im echten Electron unter macOS (`e2e/localai.cjs`: Tabs, Status „Bereit“, Auswertung in 12–21 s, keine Konsolenfehler). **Nicht verifiziert:** echtes Windows (Übergabe an Timo), LM Studio (nur gegen die API-Beschreibung und Tests mit Attrappe), Gemma 4 und 9B-Modell.

- **2026-12-12 – Offene Punkte abgearbeitet (Mac + Windows)**:
  - **OCR-Hänger**: Zeitlimit 90 s je Seite/Bild (Mac: `OCRRecognizer.perform` auf eigenem Thread mit `cancel()`, Windows: `Promise.race` + Worker-Neustart in `extraction.ts`). Danach wird die Seite ohne Text übersprungen, die Analyse läuft weiter.
  - **Speicher-Leck**: Ursache (Rest-Verlust in PDFKit) bleibt **ungeklärt und nicht behoben**. Entscheidung Moritz (2026-12-15): akzeptabel, solange es während der Analyse deutlich angezeigt wird. Umgesetzt: Pille „Analyse läuft · Dateien/Module · Speicher x GB“ (Mac `AnalysisStatusPill` oben rechts, Windows Pille in der Topbar mit RSS des Hauptprozesses; ab 4 GB orange). Die Analyse pausiert nicht mehr (der zuerst gebaute 4-GB-Wächter wurde wieder entfernt).
  - **Dateiendungen ausblenden**: Einstellung „Dateiendungen ausblenden“ (Standard an). Betrifft Titel automatisch angelegter Datei-Bubbles (`fileTitle`/`applyExtensionVisibility`, Mac `GraphSynchronizer`, Windows `core/sync.ts`); manuell umbenannte Bubbles bleiben. Dateien auf der Platte unverändert.
  - **Lernkarten .apkg-Import**: Mac `AnkiPackage.swift`, Windows `main/apkg.ts` (jszip + `sql.js`) mit gemeinsamer Logik `ankiNotesToCards`. Texte, Tags, Lückentext. **Medien (Bilder/Ton) werden nicht übernommen**, Bilder erscheinen als Platzhalter „[Bild: Datei]“ (Kartenmodell kennt keine Medien). Neues Anki-Format (`.anki21b`, zstd) wird mit Hinweis abgelehnt („ältere Versionen unterstützen“). Kartenvorlagen: nur Vorderseite/Rückseite (Felder 1/2), keine Vorlagen-Auswertung. Anki-Sync: nicht umgesetzt.
  - **Windows-Installer**: Der Release-Workflow lief noch nie. Neu in `ci.yml`: Installer-Probelauf (`npm run dist:win`, prüft, dass Setup- und Portable-Exe entstehen), damit Packaging-Fehler vor dem ersten Release auffallen. Ein echter Release-Lauf (Veröffentlichen eines Releases) wurde **nicht** gemacht.
  - **Formelsammlung / Tray**: bereits umgesetzt (siehe 2026-12-11); Entscheidungen: Formelsammlung nur auf Knopfdruck, Tray nur solange „Täglich erinnern“ aktiv ist.
  - **Weiterhin offen:** Zeitzonenwechsel der Lerntagsgrenze, Medien in Karten, Anki-Sync, ungeklärte Leck-Ursache, erster echter Release-Lauf, Handtests (Lernkarten, Bubble-Verwaltung, Windows-Optik, PDF-Viewer, neue Organisieren-Ansicht).
  - Verifiziert Windows: `npm run typecheck`, `npm test` (110 grün, neue Tests für .apkg inkl. echter SQLite-Sammlung und Dateiendungen). **Nicht verifiziert:** alle Swift-Änderungen (CI), Installer-Bau (CI-Probelauf).

- **2026-12-11 – Struktur von null, Organisieren, Semester-Trennung (Sammel-PR, übernommen vom Canvas-Thread)**: Auf **Windows und macOS**:
  - **Struktur von null**: Rechtsklick › „Organisieren / Struktur anlegen …“ öffnet eine Ansicht mit dem Baum (Art Ordner/Semester/Modul, „Canvas“ zeigen, sichtbar/ausgeblendet, „+ Ordner“, „Dateien …“) und einem Eingabefeld für eine **eingerückte Liste**. Die App legt die Ordner auf der Festplatte und die Bubbles in der Reihenfolge des Entwurfs an (manuelle Sortierung), Endungen „(Semester)/(Modul)/(Ordner)“ legen die Art fest, sonst automatisch (Semester nach Namen, Kind eines Semesters = Modul). Vorhandene Ordner bleiben unberührt, nichts wird gelöscht. Core: `windows/src/core/structure.ts` ↔ `UniSheets/Sync/StructurePlan.swift`; Dienst `createStructure`/`createFolder`/`importFiles` (Windows `app-service.ts`, macOS `AppModel+Structure.swift`). „Dateien einspielen“ kopiert (Originale bleiben, `Name (2).pdf` statt Überschreiben).
  - **Hierarchie erkennen/anpassen**: automatische Erkennung bleibt, die Organisieren-Ansicht korrigiert sie grob per Art-Auswahl; Änderungen bleiben bei jedem Scan.
  - **Semester-Trennung** in der Modulansicht: stammen Dateien aus ≥ 2 Semester-Ordnern (Pfadsegment passend zu `isSemester`), werden die Abschnitte nach Semester getrennt („3. Semester · Skript“, sortiert nach Semesternummer). Gilt auch ohne gespeicherte Anordnung; abschaltbar im Optionen-Menü („Nicht nach Semester trennen“, `layout.splitSemesters:false`). Abschnitts-IDs deterministisch (Original-ID, letzte zwei Hex-Stellen = Semester-Rang), damit Umbenennen/Reihenfolge stabil bleiben.
  - **Annahme (nicht von Moritz bestätigt):** „ab wann Inhalte direkt gezeigt werden“ = pro Ordner einstellbar über „Canvas: zeigen/nicht zeigen“ und „Nur diese Bubble in dieser Ebene zeigen“ (PR #30), kein globaler Schwellwert.
  - Verifiziert Windows: `npm run typecheck`, `npm test` (107 grün: `structure.test.ts` 4, `layout.test.ts` +3). **Nicht verifiziert:** alle Swift-Änderungen (kein Compiler hier, CI entscheidet), Bedienung der Organisieren-Ansicht von Hand auf beiden Plattformen, die neue Ansicht im E2E.
  - **Weiterhin offen (unverändert):** Speicher-Leck bei langen Analysen (bis 7,2 GB) und OCR-Hänger; Lernkarten `.apkg`-Import, Medien, Kartenvorlagen, Zeitzonenwechsel; erster echter Lauf des Windows-Installer-Workflows; „Dateiendungen ausblenden“. Fehlende Handtests (Lernkarten, Bubble-Verwaltung, Windows-Optik, PDF-Viewer) stehen weiter in den Übergaben. Unit-Tests laufen bewusst weiter gegen echte Nutzerdaten (AGENTS §7), keine Trennung des Testordners.

- **2026-12-11 – Modulansicht manuell anpassbar (Thread „Modulansicht manuell anpassbar machen“)**: Moritz: in der Modulansicht ließ sich nichts verschieben/anpassen. Umgesetzt auf **macOS und Windows**:
  - **Anordnung (`layout`)**: neues optionales Feld im Annotations-JSON (`Annotations/<moduleID>.json`, gleiches Format auf beiden Plattformen, IDs kleingeschrieben): `customSections[{id,title}]`, `sectionOrder[]`, `sectionTitles{}`, `hiddenSections[]`, `docSection{pfad→abschnitt}`, `docOrder{abschnitt→[pfade]}`, `docTitles{pfad→titel}`, `hiddenDocuments[]`. Reine Anzeige-Ebene (Index und Dateien bleiben unberührt), überlebt Neuanalysen (Abschnitte sind über die stabile Gruppen-ID, Dateien über den Pfad adressiert). Kern: Windows `core/layout.ts` (`applyLayout`, `moveDocument`, `moveSection`, `shift*`, `rename*`, `addCustomSection`, `removeSection`, `hide/restore*`, `resetOrder`), macOS `ModuleViewer/ModuleLayout.swift` (`ModuleLayoutLogic.apply` + `ModuleLayout`-Mutationen). `applyAnnotations` bzw. `AnnotationLogic.apply` wenden Themen-Anpassungen **und** Anordnung an; derselbe angewendete Index speist Seitenleiste, Lernzettel (Windows: `AppService.getStudyGuide`, macOS: `ModuleView`) und die Lernkarten-Erzeugung (`FlashSheets`).
  - **Bedienung**: Datei-Zeilen und Abschnittsköpfe sind ziehbar (Datei → Abschnitt = hinein; Datei → Datei = davor/dahinter; Abschnitt → Abschnitt = davor/danach), Rechtsklick auf Abschnitt/Datei (umbenennen, nach oben/unten, „Verschieben nach …“, „In neuen Abschnitt verschieben …“, „Aus der Zusammenfassung entfernen“, bei Abschnitten mit nur einer Datei auch die Datei-Aktionen), Optionen-Menü der Seitenleiste (Neuer Abschnitt, Entfernte Dateien/Abschnitte wieder einblenden, Reihenfolge/gesamte Anordnung zurücksetzen). Eigene Abschnitte dürfen leer sein (`LectureGroup.custom`/`isCustom`, nur Anzeige). „Weitere Dateien“ hat jetzt die feste ID `00000000-0000-0000-0000-0000000000ff` (Windows vorher `other-files`).
  - **Formelsammlung als Datei**: Lernzettel › „Formelsammlung im Modulordner ablegen“ schreibt `Formelsammlung <Modul>.md` (Windows `AppService.saveGuideToModule`, macOS `StudyGuideView.saveToModuleFolder`); nur auf Knopfdruck, nicht automatisch (Moritz' Frage dazu war offen; Annahme: nur manuell).
  - **Windows-Tray**: Fenster schließen blendet die App in den Infobereich aus, solange ein Stapel „Täglich erinnern“ an hat (`main.ts`); Beenden über das Tray-Menü. macOS unverändert (Fenster bleibt offen).
  - Verifiziert: Windows `npm run typecheck`, `npm test` (97 grün, neue `layout.test.ts` mit 8 Tests), `npm run build`, E2E unter xvfb (`smoke.cjs`: zwei Abschnitte anlegen, per echtem Drag & Drop umsortieren, umbenennen, löschen, Speicherung). **Nicht verifiziert:** macOS-Swift (ohne Compiler, siehe Übergabe), Bedienung von Hand auf Mac und Windows, Tray unter echtem Windows.
  - **Bewusst nicht gemacht / offen:** Themen (Unterpunkte) innerhalb einer Datei neu ordnen oder in andere Dateien verschieben (Themen hängen an Seiten; umbenennen/ausblenden/anlegen gab es schon); Dateien im Finder verschieben (nur Anzeige-Ebene); Artefakt-Anregungen (Modul-Wechsler, Seitenzahl-Blätterleiste, globale Suche) nicht übernommen; Lernkarten `.apkg`-Import/Medien/Kartenvorlagen/Zeitzonenwechsel, Speicherverlust bei langen Analyseläufen und OCR-Hänger, erster echter Release-Lauf mit Windows-Installer: unverändert offen (siehe „Offene Aufgaben“). Tests laufen weiterhin gewollt gegen echte lokale Daten (AGENTS.md §7), nicht getrennt.

- **2026-12-11 – Viewer-Ergänzungen (Phase 6, siehe Abschnitt oben)**: Pfeiltasten ←/→ blättern, Zoom (Leiste, Strg/⌘ +/−/0, Strg+Mausrad, Pinch), Textmarker, Stift, Radierer, Kommentare (kleines Symbol + Popover), Lesezeichen (Band auf der Seite, Symbole in der Seitenleiste, Tab „Lesezeichen“), Mitschriften (Import per Knopf/Rechtsklick/Drag & Drop, Panel neben der PDF), Titel umbenennen, eigene Abschnitte anlegen, Themen ausblenden; Cursor-Fix (`CaretFix`, Windows `caret-color`). Beide Plattformen im selben PR.
  - Verifiziert: Windows `npm run typecheck`, `npx vitest run` (12 neue Tests `annotations.test.ts`), `npm run build`, E2E unter xvfb (`e2e/smoke.cjs`: Zoom, Pfeiltasten, Textmarker, Stift, Radierer, Strg+Z, Kommentar, Lesezeichen, Lesezeichen-Tab, Abschnitt anlegen/umbenennen, Speicherung). macOS: Build grün, 129/129 Tests grün (neue `AnnotationTests`), gebaut auf Moritz' Mac per Remote Control.
  - **Nicht verifiziert (Übergabe an Moritz, macOS):** Bedienung in der echten App – Textmarker per Textauswahl, Stift/Radierer, Kommentar-Popover, Bookmark-Band/Pins, Drag & Drop einer Mitschrift auf die PDF, Pfeiltasten (lokaler Tastatur-Monitor), Pinch-Zoom, Rechtsklick-Menüs, Cursor-Fix (kommt der Cursor in Suchfeld/Notizen jetzt immer sichtbar?). Windows: native Ausführung unter Windows nicht geprüft (nur Container/xvfb); Textmarker auf Seiten ohne Textebene (reine Scans) markiert nichts – Radiergummi/Stift gehen.
- **2026-12-05 – Phase 1**: Grundgerüst, Datenmodelle, Persistenz, Ordner-Sync, Timer, Views (vorläufig), Tests angelegt.
- **2026-12-05 – Design-Antworten** für Phase 3 eingetragen.
- **2026-12-05 – Phase 3**: Glas-Pillen, Halo, Canvas-Physik, Zoom-Navigation, Raster, Fenster-Aufhellung; Moritz' erstes
  Test-Feedback (Haupt-Bubble = Uni-Ordner, Ablegen statt Zurückfedern, Timer oben links) eingearbeitet.
- **2026-12-05 – Phase 1 verifiziert**: Build + 16 Tests auf dem Mac grün, ohne Warnungen; App in /Applications installiert.
- **2026-12-05 – Phase 2**: Analyse-Engine, Sortierung, Klausurtermin + Kalender; auf dem Mac nach Merge mit main 60/60 Tests grün, ohne Warnungen.
- **2026-12-05 – Phase 5**: Klausurvorbereitung (Lernnotizen, Titel, Dateiarten, Aufgaben, Lernzettel, Lernkarten, KI-Feinschliff), 20 neue Tests.
- **2026-12-05 – Phase 4**: Modul-Viewer (Seitenleiste, PDF-Sprung, Split-Screen-Karte), Klausur-Pill + Editor, Timer-Pill oben rechts; 12 neue Tests. Auf dem Mac 72/72 Tests grün, App installiert.
- **2026-12-06 – Branch-Abgleich**: Alle 6 Thread-Branches (il1sgn, dr97el, m72u85, 2yojld, c3nixs, mmphix) haben 0 Commits vor main; PR #1–#9 gemergt, keine offenen PRs. Lokaler Mac-Checkout = origin/main, sauber. main ist der vollständige Stand.
- **2026-12-07 – Branch `xd0l5t` verifiziert** (Commit 8823219: „Alle Dateien analysieren“, nummerierte Vorlesungstitel,
  Inhaltsverzeichnis + Formel-/Inhaltsexport): auf dem Mac ohne Fixes gebaut, 101/101 Tests grün, 0 Warnungen, App aus diesem
  Stand nach /Applications installiert. Noch nicht in main. Sichtprüfung in der laufenden App steht aus.
- **2026-12-07 – Analyse-Button, Nummerierung, Sammlung**: Einstellungen › „Alle Dateien analysieren“ (`AnalysisCoordinator.analyzeEverything`, `overallProgress`); Abschnitte/Vorlesungsdateien mit erkannter Nummer als „3. Titel“ (`ModuleOutline.numbered`); Lernzettel-Seite „Inhaltsverzeichnis“ (`StudyGuide.contents`) + Export „Formeln & Inhalte“ (`StudyGuideExport.collectionMarkdown`). Formelsammlung existierte schon. 101/101 Tests grün. Offen: Moritz' Rückmeldung, ob die Sammlung zusätzlich als Datei im Modulordner angelegt werden soll.
- **2026-12-07 – Bubble-Feinschliff (Thread „Bubble-Design und Modulansicht überarbeiten“)**: Ebenen-Ansichten (ab Inhalt/Semester)
  zeigen jetzt **runde Glas-Bubbles** (`Views/Components/GridOrb.swift`: `GridOrbSizing` wählt Durchmesser nach Titel, Titel mehrzeilig und
  ungekürzt; `OrbWrapLayout` zentriert Reihen). Moritz wählte „Raster, ruhig“: **kein Schweben** im Raster, nur Hover-Anheben.
  **Abgehacktes Schweben auf dem Start-Canvas behoben**: Physik läuft über `DisplayClock` (CADisplayLink, bildschirmsynchron) statt
  `Task.sleep`-Schleife; das Schweben ist `IdleFloat` (reine Funktion der Zeit) und wird in einer `TimelineView(.animation)` auf Position
  und Verbindungslinien addiert (nicht mehr als wandernder Feder-Anker). `BubblePhysics.idleOffset` bleibt, wird aber nicht mehr genutzt.
  Modul-Seitenleiste: Trennlinien zwischen Abschnitten, Seitenzahlen nicht umbrechend.
  Mit PR #11 zusammengeführt (die „VL n“-Marke entfällt zugunsten nummerierter Titel). Offen: Notizen, weitere Termine/Vorleistungen.
- **2026-12-07 – Bubble-Stand auf dem Mac verifiziert**: nach Merge mit main (#11) 101/101 Tests grün, 0 Warnungen, App installiert. Per Squash direkt nach main (ohne PR: kein `gh` auf dem Mac, Browser nicht bei GitHub angemeldet). Sichtprüfung in der laufenden App steht aus.
- **2026-12-07 – Planung (Notizen + freie Termine)**: Neuer Modul-Bereich „Planung“ (⌘3, Umschalter Unterlagen | Lernzettel | Planung, immer sichtbar).
  Dateien: `Models/ModulePlan.swift` (`ModuleEvent`: Titel frei, Datum optional, Uhrzeit/Dauer/Ort/Notiz, `folderName`, `calendarEventIdentifier`;
  `ModulePlan`: Notizen + Termine, `Plans/<moduleID>.json`, getrennt vom Analyse-Index), `Planner/EventFolderManager.swift` (Ordner anlegen/umbenennen,
  Dateien zuordnen, Undo), `Planner/PlannerController.swift` (`model.planner`, 500 ms Autosave, Kalender-Export, Undo-Zustand),
  `Views/Planner/{PlannerView,EventCard,EventEditor}.swift`; `ExamEventDraft` hat neuen Init für freie Termine, `ExamCalendarExporter.export(_:existingIdentifier:)`.
  Entscheidungen (Moritz): Dateien **verschieben mit Rückgängig**. Meine Ergänzung: Dateien von außerhalb des Moduls werden **kopiert**, nie entfernt;
  Termin löschen entfernt nur den Eintrag (Ordner bleibt im Finder); Titeländerung benennt den Ordner um; Dateizuordnung stößt Neuanalyse an.
  Auf dem Mac 98/98 Tests grün, App installiert. Offen: Sichtprüfung in der App; Kommentarfeld je Termin = Feld „Notiz“ im Termin.
- **2026-12-07 – Windows-App + Release-Automation + Fehlerberichte**: Neue Electron-App in `windows/` mit allen bisherigen Funktionen (siehe Abschnitt „Windows-App“), GitHub-Workflows für Release-Downloads (macOS + Windows) mit automatischen Release Notes, anonyme Fehlerberichte (nach Rückfrage) in beiden Apps, README neu geschrieben (Ziel, Anleitung, Funktionsliste, Download).
- **2026-12-07 – Prüfung auf dem Mac vor dem Merge**: macOS 102/102 Tests, Release- und universeller Build ok; Windows 16/16 Tests, Typecheck, Build, Probelauf der Electron-App (auf macOS) und `dist:win` ok. Behoben: `windows/build/icon.png` fehlte (von `.gitignore`-Regel `Build/` verschluckt); Watcher-Test auf macOS rot; Fehlerberichte ließen Namen bei Pfaden mit Leerzeichen durch; Release baut macOS jetzt für arm64 + x86_64.
  Offen: Sichtprüfung der Mac-App; Test der Windows-Dateien auf echtem Windows; erster echter Release-Lauf; Repo ist privat (Downloads und Fehler-Tickets für Außenstehende nicht erreichbar); Unit-Tests laufen mit der App als Host gegen die echten Nutzerdaten (Datenordner für Tests trennen).

- **2026-12-07 – Analyse spart Ressourcen (Windows)**: „Alle Dateien analysieren“ überspringt unveränderte Dateien (Größe + Änderungsdatum), auch unlesbare, bis sie sich ändern; nur „Neu analysieren“ eines Moduls erzwingt alles. macOS-Seite folgt im Speicher-PR.
- **2026-12-07 – Analyse sparsamer (macOS)**: Ursache für Dauerlast bei jedem Start: Index speichert Daten ohne Sekundenbruchteile, `FileFingerprint` verglich exakt → 637 von 1660 Dateien neu analysiert. Jetzt auf ganze Sekunden abgeschnitten (0 von 1660). `autoreleasepool` je PDF-Seite und je Datei, große PDFs alle 200 Seiten neu geöffnet (`pagesPerDocumentInstance`). Speicherspitze (Messprogramm, echte Module): 2,9 → 1,1 GB (4893 Seiten), 1,5 → 0,8 GB (1658 Seiten), Laufzeit und Ergebnisse gleich. „Alle Dateien analysieren“ überspringt unveränderte Dateien (wie Windows #15). 105/105 Tests grün.
  Offen: einmaliger Hänger in Vision-OCR beim Messen (in zwei Wiederholungen nicht aufgetreten); Beschriftung in `windows/src/renderer/components/SettingsView.tsx` sagt noch „Liest alle Module komplett neu ein“.
- **2026-12-07 – PDFKit-Speicherverlust umgangen**: `PDFPage.attributedString` verliert massiv Speicher (`leaks` an der laufenden App: 3,9 GB, App-Footprint bis 6,9 GB). Jetzt `selection(for:).attributedString` (`PDFTextExtractor.attributedText(of:)`, 3276/3281 Seiten identisch). Messprogramm über 3 Module (7672 Seiten): ursprünglich 22,6 GB, nach Pools 3,4 GB, jetzt 1,35 GB; Ergebnisse gleich, ca. 8 % langsamer als ursprünglich.
  Offen: Ein Rest-Verlust bleibt in PDFKit. Falls nötig: PDF-Auslesen in einen eigenen Hilfsprozess legen, der regelmäßig neu startet.
- **2026-12-08 – AGENTS.md/CLAUDE.md**: Anweisungen von Moritz für alle KIs gesammelt (Parität macOS+Windows, Protokollpflicht, README, main, privat, SHA-256-Checkout, Datenschutz, Analyse nur für geänderte Dateien). Geprüft: macOS (`ModuleAnalysisEngine`: Fingerprint-Vergleich) und Windows (`analysis-service.ts`, `analyzeEverything` mit `full:false`) lesen bei „Alle Dateien analysieren“ nur neue/geänderte Dateien; Live-Überwachung und Start-Nachlesen nutzen denselben Vergleich. Nicht neu verifiziert auf dem Mac (nur Code gelesen).
- **2026-12-08 – Mac auf Stand main (7492d8e)**: Checkout aktualisiert, `install_local.sh --test` (105/105 Tests grün), App nach /Applications installiert. Verifiziert an der laufenden App: 0 von 1658 Dateien gelten beim Start als geändert (nur lesende Zählung), nach 90 s ca. 9 % CPU, 360 MB (Spitze 560 MB). Nicht verifiziert: Klick auf „Alle Dateien analysieren“ in der Oberfläche (per Unit-Test abgedeckt). Remote-Branches enthalten nichts, was in main fehlt, und können gelöscht werden.
  Offen: Rest-Speicherverlust bei sehr langen Analyseläufen (am 2026-12-07 bis 7,2 GB beobachtet, Ursache ungeklärt).
- **2026-12-08 – Windows: Abstürze bei OCR behoben (erster Test auf echtem Windows 11)**: Die installierte App stürzte beim Öffnen von Modulen mit Bildern oder gescannten Seiten ab (Ereignisanzeige: `0xC0000374`, Heap-Beschädigung in `ntdll.dll`). Zwei Ursachen in `windows/src/main/extraction.ts`, beide nur unter Electron, deshalb in `npm test` (reines Node) unsichtbar:
  1. tesseract.js erkennt Electron als eigene Umgebung (`env = "electron"`) und behandelt dann jeden `langPath` als URL → `node-fetch` scheitert an `C:\…` mit „Only absolute URLs are supported“. Ohne `errorHandler` wirft tesseract.js jeden Job-Fehler zusätzlich als unbehandelte Exception und beendet den Hauptprozess. Fix: Sprachdaten als Cache-Datei `<lang>.traineddata` (Inhalt bleibt gzip) und `cacheMethod: "readOnly"` → Lesen per `fs`; `errorHandler: () => {}` (Fehler kommt weiter als abgelehntes Promise an); Worker-Promise wird nach Fehlschlag zurückgesetzt.
  2. `ocrPDFPage` renderte auf einen selbst erzeugten `@napi-rs/canvas` (`canvasContext` + `canvas`) → reproduzierbar `0xC0000374` (z. B. eine GoodNotes-Mitschrift). Fix: Canvas über `doc.canvasFactory` von pdf.js anlegen und danach freigeben.
  Nur Windows (macOS nutzt PDFKit/Vision, nicht betroffen). Verifiziert unter Windows 11: Typecheck, 16/16 Tests, Extraktion mit OCR über 506 echte Studiendateien ohne Absturz (104 davon mit OCR; 10 sauber übersprungen: `__MACOSX`/`._*`-Reste, ein ungültiges DOCX), Installer gebaut, App installiert und gestartet. Nicht verifiziert: Lauf in der CI.
  Hinweise für Windows-Builds lokal: npm ≥ 11 blockiert Install-Skripte (`npm install-scripts approve electron esbuild`); `electron-builder` braucht für `winCodeSign` Symlink-Rechte (Entwicklermodus) oder einen vorab entpackten Cache.
- **2026-12-08 – Zoom auf dem Start-Canvas, Uni-Ordner trennen, App zurücksetzen (beide Apps, Timo/Windows)**:
  - **Zoom:** Mausrad zoomt zur Mausposition (30–250 %), Ziehen auf freier Fläche verschiebt die Ansicht, Leiste unten rechts (− / Prozent = 100 % / + / „Alles zeigen“), Strg/⌘ + / − / 0, Rechtsklick auf freie Fläche: „Alle Bubbles zeigen“, „Zoom auf 100 %“. Timer, Einstellungen und Titel bleiben fest stehen. Zoomstufe und Ausschnitt werden in den Einstellungen gespeichert (`canvasView`: Zoom + Verschiebung relativ zur Fenstergröße). macOS zusätzlich: Pinch zoomt, Trackpad-Wischen verschiebt.
    Windows: `src/renderer/lib/viewport.ts` (reine Mathematik), `components/CanvasView.tsx` (Zoom-Ebene `.world` per CSS-Transform), `styles.css` (`.zoom-bar`), `core/types.ts` (`canvasView`). macOS: `Views/Canvas/CanvasViewport.swift` (gleiche Mathematik, `CanvasViewState`), `StartCanvasView.swift` (Zoom-Ebene per `scaleEffect`/`offset`, `MagnifyGesture`, `NSEvent`-Monitor für Mausrad und ⌘-Tasten, `ZoomBar`), `Models/AppSettings.swift` (`canvasView`). Die Physik rechnet weiter in Weltkoordinaten bei 100 %; Gesten werden über `toWorld` umgerechnet.
  - **Uni-Ordner trennen** (Rechtsklick Haupt-Bubble, Einstellungen › Zurücksetzen): löst die Verknüpfung, entfernt die automatisch erzeugten Bubbles, eigene Bubbles bleiben, Haupt-Bubble heißt wieder „Unterlagen“. Entscheidung Timo: **Stand merken.** Die IDs der entfernten Bubbles werden je Ordnerpfad gemerkt (relativer Pfad → ID); beim erneuten Verknüpfen desselben Ordners bekommen die Bubbles ihre alten IDs zurück, damit `Indexes/`, `Progress/` und `Plans/<id>.json` wieder passen (diese Dateien bleiben beim Trennen liegen). Pfadvergleich ohne Groß-/Kleinschreibung und abschließende Trenner.
    Windows: `core/detach.ts` (`detachFolder`, `rememberDetached`, `rootKey`), `core/sync.ts` (`mergeScan(..., reuse)`), `main/app-service.ts` (`detachFolder`, `Detached.json`). macOS: `Models/DetachedFolders.swift` (`DetachedFolders`, `BubbleGraph.detachFolder`), `Sync/GraphSynchronizer.swift` (`merge(..., reuse:)`), `App/AppModel.swift` (`detachFolder`, `detached.json`), Kontextmenü in `Views/Components/BubbleEditing.swift` (`.confirmDetach`, gemeinsame Texte `ResetTexts`).
  - **App komplett zurücksetzen** (Einstellungen › Zurücksetzen, mit Rückfrage): löscht alles im Datenordner und startet neu; Dateien in den Uni-Ordnern bleiben unberührt. Während des Zurücksetzens wird nichts mehr gespeichert. Windows: `resetApp` in `app-service.ts`, Neustart über `app.relaunch()`. macOS: `AppModel.resetApp` (stoppt Watcher und Analyse über `AnalysisCoordinator.stopAll`, löscht den Ordnerinhalt, Shell-Helfer wartet auf das Ende der App, leert den Ordner noch einmal und öffnet die App neu).
  - **Alter Stand mit verwaisten Bubbles:** Die frühere Funktion „Verknüpfung lösen“ hat nur die Haupt-Bubble entknüpft; die erzeugten Bubbles hingen weiter am Ordner (so bei Timo vorgefunden). Trennen erfasst deshalb neben der eigenen Ordner-Verknüpfung auch die Wurzeln automatisch erzeugter Unter-Bubbles (Windows `detachableRoots`, macOS `BubbleGraph.detachableBookmarks`). Der Menüeintrag erscheint auch in diesem Zustand.
  - Tests: Windows `tests/viewport.test.ts` (5), `tests/detach.test.ts` (5), Typecheck grün, 26/26 Tests grün. macOS `UniSheetsTests/ZoomAndDetachTests.swift` (9 Tests, gleiche Fälle).
  - **Nicht verifiziert:** der gesamte Swift-Teil (auf Windows ohne Compiler geschrieben, siehe „Übergaben“). Windows-Sichtprüfung siehe nächster Eintrag.
- **2026-12-08 – Windows: Sichtprüfung Zoom/Trennen/Zurücksetzen (installierte App, Windows 11)**: Getestet mit einer Kopie des Datenordners (`UNISHEETS_DATA_DIR`), echte Daten unberührt.
  - Verifiziert: „Alles zeigen“ passt alle Bubbles ein (68 %); Mausrad zoomt zur Mausposition; Ziehen auf freier Fläche verschiebt. Rechtsklick Haupt-Bubble › „Uni-Ordner trennen …“ mit Rückfrage → Bubbles weg, Haupt-Bubble „Unterlagen“, `Detached.json` mit 185 gemerkten IDs. Denselben Ordner neu verknüpft → alle 189 vorherigen IDs wieder im Graph, 185 Pfade mit identischer ID, 0 Abweichungen; `Detached.json` danach leer. Einstellungen › „App komplett zurücksetzen“ → Datenordner leer, App startet neu (Zoom 100 %, nur „Unterlagen“), Umgebungsvariable bleibt beim Neustart erhalten. Uni-Ordner unverändert.
  - Nebenbefund: Vier Analysen (`Indexes/`) in Timos Daten gehören zu keiner Bubble mehr, schon vor diesem Test (Altlast der früheren „Verknüpfung lösen“ + Neuverknüpfen ohne ID-Wiederverwendung). Nicht automatisch bereinigt.
  - **Offen (Windows, vorbestehend):** Nach dem Verknüpfen hängt das Fenster ca. 40 s („Keine Rückmeldung“). Ursache: pdf.js-Extraktion läuft ohne Worker im Electron-Hauptprozess (`main/extraction.ts`) und blockiert dessen Ereignisschleife. Lösung: Analyse in einen `utilityProcess` auslagern. Nicht Teil dieses Schritts.
  - Kleinigkeiten: Die Knöpfe „Trennen …“ / „Zurücksetzen …“ in den Einstellungen brechen das „…“ in eine zweite Zeile um. Der Hinweis „Verknüpfe deinen Uni-Ordner …“ erscheint auch, wenn nur alte, verwaiste Bubbles da sind (Altverhalten).
  - Nicht verifiziert: Strg + / − / 0 und Speichern der Zoomstufe nach Neustart (per Unit-Test abgedeckt), Rechtsklick-Menü auf freier Fläche.
- **2026-12-08 – macOS-Prüfung Zoom/Trennen/Zurücksetzen (Moritz' Mac)**: `main` (mit #17) in den Branch gemergt; einziger Konflikt war `PROGRESS.md`. Swift-Teil ohne Änderungen am Code: Build ohne Fehler und Warnungen in Swift-Dateien, 114/114 Tests grün. Windows-Teil auf dem Mac: Typecheck, 26/26 Tests und Build grün. App aus dem Branch nach `/Applications` installiert und geprüft (Details unter „Übergaben“). Trennen und Zurücksetzen nicht auf echten Daten ausgeführt; Graph, Bookmarks und Analysen danach unverändert.
- **2026-12-08 – Regel verschärft (Moritz)**: AGENTS.md §1/CLAUDE.md: Features müssen simultan auf macOS und Windows funktionieren und fertig sein, keine Ausnahmen; ein Feature gilt erst als fertig, wenn beide Plattformen es haben.
- **2026-12-08 – Zoom auf dem Start-Canvas, Uni-Ordner trennen, App zurücksetzen (beide Apps, Timo/Windows)**:
  - **Zoom:** Mausrad zoomt zur Mausposition (30–250 %), Ziehen auf freier Fläche verschiebt die Ansicht, Leiste unten rechts (− / Prozent = 100 % / + / „Alles zeigen“), Strg/⌘ + / − / 0, Rechtsklick auf freie Fläche: „Alle Bubbles zeigen“, „Zoom auf 100 %“. Timer, Einstellungen und Titel bleiben fest stehen. Zoomstufe und Ausschnitt werden in den Einstellungen gespeichert (`canvasView`: Zoom + Verschiebung relativ zur Fenstergröße). macOS zusätzlich: Pinch zoomt, Trackpad-Wischen verschiebt.
    Windows: `src/renderer/lib/viewport.ts` (reine Mathematik), `components/CanvasView.tsx` (Zoom-Ebene `.world` per CSS-Transform), `styles.css` (`.zoom-bar`), `core/types.ts` (`canvasView`). macOS: `Views/Canvas/CanvasViewport.swift` (gleiche Mathematik, `CanvasViewState`), `StartCanvasView.swift` (Zoom-Ebene per `scaleEffect`/`offset`, `MagnifyGesture`, `NSEvent`-Monitor für Mausrad und ⌘-Tasten, `ZoomBar`), `Models/AppSettings.swift` (`canvasView`). Die Physik rechnet weiter in Weltkoordinaten bei 100 %; Gesten werden über `toWorld` umgerechnet.
  - **Uni-Ordner trennen** (Rechtsklick Haupt-Bubble, Einstellungen › Zurücksetzen): löst die Verknüpfung, entfernt die automatisch erzeugten Bubbles, eigene Bubbles bleiben, Haupt-Bubble heißt wieder „Unterlagen“. Entscheidung Timo: **Stand merken.** Die IDs der entfernten Bubbles werden je Ordnerpfad gemerkt (relativer Pfad → ID); beim erneuten Verknüpfen desselben Ordners bekommen die Bubbles ihre alten IDs zurück, damit `Indexes/`, `Progress/` und `Plans/<id>.json` wieder passen (diese Dateien bleiben beim Trennen liegen). Pfadvergleich ohne Groß-/Kleinschreibung und abschließende Trenner.
    Windows: `core/detach.ts` (`detachFolder`, `rememberDetached`, `rootKey`), `core/sync.ts` (`mergeScan(..., reuse)`), `main/app-service.ts` (`detachFolder`, `Detached.json`). macOS: `Models/DetachedFolders.swift` (`DetachedFolders`, `BubbleGraph.detachFolder`), `Sync/GraphSynchronizer.swift` (`merge(..., reuse:)`), `App/AppModel.swift` (`detachFolder`, `detached.json`), Kontextmenü in `Views/Components/BubbleEditing.swift` (`.confirmDetach`, gemeinsame Texte `ResetTexts`).
  - **App komplett zurücksetzen** (Einstellungen › Zurücksetzen, mit Rückfrage): löscht alles im Datenordner und startet neu; Dateien in den Uni-Ordnern bleiben unberührt. Während des Zurücksetzens wird nichts mehr gespeichert. Windows: `resetApp` in `app-service.ts`, Neustart über `app.relaunch()`. macOS: `AppModel.resetApp` (stoppt Watcher und Analyse über `AnalysisCoordinator.stopAll`, löscht den Ordnerinhalt, Shell-Helfer wartet auf das Ende der App, leert den Ordner noch einmal und öffnet die App neu).
  - **Alter Stand mit verwaisten Bubbles:** Die frühere Funktion „Verknüpfung lösen“ hat nur die Haupt-Bubble entknüpft; die erzeugten Bubbles hingen weiter am Ordner (so bei Timo vorgefunden). Trennen erfasst deshalb neben der eigenen Ordner-Verknüpfung auch die Wurzeln automatisch erzeugter Unter-Bubbles (Windows `detachableRoots`, macOS `BubbleGraph.detachableBookmarks`). Der Menüeintrag erscheint auch in diesem Zustand.
  - Tests: Windows `tests/viewport.test.ts` (5), `tests/detach.test.ts` (5), Typecheck grün, 26/26 Tests grün. macOS `UniSheetsTests/ZoomAndDetachTests.swift` (9 Tests, gleiche Fälle).
  - **Nicht verifiziert:** der gesamte Swift-Teil (auf Windows ohne Compiler geschrieben, siehe „Übergaben“). Windows-Sichtprüfung siehe nächster Eintrag.
- **2026-12-08 – Windows: Sichtprüfung Zoom/Trennen/Zurücksetzen (installierte App, Windows 11)**: Getestet mit einer Kopie des Datenordners (`UNISHEETS_DATA_DIR`), echte Daten unberührt.
  - Verifiziert: „Alles zeigen“ passt alle Bubbles ein (68 %); Mausrad zoomt zur Mausposition; Ziehen auf freier Fläche verschiebt. Rechtsklick Haupt-Bubble › „Uni-Ordner trennen …“ mit Rückfrage → Bubbles weg, Haupt-Bubble „Unterlagen“, `Detached.json` mit 185 gemerkten IDs. Denselben Ordner neu verknüpft → alle 189 vorherigen IDs wieder im Graph, 185 Pfade mit identischer ID, 0 Abweichungen; `Detached.json` danach leer. Einstellungen › „App komplett zurücksetzen“ → Datenordner leer, App startet neu (Zoom 100 %, nur „Unterlagen“), Umgebungsvariable bleibt beim Neustart erhalten. Uni-Ordner unverändert.
  - Nebenbefund: Vier Analysen (`Indexes/`) in Timos Daten gehören zu keiner Bubble mehr, schon vor diesem Test (Altlast der früheren „Verknüpfung lösen“ + Neuverknüpfen ohne ID-Wiederverwendung). Nicht automatisch bereinigt.
  - **Offen (Windows, vorbestehend):** Nach dem Verknüpfen hängt das Fenster ca. 40 s („Keine Rückmeldung“). Ursache: pdf.js-Extraktion läuft ohne Worker im Electron-Hauptprozess (`main/extraction.ts`) und blockiert dessen Ereignisschleife. Lösung: Analyse in einen `utilityProcess` auslagern. Nicht Teil dieses Schritts.
  - Kleinigkeiten: Die Knöpfe „Trennen …“ / „Zurücksetzen …“ in den Einstellungen brechen das „…“ in eine zweite Zeile um. Der Hinweis „Verknüpfe deinen Uni-Ordner …“ erscheint auch, wenn nur alte, verwaiste Bubbles da sind (Altverhalten).
  - Nicht verifiziert: Strg + / − / 0 und Speichern der Zoomstufe nach Neustart (per Unit-Test abgedeckt), Rechtsklick-Menü auf freier Fläche.
- **2026-12-08 – Windows: Analyse im eigenen Prozess (Fenster hängt nicht mehr)**: Extraktion (pdf.js, tesseract.js, jszip) und `buildDocument` laufen jetzt in einem Electron-`utilityProcess` statt im Hauptprozess. Damit ist der offene Punkt „Fenster hängt ca. 40 s nach dem Verknüpfen“ erledigt.
  - Neue Dateien: `windows/src/main/extraction-jobs.ts` (Aufträge `extract` und `analyzeFile` = Extraktion + `buildDocument`, liefert Dokument + Textzeilen für die Klausurtermin-Suche), `extraction-worker.ts` (Einstieg des utilityProcess, arbeitet Aufträge nacheinander ab), `extraction-client.ts` (startet den Prozess beim ersten Auftrag, beendet ihn nach 60 s Leerlauf, startet ihn nach einem Absturz neu, beendet ihn bei einem Auftrag über 15 min). Ohne Electron (vitest) laufen die Aufträge direkt im Prozess.
  - `analysis-service.ts` nutzt `analyzeFile`, `app-service.ts` (Prüfungsplan) und `main.ts` den Client; `extraction.ts` ist unverändert, der OCR-Fix aus #17 (`cacheMethod: "readOnly"`, `errorHandler`, `doc.canvasFactory`) bleibt.
  - Stolperstein: pdf.js hält jeden Electron-Prozess mit `process.type !== "browser"` für einen Browser und scheitert mit „document is not defined“. Der Worker setzt `process.type` deshalb vor dem Laden von pdf.js auf `"browser"`. Außerdem beendet er sich, wenn der Hauptprozess nicht mehr läuft.
  - Verifiziert (Windows 11): `npm run typecheck` grün, `npx vitest run` 27/27 (neuer Test für `analyzeFile`), `npm run dist:win` mit `CSC_IDENTITY_AUTO_DISCOVERY=false` gebaut. Messung mit `release/win-unpacked/Uni-Sheets.exe` und einer Kopie des Datenordners (`UNISHEETS_DATA_DIR`, Indizes gelöscht, Uni-Ordner mit ca. 450 Dokumenten neu verknüpft und synchronisiert), IPC-Ping `getState` alle 200 ms über 90 s: Median 7 ms, Maximum 112 ms, kein Aufruf über 1 s; 14 Dateien analysiert, 0 Fehler, OCR funktioniert. Zum Vergleich die bisher installierte Version unter gleichen Bedingungen: Aussetzer bis über 120 s. Nach regulärem Schließen bleiben keine Prozesse übrig.
  - Nicht verifiziert: Installation über den NSIS-Installer (getestet wurde der identische Inhalt aus `win-unpacked`), E2E-Rauchtest (`e2e/smoke.cjs` braucht xvfb/Linux), vollständiger Durchlauf aller ~450 Dateien. macOS braucht keine Änderung: Dort läuft die Analyse schon außerhalb des Main-Threads (`AnalysisCoordinator.swift`, `Task.detached`); nur im Code nachgesehen, nicht auf dem Mac geprüft. Das Verhalten beider Apps ist damit gleich (Fenster bleibt während der Analyse bedienbar).
- **2026-12-08 – Ordnerhierarchie wie auf der Platte, Leiste verdeckt keine Bubbles mehr (beide Apps, Timo/Windows)**:
  - **Ursache der flachen Ansicht:** Die App hat nichts flach hochgezogen. In Timos `Documents\Studium` liegen nach dem Umzug in Semester-Ordner 23 versteckte System-Junctions auf die alten Pfade (`Studium\Thermo` → `4. Semester\Thermo` usw.), dazu CAD und Automobilproduktion noch echt, aber versteckt, oben (im Semester steht je eine sichtbare Junction darauf). Der Explorer blendet sie aus, der Scanner hat sie wie normale Ordner gelesen. Sync, Klassifizierung und Gruppierung arbeiten korrekt hierarchisch.
  - **Entscheidungen Timo (Rückfragen):** versteckte Einträge überspringen, sichtbare Junctions verfolgen; alte flache Auto-Bubbles automatisch entfernen (umbenannte oder manuell ergänzte bleiben, dann „fehlt“); Leiste als eigene Zeile, Inhalt darunter; lose Dateien wie bisher.
  - Windows: `core/scanner.ts` (`HiddenCheck`, `windowsHiddenCheck`, `hiddenPaths`), `core/sync.ts` (`removed`, `onlyAutoGenerated`), `core/types.ts`, `main/app-service.ts` (Phasen der entfernten IDs leeren, Log `x<n>`). Kosten: ein `cmd`-Aufruf je Scan (~0,4 s für Timos Studium-Ordner) plus einer je verfolgter Junction.
  - macOS: `Sync/FolderScanner.swift` (ohne `.skipsHiddenFiles`, versteckte Einträge selbst gefiltert und gemerkt, Symlinks auf Ordner werden verfolgt), `Sync/GraphSynchronizer.swift` (`removed`), `App/AppModel.swift` (Warteschlange/Cache der entfernten IDs leeren, Navigation reparieren).
  - **Leiste:** Windows `.grid-view` zentrierte mit `align-content: center` bei `overflow: auto`; bei Überlauf wurde die erste Reihe oben abgeschnitten und war nicht erreichbar. Jetzt `safe center` (zentriert nur, solange alles passt). macOS `BubbleGridView`: Leiste lag als Overlay über der ScrollView, Bubbles liefen beim Scrollen darunter; jetzt beginnt die ScrollView 64 pt tiefer und ist abgeschnitten (`clipped`).
  - Tests: Windows `tests/hierarchy.test.ts` (4, darunter ein Windows-Test mit echtem `attrib +h` und Umlauten), `npm run typecheck` grün, `npx vitest run` 31/31 grün. macOS `UniSheetsTests/FolderSyncTests.swift` (1 neuer Test).
  - Verifiziert (Windows 11, `release/win-unpacked/Uni-Sheets.exe`, Kopie des Datenordners über `UNISHEETS_DATA_DIR`): Uni-Ordner `Studium` neu verknüpft → oben nur 1.–5. Semester, Allgemein, Praxissemester (Graph von 189 auf 40 Bubbles); „5. Semester“ zeigt die 8 Module inkl. Automobilproduktion (über die sichtbare Junction); Leiste verdeckt in der Ebene nichts. `npm run dist:win`: `win-unpacked` gebaut, der NSIS-Schritt (`makensis`) hing und brach mit `ERR_ELECTRON_BUILDER_CANNOT_EXECUTE` ab (nicht durch diese Änderung).
  - **Nicht verifiziert:** echter Überlauf in der Windows-Ebene (Fenster-Mindestgröße reicht bei Timos Daten nicht für Überlauf; Verhalten von `safe center` nur aus der CSS-Spezifikation), Swift-Teil komplett (ohne Compiler), Installer.
- **2026-12-08 – Absicherung für PRs (Moritz)**: Repo bleibt öffentlich (Timo arbeitet mit). `ci.yml` jetzt mit vier Prüfungen (Windows, macOS, Pflege, Datenschutz), `scripts/ci/check-pflege.sh` + `check-privat.sh`, PR-Vorlage, CODEOWNERS (Mooritz1), `docs/ruleset-empfehlung.md` (Ruleset trägt Moritz selbst in GitHub ein). Repo-Scan: keine Nutzerdaten/Secrets/persönlichen Pfade in Dateien (Test-Fixtures mit erfundenen Pfaden ausgenommen). macOS-Job der CI noch nicht gelaufen/verifiziert.
- **2026-12-09 – Mac-Fenster, Übertragungsdatei, GitHub-Vorschläge (macOS + Windows)**:
  - macOS: `applicationShouldTerminateAfterLastWindowClosed` liefert `false`; Fenster schließen beendet die App nicht mehr (⌘Q beendet, Dock-Klick öffnet neues Fenster). Windows beendet sich weiter beim Schließen (dort übliche Konvention, bewusst nicht angeglichen; Tray-Betrieb wäre eine eigene Entscheidung).
  - Übertragungsdatei `.unisheets` (Format: `docs/transfer-format.md`): Raw-Deflate-JSON mit Kopfzeile; enthält Bubble-Aufbau (Wurzeln nur als Ordnername + relative Pfade), portable Einstellungen, Lernstand, Planung, manuellen Modus und Klausurtermin je Modul; **keine** Pfade, Dateiinhalte, Indizes, Kalender-IDs. Import: Bestätigung, Ordnerwahl je Wurzel (Abbrechen = unverknüpft), Sicherung nach `Backups/vor-import-<Zeit>`, Struktur ersetzen, Sync + Neu-Analyse. Code: Windows `core/transfer.ts` + `AppService.exportTransfer/importTransfer` (+ `Platform.saveBinary/confirm`, API in `shared/api.ts`), macOS `Models/TransferFile.swift`, `App/AppModel+Transfer.swift`, `BubbleGraph.imported`, `StudyController/PlannerController.replace`. UI: Einstellungen › „Übertragen“ (beide Apps). Tests: `windows/tests/transfer.test.ts`, `transfer-service.test.ts` (grün), Swift `TransferFileTests` (nicht ausgeführt).
  - GitHub-Zielsetzung: Issue-Vorlagen (`.github/ISSUE_TEMPLATE/verbesserungsvorschlag.yml`, `fehler.yml`, `config.yml`), Label `vorschlag` als eigene Kategorie in `.github/release.yml`, Einstellungen › „Verbesserung vorschlagen“ (beide Apps, öffnet nur die Vorlage im Browser), Abschnitt in README und neuer Abschnitt 9 in AGENTS.md (Ablauf: Issues sichten, umsetzen mit `Closes #`, Release Notes).
  - **Verifiziert:** Windows Typecheck, 33 Tests (1 übersprungen), Build. **Nicht verifiziert:** alle Swift-Änderungen (kein Compiler), das Label `vorschlag` muss im Repo noch angelegt werden (Moritz oder beim ersten Issue; Vorlage legt es nicht selbst an).
- **2026-12-11 – Lernkarten wie Anki (Windows + macOS)**: komplette Neuentwicklung, Details im Abschnitt „Lernkarten (Anki-artig)“. Neu: Anki-Scheduler mit Lernschritten/Tageslimits, Stapel und Gruppen mit eigenem Titel, Lückentext, Karten-Browser mit Suche, Statistik, Import/Export, Erinnerungen, Lesezeichen-Tab (liest `marks.json`), versteckter KI-Import, Lernkarten-Bubble per Rechtsklick, Qualitätsfilter für erzeugte Karten, Übertragungsdatei enthält die Karten. Lernzettel-Seite „Lernkarten“ auf Modul-Stapel umgestellt (Leitner-Oberfläche entfernt). **Verifiziert:** Windows Typecheck, 55 Tests (davon 22 neue Karten-Tests), Build, E2E `e2e/cards.cjs` und `e2e/smoke.cjs` im echten Electron. **Nicht verifiziert:** alle Swift-Änderungen (kein Compiler im Container; die CI baut und testet macOS), Erinnerungen als echte Systembenachrichtigung auf beiden Plattformen, Lesezeichen-Tab mit echten Daten (Viewer-Thread).
- **2026-12-11 – Bubble-Verwaltung (Thread „Ordnerstruktur, Canvas und Bubble-Verwaltung“, Teil 1)**: Alle Bubbles einer Ebene gleich groß; Tag unter dem Namen (automatisch/aus/eigener Text) auf beiden Plattformen; Sortierung je Ebene (`ChildSortMode`: name, nameDescending, kind, newest, manual); Drag & Drop (Mitte = in Ordner/Semester verschieben, Rand = einsortieren, schaltet auf manuell); „Aus Uni-Sheets entfernen“ = **Ausblenden** (`isHidden`, Analysen/Notizen bleiben) mit Rückfrage inkl. „Nicht wieder anzeigen“ (`confirmBubbleRemoval`), „Entfernte Bubbles wiederholen“ per Rechtsklick auf freie Fläche, „Endgültig löschen“ nur für virtuelle Bubbles.
  - Modell (beide gleich): `BubbleNode.isHidden/sortMode/tag`. Windows `core/graph.ts` (`sortBubbles`, `tagLabel`, `reorder`, `setHidden`, `canDropInto`), `core/sync.ts` (Lookup **graph-weit** nach `(rootPath, relativePath)`, damit verschobene/entfernte Auto-Bubbles nicht neu angelegt werden), `renderer/lib/bubbleOps.ts`, `GridView.tsx`, `bubbleMenu.tsx`, `ui.tsx` (`confirmWithOptOut`). macOS `Models/BubbleNode.swift`, `BubbleGraph.swift`, `GraphSynchronizer.swift` (gleiche Regel), `AppModel.swift` (`hide/restore/setSortMode/reorder/moveBubble/setTag`), `BubbleEditing.swift`, `GridOrb.swift`, `SettingsView.swift`.
  - Tests: Windows `tests/bubbles.test.ts` (6), `npm run typecheck` grün, `vitest` 36/36 grün. macOS `BubbleManagementTests` (5) gespiegelt, **nicht ausgeführt**.
  - **Nicht verifiziert:** gesamter Swift-Teil (ohne Compiler), Drag & Drop in der echten Windows-Oberfläche (nur Typecheck + Kern-Tests).
  - **Noch offen in diesem Thread (Folge-PRs):** Canvas zum groben Vorgeben der Organisation, Ordnerhierarchie erkennen/anpassen, „ab wann Inhalte direkt zeigen“ (z. B. Praxissemester → Mercedes), Dateiendungen ausgeblendet, Semester-Abgrenzung (Fahrzeugelektrik), Struktur von null in der App anlegen, mehr Rechtsklick-Optionen im Modul-Screen, Dateien in der Modul-Zusammenfassung entfernen/verschieben.
- **2026-12-11 – Windows optisch an macOS angeglichen (Thread „Windows-App optisch an macOS angleichen“)**:
  - **Symbole:** neue `windows/src/renderer/icons.tsx` (dünne Linien-Symbole als Ersatz für SF-Symbols, `nodeIcon` = Port von `BubbleNode.symbol`, Dateien nach Endung, ). Canvas-Orbs und Ebenen-Raster zeigen Symbol über Titel, Tag klein darunter (Tag über `tagLabel`, manuell einstellbar durch die Bubble-Verwaltung).
  - **Startseite wie macOS:** großer Titel „Uni-Sheets“ mit Halo oben Mitte, Haupt-Bubble unter dem Titelband mit Fächer der Ordner darunter (Port von `CanvasLayout.anchors`: `defaultOffsets(items, size, mainAnchor)` in `lib/scene.ts`), Orb-Größen wie `PillSize.orbDiameter` (138/102/84), Timer-Bubble oben links mit Start-/Pause-Knopf und Restzeit, Einstellungen unten links, Pfad-Leiste mit Buch-Symbol und Zurück-Pfeil. Die Zeit-Pille oben rechts erscheint nur noch im Modul-/Datei-Viewer (wie auf macOS). Die Startseite reicht bis unter die Leiste (`.view.fullbleed`, Leiste lässt Klicks durch).
  - **Ebenen-Raster:** Überschrift mit Halo und Pfad, runde Bubbles (alle gleich groß, siehe Bubble-Verwaltung), unten links Pille „Einstellungen“.
  - **Timer-Bubble (und Einstellungen) frei beweglich:** Position wird normalisiert (0…1) in `canvasPosition` gespeichert, Standardplatz bleibt die Ecke. E2E prüft das Verschieben.
  - **Clipping behoben:** Standard-Positionen werden in den freien Bereich geklemmt (`MIN_TOP` 96 px, Rand 20 px); Ziehen klemmt oben ebenfalls (vorher 56 px, Bubbles liefen unter Titel/Leiste). Neuer Test `tests/scene.test.ts` (Fenster 980×640 bis 1920×1080, 14 Ordner + tiefere Ebene).
  - Verifiziert (Container): `npm run typecheck`, `npx vitest run` (alle grün), E2E unter xvfb mit Screenshots (Start, Raster, Modul, Timer-Verschieben). **Nicht verifiziert:** native Windows-Ausführung. macOS unverändert (Referenz).
- **2026-12-11 – Klausurtermin- und Begriffserkennung (Thread „Klausurtermin- und Begriffserkennung verbessern“)**: Beide Plattformen.
  - **Ursachen Klausurtermin:** (1) Der Prüfungsplan liegt im Semesterordner, die Analyse las nur Dateien im Modulordner. (2) Tabellenzeilen zerfallen in PDF-Text/OCR in Zellen, Modulname und Datum standen in verschiedenen Zeilen. (3) Auto-Übernahme verlangte ein Schlüsselwort in der Datumszeile (Planzeilen haben keins). (4) Modulname nur als exakter Token (kein „Fahrzeug-elektrik“, kein Kürzel). (5) Swift und TS bewerteten unterschiedlich.
  - **Neu:** `candidates(... planFile)` ordnet Zeilen ohne Datum dem nächsten Datum zu (≤ 3 Zeilen), Modulabgleich mit Wortteilen/Trennstrichen/Initialen, Plan-Dateien (Name enthält Klausur/Prüfung/Termin/Plan …) brauchen kein Schlüsselwort, dafür muss der Modulname passen (Termin eines anderen Moduls wird abgewertet), Wiederholungsklausur schlägt den Erstversuch nicht, Anmeldefristen −0,6. `confidentCandidate` liefert nur sichere Treffer. Windows `core/exam.ts`, Swift `Analysis/Exam/ExamDateExtractor.swift` (`ModuleNameMatcher`).
  - **Plan-Suche:** `ModuleIndex.examScan` (optional, Pfad + Größe + Datum) merkt gelesene Dateien; gesucht wird nur, solange kein Termin gesetzt ist (manuelle Termine/Entfernen bleiben unangetastet), in den zwei Ordnern über dem Modul, nicht rekursiv, Plan-Dateinamen + Bilder, max. 6 je Ordner, Text-Cache (4 Pläne) damit ein Plan nicht je Modul neu per OCR gelesen wird. Windows `main/analysis-service.ts` (`scanPlanFiles`), macOS `ModuleAnalysisEngine.unscannedPlanFiles` + `PlanTextCache`.
  - **Begriffe:** neuer Filter `isNoiseTerm`/`isCaptionLine` (Windows `core/analysis/noise.ts`, Swift `Analysis/Language/TermNoise.swift`): Verweise („Abb. 1“, „Tabelle 2.3“, „Folie 5“), Beschriftungen („Beispiel:“, „Hinweis“, „Quelle“), Nummern, römische Zahlen, Links, Füllwörter. Wirkt in Definitionserkennung (Bildunterschriften sind keine Definition mehr, das war die Ursache für „Abb.1“ als Begriff), Schlüsselbegriffen, Stoppwortliste (Lecture-Noise jetzt auch in TS) und beim Lesen alter Indizes (Lernzettel, Schwerpunkte, Lernkarten).
  - `INDEX_SCHEMA_VERSION`/`ModuleIndex.currentSchemaVersion` = 3 → alle Module werden einmal neu analysiert. Wichtig für den Lernkarten-Thread: Begriffe/Definitionen kommen jetzt gefiltert aus `notes.definitions` und `keywords`.
  - Tests: Windows `tests/exam-terms.test.ts` (10), `npx vitest run` 42/42 (inkl. Integrationstest mit OCR), Typecheck grün. macOS `UniSheetsTests/ExamPlanAndTermsTests.swift` (8, Spiegel der TS-Tests).
  - **Nicht verifiziert:** Swift komplett (ohne Compiler), echter Klausurplan von Moritz (nur synthetische Daten; die Heuristik ist darauf getrimmt, nicht an echten Plänen getestet), Plan-Suche in der laufenden Electron-App (der Integrationstest `windows/tests/exam-plan-scan.test.ts` läuft aber End-to-End mit echtem OCR eines Tabellen-Screenshots im Semesterordner und ist grün).
- **2026-12-11 – Anzeige-Ebene und Dateien ohne Endung (Thread „Ordnerstruktur, Canvas und Bubble-Verwaltung“, Teil 2)**: (1) Dateityp wird bei fehlender/unbekannter Endung am Inhalt erkannt (Magic Bytes, ZIP → `ppt/`/`word/`): Windows `core/sniff.ts` (`sniffType`, `detectFileType`) in `core/scanner.ts` und `main/analysis-service.ts`; macOS `DocumentFileType.from(url:)` + `sniff(_:)` in `Models/ModuleIndex.swift`. Bekannte Fremdendungen (2–5 Buchstaben, z. B. `.txt`) werden nicht gelesen. (2) „Nur diese Bubble in dieser Ebene zeigen“ (Praxissemester → Mercedes): `showOnly` in beiden Graphen, nutzt `isHidden`, Rückgängig über „Entfernte Bubbles wiederholen“.
  - Tests: Windows `tests/sniff.test.ts` (2) + 1 Test in `bubbles.test.ts`, vitest 92 grün, Typecheck grün; macOS `FileTypeSniffTests` (2) + 1 Test in `BubbleManagementTests` (nur per CI-Compiler, nicht von Hand).
  - **Offen:** Canvas zum groben Vorgeben, Ordnerhierarchie-Erkennung/-Anpassung, Semester-Abgrenzung (Fahrzeugelektrik), Struktur von null in der App, Dateien in der Modul-Zusammenfassung entfernen/verschieben, „direkt hineinspringen“ als eigene Option (bisher nur Geschwister ausblenden).

