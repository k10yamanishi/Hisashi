#!/bin/zsh
# ビルドして Hisashi.app を作る
set -e
cd "$(dirname "$0")"
# UNIVERSAL=1 のときは Apple シリコンと Intel の両方で動く形でビルドする（配布用）
if [[ "$UNIVERSAL" == 1 ]]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Hisashi"
else
  swift build -c release
  BIN=.build/release/Hisashi
fi
APP=build/Hisashi.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/"
# 署名の条件を「中身」ではなく「識別名」にする。
# こうしないと作り直すたびに別のアプリ扱いになり、カレンダーや画面収録の許可が外れる
codesign --force --sign - --identifier local.hisashi \
  --requirements '=designated => identifier "local.hisashi"' "$APP"
echo "Built: $APP"
