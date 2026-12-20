#!/bin/zsh
# 配布用の Hisashi.dmg を作る
# 開くと Hisashi.app と「アプリケーション」フォルダへの近道が並び、ドラッグで入れられる
set -e
cd "$(dirname "$0")"
UNIVERSAL=1 ./build.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
STAGE=build/dmg
DMG=build/Hisashi-$VERSION.dmg
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R build/Hisashi.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "Hisashi" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
echo "DMG: $DMG"
