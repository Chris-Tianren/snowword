#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

configuration=${1:-release}
case "$configuration" in
  debug|release) ;;
  *)
    echo "Usage: $0 [debug|release]" >&2
    exit 2
    ;;
esac

swift build --configuration "$configuration"
binary_dir="$(swift build --configuration "$configuration" --show-bin-path)"
mkdir -p dist
destination="$PWD/dist/SnowWord.app"
staging="$(mktemp -d "$PWD/dist/.build-app.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/SnowWord.app"
resources="$app/Contents/Resources"

mkdir -p "$app/Contents/MacOS" "$resources/Fonts"
install -m 755 "$binary_dir/WordsIntoSnow" "$app/Contents/MacOS/WordsIntoSnow"
install -m 644 Sources/WordsIntoSnow/Resources/Fonts/Caveat.ttf "$resources/Fonts/Caveat.ttf"
install -m 644 Sources/WordsIntoSnow/Resources/Fonts/OFL-Caveat.txt "$resources/Fonts/OFL-Caveat.txt"
install -m 644 Sources/WordsIntoSnow/Resources/Branding/SnowWord.icns "$resources/SnowWord.icns"
install -m 644 Sources/WordsIntoSnow/Resources/Branding/SnowWordWordmark.png "$resources/SnowWordWordmark.png"
install -m 644 LICENSE "$resources/LICENSE"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>WordsIntoSnow</string>
  <key>CFBundleIdentifier</key><string>app.wordsintosnow.desktop</string>
  <key>CFBundleName</key><string>SnowWord</string>
  <key>CFBundleDisplayName</key><string>SnowWord</string>
  <key>CFBundleIconFile</key><string>SnowWord.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.4.17</string>
  <key>CFBundleVersion</key><string>22</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

support_url="${SNOWWORD_SUPPORT_URL-https://ko-fi.com/tianrenzhang}"
if [[ -n "$support_url" ]]; then
  /usr/bin/plutil -insert SnowWordSupportURL -string "$support_url" "$app/Contents/Info.plist"
fi

codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
if [[ -e "$destination" ]]; then
  mv "$destination" "$staging/Previous.app"
fi
if ! mv "$app" "$destination"; then
  if [[ -e "$staging/Previous.app" ]]; then mv "$staging/Previous.app" "$destination"; fi
  exit 1
fi
echo "$destination"
