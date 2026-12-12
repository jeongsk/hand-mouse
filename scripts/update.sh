#!/bin/bash
# HandMouse를 최신으로 바꾼다. 명령 하나로 아래를 차례로 한다.
#   1. git pull (fast-forward만)
#   2. ./scripts/build-app.sh 로 앱 빌드
#   3. 실행 중인 HandMouse 끄기
#   4. 설치된 앱 바꾸기 (처음이면 /Applications, 쓸 수 없으면 ~/Applications 에 설치)
#   5. 다시 켜기
#
# 쓰는 법:
#   ./scripts/update.sh            # 새 커밋이 있을 때만 빌드하고 바꾼다
#   ./scripts/update.sh --force    # 새 커밋이 없어도 다시 빌드하고 바꾼다
#   ./scripts/update.sh --no-pull  # 받아 오지 않고 지금 코드로 빌드해서 바꾼다 (--force 포함)
#   ./scripts/update.sh --no-open  # 바꾼 뒤 켜지 않는다
set -euo pipefail

APP_NAME="HandMouse"
PROCESS_NAME="HandMouse"

FORCE=0
PULL=1
OPEN=1

usage() {
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
}

for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    --no-pull) PULL=0; FORCE=1 ;;
    --no-open) OPEN=0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "알 수 없는 옵션: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

step() { printf '\n==> %s\n' "$1"; }
info() { printf '    %s\n' "$1"; }
fail() { printf '\n실패: %s\n' "$1" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "macOS에서만 쓸 수 있어요."
command -v git >/dev/null || fail "git이 없어요."
command -v swift >/dev/null || fail "swift가 없어요. Xcode나 명령줄 도구를 설치해 주세요."

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || fail "$ROOT 는 git 저장소가 아니에요."

BUILT_APP="$ROOT/build/$APP_NAME.app"
PLISTBUDDY=/usr/libexec/PlistBuddy

installed_commit() {
  "$PLISTBUDDY" -c "Print :HandMouseGitCommit" "$1/Contents/Info.plist" 2>/dev/null || true
}

is_adhoc() {
  codesign -dv "$1" 2>&1 | grep -q 'Signature=adhoc'
}

# --- 1. 받아 오기 ---------------------------------------------------------
OLD_HEAD="$(git rev-parse HEAD)"
if [ "$PULL" -eq 1 ]; then
  step "최신 코드 받아 오는 중"
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    git status --short --untracked-files=no >&2
    fail "고친 파일이 있어서 받아 오지 않았어요. 커밋하거나 'git stash'로 치워 둔 뒤 다시 실행해 주세요."
  fi
  BRANCH="$(git symbolic-ref --quiet --short HEAD)" || fail "브랜치가 아닌 커밋을 보고 있어요. 'git switch main' 뒤에 다시 실행해 주세요."
  git rev-parse --abbrev-ref --symbolic-full-name '@{u}' >/dev/null 2>&1 \
    || fail "'$BRANCH' 브랜치에 연결된 원격 브랜치가 없어요."
  if ! git pull --ff-only --quiet; then
    fail "받아 오지 못했어요. 이 맥에서 만든 커밋이 원격과 갈라졌을 수 있어요. 'git status'로 확인해 주세요."
  fi
fi
NEW_HEAD="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short HEAD)"

if [ "$OLD_HEAD" != "$NEW_HEAD" ]; then
  info "새로 받은 변경:"
  git log --oneline --no-decorate "$OLD_HEAD..$NEW_HEAD" | head -n 20 | sed 's/^/      /'
elif [ "$PULL" -eq 1 ]; then
  info "새 커밋은 없어요. 지금: $SHORT"
fi

# --- 설치할 곳 정하기 -------------------------------------------------------
if [ -d "/Applications/$APP_NAME.app" ]; then
  INSTALL_DIR="/Applications"
elif [ -d "$HOME/Applications/$APP_NAME.app" ]; then
  INSTALL_DIR="$HOME/Applications"
elif [ -w "/Applications" ]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="$HOME/Applications"
fi
DEST="$INSTALL_DIR/$APP_NAME.app"
if { [ -e "$INSTALL_DIR" ] && [ ! -w "$INSTALL_DIR" ]; } || { [ -e "$DEST" ] && [ ! -w "$DEST" ]; }; then
  fail "$DEST 를 바꿀 권한이 없어요. Finder에서 그 앱을 지우거나 ~/Applications 로 옮긴 뒤 다시 실행해 주세요."
fi

if [ "$FORCE" -eq 0 ] && [ -d "$DEST" ] && [ "$(installed_commit "$DEST")" = "$NEW_HEAD" ]; then
  printf '\n이미 최신이에요 (%s, %s). 다시 빌드하려면 --force 를 붙여 주세요.\n' "$SHORT" "$DEST"
  exit 0
fi

# --- 2. 빌드 ----------------------------------------------------------------
step "앱 빌드하는 중 (처음에는 몇 분 걸릴 수 있어요)"
"$ROOT/scripts/build-app.sh"
[ -d "$BUILT_APP" ] || fail "빌드 결과($BUILT_APP)가 없어요."

SIGNING_CHANGED=0
if [ -d "$DEST" ] && is_adhoc "$DEST" && ! is_adhoc "$BUILT_APP"; then
  SIGNING_CHANGED=1
fi

# --- 3. 실행 중인 앱 끄기 ---------------------------------------------------
WAS_RUNNING=0
if pgrep -x "$PROCESS_NAME" >/dev/null; then
  WAS_RUNNING=1
  step "실행 중인 $APP_NAME 끄는 중"
  # SIGTERM을 받으면 앱이 눌린 버튼을 정리하고 스스로 끝난다.
  pkill -TERM -x "$PROCESS_NAME" || true
  for _ in $(seq 1 50); do
    pgrep -x "$PROCESS_NAME" >/dev/null || break
    sleep 0.1
  done
  if pgrep -x "$PROCESS_NAME" >/dev/null; then
    info "5초 안에 안 꺼져서 강제로 끕니다."
    pkill -KILL -x "$PROCESS_NAME" || true
    sleep 0.5
  fi
fi

# --- 4. 바꾸기 --------------------------------------------------------------
step "$DEST 에 설치하는 중"
mkdir -p "$INSTALL_DIR"
STAGE="$INSTALL_DIR/.$APP_NAME.app.updating"
rm -rf "$STAGE"
trap 'rm -rf "$STAGE"' EXIT
ditto "$BUILT_APP" "$STAGE"
rm -rf "$DEST"
mv "$STAGE" "$DEST"
trap - EXIT

# --- 5. 다시 켜기 -----------------------------------------------------------
if [ "$OPEN" -eq 1 ]; then
  step "$APP_NAME 켜는 중"
  open "$DEST"
elif [ "$WAS_RUNNING" -eq 1 ]; then
  info "--no-open 이라 켜지 않았어요. 'open \"$DEST\"'로 켤 수 있어요."
fi

printf '\n업데이트 끝: %s (%s)\n' "$SHORT" "$DEST"

if [ "$SIGNING_CHANGED" -eq 1 ]; then
  cat <<'EOF'

알림: 이번부터 고정 서명으로 바뀌어서, macOS가 권한을 한 번 더 물을 거예요.
  카메라, 손쉬운 사용, 입력 모니터링을 다시 켜 주세요. 이번이 마지막이에요.
  시스템 설정에 예전 HandMouse 항목이 남아 켜도 안 되면, 아래를 실행해 예전 기록을 지운 뒤 앱을 다시 켜 주세요.
    tccutil reset Camera com.jeongsk.handmouse
    tccutil reset Accessibility com.jeongsk.handmouse
    tccutil reset ListenEvent com.jeongsk.handmouse
EOF
elif is_adhoc "$DEST"; then
  cat <<'EOF'

참고: 임시 서명이라 macOS가 권한을 다시 물을 수 있어요.
  ./scripts/setup-signing.sh 를 한 번 실행해 두면 다음 업데이트부터는 묻지 않아요.
EOF
fi
