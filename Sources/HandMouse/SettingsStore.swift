#if os(macOS)
import Combine
import Foundation
import HandMouseCore

/// 설정을 UserDefaults에 JSON으로 저장한다.
final class SettingsStore: ObservableObject {
    private static let key = "HandMouseSettings.v1"
    private let defaults: UserDefaults

    /// 설정이 바뀔 때마다 불린다 (메인 스레드).
    var onChange: ((HandMouseSettings) -> Void)?

    @Published var settings: HandMouseSettings {
        didSet {
            guard settings != oldValue else { return }
            save()
            onChange?(settings)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(HandMouseSettings.self, from: data) {
            settings = saved
        } else {
            settings = .default
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
#endif
