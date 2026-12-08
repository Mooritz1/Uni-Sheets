## Was und warum
<!-- Kurz: Was ändert dieser PR, warum? -->

## Checkliste (verbindlich, siehe AGENTS.md)
- [ ] **macOS und Windows gleichzeitig:** Die Änderung ist in `UniSheets/` (Swift) **und** `windows/` (Electron/TS) umgesetzt und funktioniert auf beiden. Keine Ausnahmen.
- [ ] Tests laufen: Windows (`npm run typecheck`, `npm test`) und macOS (`./scripts/install_local.sh --test`); die CI-Prüfungen sind grün.
- [ ] Neue Logik hat Tests auf beiden Seiten.
- [ ] `PROGRESS.md` aktualisiert (Log-Eintrag; offene Übergaben an die andere Plattform eingetragen).
- [ ] `README.md` aktualisiert (Funktionsliste für macOS und Windows).
- [ ] Keine Nutzerdaten, Secrets, persönlichen Pfade oder Uni-Dokumente im Diff.

## Ausnahmen (nur wenn nötig, sonst Zeilen löschen)
<!-- Die CI-Prüfung erkennt diese Zeilen am Zeilenanfang. -->
Plattform-Hinweis: 
README-Hinweis: 

## Verifiziert / nicht verifiziert
<!-- Ehrlich: was wurde auf welcher Plattform wirklich gebaut, getestet, in der App ausprobiert? -->
