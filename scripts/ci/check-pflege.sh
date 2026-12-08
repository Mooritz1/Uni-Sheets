#!/usr/bin/env bash
# Prüft in Pull Requests die Regeln aus AGENTS.md:
#  1. Code-Änderungen an einer Plattform brauchen die Gegenseite (macOS <-> Windows) – oder eine Begründung im PR-Text.
#  2. Änderungen an App-Code brauchen einen Eintrag in PROGRESS.md.
#  3. Neue/geänderte Funktionen brauchen eine README-Anpassung (Hinweis im PR-Text möglich bei reinen Bugfixes/Interna).
# Aufruf: check-pflege.sh <BASE_REF> ; PR-Text über die Umgebungsvariable PR_BODY.
set -euo pipefail
BASE="${1:?Basis-Branch fehlt}"
git fetch --quiet origin "$BASE"
MB=$(git merge-base HEAD FETCH_HEAD)
CHANGED=$(git diff --name-only "$MB" HEAD)
echo "Geänderte Dateien:"; echo "$CHANGED" | sed 's/^/  /'

mac=$(echo "$CHANGED" | grep -E '^UniSheets/.*\.swift$|^project\.yml$' || true)
win=$(echo "$CHANGED" | grep -E '^windows/src/|^windows/package\.json$' || true)
app_code="$mac$win"
fail=0

body_has() { printf '%s' "${PR_BODY:-}" | grep -qiE "$1"; }

if [ -n "$mac" ] && [ -z "$win" ] && ! body_has '^[[:space:]]*Plattform-Hinweis:[[:space:]]*\S'; then
  echo "::error::Es wurde nur macOS-Code geändert. Regel: Features/Änderungen gleichzeitig auf macOS UND Windows (AGENTS.md §1). Ergänze die Windows-Seite oder schreibe im PR-Text eine Zeile 'Plattform-Hinweis: <Begründung>'."
  fail=1
fi
if [ -n "$win" ] && [ -z "$mac" ] && ! body_has '^[[:space:]]*Plattform-Hinweis:[[:space:]]*\S'; then
  echo "::error::Es wurde nur Windows-Code geändert. Regel: Features/Änderungen gleichzeitig auf macOS UND Windows (AGENTS.md §1). Ergänze die macOS-Seite oder schreibe im PR-Text eine Zeile 'Plattform-Hinweis: <Begründung>' (z. B. rein Windows-spezifischer Absturz)."
  fail=1
fi
if [ -n "$app_code" ] && ! echo "$CHANGED" | grep -qx 'PROGRESS.md'; then
  echo "::error::App-Code geändert, aber PROGRESS.md nicht (AGENTS.md §2: jeden Schritt protokollieren)."
  fail=1
fi
if [ -n "$app_code" ] && ! echo "$CHANGED" | grep -qx 'README.md' && ! body_has '^[[:space:]]*README-Hinweis:[[:space:]]*\S'; then
  echo "::error::App-Code geändert, aber README.md nicht (AGENTS.md §3). Funktionsliste anpassen oder im PR-Text 'README-Hinweis: <Begründung>' (z. B. reiner Bugfix) angeben."
  fail=1
fi
[ "$fail" = 0 ] && echo "Pflege-Prüfung bestanden."
exit "$fail"
