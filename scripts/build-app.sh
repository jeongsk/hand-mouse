#!/bin/sh
# HandMouse.app 번들을 만든다.
#   ./scripts/build-app.sh            # 릴리스 빌드 + 서명
#   SIGN_IDENTITY="HandMouse Dev" ./scripts/build-app.sh
# 결과: build/HandMouse.app
set -eu

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/build/HandMouse.app"

swift build -c release --product HandMouse
BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/HandMouse" "$APP/Contents/MacOS/HandMouse"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP"
  echo "서명: $SIGN_IDENTITY"
else
  codesign --force --sign - "$APP"
  echo "경고: 임시(ad-hoc) 서명입니다. 다시 빌드할 때마다 macOS가 권한을 새로 물을 수 있어요."
  echo "      README의 '권한이 자꾸 풀릴 때'를 보고 SIGN_IDENTITY를 지정해 주세요."
fi

echo "완료: $APP"
