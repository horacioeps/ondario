#!/bin/zsh
# Builds the app into build/. --install copies it to ~/Applications; --zip makes the file for a GitHub release.
# --universal builds for Apple silicon and Intel (slower).
set -euo pipefail
cd "$(dirname "$0")/.."
NAME="Ondario"          # also in Sources/EditorCore/Model.swift
ID="com.horacio.ondario"
# The speech recognition of macOS 26 needs the SDK of Xcode 26. Without it everything else works the same.
[[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]] && export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
VERSION=$(<VERSION)
APP="build/$NAME.app"

if [[ " $* " == *" --universal "* ]]; then
  # One architecture at a time: both at once needs Xcode.
  PIDS=()
  for a in arm64 x86_64; do swift build -c release --product EditorApp --triple $a-apple-macosx14.0 --scratch-path .build/$a & PIDS+=($!); done
  for p in $PIDS; do wait $p; done
  mkdir -p build
  lipo -create -output build/EditorApp .build/{arm64,x86_64}/release/EditorApp
else
  swift build -c release --product EditorApp
  mkdir -p build; cp .build/release/EditorApp build/EditorApp
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv build/EditorApp "$APP/Contents/MacOS/Ondario"
strip -x "$APP/Contents/MacOS/Ondario"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp CHANGELOG.md MANUAL.md "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>Ondario</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>OndarioBuilt</key><string>$(date -u +%Y-%m-%dT%H:%M:%SZ)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSMicrophoneUsageDescription</key><string>To record your voice when you press Record.</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>UIDesignRequiresCompatibility</key><true/>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Folder of voice notes</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>None</string>
    <key>LSItemContentTypes</key><array><string>public.folder</string></array>
  </dict></array>
</dict></plist>
PLIST
# A release uses the Developer ID certificate, if there is one; at home, the development one keeps permissions between builds.
KIND="Apple Development"; [[ " $* " == *" --zip "* ]] && KIND="Developer ID Application"
SIGN=$(security find-identity -v -p codesigning 2>/dev/null | awk -v k="\"$KIND:" 'index($0, k) {print $2; exit}')
if [[ -n "$SIGN" && "$KIND" == Developer* ]]; then
  codesign --force --options runtime --timestamp --entitlements scripts/entitlements.plist --sign "$SIGN" "$APP"
else
  codesign --force --sign "${SIGN:--}" "$APP"
fi
echo "Built $APP $VERSION"
if [[ " $* " == *" --zip "* ]]; then
  Z="build/${NAME// /-}-$VERSION-mac.zip"; rm -f "$Z"
  ditto -c -k --keepParent "$APP" "$Z"
  # With an App Store Connect key in the environment, Apple checks the app and the approval travels inside it.
  if [[ -n "$SIGN" && -n "${ASC_KEY_ID:-}" ]]; then
    xcrun notarytool submit "$Z" --key "${ASC_KEY_PATH/#\~/$HOME}" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait --timeout 9m
    xcrun stapler staple "$APP"
    rm -f "$Z"; ditto -c -k --keepParent "$APP" "$Z"
  fi
  shasum -a 256 "$Z"
fi
if [[ " $* " == *" --install "* ]]; then
  mkdir -p ~/Applications; rm -rf ~/Applications/"$NAME.app"; cp -R "$APP" ~/Applications/; echo "Installed in ~/Applications"
fi
