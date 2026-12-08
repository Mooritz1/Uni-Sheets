# Empfehlung: Ruleset für `main` (selbst in GitHub eintragen)

Ziel: Auch Beiträge anderer (z. B. Timos KI) müssen die Regeln aus `AGENTS.md` einhalten – insbesondere **macOS und Windows gleichzeitig**. Das Repo ist öffentlich gewollt; geschützt wird über Ruleset + CI.

**GitHub › Settings › Rules › Rulesets › New branch ruleset** (Ziel: `main`, Enforcement: Active):

1. **Restrict deletions** und **Block force pushes** aktivieren.
2. **Require a pull request before merging**
   - Required approvals: **1**
   - **Require review from Code Owners** (nutzt `.github/CODEOWNERS`, Inhaber: Mooritz1)
   - **Dismiss stale pull request approvals when new commits are pushed**
   - **Require conversation resolution before merging**
3. **Require status checks to pass** (Strict: *Require branches to be up to date* aktivieren). Als Required checks eintragen (Name genau so):
   - `Windows-App (Tests, Typecheck, Build)`
   - `macOS-App (Build, Tests)`
   - `Pflege (Parität, PROGRESS, README)`
   - `Datenschutz (keine Nutzerdaten/Geheimnisse)`
4. **Bypass list:** nur der Inhaber (Mooritz1). Timo nicht – er arbeitet über PRs; gemergt wird nach grüner CI und Review durch Moritz bzw. dessen KI.

Zusätzlich unter **Settings › Actions › General**:
- *Fork pull request workflows*: **Require approval for all outside collaborators**, Workflow-Berechtigungen **Read repository contents** (Standard).
- Secrets: keine Secrets in Fork-PRs verfügbar machen (Standard).

## Was die Prüfungen tun
- **Windows-App:** Typecheck, Tests, Build (`windows/`).
- **macOS-App:** `xcodegen` + `xcodebuild test` auf einem macOS-Runner (ohne Signatur).
- **Pflege** (`scripts/ci/check-pflege.sh`): Wird nur eine Plattform geändert, schlägt die Prüfung fehl – außer der PR-Text enthält eine Zeile `Plattform-Hinweis: <Begründung>`. App-Code ohne `PROGRESS.md`-Eintrag schlägt fehl; ohne `README.md`-Änderung ebenfalls, außer `README-Hinweis: <Begründung>` im PR-Text.
- **Datenschutz** (`scripts/ci/check-privat.sh`): verbietet Dokumente/Datenbanken/Schlüsseldateien und findet persönliche Pfade sowie typische Secrets im Text.

Die Hinweiszeilen sind absichtlich sichtbar im PR-Text: Moritz sieht im Review sofort, wo vom Regelfall abgewichen wird.

## Grenzen
- Die CI prüft Parität nur grob (Dateien geändert), nicht inhaltlich. Das inhaltliche Review bleibt bei Moritz.
- Der macOS-Runner nutzt die aktuelle Xcode-Version von `macos-latest`; ein zusätzlicher Test der echten App auf Moritz' Mac bleibt für UI-Änderungen sinnvoll.
