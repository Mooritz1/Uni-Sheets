#!/bin/bash
# Verpackt die gebaute macOS-App für ein Release: ad-hoc signieren, prüfen, zip + dmg erzeugen.
# Wird vom Release-Workflow und als Probelauf von der CI (Pull Requests) benutzt, damit ein Fehler beim
# Verpacken schon im PR auffällt und nicht erst beim Veröffentlichen.
# Aufruf: scripts/ci/package-macos.sh <Pfad/zur/Uni-Sheets.app> <Version> <Zielordner>
set -euo pipefail
APP="$1"; VERSION="$2"; OUT="$3"
ENTITLEMENTS="UniSheets/UniSheets.entitlements"   # erzeugt xcodegen aus project.yml

[ -d "$APP" ] || { echo "::error::App nicht gefunden: $APP"; exit 1; }

# Apple Silicon startet nur signierte Programme. Ad-hoc-Signatur über das ganze Bundle (ohne Apple-Konto)
# mit den Berechtigungen aus project.yml (Kalender, Lesezeichen), danach Signatur und Architektur prüfen.
if [ -f "$ENTITLEMENTS" ]; then
  codesign --force --deep --sign - --entitlements "$ENTITLEMENTS" "$APP"
else
  echo "::warning::$ENTITLEMENTS fehlt, signiere ohne Berechtigungen"
  codesign --force --deep --sign - "$APP"
fi
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements - "$APP" || true
ARCHS="$(lipo -archs "$APP/Contents/MacOS/Uni-Sheets")"
echo "Architekturen: $ARCHS"
case "$ARCHS" in *arm64*) ;; *) echo "::error::App enthält kein arm64"; exit 1 ;; esac

mkdir -p "$OUT"
ditto -c -k --keepParent "$APP" "$OUT/Uni-Sheets-macOS-${VERSION}.zip"

STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/Uni-Sheets-macOS-${VERSION}.dmg"
# hdiutil scheitert auf den GitHub-Macs gelegentlich mit „Resource busy“; dann kurz warten und erneut versuchen.
for TRY in 1 2 3 4 5; do
  if hdiutil create -volname "Uni-Sheets" -srcfolder "$STAGE" -ov -format UDZO "$DMG"; then break; fi
  if [ "$TRY" = 5 ]; then echo "::error::DMG konnte nicht erstellt werden"; exit 1; fi
  sleep $((TRY * 10))
done
hdiutil verify "$DMG"
rm -rf "$STAGE"
ls -l "$OUT"
