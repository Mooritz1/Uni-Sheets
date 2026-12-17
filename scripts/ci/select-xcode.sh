#!/bin/bash
# Wählt auf dem GitHub-Mac das neueste installierte Xcode. Ohne das nimmt macos-latest ein älteres Standard-Xcode,
# dessen Swift-Compiler Code ablehnt, der lokal mit dem aktuellen Xcode baut (Ursache der roten v0.2.0-Builds).
set -euo pipefail
NEWEST="$(ls -d /Applications/Xcode_*.app 2>/dev/null | grep -vi beta | sort -V | tail -1 || true)"
if [ -n "$NEWEST" ]; then
  sudo xcode-select -s "$NEWEST/Contents/Developer"
fi
xcodebuild -version
