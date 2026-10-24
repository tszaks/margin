#!/bin/bash
# Build, sign, (notarize,) and package a Margin release. See docs/releasing.md.
#
#   scripts/release.sh
#
# Output goes to build/release (git-ignored), or to $MARGIN_RELEASE_DIR if set.
# It never pushes, tags, or publishes anything. At the end it prints the `gh release create` command.
#
# Needs: Xcode 26, xcodegen, a "Developer ID Application" certificate in your keychain, and
# (for notarization) a notarytool keychain profile named margin-notary.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE=margin-notary
OUT="${MARGIN_RELEASE_DIR:-$REPO/build/release}"
VERSION="$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' "$REPO/project.yml")"
[ -n "$VERSION" ] || { echo "Could not read MARKETING_VERSION from project.yml" >&2; exit 1; }
APP="$OUT/Margin.app"
ZIP="$OUT/Margin-$VERSION.zip"

cd "$REPO"
mkdir -p "$OUT"
rm -rf "$OUT/DerivedData" "$APP" "$ZIP" "$ZIP.sha256" "$OUT/release-notes.md" "$OUT/unzip-check"

# The signing identity comes from the keychain. Override with MARGIN_SIGN_IDENTITY if you have several.
IDENTITY="${MARGIN_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | sed 's/.*"\(.*\)"/\1/')}"
[ -n "$IDENTITY" ] || { echo "No \"Developer ID Application\" certificate found in your keychain. See docs/releasing.md." >&2; exit 1; }

echo "==> Margin $VERSION, signing as: $IDENTITY"
echo "==> Generating Xcode project"
xcodegen generate >/dev/null

echo "==> Building Release (hardened runtime comes from project.yml)"
xcodebuild -project Margin.xcodeproj -scheme Margin -configuration Release \
  -derivedDataPath "$OUT/DerivedData" -skipPackagePluginValidation build | tail -3
ditto "$OUT/DerivedData/Build/Products/Release/Margin.app" "$APP"

echo "==> Signing with hardened runtime and a secure timestamp"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"

echo "==> Verifying the signature"
codesign --verify --deep --strict --verbose=2 "$APP"
SIGNATURE="$(codesign -dvv "$APP" 2>&1)"
echo "$SIGNATURE" | grep -E "^(Identifier|Authority|Timestamp|Runtime Version|CodeDirectory)" || true
echo "$SIGNATURE" | grep -q "flags=0x[0-9a-f]*(.*runtime.*)" || { echo "Hardened runtime flag is missing" >&2; exit 1; }
[ -x "$APP/Contents/Resources/margin" ] || { echo "The command line tool is missing from the app bundle" >&2; exit 1; }
# Before notarization spctl says "rejected / Unnotarized Developer ID". That is expected here.
spctl -a -vvv -t exec "$APP" 2>&1 || true

echo "==> Zipping"
ditto -c -k --keepParent "$APP" "$ZIP"

if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  cat >&2 <<EOF

Signed, but NOT notarized: the notarytool profile "$PROFILE" does not exist on this Mac.
Signed app: $APP
Do the one-time setup in docs/releasing.md ("Store notarization credentials"), then run this script again.
Do not publish the unnotarized zip: Gatekeeper will warn users about it.
EOF
  exit 3
fi

echo "==> Notarizing (this usually takes a few minutes)"
SUBMIT_LOG="$OUT/notarytool-submit.log"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait | tee "$SUBMIT_LOG"
grep -q "status: Accepted" "$SUBMIT_LOG" || {
  echo "Notarization was not accepted. Get the reason with: xcrun notarytool log <submission id> --keychain-profile $PROFILE" >&2
  exit 1
}

echo "==> Stapling and re-zipping"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl -a -vvv -t exec "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Checking the final zip"
mkdir "$OUT/unzip-check"
ditto -x -k "$ZIP" "$OUT/unzip-check"
[ -x "$OUT/unzip-check/Margin.app/Contents/Resources/margin" ] || { echo "The zip lost the executable bit on the CLI" >&2; exit 1; }
codesign --verify --deep --strict "$OUT/unzip-check/Margin.app"
rm -rf "$OUT/unzip-check"

(cd "$OUT" && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")
awk -v v="$VERSION" '$0 ~ "^## \\[" v "\\]" {on=1; next} /^## \[/ {on=0} on' CHANGELOG.md > "$OUT/release-notes.md"

echo
echo "Done. Artifacts:"
ls -l "$ZIP" "$ZIP.sha256"
cat "$ZIP.sha256"
echo
echo "Publish (after you have tagged and pushed the commit you built):"
echo "  gh release create v$VERSION \"$ZIP\" \"$ZIP.sha256\" --title \"Margin $VERSION\" --notes-file \"$OUT/release-notes.md\""
