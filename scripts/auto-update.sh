#!/bin/bash
# HandMouse 자동 업데이트. 저장소에 새 커밋이 있으면 ./scripts/update.sh 를 대신 돌린다.
#
# 쓰는 법:
#   ./scripts/auto-update.sh on       # 1시간마다(그리고 로그인할 때) 알아서 확인하고 업데이트하기 켜기
#   ./scripts/auto-update.sh off      # 끄기
#   ./scripts/auto-update.sh status   # 켜져 있는지, 최근 기록 보기
#   ./scripts/auto-update.sh check    # 새 버전이 있는지만 보기 (바꾸지 않음)
#   ./scripts/auto-update.sh now      # 지금 확인하고 새 버전이 있으면 바로 업데이트
#   ./scripts/auto-update.sh run      # 자동 실행용. 손 조작 중이면 끝날 때까지 기다렸다가 업데이트
#
# 기록: ~/Library/Logs/HandMouse/update.log
# 업데이트는 아래가 모두 맞을 때만 한다.
#   - main 브랜치에 있고, 고친 파일(추적 중인 파일)이 없다
#   - 이 맥의 커밋이 원격(origin/main)보다 뒤에 있을 뿐 갈라지지 않았다
#   - 원격에 새 커밋이 있거나, 설치된 앱이 지금 커밋으로 만든 것이 아니다
# git 은 암호를 묻지 않는다. 저장된 로그인(키체인, ssh 키)으로 안 되면 조용히 실패하고 기록만 남긴다.
set -uo pipefail

APP_NAME="HandMouse"
PROCESS_NAME="HandMouse"
LABEL="com.jeongsk.handmouse.autoupdate"
INTERVAL_SECONDS=3600
# 손 조작을 마친 뒤 이만큼 지나야 '쓰는 중이 아니다'로 본다.
IDLE_SECONDS="${HANDMOUSE_IDLE_SECONDS:-180}"
# 손 조작 중이면 이만큼까지 기다린다. 그래도 쓰는 중이면 다음 확인 때 다시 본다.
MAX_WAIT_SECONDS="${HANDMOUSE_MAX_WAIT_SECONDS:-1800}"
WAIT_STEP_SECONDS=30

# 메뉴 막대 앱이나 launchd 가 부르면 PATH 가 짧아서 Homebrew git 등을 못 찾는다.
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"
# 절대 암호를 묻지 않는다.
export GIT_TERMINAL_PROMPT=0
export GCM_INTERACTIVE=never
export SSH_ASKPASS_REQUIRE=never
if [ -z "${GIT_SSH_COMMAND:-}" ]; then
  export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=20"
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOG_DIR="$HOME/Library/Logs/$APP_NAME"
LOG="$LOG_DIR/update.log"
STATE_DIR="$HOME/Library/Caches/$APP_NAME"
RESULT_FILE="$STATE_DIR/last-update.txt"
LOCK_DIR="$STATE_DIR/update.lock"
INSTALLED_AT_FILE="$STATE_DIR/auto-update-installed-at"
ACTIVITY_FILE="$HOME/Library/Application Support/$APP_NAME/activity"
AGENT_PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

usage() {
  sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
}

now_epoch() { date +%s; }
stamp() { date '+%Y-%m-%d %H:%M:%S'; }

log() {
  mkdir -p "$LOG_DIR"
  printf '[%s] %s\n' "$(stamp)" "$1" >>"$LOG"
}

# 앱이 읽는 결과 한 줄. 형식: "<종류>\t<설명>"
# 종류: uptodate, available, updating, updated, busy, skipped, failed
result() {
  mkdir -p "$STATE_DIR"
  printf '%s\t%s\n' "$1" "$2" >"$RESULT_FILE"
}

trim_log() {
  [ -f "$LOG" ] || return 0
  local size
  size="$(wc -c <"$LOG" | tr -d ' ')"
  if [ "${size:-0}" -gt 1000000 ]; then
    tail -n 2000 "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"
  fi
}

# --- 잠금 (launchd 와 메뉴가 동시에 돌지 않게) -------------------------------
acquire_lock() {
  mkdir -p "$STATE_DIR"
  if mkdir "$LOCK_DIR" 2>/dev/null; then
    echo $$ >"$LOCK_DIR/pid"
    trap release_lock EXIT
    return 0
  fi
  local other
  other="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
  if [ -n "$other" ] && kill -0 "$other" 2>/dev/null; then
    return 1
  fi
  # 앞선 실행이 비정상 종료하며 남긴 잠금
  rm -rf "$LOCK_DIR"
  if mkdir "$LOCK_DIR" 2>/dev/null; then
    echo $$ >"$LOCK_DIR/pid"
    trap release_lock EXIT
    return 0
  fi
  return 1
}

release_lock() {
  rm -rf "$LOCK_DIR"
}

# --- 설치된 앱 -------------------------------------------------------------------
installed_app() {
  if [ -d "/Applications/$APP_NAME.app" ]; then
    echo "/Applications/$APP_NAME.app"
  elif [ -d "$HOME/Applications/$APP_NAME.app" ]; then
    echo "$HOME/Applications/$APP_NAME.app"
  fi
}

installed_commit() {
  local app
  app="$(installed_app)"
  [ -n "$app" ] || return 0
  /usr/libexec/PlistBuddy -c "Print :HandMouseGitCommit" "$app/Contents/Info.plist" 2>/dev/null || true
}

# --- 손 조작 중인지 -------------------------------------------------------------
# 앱이 손 조작을 켜고 끌 때마다 activity 파일에 "active <pid>" 또는 "idle <pid>"를 쓴다.
# 파일의 수정 시각이 마지막으로 바뀐 때다.
busy_reason() {
  pgrep -x "$PROCESS_NAME" >/dev/null 2>&1 || return 1
  [ -f "$ACTIVITY_FILE" ] || return 1
  local state pid modified age
  read -r state pid <"$ACTIVITY_FILE" || true
  if [ -n "${pid:-}" ] && ! kill -0 "$pid" 2>/dev/null; then
    return 1
  fi
  if [ "${state:-}" = "active" ]; then
    echo "손 조작 중"
    return 0
  fi
  modified="$(stat -f %m "$ACTIVITY_FILE" 2>/dev/null || echo 0)"
  age=$(( $(now_epoch) - modified ))
  if [ "$age" -lt "$IDLE_SECONDS" ]; then
    echo "$((age / 60))분 전까지 손 조작을 했음"
    return 0
  fi
  return 1
}

# --- 새 버전 확인 ---------------------------------------------------------------
# 성공하면 0 을 돌려주고 아래 변수를 채운다.
#   CHECK_KIND: uptodate | available | skipped
#   CHECK_TEXT: 사람이 읽을 설명
#   BEHIND: 원격에서 새로 받을 커밋 수
CHECK_KIND=""
CHECK_TEXT=""
BEHIND=0

check_for_update() {
  cd "$ROOT" || { CHECK_TEXT="저장소 폴더($ROOT)로 갈 수 없어요."; return 1; }
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    CHECK_TEXT="$ROOT 는 git 저장소가 아니에요."
    return 1
  fi

  local branch
  branch="$(git symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
  if [ "$branch" != "main" ]; then
    CHECK_KIND="skipped"
    CHECK_TEXT="main 브랜치가 아니라서 건너뛰었어요 (지금: ${branch:-분리된 HEAD})."
    return 0
  fi
  if ! git rev-parse --abbrev-ref --symbolic-full-name '@{u}' >/dev/null 2>&1; then
    CHECK_KIND="skipped"
    CHECK_TEXT="main 브랜치에 연결된 원격 브랜치가 없어요."
    return 0
  fi

  local fetch_out
  if ! fetch_out="$(git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=30 fetch --quiet origin 2>&1)"; then
    log "git fetch 실패: $(printf '%s' "$fetch_out" | tr '\n' ' ' | cut -c1-300)"
    CHECK_TEXT="저장소에서 받아 오지 못했어요. 인터넷 연결이나 GitHub 로그인을 확인해 주세요."
    return 1
  fi

  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    CHECK_KIND="skipped"
    CHECK_TEXT="저장소에 고친 파일이 있어서 건너뛰었어요. 커밋하거나 치워 두면 다음부터 업데이트해요."
    return 0
  fi
  if ! git merge-base --is-ancestor HEAD '@{u}'; then
    CHECK_KIND="skipped"
    CHECK_TEXT="이 맥의 커밋이 원격과 갈라져서 건너뛰었어요. 'git status'로 확인해 주세요."
    return 0
  fi

  BEHIND="$(git rev-list --count 'HEAD..@{u}')"
  local head upstream_short installed
  head="$(git rev-parse HEAD)"
  upstream_short="$(git rev-parse --short '@{u}')"
  installed="$(installed_commit)"

  if [ "$BEHIND" -gt 0 ]; then
    CHECK_KIND="available"
    CHECK_TEXT="새 커밋 ${BEHIND}개가 있어요 (${upstream_short})."
  elif [ "$installed" != "$head" ]; then
    CHECK_KIND="available"
    if [ -z "$installed" ]; then
      CHECK_TEXT="설치된 앱이 없어서 새로 설치해요 (${upstream_short})."
    else
      CHECK_TEXT="받아 둔 코드(${upstream_short})가 설치된 앱보다 새로워요."
    fi
  else
    CHECK_KIND="uptodate"
    CHECK_TEXT="최신 버전이에요 (${upstream_short})."
  fi
  return 0
}

# --- 업데이트 -------------------------------------------------------------------
do_update() {
  local args=()
  if ! pgrep -x "$PROCESS_NAME" >/dev/null 2>&1; then
    # 켜져 있지 않았으면 바꾸기만 하고 켜지 않는다.
    args+=(--no-open)
  fi
  result "updating" "업데이트 중이에요. $CHECK_TEXT"
  log "업데이트 시작: $CHECK_TEXT"
  local out_file status
  out_file="$STATE_DIR/update-output.txt"
  # bash 3.2(맥 기본)는 set -u 에서 빈 배열을 그냥 펼치면 멈춘다.
  "$ROOT/scripts/update.sh" ${args[@]+"${args[@]}"} >"$out_file" 2>&1
  status=$?
  sed 's/^/    /' "$out_file" >>"$LOG"
  if [ "$status" -eq 0 ]; then
    local short
    short="$(git -C "$ROOT" rev-parse --short HEAD)"
    log "업데이트 끝: $short"
    result "updated" "업데이트했어요 ($short)."
    return 0
  fi
  local reason
  reason="$(grep '^실패:' "$out_file" | tail -n 1 | sed 's/^실패: *//')"
  [ -n "$reason" ] || reason="update.sh 가 실패했어요 (종료 코드 $status). 기록을 확인해 주세요."
  log "업데이트 실패: $reason"
  result "failed" "$reason"
  return 1
}

# --- 하위 명령 ------------------------------------------------------------------
cmd_check() {
  if ! acquire_lock; then
    result "busy" "이미 업데이트를 확인하고 있어요."
    printf 'busy\t%s\n' "이미 업데이트를 확인하고 있어요."
    return 0
  fi
  if check_for_update; then
    log "확인: $CHECK_TEXT"
    result "$CHECK_KIND" "$CHECK_TEXT"
    printf '%s\t%s\n' "$CHECK_KIND" "$CHECK_TEXT"
    return 0
  fi
  log "확인 실패: $CHECK_TEXT"
  result "failed" "$CHECK_TEXT"
  printf 'failed\t%s\n' "$CHECK_TEXT"
  return 1
}

# wait_for_idle=1 이면 손 조작이 끝날 때까지 기다린다.
cmd_update() {
  local wait_for_idle="$1"
  trim_log
  if ! acquire_lock; then
    log "다른 업데이트가 돌고 있어 건너뜀"
    result "busy" "이미 업데이트하고 있어요."
    return 0
  fi
  if ! check_for_update; then
    log "확인 실패: $CHECK_TEXT"
    result "failed" "$CHECK_TEXT"
    return 1
  fi
  if [ "$CHECK_KIND" != "available" ]; then
    log "확인: $CHECK_TEXT"
    result "$CHECK_KIND" "$CHECK_TEXT"
    return 0
  fi

  if [ "$wait_for_idle" -eq 1 ]; then
    local waited=0 why
    while why="$(busy_reason)"; do
      if [ "$waited" -ge "$MAX_WAIT_SECONDS" ]; then
        log "새 버전이 있지만 계속 쓰는 중이라 다음 확인 때 다시 봄 ($why)"
        result "busy" "새 버전이 있지만 쓰는 중이라 미뤘어요."
        return 0
      fi
      if [ "$waited" -eq 0 ]; then
        log "새 버전이 있지만 쓰는 중이라 기다림 ($why)"
      fi
      sleep "$WAIT_STEP_SECONDS"
      waited=$((waited + WAIT_STEP_SECONDS))
    done
  fi
  do_update
}

cmd_run() {
  if [ -f "$INSTALLED_AT_FILE" ]; then
    local installed_at
    installed_at="$(cat "$INSTALLED_AT_FILE" 2>/dev/null || echo 0)"
    if [ $(( $(now_epoch) - ${installed_at:-0} )) -lt 300 ]; then
      log "자동 업데이트를 방금 켜서 이번 확인은 건너뜀"
      return 0
    fi
  fi
  cmd_update 1
}

xml_escape() {
  local s="$1"
  s="${s//&/&amp;}"
  s="${s//</&lt;}"
  s="${s//>/&gt;}"
  printf '%s' "$s"
}

cmd_on() {
  [ "$(uname -s)" = "Darwin" ] || { echo "macOS에서만 쓸 수 있어요." >&2; return 1; }
  mkdir -p "$(dirname "$AGENT_PLIST")" "$LOG_DIR" "$STATE_DIR"
  local script log_xml
  script="$(xml_escape "$ROOT/scripts/auto-update.sh")"
  log_xml="$(xml_escape "$LOG")"
  cat >"$AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$LABEL</string>
	<key>ProgramArguments</key>
	<array>
		<string>/bin/bash</string>
		<string>$script</string>
		<string>run</string>
	</array>
	<key>StartInterval</key>
	<integer>$INTERVAL_SECONDS</integer>
	<key>RunAtLoad</key>
	<true/>
	<key>ProcessType</key>
	<string>Background</string>
	<key>LowPriorityIO</key>
	<true/>
	<key>StandardOutPath</key>
	<string>$log_xml</string>
	<key>StandardErrorPath</key>
	<string>$log_xml</string>
</dict>
</plist>
EOF
  plutil -lint "$AGENT_PLIST" >/dev/null || { echo "만든 설정 파일이 올바르지 않아요: $AGENT_PLIST" >&2; return 1; }
  now_epoch >"$INSTALLED_AT_FILE"
  local domain
  domain="gui/$(id -u)"
  launchctl bootout "$domain/$LABEL" >/dev/null 2>&1 || true
  if ! launchctl bootstrap "$domain" "$AGENT_PLIST"; then
    echo "launchd 에 등록하지 못했어요. 로그아웃했다가 다시 로그인하면 등록돼요." >&2
    log "자동 업데이트 켜기: launchctl bootstrap 실패"
    return 1
  fi
  log "자동 업데이트 켬 (저장소: $ROOT)"
  echo "자동 업데이트를 켰어요. 1시간마다, 그리고 로그인할 때 새 버전을 확인해요."
  echo "저장소: $ROOT"
  echo "기록: $LOG"
}

cmd_off() {
  local domain
  domain="gui/$(id -u)"
  launchctl bootout "$domain/$LABEL" >/dev/null 2>&1 || true
  rm -f "$AGENT_PLIST" "$INSTALLED_AT_FILE"
  log "자동 업데이트 끔"
  echo "자동 업데이트를 껐어요."
}

cmd_status() {
  if [ -f "$AGENT_PLIST" ]; then
    echo "자동 업데이트: 켜짐 ($AGENT_PLIST)"
    if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
      echo "launchd: 등록됨"
    else
      echo "launchd: 등록 안 됨 (다시 켜려면: $0 on)"
    fi
  else
    echo "자동 업데이트: 꺼짐"
  fi
  if [ -f "$RESULT_FILE" ]; then
    printf '최근 결과: %s\n' "$(cut -f2 "$RESULT_FILE")"
  fi
  if [ -f "$LOG" ]; then
    echo "최근 기록 ($LOG):"
    tail -n 10 "$LOG" | sed 's/^/  /'
  fi
}

cmd="${1:-}"
case "$cmd" in
  on) cmd_on ;;
  off) cmd_off ;;
  status) cmd_status ;;
  check) cmd_check ;;
  now) cmd_update 0 ;;
  run) cmd_run ;;
  -h|--help|"") usage; [ -n "$cmd" ] ;;
  *) echo "알 수 없는 명령: $cmd" >&2; usage >&2; exit 2 ;;
esac
