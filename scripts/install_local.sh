#!/usr/bin/env bash
# Baut Uni-Sheets lokal (xcodegen + xcodebuild) und installiert die App nach /Applications.
# Nutzung:  ./scripts/install_local.sh [--debug] [--no-open] [--test]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="Release"
OPEN_AFTER=1
RUN_TESTS=0
for arg in "$@"; do
  case "$arg" in
    --debug)   CONFIG="Debug" ;;
    --no-open) OPEN_AFTER=0 ;;
    --test)    RUN_TESTS=1 ;;
    -h|--help)
      echo "Nutzung: $0 [--debug] [--no-open] [--test]"; exit 0 ;;
    *) echo "Unbekannte Option: $arg" >&2; exit 2 ;;
  esac
done

APP_NAME="Uni-Sheets.app"
DEST="/Applications/$APP_NAME"
DERIVED="$ROOT/build/DerivedData"

step() { printf "\n\033[1m▸ %s\033[0m\n" "$1"; }

# Zeigt xcode-select nur auf die CommandLineTools, schlägt xcodebuild fehl → Xcode.app direkt nutzen.
if [[ -z "${DEVELOPER_DIR:-}" ]] && [[ "$(xcode-select -p 2>/dev/null)" == *CommandLineTools* ]]; then
  XCODE_APP="$(ls -d /Applications/Xcode*.app 2>/dev/null | sort -V | tail -1)"
  if [[ -n "$XCODE_APP" ]]; then
    export DEVELOPER_DIR="$XCODE_APP/Contents/Developer"
    echo "Hinweis: nutze $DEVELOPER_DIR (xcode-select zeigt auf CommandLineTools)."
  fi
fi
command -v xcodebuild >/dev/null || { echo "xcodebuild fehlt – bitte Xcode installieren." >&2; exit 1; }
if ! command -v xcodegen >/dev/null; then
  if command -v brew >/dev/null; then
    step "xcodegen wird über Homebrew installiert"
    brew install xcodegen
  else
    echo "xcodegen fehlt. Installation: brew install xcodegen" >&2; exit 1
  fi
fi

step "Xcode-Projekt generieren (xcodegen)"
xcodegen generate --spec project.yml --quiet

if [[ $RUN_TESTS -eq 1 ]]; then
  step "Tests ausführen"
  xcodebuild test -project UniSheets.xcodeproj -scheme UniSheets \
    -destination 'platform=macOS' -derivedDataPath "$DERIVED" -quiet
fi

step "App bauen ($CONFIG)"
xcodebuild build -project UniSheets.xcodeproj -scheme UniSheets \
  -configuration "$CONFIG" -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED" -quiet

BUILT="$DERIVED/Build/Products/$CONFIG/$APP_NAME"
[[ -d "$BUILT" ]] || { echo "Build-Produkt nicht gefunden: $BUILT" >&2; exit 1; }

step "Laufende Instanz beenden"
osascript -e 'tell application id "de.unisheets.app" to quit' >/dev/null 2>&1 || true
sleep 1

step "Nach $DEST installieren"
if [[ -w "/Applications" ]]; then
  rm -rf "$DEST"
  ditto "$BUILT" "$DEST"
else
  sudo rm -rf "$DEST"
  sudo ditto "$BUILT" "$DEST"
fi
# Quarantäne-Flag entfernen, damit Gatekeeper die lokal signierte App startet.
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

echo "✓ Installiert: $DEST"
echo "  Nutzerdaten: ~/Library/Application Support/UniSheets/"
[[ $OPEN_AFTER -eq 1 ]] && open "$DEST"
exit 0
