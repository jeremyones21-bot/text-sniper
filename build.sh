#!/bin/bash
# Build Text Sniper.app from source (no Xcode required — just Command Line Tools).
set -euo pipefail
cd "$(dirname "$0")"

APP="Text Sniper.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RES="$CONTENTS/Resources"

echo "→ Compiling…"
rm -rf "$APP"
mkdir -p "$MACOS" "$RES"

swiftc -O \
    -o "$MACOS/TextSniper" \
    -framework Cocoa -framework Carbon -framework Vision -framework CoreGraphics \
    -framework ScreenCaptureKit -framework ServiceManagement \
    Sources/main.swift

# --- App icon ---------------------------------------------------------------
echo "→ Building icon…"
swiftc -O -o /tmp/ts-icongen icongen.swift -framework Cocoa
ICONS=$(mktemp -d)
/tmp/ts-icongen "$ICONS" >/dev/null
SET="$ICONS/AppIcon.iconset"
mkdir -p "$SET"
cp "$ICONS/icon_16.png"   "$SET/icon_16x16.png"
cp "$ICONS/icon_32.png"   "$SET/icon_16x16@2x.png"
cp "$ICONS/icon_32.png"   "$SET/icon_32x32.png"
cp "$ICONS/icon_64.png"   "$SET/icon_32x32@2x.png"
cp "$ICONS/icon_128.png"  "$SET/icon_128x128.png"
cp "$ICONS/icon_256.png"  "$SET/icon_128x128@2x.png"
cp "$ICONS/icon_256.png"  "$SET/icon_256x256.png"
cp "$ICONS/icon_512.png"  "$SET/icon_256x256@2x.png"
cp "$ICONS/icon_512.png"  "$SET/icon_512x512.png"
cp "$ICONS/icon_1024.png" "$SET/icon_512x512@2x.png"
iconutil -c icns "$SET" -o "$RES/AppIcon.icns"
rm -rf "$ICONS"

cp Info.plist "$CONTENTS/Info.plist"

# --- Code signing -----------------------------------------------------------
# Sign with a stable Apple Development identity when available. Ad-hoc signatures
# give TCC only a cdhash-based requirement, so every rebuild looks like a NEW app
# and Screen Recording re-prompts. A real cert makes the requirement identity-based,
# so the permission grant survives rebuilds.
# Signing identity: SIGN_ID overrides; otherwise the first Apple Development identity; else ad-hoc.
IDENTITY="${SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -Eo '"Apple Development: [^"]+"' | head -1 | tr -d '"')}"
if [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ]; then
    echo "→ Signing with: $IDENTITY"
    codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" "$APP"
else
    echo "→ No signing identity found — signing ad-hoc (permission may re-prompt on rebuild)."
    codesign --force --deep --sign - "$APP"
fi

if [ "${NO_INSTALL:-0}" = "1" ]; then
    echo "→ Built at $APP (not installed)"
    exit 0
fi

DEST="/Applications/$APP"
echo "→ Installing to ${DEST}…"
killall TextSniper 2>/dev/null || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"
rm -rf "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" >/dev/null 2>&1 || true

echo "✓ Installed $DEST"
