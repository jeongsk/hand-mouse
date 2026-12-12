#!/bin/bash
# HandMouse.app 번들을 만든다.
#   ./scripts/build-app.sh                          # 릴리스 빌드 + 서명
#   SIGN_IDENTITY="다른 인증서 이름" ./scripts/build-app.sh
# 결과: build/HandMouse.app
#
# 서명: SIGN_IDENTITY가 없으면 키체인에 'HandMouse Dev' 인증서가 있는지 보고
# 있으면 그것으로, 없으면 임시(ad-hoc) 서명을 한다.
# 'HandMouse Dev' 인증서는 ./scripts/setup-signing.sh 로 한 번만 만들면 된다.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/build/HandMouse.app"
DEFAULT_IDENTITY="HandMouse Dev"

swift build -c release --product HandMouse
BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/HandMouse" "$APP/Contents/MacOS/HandMouse"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# 어느 커밋으로 만든 앱인지 적어 둔다. update.sh가 이미 최신인지 볼 때 쓴다.
if COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"; then
  /usr/libexec/PlistBuddy -c "Add :HandMouseGitCommit string $COMMIT" "$APP/Contents/Info.plist"
fi
# 어느 저장소 폴더에서 만든 앱인지 적어 둔다. 메뉴의 '업데이트 확인'이 이 폴더의 스크립트를 쓴다.
plutil -insert HandMouseRepoPath -string "$ROOT" "$APP/Contents/Info.plist"

has_identity() {
  # 스스로 만든 인증서는 '신뢰됨'이 아니라서 -v(유효한 것만)를 붙이면 안 보인다.
  # 신뢰되지 않아도 코드 서명에는 쓸 수 있다.
  security find-identity -p codesigning 2>/dev/null | grep -Fq "\"$1\""
}

IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] && has_identity "$DEFAULT_IDENTITY"; then
  IDENTITY="$DEFAULT_IDENTITY"
fi

if [ -n "$IDENTITY" ]; then
  # 강화된 런타임(--options runtime)은 공증용이라 쓰지 않는다.
  # 켜면 카메라 권한 항목(entitlement) 없이는 카메라가 막힌다.
  codesign --force --sign "$IDENTITY" "$APP"
  echo "서명: $IDENTITY (다시 빌드해도 권한이 유지돼요)"
else
  codesign --force --sign - "$APP"
  echo "경고: 임시(ad-hoc) 서명입니다. 다시 빌드할 때마다 macOS가 권한을 새로 물을 수 있어요."
  echo "      ./scripts/setup-signing.sh 를 한 번 실행하면 다음 빌드부터 고정 서명을 씁니다."
fi

echo "완료: $APP"
