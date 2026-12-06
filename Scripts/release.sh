#!/bin/zsh
# Builds, signs, notarises and staples Am Saber, then packs it as build/AmSaber.dmg for a GitHub release.
#   Scripts/release.sh 0.2.0
# Needs a Developer ID Application certificate in the keychain and notarytool credentials
# saved once with:
#   xcrun notarytool store-credentials amsaber --key AuthKey_XXXX.p8 --key-id XXXX --issuer <issuer-id>
set -e
cd "$(dirname "$0")/.."
VERSION=${1:?usage: Scripts/release.sh <version>}
IDENTITY=$(security find-identity -v -p codesigning | grep -m1 "Developer ID Application" | sed -E 's/.*"(.*)"/\1/')
[ -n "$IDENTITY" ] || { echo "No Developer ID Application certificate in the keychain"; exit 1; }
AMSABER_VERSION=$VERSION ./Scripts/bundle.sh release
APP=build/AmSaber.app
DMG=build/AmSaber.dmg

# Notarise the app on its own so it keeps its ticket once dragged out of the disk image.
ZIP=build/notarise.zip
rm -f $ZIP
ditto -c -k --keepParent $APP $ZIP
xcrun notarytool submit $ZIP --keychain-profile amsaber --wait
xcrun stapler staple $APP
rm -f $ZIP

# Disk image with the app and a shortcut to Applications.
STAGE=build/dmg
rm -rf $STAGE $DMG
mkdir -p $STAGE
cp -R $APP $STAGE/
ln -s /Applications $STAGE/Applications
hdiutil create -volname "Am Saber" -srcfolder $STAGE -fs HFS+ -format UDZO -ov $DMG >/dev/null 2>&1
rm -rf $STAGE
codesign --sign "$IDENTITY" --timestamp $DMG
xcrun notarytool submit $DMG --keychain-profile amsaber --wait
xcrun stapler staple $DMG
spctl --assess --type open --context context:primary-signature --verbose $DMG
echo "Ready: $DMG"
