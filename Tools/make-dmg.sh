#!/bin/bash
# Arma el instalador .dmg de Muesca con la ventana clasica: la app, una flecha
# y un acceso a Aplicaciones para arrastrarla, sobre un fondo propio.
# Uso: Tools/make-dmg.sh
# Necesita rsvg-convert (brew install librsvg). dmgbuild se instala solo en build/dmg-venv.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v rsvg-convert >/dev/null; then
    echo "Falta rsvg-convert. Ejecuta: brew install librsvg"
    exit 1
fi

VENV="build/dmg-venv"
if [ ! -x "$VENV/bin/dmgbuild" ]; then
    python3 -m venv "$VENV"
    "$VENV/bin/pip" install -q dmgbuild
fi

./build.sh --no-install </dev/null
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
NAME="Muesca-$VERSION"
WORK="build/dmg"
rm -rf "$WORK" "build/$NAME.dmg"
mkdir -p "$WORK"

# Fondo a 1x y 2x en un solo TIFF, para que se vea nitido en pantallas Retina.
rsvg-convert -w 660 -h 420 Tools/dmg-background.svg -o "$WORK/bg.png"
rsvg-convert -w 1320 -h 840 Tools/dmg-background.svg -o "$WORK/bg@2x.png"
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$WORK/background.tiff" 2>/dev/null

"$VENV/bin/dmgbuild" -s Tools/dmg-settings.py \
    -D app="$PWD/build/Muesca.app" -D background="$PWD/$WORK/background.tiff" \
    "Muesca" "build/$NAME.dmg" >/dev/null
rm -rf "$WORK"
hdiutil verify "build/$NAME.dmg" >/dev/null
echo "Instalador en build/$NAME.dmg"
