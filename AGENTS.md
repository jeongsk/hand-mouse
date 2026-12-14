# AGENTS.md

이 저장소에서 일하는 코딩 에이전트를 위한 안내입니다. 사람용 설명은 README.md에 있습니다.

## 프로젝트

HandMouse는 맥북 내장 카메라로 손을 따라가 커서를 움직이는 macOS 메뉴 막대 앱입니다. 개인용이고, 사용자는 MacBook Pro(M2 Pro) 내장 전면 카메라로 씁니다.

- Swift Package, swift-tools 5.9, macOS 13 이상. Xcode 프로젝트는 없습니다.
- 손 추적은 Apple Vision(`VNDetectHumanHandPoseRequest`), 커서와 키 출력은 CoreGraphics 이벤트입니다.
- 외부 의존성은 없습니다. 새 패키지를 들이지 마세요.

## 구조

```
Sources/HandMouseCore   카메라·키보드·커서와 무관한 순수 로직. 모든 판단과 계산은 여기에 둔다.
Sources/HandMouse       macOS 앱 (AVFoundation, Vision, AppKit, SwiftUI). 입출력과 창만 둔다.
Tests/HandMouseCoreTests  HandMouseCore 단위 테스트 (XCTest)
scripts                 build-app.sh, update.sh, auto-update.sh, setup-signing.sh, 아이콘·영상 생성 스크립트
Resources               Info.plist, AppIcon.icns
docs/media              README 소개 영상
```

파일별 역할은 README.md의 '구조' 절에 있습니다. 새 파일을 추가하면 그 절도 함께 고칩니다.

## 빌드와 테스트

```bash
swift build
swift test
./scripts/build-app.sh      # build/HandMouse.app
```

- 앱 타깃(`HandMouse`)은 macOS에서만 빌드됩니다. Linux 컨테이너에는 Swift 도구가 없거나 앱 타깃을 빌드할 수 없으니, 확인은 GitHub Actions의 macOS CI(`.github/workflows/ci.yml`)로 합니다.
- CI는 스크립트 문법 검사(`bash -n`, shellcheck), `swift build`, `swift test`, 앱 번들 만들기와 서명 확인, `update.sh` 설치, 자동 업데이트 시나리오를 돌립니다.

## main 브랜치 규칙 (중요)

사용자는 `scripts/update.sh`와 1시간마다 도는 자동 업데이트(`scripts/auto-update.sh`)로 main을 그대로 받아 빌드해서 씁니다. main이 깨지면 사용자의 앱 업데이트가 깨집니다.

- 코드 변경은 브랜치에서 하고 PR을 열어 macOS CI가 통과한 뒤에만 main에 넣습니다.
- 문서만 바꾸는 변경도 CI가 도는지 확인합니다.
- 테스트를 건너뛰거나 지워서 CI를 통과시키지 않습니다.

## 코드 작성 원칙

- 판단 로직(손 모양, 제스처, 필터, 보정 계산)은 `HandMouseCore`에 넣고 테스트를 함께 씁니다. 테스트용 손 자세는 `TestHands` 같은 합성 데이터로 만듭니다.
- 손 모양 판단에는 기준 두 개(들어가는 값, 나오는 값)를 두어 경계에서 깜빡이지 않게 하는 방식을 씁니다. 새 판단도 같은 방식을 따릅니다.
- 커서가 갑자기 튀지 않게 속도 변화는 부드럽게 바꿉니다.
- 설정은 `HandMouseSettings`(`Sources/HandMouseCore/Settings.swift`)에 있고 UserDefaults 키 `HandMouseSettings.v1`에 JSON으로 저장됩니다. 새 필드는 기본값을 두고, 예전 JSON에 키가 없어도 읽히게 합니다(디코딩은 키별로 기본값을 씀). 저장 키 이름은 바꾸지 않습니다.
- 보정 마법사가 바꾸는 값은 `CalibratedKey` 열거형(`Settings.swift`)에 추가해야 '보정 값 되돌리기'가 그 값을 되돌립니다.
- 앱 쪽 Vision 처리는 카메라 큐에서, 엔진 처리는 엔진 큐에서, UI는 메인 스레드에서 합니다. 스레드를 넘을 때는 기존 `AppController`의 방식을 따릅니다.

## 문서와 언어

- 사용자는 한국어를 씁니다. README, UI 문구, 주석, 커밋 메시지는 한국어로 씁니다.
- UI 문구와 README는 쉬운 말로, 사용자가 화면에서 보는 이름(메뉴 '손 보정…', 설정 절 이름 등)을 그대로 씁니다.
- 기능을 추가하거나 바꾸면 README.md의 해당 절, '쓰는 법' 표, '아직 실제 기기에서 확인하지 못한 것'을 함께 고칩니다.
- 홍보 페이지(`docs/`)의 '자주 묻는 질문', JSON-LD 구조화 데이터, `docs/llms.txt`도 README의 사실과 맞춥니다. README에 없는 기능·수치는 쓰지 않습니다. 고치면 바닥글 '마지막 업데이트'와 `docs/sitemap.xml`의 `lastmod` 날짜도 바꿉니다.

## 확인할 수 없는 것

카메라와 실제 손 인식은 CI에서 시험할 수 없습니다. 기준값이나 감도를 바꾼 변경은 "실제 맥에서 써 봐야 한다"는 점을 결과 보고와 README에 남깁니다.
