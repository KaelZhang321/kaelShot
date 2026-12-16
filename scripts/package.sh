#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/build/dist"
DERIVED_DIR="$ROOT_DIR/build/DerivedData"
SCHEME_NAME="kaelShot"
APP_NAME="Kael Shot"
ARCHIVE_NAME="Kael-Shot"
VERSION="${KAELSHOT_VERSION:-1.0.0}"
ARCH="arm64"
ENTITLEMENTS="$ROOT_DIR/App/Entitlements/kaelShot.entitlements"

cd "$ROOT_DIR"

if command -v xcodegen >/dev/null 2>&1; then
    echo "==> Generating Xcode project via xcodegen..."
    xcodegen generate
fi

# Resolve best available signing identity so TCC permissions survive rebuilds.
SIGN_IDENTITY="${KAELSHOT_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    for candidate in "Developer ID Application" "Apple Development" "kaelShot Local Signing"; do
        found="$(security find-identity -v -p codesigning 2>/dev/null | grep "$candidate" | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/' || true)"
        if [[ -n "$found" ]]; then
            SIGN_IDENTITY="$found"
            break
        fi
    done
fi
if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="-"
    echo "WARNING: No code signing certificate found in Keychain. Falling back to ad-hoc signing ('-')."
    echo "         Ad-hoc rebuilds change the binary CDHash and require removing/re-adding kaelShot in"
    echo "         System Settings -> Privacy & Security -> Screen Recording after rebuilding."
    echo "         To keep permissions across rebuilds, run: ./scripts/setup-local-signing.sh"
else
    echo "==> Using code signing identity: $SIGN_IDENTITY"
fi

echo "==> Building Release $APP_NAME ($ARCH)..."
xcodebuild \
    -project "$ROOT_DIR/kaelShot.xcodeproj" \
    -scheme "$SCHEME_NAME" \
    -configuration Release \
    -destination "platform=macOS,arch=$ARCH" \
    -derivedDataPath "$DERIVED_DIR" \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=YES \
    build

BUILT_APP="$DERIVED_DIR/Build/Products/Release/$APP_NAME.app"
if [[ ! -d "$BUILT_APP" ]]; then
    echo "ERROR: Built app not found at $BUILT_APP" >&2
    exit 1
fi

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"
cp -R "$BUILT_APP" "$DIST_DIR/$APP_NAME.app"

echo "==> Signing $DIST_DIR/$APP_NAME.app..."
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    codesign --force --deep --options runtime --entitlements "$ENTITLEMENTS" --sign - "$DIST_DIR/$APP_NAME.app"
else
    codesign --force --deep --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$DIST_DIR/$APP_NAME.app"
fi

echo "==> Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$DIST_DIR/$APP_NAME.app"
codesign -dr - "$DIST_DIR/$APP_NAME.app"

echo "==> Creating DMG installer..."
DMG_STAGING="$DIST_DIR/dmg-staging"
DMG_PATH="$DIST_DIR/${ARCHIVE_NAME}-${VERSION}-${ARCH}.dmg"
rm -rf "$DMG_STAGING" "$DMG_PATH"
mkdir -p "$DMG_STAGING"
cp -R "$DIST_DIR/$APP_NAME.app" "$DMG_STAGING/"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGING" \
    -ov \
    -format UDZO \
    "$DMG_PATH"
rm -rf "$DMG_STAGING"
hdiutil verify "$DMG_PATH"

echo "==> Creating ZIP archive..."
ZIP_PATH="$DIST_DIR/${ARCHIVE_NAME}-${VERSION}-${ARCH}.zip"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$DIST_DIR/$APP_NAME.app" "$ZIP_PATH"

echo "==> Packaging complete:"
ls -lh "$DIST_DIR/$APP_NAME.app" "$DMG_PATH" "$ZIP_PATH"
