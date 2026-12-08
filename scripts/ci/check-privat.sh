#!/usr/bin/env bash
# Das Repo ist öffentlich: keine Nutzerdaten, Secrets oder persönliche Pfade/Dokumente einchecken.
set -euo pipefail
fail=0
files=$(git ls-files)
# 1. Verbotene Dateitypen
bad=$(echo "$files" | grep -iE '\.(pdf|pptx?|docx?|key|pages|heic|sqlite3?|db|p12|pem|keystore|bookmark)$|(^|/)(graph|settings|bookmarks)\.json$|(^|/)\.env' || true)
if [ -n "$bad" ]; then echo "::error::Nicht erlaubte Dateien im Repo:"; echo "$bad"; fail=1; fi
# 2. Persönliche Pfade und Geheimnisse im Text (ohne diese Prüfskripte selbst)
pat='/Users/[A-Za-z0-9._-]+/|C:\\Users\\[A-Za-z0-9._-]+|ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9]{32,}'
# Tests enthalten bewusst erfundene Beispielpfade (Anonymisierungs-Tests).
hits=$(git grep -nIE "$pat" -- . ':!scripts/ci/check-privat.sh' ':!UniSheetsTests' ':!windows/tests' ':!docs/ruleset-empfehlung.md' ':!PROGRESS.md' ':!AGENTS.md' ':!windows/package-lock.json' || true)
if [ -n "$hits" ]; then echo "::error::Persönliche Pfade oder mögliche Geheimnisse gefunden:"; echo "$hits" | cut -c1-200; fail=1; fi
[ "$fail" = 0 ] && echo "Keine Nutzerdaten/Geheimnisse gefunden."
exit "$fail"
