#!/usr/bin/env bash
# =============================================================================
#  Ghost — empaqueta una versión descargable
#
#  Uso:  scripts/build-release.sh 1.1.0
#
#  Genera en dist/release/:
#    Ghost-<versión>.dmg   imagen de disco con Ghost.app y un acceso a Aplicaciones
#    Ghost-<versión>.zip   la misma app comprimida
#    SHA256SUMS.txt        sumas de verificación
#
#  La app es universal (Apple Silicon + Intel). Firma:
#    • Sin variables: firma ad-hoc (gratis). macOS avisará la primera vez que se abra.
#    • GHOST_SIGN_IDENTITY="Developer ID Application: Nombre (TEAMID)": firma de Apple
#      Developer con hardened runtime.
#    • GHOST_NOTARY_PROFILE=<perfil de `xcrun notarytool store-credentials`>: además la
#      notariza y le grapa el ticket, para que se abra sin ningún aviso.
# =============================================================================
set -euo pipefail

VERSION="${1:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Uso: $0 X.Y.Z" >&2; exit 2; }

APP_NAME="Ghost"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/dist/release"
APP="$OUT/$APP_NAME.app"
IDENTITY="${GHOST_SIGN_IDENTITY:-}"
NOTARY_PROFILE="${GHOST_NOTARY_PROFILE:-}"
BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)"

step() { printf '\n▸ %s\n' "$*"; }

rm -rf "$OUT"
mkdir -p "$OUT"

step "Compilando (arm64 + x86_64)"
for triple in arm64-apple-macosx14.0 x86_64-apple-macosx14.0; do
  swift build -c release --package-path "$ROOT" --triple "$triple"
done
ARM_BIN="$(swift build -c release --package-path "$ROOT" --triple arm64-apple-macosx14.0 --show-bin-path)/$APP_NAME"
X86_BIN="$(swift build -c release --package-path "$ROOT" --triple x86_64-apple-macosx14.0 --show-bin-path)/$APP_NAME"

step "Armando $APP_NAME.app $VERSION ($BUILD_NUMBER)"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$ARM_BIN" "$X86_BIN" -output "$APP/Contents/MacOS/$APP_NAME"
lipo -info "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Sources/Ghost/Resources/Info.plist" "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"
sed "s/^VERSION=\".*\"/VERSION=\"$VERSION\"/" "$ROOT/bin/ghost" > "$APP/Contents/Resources/ghost"
chmod 755 "$APP/Contents/Resources/ghost"

ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$ROOT/Assets/AppIcon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$ROOT/Assets/AppIcon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"

step "Firmando"
if [ -n "$IDENTITY" ]; then
  codesign --force --sign "$IDENTITY" --options runtime --timestamp "$APP/Contents/Resources/ghost"
  codesign --force --sign "$IDENTITY" --options runtime --timestamp "$APP"
  echo "Firmada con: $IDENTITY"
else
  codesign --force --deep --sign - "$APP"
  echo "Firma ad-hoc (sin cuenta de Apple Developer): macOS avisará al abrirla la primera vez."
fi
codesign --verify --deep --strict "$APP"

step "Creando el .dmg"
DMG="$OUT/$APP_NAME-$VERSION.dmg"
STAGE="$(mktemp -d)"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Aplicaciones"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
[ -n "$IDENTITY" ] && codesign --force --sign "$IDENTITY" --timestamp "$DMG"

if [ -n "$NOTARY_PROFILE" ]; then
  [ -n "$IDENTITY" ] || { echo "Notarizar requiere GHOST_SIGN_IDENTITY." >&2; exit 1; }
  step "Notarizando con Apple (tarda unos minutos)"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  xcrun stapler staple "$APP"
fi

step "Creando el .zip"
ditto -c -k --keepParent "$APP" "$OUT/$APP_NAME-$VERSION.zip"

(cd "$OUT" && shasum -a 256 "$APP_NAME-$VERSION.dmg" "$APP_NAME-$VERSION.zip" > SHA256SUMS.txt)
step "Listo"
ls -lh "$OUT"
