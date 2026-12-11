# Uni-Sheets

**Uni-Sheets ist eine ruhige, helle Lern-App für dein Studium.** Du verknüpfst deinen Uni-Ordner, und die App
sortiert deine Unterlagen, findet die wichtigsten Stichpunkte und Themen in jeder Vorlesung, baut daraus
Lernzettel und Lernkarten und hilft dir mit Klausurterminen, Planung und einem Learning Timer, im Flow zu bleiben.

Alles läuft **komplett offline und lokal**. Es braucht kein Konto, keine Cloud und keine KI
(auf dem Mac kann optional Apples lokales Modell zur Feinpolitur genutzt werden). Deine Dateien werden nie hochgeladen.

> Uni-Sheets gibt es für **macOS** (Swift/SwiftUI) und **Windows** (Electron). Beide Versionen haben denselben
> Funktionsumfang und werden gemeinsam in diesem Repository weiterentwickelt.

## Download und Installation

Die fertigen Apps hängen an jedem [GitHub-Release](../../releases) (werden dort automatisch gebaut):

| System | Datei | Installation |
|---|---|---|
| macOS 15 oder neuer | `Uni-Sheets-macOS-<Version>.dmg` (oder `.zip`) | App in „Programme“ ziehen. Beim ersten Start Rechtsklick → **Öffnen** |
| Windows 10/11 (64 Bit) | `Uni-Sheets-Windows-<Version>-setup.exe` (Installer) oder `…-portable.exe` | Datei starten. Bei der SmartScreen-Warnung „Weitere Informationen“ → **Trotzdem ausführen** |

Die Apps sind **nicht signiert** (kein Entwicklerzertifikat). Das ist für den privaten Gebrauch und zum Weitergeben
an Kommilitonen in Ordnung, die Warnungen beim ersten Start sind normal.

## So benutzt du Uni-Sheets

1. **Uni-Ordner verknüpfen.** Auf dem Start-Canvas die große Bubble anklicken oder per Rechtsklick „Uni-Ordner verknüpfen“ wählen.
   Ordner wie `Inhalt`, `1. Semester` … `5. Semester`, `Praxissemester`, `Sonstiges` erscheinen als Bubbles.
   Tiefere Ordner erscheinen erst, wenn du in den Ordner hineingehst. Versteckte Ordner (z. B. alte, versteckte Verknüpfungen) bleiben unsichtbar.
2. **Modul öffnen.** Ein Ordner im Semester wird automatisch zum Modul. Die App liest alle PDFs (auch Scans per OCR),
   Präsentationen, Word-Dateien und Bilder und legt die Analyse ab. Beim ersten Einlesen darf es etwas dauern.
3. **Lernen.** Links wählst du Vorlesungen und Themen, rechts siehst du das Original-PDF. Mit **Stichpunkte** (Strg/⌘+K)
   öffnet sich daneben die Stichpunkt-Karte mit Zusammenfassung, Definitionen, Formeln und Schlüsselbegriffen.
   Mit den Pfeiltasten ←/→ blätterst du Seite für Seite, mit Strg/⌘ + / − / 0 oder Strg + Mausrad zoomst du.
   Über der PDF markierst du Text (**Textmarker**), zeichnest (**Stift**), schreibst **Kommentare**, setzt **Lesezeichen** und
   verknüpfst **Mitschriften** (Foto, Scan oder PDF deiner Handschrift). Rechtsklick auf einen Titel in der Seitenleiste:
   umbenennen, eigenen Abschnitt anlegen oder ausblenden. Alles Eigene findest du im Tab **Lesezeichen**.
4. **Vorbereiten.** Im Tab **Lernzettel** findest du Überblick, Formelsammlung, Begriffe, Klausur-Schwerpunkte,
   Übungen und Lernkarten. Im Tab **Planung** trägst du Vorleistungen, Abgaben und Notizen ein.
5. **Fokussieren.** Der Learning Timer läuft oben rechts mit deiner Lern- und Pausenzeit und gibt ein Signal.

Neue Dateien in den verknüpften Ordnern werden automatisch erkannt und im Hintergrund ergänzt.
Bereits analysierte, unveränderte Dateien werden nicht erneut gelesen (auch nicht bei „Alle Dateien analysieren“).

## Funktionen (macOS und Windows)

> Diese Liste wird bei **jeder neuen Funktion** in beiden Versionen aktualisiert (siehe [PROGRESS.md](PROGRESS.md)).

| Bereich | Funktion |
|---|---|
| **Bubble-Graph** | Eigenes Bubble-Netzwerk, Verbindungen mit leichter Schwingung, Bubbles frei verschiebbar (Position wird gemerkt), Eltern ziehen Unter-Bubbles federnd mit, Zoom-Übergang beim Öffnen, Haupt-Bubble = Uni-Ordner |
| **Zoom auf dem Start-Canvas** | Mausrad zoomt zur Mausposition (30–250 %), Ziehen auf freier Fläche verschiebt die Ansicht, Leiste unten rechts mit −, +, 100 % und „Alles zeigen“, Strg/⌘ + / − / 0, Zoomstufe wird gemerkt. macOS zusätzlich: Pinch zum Zoomen, Wischen mit zwei Fingern zum Verschieben |
| **Zurücksetzen** | „Uni-Ordner trennen“ (Rechtsklick auf die Haupt-Bubble oder Einstellungen): Verknüpfung lösen, Analysen und Lernstand bleiben gespeichert und sind beim erneuten Verknüpfen desselben Ordners wieder da. „App komplett zurücksetzen“ (Einstellungen): löscht alle Daten der App und startet neu. Deine Dateien bleiben immer unverändert |
| **Ordnerverknüpfung** | Manuell oder per Auto-Scan mit echten Ordnern/Dateien verknüpfen, Rechtsklick legt neue (virtuelle oder verknüpfte) Bubbles an, Semester/Module werden erkannt, die Ordnerstruktur wird so übernommen, wie sie auf der Platte liegt (versteckte Einträge wie versteckte Junctions/Links auf alte Pfade werden ignoriert, sichtbare Links verfolgt), fehlende Ordner bleiben als „fehlt“ markiert, Live-Überwachung neuer Dateien |
| **Navigation** | Durchgängige Breadcrumb-Leiste (`Uni-Sheets › Inhalt › 5. Semester › Modul`) in eigener Zeile über dem Inhalt (verdeckt keine Bubbles), Zurück per Tastenkürzel, Sammel-Bubble „Dateien“ |
| **Offline-Analyse** | PDF-Text mit Schriftgrößen-Hierarchie für Überschriften und Themen, OCR für Scans und Bilder, Schlüsselbegriffe (TF-IDF/TextRank), Definitionen, Formeln, Stichpunkte je Thema, PPTX/DOCX als Fallback, automatische Erkennung strukturierter (VL1, Vorlesung 2 …) und unstrukturierter Module |
| **Modul-Viewer** | Seitenleiste mit Vorlesungen, Themen und Suche, Klick springt zur Seite im PDF, Seitenleiste folgt beim Scrollen, Split-Screen mit Stichpunkt-Karte (Größe verschiebbar), Tabs Unterlagen · Lernzettel · Lesezeichen · Planung (Strg/⌘ 1–4) |
| **PDF-Werkzeuge** | Seiten blättern mit ←/→, Zoom (Strg/⌘ + / − / 0, Strg + Mausrad, Pinch auf dem Mac, Leiste mit Prozentanzeige), **Textmarker** (5 Farben, Text auswählen), **Stift** (5 Farben), **Radierer**, Rückgängig (Strg/⌘+Z), **Kommentare** wie in Word, aber nur als kleines Symbol auf der Seite (Klick öffnet ein kleines Fenster, keine Seitenleiste), Rechtsklick-Menü auf der Seite. Die PDF-Datei wird nie verändert, alles liegt lokal neben der App-Datenbank |
| **Titel & Abschnitte** | Themen in der Seitenleiste per Doppelklick/Rechtsklick umbenennen, eigene Abschnitte und Unterabschnitte anlegen (auch in Dateien ohne erkannte Themen), falsche Themen ausblenden und wiederherstellen. Neuanalysen überschreiben das nicht |
| **Lesezeichen** | Lesezeichen pro Seite (rotes Band auf der Seite, Symbol in der Seitenleiste) und eigener Tab **Lesezeichen** mit allen Lesezeichen, Markierungen, Kommentaren und Mitschriften des Moduls (filterbar, Klick springt zur Stelle) |
| **Mitschriften** | Handschriftliche Mitschriften (Foto, Scan, PDF) importieren, per Knopf, Rechtsklick auf die Seite oder Drag & Drop auf eine Seite; sie werden mit der Seite oder einer markierten Stelle verknüpft, erscheinen als Büroklammer auf der Seite und öffnen sich daneben im Panel. Das Original bleibt unverändert, die App legt eine Kopie ab |
| **Klausurtermin** | Im Modul-Header editierbar, automatische Erkennung aus PDF oder Bild (Prüfungsplan, Screenshot, auch per Drag & Drop), Countdown, Export in den Kalender (macOS: Apple Kalender, Windows: `.ics`-Datei) |
| **Planung** | Modul-Notizen, freie Termine (Vorleistung, Praktikum, Abgabe …) mit Datum, Uhrzeit, Ort und Notiz, Terminordner mit Dateizuordnung (verschieben bzw. kopieren, mit „Rückgängig“) |
| **Lernzettel** | Kapitel mit Kurzfassungen, Formelsammlung, Begriffe, Klausur-Schwerpunkte, Übungen mit Aufgaben-Gliederung, Klausurhinweise, Inhaltsverzeichnis, Fortschritt je Thema, Markdown-Export |
| **Lernkarten** | Karten aus Begriffen und benannten Formeln, Wiederholung nach dem Leitner-System (1/3/7/16/35 Tage) |
| **Learning Timer** | Frei wählbare Lern- und Pausenzeit, optional lange Pause, Signal visuell (Fenster hellt auf), akustisch oder audiovisuell, kompakte Anzeige mit Pause/Play/Skip |
| **Einstellungen** | Hell/Dunkel/System, Akzentfarbe, Kontrast, Glow-Intensität, Startbildschirm, Bewegung reduzieren, Live-Sync, Analyse aller Dateien, Uni-Ordner trennen, App zurücksetzen |
| **Fehlerberichte** | Bei Fehlern fragt die App, ob ein **anonymer** Bericht erstellt werden soll (ohne Pfade, Dateinamen, Modulnamen, E-Mail-Adressen). Er öffnet sich als vorbefülltes GitHub-Ticket oder wird als Datei gespeichert. Es wird nie automatisch etwas gesendet |
| **Nur macOS** | Liquid-Glass-Oberflächen (macOS 26), optionale Feinpolitur durch Apples lokales Modell (FoundationModels), Export direkt in den Apple Kalender |

## Datenschutz

Alle Nutzerdaten (Bubble-Graph, Verknüpfungen, Analyse-Indizes, Lernfortschritt, Einstellungen) liegen ausschließlich lokal:

- macOS: `~/Library/Application Support/UniSheets/`
- Windows: `%APPDATA%\UniSheets\`

Uni-Sheets liest deine Uni-Ordner und verändert dort nur etwas, wenn du es selbst auslöst
(zum Beispiel Dateien einem Termin zuordnen, mit „Rückgängig“). Das Repository enthält keine Nutzerdaten;
`.gitignore` schließt Datenbanken, Verknüpfungen, Indizes und Dokumente aus.

## Selbst bauen

### macOS

Voraussetzungen: Xcode 16 oder neuer (für Liquid Glass Xcode 26), [xcodegen](https://github.com/yonaskolb/XcodeGen).

```bash
./scripts/install_local.sh          # Release-Build → /Applications/Uni-Sheets.app, danach starten
./scripts/install_local.sh --test   # vorher Unit-Tests ausführen
./scripts/install_local.sh --debug  # Debug-Build
```

Für die Entwicklung in Xcode: `xcodegen generate && open UniSheets.xcodeproj`.

### Windows

Voraussetzungen: Node.js 22 oder neuer.

```bash
cd windows
npm ci
npm test            # Unit-Tests (Analyse, Sync, Planung, Timer …)
npm run dev         # bauen und starten
npm run dist:win    # Installer + portable .exe nach windows/release/ (auf Windows)
```

## Releases

Ein veröffentlichtes GitHub-Release löst `.github/workflows/release.yml` aus: Die Workflows bauen die macOS-App
(`.dmg`/`.zip`) und den Windows-Installer (`-setup.exe`/`-portable.exe`), hängen sie an das Release und ergänzen
automatisch erzeugte Release Notes samt Download-Hinweis.

Projektstand, Architektur und Arbeitsregeln: siehe [PROGRESS.md](PROGRESS.md).

Diese App ist absoluter AI-Slop aber kann gut werden.


