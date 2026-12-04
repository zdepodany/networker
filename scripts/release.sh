#!/bin/zsh
# Sestaví Release build podepsaný Developer ID, zabalí ho do .dmg, nechá ho notarizovat a přibije ticket.
# Jednorázově je potřeba: certifikát „Developer ID Application“ (Xcode → Settings → Accounts)
# a uložené přihlašovací údaje: xcrun notarytool store-credentials networker-notary --apple-id … --team-id QXPR3K97XX
set -euo pipefail
cd "${0:A:h}/.."

NOTARY_PROFILE="${NOTARY_PROFILE:-networker-notary}"
OUT="build/release"
ARCHIVE="$OUT/Networker.xcarchive"
VERSION=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)
DMG="$OUT/Networker-$VERSION.dmg"

rm -rf "$OUT"
mkdir -p "$OUT"

echo "▸ xcodegen generate"
xcodegen generate --quiet

echo "▸ archiv (Release)"
xcodebuild -project Networker.xcodeproj -scheme Networker -configuration Release \
  -archivePath "$ARCHIVE" -allowProvisioningUpdates -quiet archive

echo "▸ export (Developer ID)"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/export" \
  -exportOptionsPlist scripts/ExportOptions.plist -allowProvisioningUpdates -quiet

APP="$OUT/export/Networker.app"
codesign --verify --deep --strict "$APP"

echo "▸ dmg"
STAGING="$OUT/dmg"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -quiet -volname "Networker $VERSION" -srcfolder "$STAGING" -fs HFS+ -format UDZO "$DMG"
codesign --sign "Developer ID Application" --timestamp "$DMG"

echo "▸ notarizace (může trvat několik minut)"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

echo "✓ $DMG"
