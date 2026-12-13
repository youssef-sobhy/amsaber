#!/bin/zsh
# Builds AmSaber and wraps it in a signed (ad-hoc) .app bundle: build/AmSaber.app
set -e
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
# Release builds run on Apple silicon and Intel
ARCH=(); [ $CONFIG = release ] && ARCH=(--arch arm64 --arch x86_64)
swift build -c $CONFIG $ARCH
BIN=$(swift build -c $CONFIG $ARCH --show-bin-path)
APP=build/AmSaber.app
rm -rf $APP
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources $APP/Contents/Frameworks
cp $BIN/AmSaber $APP/Contents/MacOS/AmSaber
# Sparkle (updates) ships as a framework next to the binary
ditto $BIN/Sparkle.framework $APP/Contents/Frameworks/Sparkle.framework
install_name_tool -add_rpath @executable_path/../Frameworks $APP/Contents/MacOS/AmSaber 2>/dev/null || true
for b in $BIN/*.bundle(N); do cp -R $b $APP/Contents/Resources/; done
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns $APP/Contents/Resources/
VERSION=${AMSABER_VERSION:-0.1.0}
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Am Saber</string>
  <key>CFBundleDisplayName</key><string>Am Saber</string>
  <key>CFBundleIdentifier</key><string>dev.amsaber.AmSaber</string>
  <key>CFBundleExecutable</key><string>AmSaber</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>SUFeedURL</key><string>https://amsaber.kairotechlabs.com/appcast.xml</string>
  <key>SUPublicEDKey</key><string>+PSkxsq1B7z4YDJkP0hAjKb2MpGgm+i1YNlB/lMeErY=</string>
  <key>SUEnableAutomaticChecks</key><true/>
</dict></plist>
PLIST
# Sign with a Developer ID when one is in the keychain (needed for notarising), otherwise ad hoc
IDENTITY=${AMSABER_SIGN:-$(security find-identity -v -p codesigning | grep -m1 "Developer ID Application" | sed -E 's/.*"(.*)"/\1/')}
# Inside out: Sparkle's helpers, then the framework, then the app
SIGN=(--force --sign "${IDENTITY:--}")
[ -n "$IDENTITY" ] && SIGN+=(--options runtime --timestamp)
SP=$APP/Contents/Frameworks/Sparkle.framework/Versions/B
codesign $SIGN $SP/XPCServices/Installer.xpc
codesign $SIGN --preserve-metadata=entitlements $SP/XPCServices/Downloader.xpc
codesign $SIGN $SP/Autoupdate
codesign $SIGN $SP/Updater.app
codesign $SIGN $APP/Contents/Frameworks/Sparkle.framework
codesign $SIGN $APP
echo "Built $APP $VERSION, signed by ${IDENTITY:-ad hoc}"
