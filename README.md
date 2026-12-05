# Uni-Sheets

Native macOS-App (Swift 6, SwiftUI) zum Organisieren und Lernen von Uni-Unterlagen:
virtuelles Bubble-Netzwerk mit Finder-Verknüpfung, 100 % Offline-Analyse von PDFs,
Modul-Viewer mit Themen-Seitenleiste und ein Learning Timer.

## Lokal bauen & installieren

Voraussetzungen: Xcode 16 oder neuer (für Liquid Glass Xcode 26), [xcodegen](https://github.com/yonaskolb/XcodeGen).

```bash
./scripts/install_local.sh          # Release-Build → /Applications/Uni-Sheets.app, danach starten
./scripts/install_local.sh --test   # vorher Unit-Tests ausführen
./scripts/install_local.sh --debug  # Debug-Build
```

Für die Entwicklung in Xcode: `xcodegen generate && open UniSheets.xcodeproj`.

## Datenschutz

Alle Nutzerdaten liegen ausschließlich lokal unter `~/Library/Application Support/UniSheets/`.
Uni-Sheets liest deine Uni-Ordner nur und verändert oder löscht dort nichts.
Das Repository enthält keine Nutzerdaten; `.gitignore` schließt Datenbanken, Bookmarks, Indizes und Dokumente aus.

Projektstand und Architektur: siehe [PROGRESS.md](PROGRESS.md).
