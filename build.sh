#!/bin/bash
# Compila Muesca y arma Muesca.app. Uso: ./build.sh [--no-install]
# Con --no-install solo deja la app en build/, sin instalarla ni abrirla.
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v swift >/dev/null; then
    echo "Falta Swift. Ejecuta: xcode-select --install"
    exit 1
fi

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Muesca"

APP="build/Muesca.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Muesca"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp Resources/*.png Resources/AppIcon.icns CREDITS.md CHANGELOG.md "$APP/Contents/Resources/"

# Ayudante que lee lo que suena en otras apps. Lo carga /usr/bin/perl, que es arm64e.
ARCHS=(-arch x86_64)
[ "$(uname -m)" = arm64 ] && ARCHS=(-arch arm64 -arch arm64e)
HELPER="$APP/Contents/Frameworks/MediaHelper.dylib"
mkdir -p "$APP/Contents/Frameworks"
# Sparkle, que busca e instala las actualizaciones.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$SPARKLE"
ditto "$(dirname "$BIN")/Sparkle.framework" "$SPARKLE"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/Muesca" 2>/dev/null || true
clang -fobjc-arc -O2 -dynamiclib "${ARCHS[@]}" -mmacosx-version-min=14.0 -framework Foundation \
    Sources/MediaHelper/MediaHelper.m -o "$HELPER"
# Con un certificado fijo, macOS conserva los permisos entre compilaciones.
# Sin el, se firma ad hoc y hay que volver a dar Accesibilidad cada vez.
# El certificado conserva su nombre anterior, asi macOS no pide otra vez los permisos.
IDENTITY="Muesca Local"
SIGN="$IDENTITY"
if ! security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    echo "Aviso: no existe el certificado '$IDENTITY'; se firma ad hoc."
    SIGN="-"
fi
# Las piezas de Sparkle se firman de adentro hacia afuera, y la app al final.
SPARKLE_B="$SPARKLE/Versions/B"
codesign --force --sign "$SIGN" "$SPARKLE_B/XPCServices/Installer.xpc"
codesign --force --sign "$SIGN" --preserve-metadata=entitlements "$SPARKLE_B/XPCServices/Downloader.xpc"
codesign --force --sign "$SIGN" "$SPARKLE_B/Autoupdate"
codesign --force --sign "$SIGN" "$SPARKLE_B/Updater.app"
codesign --force --sign "$SIGN" "$SPARKLE"
codesign --force --sign "$SIGN" "$HELPER"
codesign --force --sign "$SIGN" "$APP"

[ "${1:-}" = "--no-install" ] && exit 0

DEST="$HOME/Applications"
mkdir -p "$DEST"
pkill -x Muesca || true
# La app se llamo MiMuesca un tiempo: se cierra y se manda a la papelera la copia vieja.
pkill -x MiMuesca || true
[ -d "$DEST/MiMuesca.app" ] && mv "$DEST/MiMuesca.app" "$HOME/.Trash/MiMuesca-$(date +%s).app"
ditto "$APP" "$DEST/Muesca.app"
# Finder guarda el icono en cache: se avisa que la app cambio.
touch "$DEST/Muesca.app"
echo "Instalada en $DEST/Muesca.app"
open "$DEST/Muesca.app"
