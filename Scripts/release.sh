#!/bin/zsh
# Ships a version: builds, signs, notarises, makes build/AmSaber.dmg, creates the GitHub
# release, adds it to the update feed (site/appcast.xml) and publishes the site.
#   Scripts/release.sh 0.2.0 "What's new, in a line or two"
# Needs, once per Mac:
#   - a Developer ID Application certificate in the keychain
#   - notarytool credentials: xcrun notarytool store-credentials amsaber --key AuthKey_XXXX.p8 --key-id XXXX --issuer <issuer-id>
#   - the Sparkle key in the keychain (account "amsaber"); restore a backup with
#     .build/artifacts/sparkle/Sparkle/bin/generate_keys --account amsaber -f <file>
set -e
cd "$(dirname "$0")/.."
VERSION=${1:?usage: Scripts/release.sh <version> "notes"}
NOTES=${2:?usage: Scripts/release.sh <version> "notes"}
IDENTITY=$(security find-identity -v -p codesigning | grep -m1 "Developer ID Application" | sed -E 's/.*"(.*)"/\1/')
[ -n "$IDENTITY" ] || { echo "No Developer ID Application certificate in the keychain"; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first"; exit 1; }
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && { echo "v$VERSION already exists"; exit 1; }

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

# GitHub release
git tag v$VERSION && git push -q origin v$VERSION
gh release create v$VERSION $DMG --title "Am Saber $VERSION" --notes "$NOTES"

# Update feed: Sparkle signature of the DMG, newest item first
SIG=$(.build/artifacts/sparkle/Sparkle/bin/sign_update --account amsaber $DMG)
python3 Scripts/appcast.py site/appcast.xml "$VERSION" "$NOTES" \
  "https://github.com/youssef-sobhy/amsaber/releases/download/v$VERSION/AmSaber.dmg" "$SIG"
git add site/appcast.xml && git commit -qm "Am Saber $VERSION in the update feed" && git push -q
./Scripts/site.sh
echo "Released $VERSION"
