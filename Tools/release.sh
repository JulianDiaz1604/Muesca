#!/bin/bash
# Publica una version: arma el DMG, lo firma para Sparkle, crea el Release en GitHub
# y agrega la version a appcast.xml. Ver CONTRIBUTING.md.
# Uso: Tools/release.sh
# Las novedades salen de la seccion de esa version en CHANGELOG.md, que tambien va dentro de la app.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="JulianDiaz1604/Muesca"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Info.plist)
MINIMUM=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" Info.plist)
TAG="v$VERSION"
mkdir -p build
NOTES="build/notes-$VERSION.md"
awk -v version="## $VERSION" '/^## /{found = ($0 == version)} found' CHANGELOG.md > "$NOTES"
if ! grep -q '^- ' "$NOTES"; then
    echo "Falta la seccion \"## $VERSION\" en CHANGELOG.md. Sin ella nadie veria que cambio."
    exit 1
fi

if rg -q "<sparkle:version>$BUILD</sparkle:version>" appcast.xml; then
    echo "La version $BUILD ya esta en appcast.xml. Sube CFBundleVersion en Info.plist."
    exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
    echo "Hay cambios sin commit. Haz commit antes de publicar."
    exit 1
fi

Tools/make-dmg.sh
DMG="build/Muesca-$VERSION.dmg"
# Devuelve: sparkle:edSignature="..." length="..."
SIGNATURE=$(.build/artifacts/sparkle/Sparkle/bin/sign_update --account muesca "$DMG")
URL="https://github.com/$REPO/releases/download/$TAG/Muesca-$VERSION.dmg"

PRERELEASE=()
[[ "$VERSION" == *-* ]] && PRERELEASE=(--prerelease)
gh release create "$TAG" "$DMG" --repo "$REPO" --target "$(git rev-parse HEAD)" \
    --title "Muesca $VERSION" --notes-file "$NOTES" "${PRERELEASE[@]}"

python3 - "$VERSION" "$BUILD" "$MINIMUM" "$URL" "$SIGNATURE" "$NOTES" <<'PY'
import html, re, sys
from email.utils import formatdate
version, build, minimum, url, signature, notes = sys.argv[1:]

# Markdown sencillo a HTML: titulos, listas y negritas.
lines, out, in_list = open(notes).read().splitlines(), [], False
for line in lines:
    text = html.escape(line.strip())
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)
    item = re.match(r"^[-*]\s+(.*)", text)
    if item and not in_list: out.append("<ul>"); in_list = True
    if not item and in_list: out.append("</ul>"); in_list = False
    if item: out.append(f"<li>{item.group(1)}</li>")
    elif text.startswith("#"): out.append(f"<h3>{text.lstrip('#').strip()}</h3>")
    elif text: out.append(f"<p>{text}</p>")
if in_list: out.append("</ul>")

item = f"""        <item>
            <title>Muesca {version}</title>
            <pubDate>{formatdate(localtime=True)}</pubDate>
            <sparkle:version>{build}</sparkle:version>
            <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>{minimum}</sparkle:minimumSystemVersion>
            <description><![CDATA[{''.join(out)}]]></description>
            <enclosure url="{url}" {signature} type="application/octet-stream"/>
        </item>
"""
path = "appcast.xml"
feed = open(path).read()
marker = "<language>es</language>\n"
assert marker in feed
open(path, "w").write(feed.replace(marker, marker + item, 1))
PY

git add appcast.xml
git commit -m "chore: publish $VERSION in the appcast"
echo "Publicada $TAG. Abre un pull request a main para que llegue a las apps instaladas."
