#if os(macOS)
import HandMouseCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Form {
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
            }

            Section("포인터") {
                LabeledSlider(title: "속도", value: $store.settings.speed, range: 0.3...3, format: "%.2f배")
                LabeledSlider(title: "천천히 움직일 때 감도", value: $store.settings.lowGain, range: 0.3...5, format: "%.1f")
                LabeledSlider(title: "빠르게 움직일 때 감도", value: $store.settings.highGain, range: 2...20, format: "%.1f")
                LabeledSlider(title: "떨림 거르기 (낮을수록 강하게 거름)", value: $store.settings.minCutoff, range: 0.1...5, format: "%.2f Hz")
                LabeledSlider(title: "빠른 움직임 반응 (클수록 지연이 줄어듦)", value: $store.settings.beta, range: 0...60, format: "%.1f")
                LabeledSlider(title: "미세 떨림 무시", value: $store.settings.deadzone, range: 0...0.005, format: "%.4f")
                Toggle("가로 방향 뒤집기 (앞면 카메라 거울상 보정)", isOn: $store.settings.mirrorX)
                Toggle("세로 방향 뒤집기", isOn: $store.settings.invertY)
                Stepper(
                    "클러치를 놓을 때 되돌릴 프레임: \(store.settings.releaseRollbackFrames)",
                    value: $store.settings.releaseRollbackFrames,
                    in: 0...5
                )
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

            Section {
                Button("기본값으로 되돌리기") {
                    store.settings = .default
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 860)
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
