#!/bin/bash
# Compila The Hackintosher in modalità release e crea un bundle .app firmato ad-hoc.
# Uso: ./Scripts/build-app.sh      → produce build/The Hackintosher.app
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="The Hackintosher"
BUNDLE_ID="com.thehackintosher.app"
VERSION="0.1.0"
OUT="$ROOT/build/$APP_NAME.app"

cd "$ROOT"
python3 -B Scripts/l10n/gen.py --check
plutil -lint Resources/Localization/*.lproj/Localizable.strings
swift build -c release
BIN="$(swift build -c release --show-bin-path)/TheHackintosher"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/TheHackintosher"

# Icona: rigenerata con iconutil dall'iconset (sorgente: Design/AppIcon.svg);
# se iconutil non è disponibile si usa il file .icns già pronto.
if command -v iconutil >/dev/null 2>&1 && [ -d "$ROOT/Resources/AppIcon.iconset" ]; then
    iconutil -c icns "$ROOT/Resources/AppIcon.iconset" -o "$OUT/Contents/Resources/AppIcon.icns"
else
    cp "$ROOT/Resources/AppIcon.icns" "$OUT/Contents/Resources/AppIcon.icns"
fi

# Traduzioni: ogni <lingua>.lproj contiene Localizable.strings (chiave = testo italiano).
LANGS=""
if [ -d "$ROOT/Resources/Localization" ]; then
    for dir in "$ROOT"/Resources/Localization/*.lproj; do
        cp -R "$dir" "$OUT/Contents/Resources/"
        LANGS="$LANGS<string>$(basename "$dir" .lproj)</string>"
    done
fi

cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>TheHackintosher</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array>$LANGS</array>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Firma ad-hoc (nessun sandbox: l'app deve eseguire ioreg, system_profiler, pmset…).
codesign --force --deep --sign - "$OUT"
echo "Creato: $OUT"
