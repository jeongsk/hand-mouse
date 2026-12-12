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
        .frame(width: 520, height: 760)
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
