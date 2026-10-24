#!/bin/bash
# Build Margin (Release), install it to /Applications, register it, and link the `margin` command.
# Run by hand after review. It does NOT change which app opens .md/.txt: use scripts/set-default-app.swift for that.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="${TMPDIR:-/tmp}/margin-build/release"
APP_SRC="$BUILD/Build/Products/Release/Margin.app"
APP_DST="/Applications/Margin.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

cd "$REPO"
echo "==> Generating Xcode project"
xcodegen generate

echo "==> Building Release into $BUILD"
mkdir -p "$BUILD"
xcodebuild -project Margin.xcodeproj -scheme Margin -configuration Release \
  -derivedDataPath "$BUILD" build | tail -3
[ -d "$APP_SRC" ] || { echo "build did not produce $APP_SRC" >&2; exit 1; }

echo "==> Quitting a running Margin (politely)"
if pgrep -x Margin >/dev/null; then
  osascript -e 'tell application id "com.szakacsmedia.margin" to quit' || true
  for _ in $(seq 1 50); do pgrep -x Margin >/dev/null || break; sleep 0.2; done
  if pgrep -x Margin >/dev/null; then
    echo "Margin is still running (maybe a save prompt is open). Close it and run this script again." >&2
    exit 1
  fi
fi

echo "==> Installing to $APP_DST"
if [ -e "$APP_DST" ]; then
  EXISTING_ID="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$APP_DST/Contents/Info.plist" 2>/dev/null || true)"
  if [ "$EXISTING_ID" != "com.szakacsmedia.margin" ]; then
    echo "$APP_DST exists but is not Margin (bundle id: '${EXISTING_ID:-unknown}'). Not touching it." >&2
    exit 1
  fi
fi
rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
codesign --force --deep --sign - "$APP_DST"

echo "==> Registering with Launch Services"
"$LSREGISTER" -f "$APP_DST"

echo "==> Linking the margin command"
mkdir -p "$HOME/.local/bin"
ln -sfn "$APP_DST/Contents/Resources/margin" "$HOME/.local/bin/margin"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) echo "NOTE: $HOME/.local/bin is not on your PATH. Add this line to ~/.zshrc:  export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac

echo "Done. Open it with:  margin  (or open -a Margin)"
echo "To make Margin the default for .md and .txt:  swift \"$REPO/scripts/set-default-app.swift\""
