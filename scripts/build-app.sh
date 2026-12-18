#!/bin/bash
# dist/Peek.app を作る。--install で /Applications に入れて起動する。--zip でほかの Mac へ渡す用の zip も作る。
# PEEK_UNIVERSAL=1 を付けると Apple Silicon と Intel の両方で動く 1 本にする（配布用）
set -euo pipefail
cd "$(dirname "$0")/.."

APP=dist/Peek.app
DEST=/Applications/Peek.app
BIN="$APP/Contents/MacOS/Peek"
FLAGS=(-O -swift-version 5)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [ "${PEEK_UNIVERSAL:-}" = "1" ]; then
  for arch in arm64 x86_64; do
    swiftc "${FLAGS[@]}" -target "$arch-apple-macos14.0" Sources/*.swift -o "dist/Peek-$arch"
  done
  lipo -create dist/Peek-arm64 dist/Peek-x86_64 -output "$BIN"
  rm -f dist/Peek-arm64 dist/Peek-x86_64
else
  # この Mac の CPU（Apple Silicon なら arm64・Intel なら x86_64）向けに作る
  swiftc "${FLAGS[@]}" -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$BIN"
fi
strip -x "$BIN" 2>/dev/null || true
cp scripts/Info.plist "$APP/Contents/Info.plist"

if [ ! -f dist/AppIcon.icns ]; then
  rm -rf dist/AppIcon.iconset
  swift scripts/make-icon.swift dist/AppIcon.iconset
  iconutil -c icns dist/AppIcon.iconset -o dist/AppIcon.icns
  rm -rf dist/AppIcon.iconset
fi
cp dist/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP" >/dev/null 2>&1
echo "built: $APP ($(du -sh "$APP" | cut -f1) · $(lipo -archs "$BIN"))"

# --zip: ほかの Mac へ渡す用（USB・GitHub の Releases など）
if [ "${1:-}" = "--zip" ]; then
  rm -f dist/Peek.zip
  ditto -c -k --keepParent "$APP" dist/Peek.zip
  echo "zip: dist/Peek.zip ($(du -sh dist/Peek.zip | cut -f1))"
  exit 0
fi

[ "${1:-}" = "--install" ] || exit 0

# 同じ名前の別のアプリ・ファイルを消さないよう、入っている物が Peek（同じ ID）の .app か確かめる
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' scripts/Info.plist)
if [ -e "$DEST" ] || [ -L "$DEST" ]; then
  if [ -L "$DEST" ] || [ ! -d "$DEST" ]; then
    echo "中止: $DEST はアプリではありません。手で片付けてから実行してください" >&2
    exit 1
  fi
  OLD_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist" 2>/dev/null || true)
  if [ "$OLD_ID" != "$BUNDLE_ID" ]; then
    echo "中止: $DEST は別のアプリ（${OLD_ID:-ID 不明}）です。入れ替えるなら手で片付けてから実行してください" >&2
    exit 1
  fi
fi

# 入れ替える場所から動いている Peek だけを終わらせる（同じ名前のほかのプロセスは触らない）
for pid in $(pgrep -x Peek || true); do
  [ "$(ps -o comm= -p "$pid" 2>/dev/null)" = "$DEST/Contents/MacOS/Peek" ] && kill "$pid" 2>/dev/null || true
done
for _ in 1 2 3 4 5 6 7 8 9 10; do
  running=0
  for pid in $(pgrep -x Peek || true); do
    [ "$(ps -o comm= -p "$pid" 2>/dev/null)" = "$DEST/Contents/MacOS/Peek" ] && running=1
  done
  [ "$running" = 0 ] && break
  sleep 0.5
done

# 同じディスクの一時フォルダに用意してから入れ替える（途中で失敗しても前の版が残る）
STAGE=$(mktemp -d "$(dirname "$DEST")/.peek-install.XXXXXX")
cp -R "$APP" "$STAGE/Peek.app"
if [ -d "$DEST" ]; then mv "$DEST" "$STAGE/previous.app"; fi
# 置き場所が空いている時だけ入れる（その間にほかで作られていたら、中へ入れずに止まる）
if [ -e "$DEST" ] || ! mv "$STAGE/Peek.app" "$DEST"; then
  if [ -d "$STAGE/previous.app" ] && [ ! -e "$DEST" ] && mv "$STAGE/previous.app" "$DEST"; then
    rm -rf "$STAGE"
    echo "失敗: $DEST に入れられませんでした（前の版に戻しました）" >&2
  else
    echo "失敗: $DEST に入れられませんでした。前の版と新しい版は $STAGE に残しています" >&2
  fi
  exit 1
fi
rm -rf "$STAGE"
echo "installed: $DEST"
open "$DEST"
