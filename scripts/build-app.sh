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

build_args=(--configuration "$configuration")
if [[ "$configuration" == debug ]]; then
  # The Lab runs the same full-resolution brush loops as the shipped app.
  # Keep debug controls and symbols, and leave the usual swift test build alone.
  build_args+=(--scratch-path .build/packaged-dev -Xswiftc -O)
fi
swift build "${build_args[@]}"
binary_dir="$(swift build "${build_args[@]}" --show-bin-path)"
mkdir -p dist
bundle_name=SnowWord
if [[ "$configuration" == debug ]]; then bundle_name="SnowWord Dev"; fi
destination="$PWD/dist/$bundle_name.app"
staging="$(mktemp -d "$PWD/dist/.build-app.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/$bundle_name.app"
resources="$app/Contents/Resources"

mkdir -p "$app/Contents/MacOS" "$resources/Fonts"
install -m 755 "$binary_dir/WordsIntoSnow" "$app/Contents/MacOS/WordsIntoSnow"
install -m 644 Sources/WordsIntoSnow/Resources/Fonts/Caveat.ttf "$resources/Fonts/Caveat.ttf"
install -m 644 Sources/WordsIntoSnow/Resources/Fonts/OFL-Caveat.txt "$resources/Fonts/OFL-Caveat.txt"
install -m 644 Sources/WordsIntoSnow/Resources/Branding/SnowWord.icns "$resources/SnowWord.icns"
install -m 644 Sources/WordsIntoSnow/Resources/Branding/SnowWordWordmark.png "$resources/SnowWordWordmark.png"
install -m 644 Sources/WordsIntoSnow/Resources/Branding/SnowWord-Dock.gif "$resources/SnowWord-Dock.gif"
install -m 644 Sources/WordsIntoSnow/Resources/Branding/AirDrawingGuide.png "$resources/AirDrawingGuide.png"
install -m 644 Sources/WordsIntoSnow/Resources/Branding/AirEraseGuide.png "$resources/AirEraseGuide.png"
for guide in AirDrawingGuide AirEraseGuide; do
  if [[ -f "Sources/WordsIntoSnow/Resources/Branding/$guide.gif" ]]; then
    install -m 644 "Sources/WordsIntoSnow/Resources/Branding/$guide.gif" "$resources/$guide.gif"
  fi
done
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
  <key>CFBundleShortVersionString</key><string>1.0.1</string>
  <key>CFBundleVersion</key><string>26</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSCameraUsageDescription</key><string>Air Drawing uses your camera to follow your hand on this Mac. Video is never saved or uploaded.</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

if [[ "$configuration" == debug ]]; then
  /usr/bin/plutil -replace CFBundleIdentifier -string app.wordsintosnow.desktop.dev "$app/Contents/Info.plist"
  /usr/bin/plutil -replace CFBundleName -string "$bundle_name" "$app/Contents/Info.plist"
  /usr/bin/plutil -replace CFBundleDisplayName -string "$bundle_name" "$app/Contents/Info.plist"
  /usr/bin/plutil -insert SnowWordDevMode -bool true "$app/Contents/Info.plist"
fi

support_url="${SNOWWORD_SUPPORT_URL-https://ko-fi.com/tianrenzhang}"
if [[ -n "$support_url" ]]; then
  /usr/bin/plutil -insert SnowWordSupportURL -string "$support_url" "$app/Contents/Info.plist"
fi

signing_identity=-
if [[ "$configuration" == debug ]]; then
  dev_signing_config="$HOME/Library/Application Support/SnowWord/dev-signing-identity"
  if [[ -n "${SNOWWORD_DEV_SIGNING_IDENTITY-}" ]]; then
    signing_identity="$SNOWWORD_DEV_SIGNING_IDENTITY"
  elif [[ -f "$dev_signing_config" ]]; then
    IFS= read -r signing_identity < "$dev_signing_config" || [[ -n "$signing_identity" ]]
    if [[ -z "$signing_identity" || "$signing_identity" == "-" ]]; then
      echo "Set a Keychain signing identity in $dev_signing_config." >&2
      exit 1
    fi
  fi
fi
codesign --force --sign "$signing_identity" --entitlements scripts/SnowWord.entitlements "$app"
codesign --verify --deep --strict "$app"
if [[ -e "$destination" ]]; then
  mv "$destination" "$staging/Previous.app"
fi
if ! mv "$app" "$destination"; then
  if [[ -e "$staging/Previous.app" ]]; then mv "$staging/Previous.app" "$destination"; fi
  exit 1
fi
echo "$destination"
