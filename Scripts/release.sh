#!/bin/zsh
# Builds, signs, notarises and staples Am Saber, then zips it for a GitHub release.
#   Scripts/release.sh 0.1.0
# Needs a Developer ID Application certificate in the keychain and notarytool credentials
# saved once with:
#   xcrun notarytool store-credentials amsaber --key AuthKey_XXXX.p8 --key-id XXXX --issuer <issuer-id>
set -e
cd "$(dirname "$0")/.."
VERSION=${1:?usage: Scripts/release.sh <version>}
security find-identity -v -p codesigning | grep -q "Developer ID Application" || { echo "No Developer ID Application certificate in the keychain"; exit 1; }
AMSABER_VERSION=$VERSION ./Scripts/bundle.sh release
APP=build/AmSaber.app
ZIP=build/AmSaber-$VERSION.zip
rm -f $ZIP
ditto -c -k --keepParent $APP $ZIP
xcrun notarytool submit $ZIP --keychain-profile amsaber --wait
xcrun stapler staple $APP
rm -f $ZIP
ditto -c -k --keepParent $APP $ZIP
spctl --assess --type execute --verbose $APP
echo "Ready: $ZIP"
