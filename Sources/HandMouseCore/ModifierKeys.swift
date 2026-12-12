import Foundation

/// 클러치와 클릭에 쓰는 수식키. 눌러도 글자가 입력되지 않는 키만 쓰므로
/// 키 이벤트를 가로채지 않고 듣기만 해도 된다 (설계 문서 '권한' 절).
public enum ModifierKey: String, Codable, CaseIterable, Identifiable {
    case leftOption
    case rightOption
    case leftCommand
    case rightCommand
    case leftControl
    case rightControl
    case leftShift
    case rightShift
    case function

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .leftOption: return "왼쪽 Option"
        case .rightOption: return "오른쪽 Option"
        case .leftCommand: return "왼쪽 Command"
        case .rightCommand: return "오른쪽 Command"
        case .leftControl: return "왼쪽 Control"
        case .rightControl: return "오른쪽 Control"
        case .leftShift: return "왼쪽 Shift"
        case .rightShift: return "오른쪽 Shift"
        case .function: return "fn"
        }
    }

    // IOKit의 NX_DEVICE*KEYMASK 값. CGEventFlags 원시값의 하위 비트에 들어 있어 왼쪽·오른쪽을 가릴 수 있다.
    var deviceMask: UInt64? {
        switch self {
        case .leftControl: return 0x0000_0001
        case .leftShift: return 0x0000_0002
        case .rightShift: return 0x0000_0004
        case .leftCommand: return 0x0000_0008
        case .rightCommand: return 0x0000_0010
        case .leftOption: return 0x0000_0020
        case .rightOption: return 0x0000_0040
        case .rightControl: return 0x0000_2000
        case .function: return nil
        }
    }

    // CGEventFlags의 장치 무관 마스크 (maskShift, maskControl, maskAlternate, maskCommand, maskSecondaryFn).
    var genericMask: UInt64 {
        switch self {
        case .leftShift, .rightShift: return 0x0002_0000
        case .leftControl, .rightControl: return 0x0004_0000
        case .leftOption, .rightOption: return 0x0008_0000
        case .leftCommand, .rightCommand: return 0x0010_0000
        case .function: return 0x0080_0000
        }
    }

    var isLeftSide: Bool {
        switch self {
        case .leftOption, .leftCommand, .leftControl, .leftShift: return true
        default: return false
        }
    }

    var sibling: ModifierKey? {
        switch self {
        case .leftOption: return .rightOption
        case .rightOption: return .leftOption
        case .leftCommand: return .rightCommand
        case .rightCommand: return .leftCommand
        case .leftControl: return .rightControl
        case .rightControl: return .leftControl
        case .leftShift: return .rightShift
        case .rightShift: return .leftShift
        case .function: return nil
        }
    }
}

/// CGEventFlags 원시값을 감싼 수식키 상태.
public struct ModifierState: Equatable {
    public var rawFlags: UInt64

    public init(rawFlags: UInt64) {
        self.rawFlags = rawFlags
    }

    public static let none = ModifierState(rawFlags: 0)

    public func isDown(_ key: ModifierKey) -> Bool {
        guard let device = key.deviceMask, let sibling = key.sibling, let siblingDevice = sibling.deviceMask else {
            return rawFlags & key.genericMask != 0
        }
        if rawFlags & device != 0 { return true }
        // 일부 키보드나 합성 이벤트는 장치 비트 없이 장치 무관 비트만 세운다. 그때는 왼쪽 키로 본다.
        let genericDown = rawFlags & key.genericMask != 0
        let noDeviceBits = rawFlags & (device | siblingDevice) == 0
        return genericDown && noDeviceBits && key.isLeftSide
    }

    /// 테스트와 시뮬레이션용: 주어진 키들이 눌린 상태를 만든다.
    public static func pressing(_ keys: ModifierKey...) -> ModifierState {
        pressing(keys)
    }

    public static func pressing(_ keys: [ModifierKey]) -> ModifierState {
        var raw: UInt64 = 0
        for k in keys {
            raw |= k.genericMask
            if let d = k.deviceMask { raw |= d }
        }
        return ModifierState(rawFlags: raw)
    }
}
