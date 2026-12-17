#!/bin/bash
# Macht Compiler-Fehler aus einem xcodebuild-Protokoll als Annotationen und in der Zusammenfassung sichtbar.
# Annotationen sind ohne Anmeldung über die GitHub-API lesbar; das rohe Protokoll nicht.
LOG="${1:?Protokolldatei fehlt}"
ERRORS="$(grep -E '(error:|fatal error|\*\* (BUILD|TEST) FAILED|Testing failed|failed with exit code|Command .* failed)' "$LOG" | grep -v '^warning' | sort -u | head -40)"
[ -z "$ERRORS" ] && ERRORS="$(tail -40 "$LOG")"
{
  echo '### Fehler im Xcode-Build'
  echo '```'
  echo "$ERRORS"
  echo '```'
} >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
while IFS= read -r line; do
  [ -n "$line" ] && echo "::error::${line//$'\n'/ }"
done <<< "$(echo "$ERRORS" | head -10)"
