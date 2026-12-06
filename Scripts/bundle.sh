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
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp $BIN/AmSaber $APP/Contents/MacOS/AmSaber
for b in $BIN/*.bundle(N); do cp -R $b $APP/Contents/Resources/; done
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns $APP/Contents/Resources/
VERSION=$(git describe --tags --always 2>/dev/null || echo 0.1.0)
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Am Saber</string>
  <key>CFBundleDisplayName</key><string>Am Saber</string>
  <key>CFBundleIdentifier</key><string>dev.amsaber.AmSaber</string>
  <key>CFBundleExecutable</key><string>AmSaber</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${AMSABER_VERSION:-0.1.0}</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Sign with a Developer ID when one is in the keychain (needed for notarising), otherwise ad hoc
IDENTITY=${AMSABER_SIGN:-$(security find-identity -v -p codesigning | grep -m1 "Developer ID Application" | sed -E 's/.*"(.*)"/\1/')}
if [ -n "$IDENTITY" ]; then
  codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" $APP
  echo "Built $APP, signed by $IDENTITY"
else
  codesign --force --deep --sign - $APP >/dev/null 2>&1
  echo "Built $APP, signed ad hoc"
fi
