#!/bin/bash
# Builds a Developer ID–signed, notarized and stapled Molvy.app and Molvy.dmg.
#
# One-time setup (needs an Apple Developer account, $99/year):
#   1. Xcode → Settings → Accounts → Manage Certificates → "+" → Developer ID Application.
#   2. App-specific password at account.apple.com, then store it for notarytool:
#        xcrun notarytool store-credentials molvy-notary \
#          --apple-id <your Apple ID> --team-id <TEAMID>
# Then:
#   MOLVY_SIGN_IDENTITY="Developer ID Application: <Name> (<TEAMID>)" scripts/notarize.sh dist
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT_DIR/dist}"
IDENTITY="${MOLVY_SIGN_IDENTITY:?Set MOLVY_SIGN_IDENTITY to your Developer ID Application identity}"
PROFILE="${MOLVY_NOTARY_PROFILE:-molvy-notary}"
[[ "$IDENTITY" == "Developer ID Application:"* ]] || { echo "Not a Developer ID Application identity: $IDENTITY" >&2; exit 1; }

mkdir -p "$OUT"
APP="$OUT/Molvy.app"
rm -rf "$APP"
SIGN_IDENTITY="$IDENTITY" "$ROOT_DIR/scripts/build-app.sh" "$APP"

echo "Molvy: notarizing the app…"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Molvy-notarize.zip"
xcrun notarytool submit "$OUT/Molvy-notarize.zip" --keychain-profile "$PROFILE" --wait
rm -f "$OUT/Molvy-notarize.zip"
xcrun stapler staple "$APP"

echo "Molvy: building the disk image…"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/molvy-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Molvy.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$OUT/Molvy.dmg"
hdiutil create -volname Molvy -srcfolder "$STAGE" -format UDZO -fs APFS "$OUT/Molvy.dmg" >/dev/null
codesign --sign "$IDENTITY" --timestamp "$OUT/Molvy.dmg"
xcrun notarytool submit "$OUT/Molvy.dmg" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$OUT/Molvy.dmg"

spctl --assess --type execute --verbose "$APP"
spctl --assess --type open --context context:primary-signature --verbose "$OUT/Molvy.dmg"
echo "Molvy: ready — $APP and $OUT/Molvy.dmg (also use the app for the update zip)."
