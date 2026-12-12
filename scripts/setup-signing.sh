#!/bin/bash
# 다시 빌드해도 macOS가 권한을 새로 묻지 않도록, 코드 서명용 인증서
# 'HandMouse Dev'를 이 맥의 로그인 키체인에 한 번만 만든다.
#
#   ./scripts/setup-signing.sh           # 만들기 (확인을 한 번 묻는다)
#   ./scripts/setup-signing.sh --yes     # 묻지 않고 만들기
#   ./scripts/setup-signing.sh --remove  # 만든 인증서와 키 지우기
#
# 하는 일: 스스로 서명한 코드 서명 인증서(10년)를 만들어 로그인 키체인에 넣는다.
# codesign이 키를 쓸 수 있게 허용해 두고, 시험 서명으로 잘 되는지 확인한다.
# 시스템 신뢰 설정이나 다른 키체인은 건드리지 않는다. 관리자 암호는 필요 없다.
set -euo pipefail

NAME="HandMouse Dev"
# CI에서는 임시 키체인을 쓰려고 바꿀 수 있게 해 둔다. 평소에는 로그인 키체인.
KEYCHAIN="${HANDMOUSE_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
YES=0
REMOVE=0

for arg in "$@"; do
  case "$arg" in
    --yes|-y) YES=1 ;;
    --remove) REMOVE=1 ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "알 수 없는 옵션: $arg" >&2; exit 2 ;;
  esac
done

fail() { printf '\n실패: %s\n' "$1" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "macOS에서만 쓸 수 있어요."

has_identity() {
  security find-identity -p codesigning 2>/dev/null | grep -Fq "\"$NAME\""
}

if [ "$REMOVE" -eq 1 ]; then
  if ! has_identity; then
    echo "'$NAME' 인증서가 없어요. 지울 것이 없습니다."
    exit 0
  fi
  security delete-identity -c "$NAME" "$KEYCHAIN"
  echo "'$NAME' 인증서와 키를 지웠어요. 다음 빌드부터는 임시 서명을 씁니다."
  exit 0
fi

if has_identity; then
  echo "'$NAME' 인증서가 이미 있어요. 할 일이 없습니다."
  echo "./scripts/build-app.sh 와 ./scripts/update.sh 가 알아서 이 인증서로 서명해요."
  exit 0
fi

cat <<EOF
로그인 키체인에 코드 서명용 인증서 '$NAME'를 만듭니다.
- 이 맥에서 HandMouse를 서명하는 데만 씁니다. 밖으로 보내지 않습니다.
- 시스템 신뢰 설정은 바꾸지 않고, 관리자 암호도 필요 없습니다.
- 지우려면: ./scripts/setup-signing.sh --remove
EOF

if [ "$YES" -ne 1 ]; then
  read -r -p "계속할까요? [y/N] " answer
  case "$answer" in
    y|Y|yes|YES) ;;
    *) echo "그만뒀어요."; exit 0 ;;
  esac
fi

OPENSSL="openssl"
[ -x /usr/bin/openssl ] && OPENSSL="/usr/bin/openssl"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
prompt = no
x509_extensions = ext

[ dn ]
CN = $NAME

[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF

echo
echo "==> 인증서 만드는 중"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null \
  || fail "openssl로 인증서를 만들지 못했어요."

# 키체인에 넣을 때만 잠깐 쓰는 암호다. 바로 지운다.
PASS="$("$OPENSSL" rand -hex 16)"
LEGACY=()
# OpenSSL 3은 기본 암호화 방식이 달라 macOS의 security가 못 읽는 경우가 있다.
if "$OPENSSL" version | grep -q '^OpenSSL 3'; then
  LEGACY=(-legacy)
fi
# 맥 기본 bash 3.2는 set -u에서 빈 배열을 그냥 쓰면 오류가 나서 이렇게 쓴다.
"$OPENSSL" pkcs12 -export ${LEGACY[@]+"${LEGACY[@]}"} -name "$NAME" \
  -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -out "$WORK/identity.p12" -passout "pass:$PASS" \
  || fail "인증서를 키체인용 파일로 묶지 못했어요."

echo "==> 로그인 키체인에 넣는 중"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null \
  || fail "키체인에 넣지 못했어요. 키체인이 잠겨 있으면 풀고 다시 실행해 주세요."

# CI처럼 키체인 암호를 아는 경우에만 codesign이 묻지 않고 키를 쓰게 해 둔다.
if [ -n "${HANDMOUSE_KEYCHAIN_PASSWORD:-}" ]; then
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
    -k "$HANDMOUSE_KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
fi

echo "==> 시험 서명하는 중"
echo "    키체인이 'codesign이 키에 접근하려고 함'을 물으면 로그인 암호를 넣고 '항상 허용'을 눌러 주세요."
cp /usr/bin/true "$WORK/probe"
if codesign --force --sign "$NAME" "$WORK/probe" 2>"$WORK/sign.log" && codesign --verify "$WORK/probe" 2>>"$WORK/sign.log"; then
  echo
  echo "완료: '$NAME' 인증서로 서명할 수 있어요."
  echo
  echo "다음 할 일 (한 번만):"
  echo "  1. ./scripts/update.sh --force 로 고정 서명 앱을 다시 설치합니다."
  echo "  2. macOS가 카메라, 손쉬운 사용, 입력 모니터링을 한 번 더 물으면 켜 주세요. 이번이 마지막이에요."
else
  cat "$WORK/sign.log" >&2
  fail "인증서는 넣었지만 시험 서명이 안 됐어요. 키체인 접근 앱에서 '$NAME'을 찾아 '정보 가져오기 > 신뢰 > 코드 서명: 항상 신뢰'로 바꾼 뒤 다시 빌드해 보세요."
fi
