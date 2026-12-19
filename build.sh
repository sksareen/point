#!/bin/bash
# Build Point.app (default: ./build/Point.app). Override with APP_DIR=...
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${APP_DIR:-$SCRIPT_DIR/build/Point.app}"

# Optional local override of the signing identity (gitignored), e.g.
#   echo 'POINT_SIGN_ID="My Existing Cert"' > .signing.local
[ -f "$SCRIPT_DIR/.signing.local" ] && source "$SCRIPT_DIR/.signing.local"
SIGN_ID="${POINT_SIGN_ID:-Point Dev}"

echo "Building Point..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$SCRIPT_DIR/Info.plist" "$APP_DIR/Contents/"
cp "$SCRIPT_DIR/Resources/Point.icns" "$APP_DIR/Contents/Resources/"
cp "$SCRIPT_DIR/Resources/onboarding-demo.mp4" "$APP_DIR/Contents/Resources/"
cp "$SCRIPT_DIR/Resources/gita.json" "$APP_DIR/Contents/Resources/"
# Newsreader and Hanken Grotesk (OFL), registered at launch (IceLook.swift).
mkdir -p "$APP_DIR/Contents/Resources/Fonts"
cp "$SCRIPT_DIR"/Fonts/*.ttf "$SCRIPT_DIR"/Fonts/OFL-*.txt "$APP_DIR/Contents/Resources/Fonts/"

# Build number = commit count + short sha (+dirty), shown in the menu.
BUILD="$(git -C "$SCRIPT_DIR" rev-list --count HEAD 2>/dev/null || echo 0)"
SHA="$(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo nogit)"
git -C "$SCRIPT_DIR" diff --quiet HEAD 2>/dev/null || SHA="$SHA+dirty"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD.$SHA" "$APP_DIR/Contents/Info.plist"
# When this copy was built, shown as "installed" at the top of the menu (StatusLine.swift).
/usr/libexec/PlistBuddy -c "Add :PointBuiltAt string $(date -u +%Y-%m-%dT%H:%M:%SZ)" "$APP_DIR/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :PointBuiltAt $(date -u +%Y-%m-%dT%H:%M:%SZ)" "$APP_DIR/Contents/Info.plist"

swiftc -O \
    -o "$APP_DIR/Contents/MacOS/Point" \
    -framework Cocoa \
    -framework SwiftUI \
    -framework AVFoundation \
    -framework Speech \
    -framework ServiceManagement \
    -framework ScreenCaptureKit \
    -framework CoreAudio \
    -swift-version 5 \
    "$SCRIPT_DIR"/Sources/*.swift

# point-asr: the Parakeet helper (Helpers/point-asr, SwiftPM + FluidAudio). The first build fetches
# and compiles FluidAudio (several minutes); later ones reuse Helpers/point-asr/.build.
# SKIP_ASR=1 leaves it out, and Point falls back to Apple's speech model.
if [ "${SKIP_ASR:-}" != "1" ]; then
    echo "Building point-asr..."
    (cd "$SCRIPT_DIR/Helpers/point-asr" && swift build -c release --disable-keychain 2>&1 | grep -E "error|Compiling point-asr|Build complete" || true)
    cp "$SCRIPT_DIR/Helpers/point-asr/.build/release/point-asr" "$APP_DIR/Contents/MacOS/point-asr"
fi

# Sign with a stable identity so macOS privacy grants survive rebuilds.
if security find-identity -p codesigning | grep -q "\"$SIGN_ID\""; then
    [ -f "$APP_DIR/Contents/MacOS/point-asr" ] && codesign --force --sign "$SIGN_ID" "$APP_DIR/Contents/MacOS/point-asr"
    codesign --force --sign "$SIGN_ID" "$APP_DIR"
    echo "Signed with: $SIGN_ID"
else
    codesign --force --sign - "$APP_DIR"
    echo "⚠️  Signing identity '$SIGN_ID' not found — ad-hoc signed."
    echo "    macOS will forget Point's permissions on every rebuild. Run ./make-signing-cert.sh once."
fi

echo "Built: $APP_DIR"
