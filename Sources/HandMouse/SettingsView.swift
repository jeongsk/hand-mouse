#if os(macOS)
import HandMouseCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var objectModel: ObjectSwitchModel
    @ObservedObject var updater: UpdateController
    @ObservedObject var loginItem: LoginItemController
    /// 보정 마법사를 연다.
    var openCalibration: () -> Void = {}

    var body: some View {
        Form {
            startSection

            calibrationSection

            objectSection

            Section("손모양 가이드") {
                Toggle("손 조작 중에 손모양 가이드 보이기", isOn: $store.settings.guideEnabled)
                Picker("위치", selection: $store.settings.guidePosition) {
                    ForEach(GuidePosition.allCases) { Text($0.displayName).tag($0) }
                }
                LabeledSlider(title: "크기", value: $store.settings.guideScale, range: 0.6...1.6, format: "%.1f배")
                Text("카메라가 본 손 뼈대와 지금 알아본 손 모양을 반투명하게 보여 줘요. 펴졌다고 본 손가락은 하늘색, 접었다고 본 손가락은 흐린 파랑, 애매하면 주황, 안 보이면 빨강이에요. 제스처가 안 될 때 어느 손가락이 문제인지 볼 수 있어요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("클러치와 클릭") {
                Picker("클러치 방식", selection: $store.settings.clutchMode) {
                    ForEach(ClutchMode.allCases) { Text($0.displayName).tag($0) }
                }
                keyPicker("클러치 키", selection: $store.settings.clutchKey)
                keyPicker("왼쪽 클릭 키 (누른 채 움직이면 드래그)", selection: $store.settings.leftClickKey)
                keyPicker("오른쪽 클릭 키", selection: $store.settings.rightClickKey)
                ForEach(store.settings.keyConflicts, id: \.self) { problem in
                    Text(problem).foregroundColor(.red)
                }
                Text("클러치가 켜진 동안에만 손이 커서를 움직이고, 클릭 키가 살아나요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Toggle("클릭할 때 커서 붙잡기 (클릭이 밀리거나 짧은 드래그가 되지 않게)", isOn: $store.settings.clickStabilizeEnabled)
                LabeledSlider(title: "드래그로 볼 거리 (클릭 키를 누른 채 이만큼 움직이면 드래그)", value: $store.settings.clickHoldDistance, range: 3...40, format: "%.0f pt")
                    .disabled(!store.settings.clickStabilizeEnabled)
                LabeledSlider(title: "클릭 뒤 붙잡아 둘 시간 (더블클릭용)", value: $store.settings.clickSettleTime, range: 0...0.8, format: "%.2f초")
                    .disabled(!store.settings.clickStabilizeEnabled)
            }

            Section("포인터") {
                Toggle("손바닥·두 손가락·주먹일 때는 커서 멈추기 (검지로 가리킬 때만 움직임)", isOn: $store.settings.freezeCursorOnGestureShapes)
                LabeledSlider(title: "속도 (메뉴 막대의 '커서 속도'와 같은 값)", value: $store.settings.speed, range: QuickSpeed.range, format: "%.2f배")
                LabeledSlider(title: "천천히 움직일 때 감도", value: $store.settings.lowGain, range: 0.3...5, format: "%.1f")
                LabeledSlider(title: "빠르게 움직일 때 감도", value: $store.settings.highGain, range: 2...20, format: "%.1f")
                LabeledSlider(title: "떨림 거르기 (낮을수록 강하게 거름)", value: $store.settings.minCutoff, range: 0.1...5, format: "%.2f Hz")
                LabeledSlider(title: "빠른 움직임 반응 (클수록 지연이 줄어듦)", value: $store.settings.beta, range: 0...60, format: "%.1f")
                LabeledSlider(title: "미세 떨림 무시", value: $store.settings.deadzone, range: 0...0.005, format: "%.4f")
                LabeledSlider(title: "멈춘 손 떨림 막기 (멈춘 뒤 움직이기 시작할 때 미세 떨림 무시의 몇 배, 1이면 끔)", value: $store.settings.restStartFactor, range: 1...5, format: "%.1f배")
                LabeledSlider(title: "위아래 감도 (좌우 대비)", value: $store.settings.verticalGain, range: 0.5...2.5, format: "%.2f배")
                Toggle("가로 방향 뒤집기 (앞면 카메라 거울상 보정)", isOn: $store.settings.mirrorX)
                Toggle("세로 방향 뒤집기", isOn: $store.settings.invertY)
                Stepper(
                    "클러치를 놓을 때 되돌릴 프레임: \(store.settings.releaseRollbackFrames)",
                    value: $store.settings.releaseRollbackFrames,
                    in: 0...5
                )
            }

            Section("정밀 모드 (엄지를 접으면 느리게)") {
                Toggle("켜기", isOn: $store.settings.precisionEnabled)
                LabeledSlider(title: "정밀 모드 속도", value: $store.settings.precisionFactor, range: 0.1...0.8, format: "%.2f배")
                LabeledSlider(title: "엄지 접은 판단 (클수록 덜 접어도 켜짐)", value: $store.settings.precisionEnterSpread, range: 0.2...1.4, format: "%.2f")
                LabeledSlider(title: "엄지 편 판단 (클수록 더 펴야 꺼짐)", value: $store.settings.precisionExitSpread, range: 0.25...1.6, format: "%.2f")
                Toggle("엄지가 가려 안 보이면 접은 것으로 보기", isOn: $store.settings.precisionThumbUnseenIsFolded)
                Text("검지로 가리키는 동안 엄지를 손바닥 쪽으로 접으면 커서가 느려져 작은 버튼도 정확히 누를 수 있어요. 엄지를 다시 펴면 평소 속도로 돌아와요. 손모양 가이드에 '정밀 포인터'로 보여요. 두 판단 값 사이에서는 지금 상태를 그대로 둬서 깜빡이지 않아요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("손바닥 스와이프로 데스크탑 넘기기") {
                Toggle("켜기", isOn: $store.settings.swipeEnabled)
                Toggle("트랙패드 방향 (손을 왼쪽으로 넘기면 오른쪽 데스크탑)", isOn: $store.settings.swipeNaturalDirection)
                LabeledSlider(title: "넘기는 거리 (카메라 화면 폭 대비)", value: $store.settings.swipeMinDistance, range: 0.05...0.4, format: "%.2f")
                LabeledSlider(title: "판단 시간", value: $store.settings.swipeWindow, range: 0.15...0.6, format: "%.2f초")
                LabeledSlider(title: "커서를 멈추고 지켜볼 속도", value: $store.settings.swipeStartSpeed, range: 0.2...2, format: "%.2f")
                LabeledSlider(title: "가로 방향 엄격함 (가로/세로 비)", value: $store.settings.swipeDirectionRatio, range: 1...4, format: "%.1f")
                LabeledSlider(title: "넘긴 뒤 쉬는 시간", value: $store.settings.swipeCooldown, range: 0.2...2, format: "%.2f초")
                LabeledSlider(title: "손가락 편 판단 (클수록 확실히 펴야 함)", value: $store.settings.openPalmExtensionRatio, range: 1...1.6, format: "%.2f")
                Text("클러치 키를 누른 채 다섯 손가락을 모두 편 손바닥을 옆으로 휙 넘기면 Control+화살표를 보내요. 시스템 설정 > 키보드 > 키보드 단축키 > Mission Control에서 '왼쪽/오른쪽 스페이스로 이동'이 켜져 있어야 해요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("손바닥 위아래로 Mission Control, 앱 창 보기") {
                Toggle("켜기", isOn: $store.settings.verticalSwipeEnabled)
                LabeledSlider(title: "올리고 내리는 거리 (카메라 화면 폭 대비)", value: $store.settings.verticalSwipeMinDistance, range: 0.05...0.3, format: "%.2f")
                Text("편 손바닥을 위로 휙 올리면 Mission Control(⌃↑), 아래로 내리면 지금 앱의 창 모아 보기(⌃↓)예요. 판단 시간, 지켜볼 속도, 방향 엄격함, 쉬는 시간, 손가락 편 판단은 위의 가로 스와이프 값을 같이 써요. 시스템 설정 > 키보드 > 키보드 단축키 > Mission Control에서 'Mission Control'과 '응용 프로그램 윈도우'가 켜져 있어야 해요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("두 손가락 스크롤") {
                Toggle("켜기", isOn: $store.settings.scrollEnabled)
                Toggle("트랙패드 방향 (손을 올리면 내용도 올라감)", isOn: $store.settings.scrollNaturalDirection)
                Toggle("가로 스크롤도 하기", isOn: $store.settings.scrollHorizontalEnabled)
                LabeledSlider(title: "스크롤 속도", value: $store.settings.scrollSpeed, range: 500...10000, format: "%.0f")
                LabeledSlider(title: "약지·새끼 접은 판단 (작을수록 확실히 접어야 함)", value: $store.settings.scrollFoldRatio, range: 0.7...1.15, format: "%.2f")
                Stepper(
                    "스크롤 시작까지 이어질 프레임: \(store.settings.scrollEnterFrames)",
                    value: $store.settings.scrollEnterFrames,
                    in: 1...10
                )
                Text("클러치 키를 누른 채 검지와 중지만 펴고 약지·새끼는 접은 손을 움직이면 스크롤해요. 그동안 커서는 멈춰 있어요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("두 손가락 옆 넘기기로 뒤로/앞으로") {
                Toggle("켜기", isOn: $store.settings.backForwardEnabled)
                Toggle("트랙패드 방향 (손을 오른쪽으로 넘기면 뒤로)", isOn: $store.settings.backForwardNaturalDirection)
                LabeledSlider(title: "넘기는 거리 (카메라 화면 폭 대비)", value: $store.settings.backForwardMinDistance, range: 0.05...0.4, format: "%.2f")
                LabeledSlider(title: "판단 시간", value: $store.settings.backForwardWindow, range: 0.1...0.6, format: "%.2f초")
                LabeledSlider(title: "스크롤을 멈추고 지켜볼 속도", value: $store.settings.backForwardStartSpeed, range: 0.2...2, format: "%.2f")
                LabeledSlider(title: "가로 방향 엄격함 (가로/세로 비)", value: $store.settings.backForwardDirectionRatio, range: 1...5, format: "%.1f")
                LabeledSlider(title: "넘긴 뒤 쉬는 시간", value: $store.settings.backForwardCooldown, range: 0.2...2, format: "%.2f초")
                Text("클러치 키를 누른 채 검지와 중지만 편 손을 옆으로 휙 넘기면 뒤로(⌘[)·앞으로(⌘])를 보내요. 천천히 옆으로 움직이면 그냥 가로 스크롤이에요. 가로 스크롤하다 뒤로 가기가 되면 '넘기는 거리'나 '지켜볼 속도'를 올리세요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("엄지·검지로 확대·축소 (실험)") {
                Toggle("켜기", isOn: $store.settings.zoomEnabled)
                LabeledSlider(title: "한 칸 크기 (클수록 덜 민감)", value: $store.settings.zoomStepSize, range: 0.15...0.8, format: "%.2f")
                LabeledSlider(title: "한 칸 뒤 쉬는 시간", value: $store.settings.zoomMinInterval, range: 0.05...0.6, format: "%.2f초")
                Stepper(
                    "확대·축소 시작까지 이어질 프레임: \(store.settings.zoomEnterFrames)",
                    value: $store.settings.zoomEnterFrames,
                    in: 1...10
                )
                Text("클러치 키를 누른 채 중지·약지·새끼는 펴고 검지를 굽혀 엄지 쪽으로 모은 손('OK' 모양)을 잠깐 유지하면 확대·축소 모드에 들어가요. 그 상태에서 엄지와 검지를 벌리면 확대(⌘=), 오므리면 축소(⌘-)를 한 칸씩 보내요. 중지·약지·새끼를 접으면 끝나요. 손가락 끝이 가까우면 인식이 흔들려 기본으로 꺼 두었어요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("손 추적") {
                Picker("커서 기준점", selection: $store.settings.referenceJoint) {
                    ForEach(HandJoint.allCases) { Text($0.displayName).tag($0) }
                }
                LabeledSlider(title: "최소 인식 신뢰도", value: $store.settings.minConfidence, range: 0.05...0.9, format: "%.2f")
            }

            updateSection

            Section {
                Button("기본값으로 되돌리기") {
                    store.settings = .default
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 860)
    }

    // MARK: - 시작

    private var startSection: some View {
        Section("시작과 메뉴 막대") {
            Toggle(
                "로그인할 때 HandMouse 자동으로 열기",
                isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.setEnabled($0) }
                )
            )
            .disabled(!loginItem.isAppBundle)
            if loginItem.needsApproval {
                HStack {
                    Text("시스템 설정에서 허용해야 로그인할 때 열려요.")
                        .foregroundColor(.orange)
                    Spacer()
                    Button("로그인 항목 열기…") { loginItem.openSystemSettings() }
                }
            }
            if let message = loginItem.message {
                Text(message)
                    .font(.caption)
                    .foregroundColor(.red)
            }
            Text("켜면 macOS 시스템 설정 > 일반 > 로그인 항목에 HandMouse가 들어가요. 끄면 다시 빠져요. 메뉴 막대 메뉴의 '로그인할 때 열기'와 같은 설정이에요. 메뉴에서는 '일시 정지'로 손 조작을 바로 끄고 켤 수 있고, '커서 속도' 슬라이더로 설정 창을 열지 않고 속도를 바꿀 수 있어요.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    // MARK: - 보정

    @ViewBuilder
    private var calibrationSection: some View {
        Section("손 보정") {
            HStack {
                Button("보정 마법사 열기…") { openCalibration() }
                Spacer()
                Button("보정 값 되돌리기") {
                    store.settings = store.settings.resettingCalibration()
                }
                .disabled(store.settings.calibratedAt == 0)
            }
            Text(calibrationStatusText)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private var calibrationStatusText: String {
        let at = store.settings.calibratedAt
        let base = "손을 몇 가지 모양으로 몇 초씩 보여 주면, 손 높이와 카메라 각도에 맞춰 커서 감도, 손 모양 기준, 정밀 모드 기준을 맞춰요."
        guard at > 0 else { return base + " 아직 보정하지 않았어요." }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return base + " 마지막 보정: " + formatter.string(from: Date(timeIntervalSince1970: at)) + ". '보정 값 되돌리기'는 보정이 바꾼 값만 기본값으로 돌려요."
    }

    // MARK: - 업데이트

    private var updateSection: some View {
        Section("업데이트") {
            HStack {
                TextField("저장소 폴더", text: $updater.repoPath)
                Button("선택…") { updater.chooseRepoFolder() }
            }
            if !updater.scriptExists {
                Text("이 폴더에 scripts/auto-update.sh 가 없어요. git으로 받은 hand-mouse 폴더를 골라 주세요.")
                    .foregroundColor(.red)
            }
            Toggle(
                "1시간마다 새 버전을 확인해 알아서 업데이트",
                isOn: Binding(
                    get: { updater.autoUpdateEnabled },
                    set: { updater.setAutoUpdate($0) }
                )
            )
            .disabled(updater.isWorking || (!updater.scriptExists && !updater.autoUpdateEnabled))
            HStack {
                Button("지금 업데이트 확인") { updater.checkAndUpdate() }
                    .disabled(updater.isWorking)
                if updater.isWorking {
                    ProgressView().controlSize(.small)
                }
            }
            if let message = updater.lastMessage {
                Text(message)
                    .font(.caption)
            }
            Text("자동 업데이트를 켜면 1시간마다, 그리고 로그인할 때 이 폴더의 원격(origin/main)에 새 커밋이 있는지 봐요. 있으면 받아서 빌드하고 앱을 바꾼 뒤 다시 켜요. 손 조작 중이거나 3분 안에 손 조작을 했으면 끝날 때까지 기다려요. 고친 파일이 있거나 main 브랜치가 아니면 건너뛰어요. 기록은 ~/Library/Logs/HandMouse/update.log 에 남아요. 폴더를 바꿨다면 자동 업데이트를 껐다가 다시 켜 주세요.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    // MARK: - 물건 스위치

    @ViewBuilder
    private var objectSection: some View {
        Section("켜는 방법과 물건 스위치") {
            Picker("손 조작을 켜는 방법", selection: $store.settings.activation) {
                ForEach(ActivationSource.allCases) { Text($0.displayName).tag($0) }
            }

            if let profile = objectModel.profile {
                HStack {
                    Text("등록한 물건")
                    Spacer()
                    Text(profile.name).foregroundColor(.secondary)
                }
                HStack {
                    Text("알아보는 방법")
                    Spacer()
                    Text(profile.colorName.map { "\(profile.method.displayName) · \($0)" } ?? profile.method.displayName)
                        .foregroundColor(.secondary)
                }
                Text("등록할 때 시험 결과: 쥔 손 \(percent(profile.heldAccuracy)), 빈손 \(percent(profile.emptyAccuracy))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("아직 등록한 물건이 없어요.")
                    .foregroundColor(.secondary)
            }
            if objectModel.needsReRegistration {
                Text("카메라 판정 방식이 바뀌어 지금 등록으로는 알아보지 못해요. 다시 등록해 주세요.")
                    .foregroundColor(.red)
            }

            Picker("등록할 때 알아보는 방법", selection: $objectModel.draftMethod) {
                ForEach(ObjectDetectionMethod.allCases) { Text($0.displayName).tag($0) }
            }
            .disabled(objectModel.isRegistering)
            if objectModel.draftMethod == .colorSticker {
                Text("물건에 파랑, 초록, 분홍처럼 손과 주변에 없는 색 스티커를 붙이고 등록하세요. 쥔 손에서 스티커가 카메라에 보여야 해요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            HStack {
                TextField("물건 이름", text: $objectModel.draftName)
                    .disabled(objectModel.isRegistering)
                if objectModel.isRegistering {
                    Button("취소") { objectModel.cancelRegistration() }
                } else {
                    Button(objectModel.profile == nil ? "등록" : "다시 등록") { objectModel.startRegistration() }
                    if objectModel.profile != nil {
                        Button("지우기") { objectModel.clearProfile() }
                    }
                }
            }
            registrationText

            if store.settings.activation.allowsObject, objectModel.profile != nil, !objectModel.isRegistering {
                HStack {
                    Text("지금 판정")
                    Spacer()
                    Text(liveText)
                        .monospacedDigit()
                        .foregroundColor(objectModel.switchOn ? .green : .secondary)
                }
            }

            LabeledSlider(title: "민감도 (높일수록 쥐었다고 쉽게 판단)", value: $store.settings.objectSensitivity, range: -0.15...0.15, format: "%+.2f")
            LabeledSlider(title: "확인 간격", value: $store.settings.objectCheckInterval, range: 0.2...1.0, format: "%.2f초")
            Stepper(
                "켜지기까지 연속으로 알아본 횟수: \(store.settings.objectOnCount)",
                value: $store.settings.objectOnCount,
                in: 1...5
            )
            LabeledSlider(title: "놓은 뒤 꺼지기까지", value: $store.settings.objectOffDelay, range: 0.3...3, format: "%.1f초")
            LabeledSlider(title: "손 주변을 볼 크기 (손 크기 대비)", value: $store.settings.objectCropScale, range: 1.2...3, format: "%.1f배")
            Text("등록을 누르면 3초 뒤부터 물건을 쥔 손을 3초 찍고, 다시 3초 뒤 빈손을 3초 찍어요. 찍는 동안 손을 천천히 돌려 주세요. 물건을 쥔 동안에는 클러치 키를 누른 것과 같아서 클릭 키가 살아나요. 사진은 저장하지 않고 숫자로 된 특징값만 이 맥에 저장해요.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder
    private var registrationText: some View {
        switch objectModel.registration {
        case .idle:
            EmptyView()
        case .countdown(let phase, let seconds):
            Text("\(seconds)초 뒤 \(phaseText(phase)) 찍어요.")
                .foregroundColor(.orange)
        case .capturing(let phase, let count, let total):
            VStack(alignment: .leading, spacing: 4) {
                Text("\(phaseText(phase)) 찍는 중이에요. 손을 천천히 돌려 주세요.")
                    .foregroundColor(.orange)
                ProgressView(value: Double(count), total: Double(max(total, 1)))
            }
        case .finished(let message):
            Text(message).foregroundColor(.green)
        case .failed(let message):
            Text(message).foregroundColor(.red)
        }
    }

    private func phaseText(_ phase: ObjectRegistration.Phase) -> String {
        switch phase {
        case .held: return "\(objectModel.draftName)을(를) 쥔 손을"
        case .empty, .done: return "빈손을"
        }
    }

    private var liveText: String {
        let state = objectModel.switchOn ? "켜짐" : "꺼짐"
        guard let score = objectModel.liveScore else { return "손이 안 보여요 · \(state)" }
        let held = objectModel.liveHeld ? "쥐었어요" : "빈손"
        return "\(held) (점수 \(String(format: "%.2f", score))) · \(state)"
    }

    private func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    private func keyPicker(_ title: String, selection: Binding<ModifierKey>) -> some View {
        Picker(title, selection: selection) {
            ForEach(ModifierKey.allCases) { Text($0.displayName).tag($0) }
        }
    }
}

private struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
            Slider(value: $value, in: range)
        }
    }
}
#endif
