import Foundation

/// 받아쓰기를 켜고 끄는 키. 혼자서는 아무 글자도 내지 않는 보조 키만 고를 수 있다.
public enum HotkeyChoice: String, CaseIterable, Sendable, Identifiable {
    case rightOption
    case rightCommand
    case rightControl
    case fn

    public var id: String { rawValue }

    /// 가상 키 코드.
    public var keyCode: Int64 {
        switch self {
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        case .fn: return 63
        }
    }

    /// 이벤트 플래그에서 이 키 하나만 가리키는 비트. 왼쪽·오른쪽을 구분한다.
    public var flagMask: UInt64 {
        switch self {
        case .rightOption: return 0x40
        case .rightCommand: return 0x10
        case .rightControl: return 0x2000
        case .fn: return 0x80_0000
        }
    }

    public var displayName: String {
        switch self {
        case .rightOption: return "오른쪽 Option (⌥)"
        case .rightCommand: return "오른쪽 Command (⌘)"
        case .rightControl: return "오른쪽 Control (⌃)"
        case .fn: return "Fn (🌐)"
        }
    }
}

/// 단축키를 어떻게 쓰는지.
public enum HotkeyMode: String, CaseIterable, Sendable, Identifiable {
    /// 한 번 눌렀다 떼면 시작하고, 다시 눌렀다 떼면 끝난다.
    case toggle
    /// 누르고 있는 동안만 받아쓴다.
    case hold

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .toggle: return "한 번 눌러 시작, 다시 눌러 끝"
        case .hold: return "누르고 있는 동안"
        }
    }
}

/// 키 이벤트를 받아 단축키 동작을 판정한다. 시각을 인자로 받는 순수 로직이라 테스트하기 쉽다.
public struct HotkeyStateMachine: Sendable {
    public enum Output: Equatable, Sendable {
        /// (누르고 있기 방식) 눌렀다.
        case pressed
        /// (누르고 있기 방식) 뗐다.
        case released
        /// (누르고 있기 방식) 누른 채 다른 키를 눌렀다. 보조 키로 쓰는 중이므로 받아쓰기를 버린다.
        case cancelled
        /// (토글 방식) 단축키를 눌렀다. 탭이 될지 조합 키가 될지는 아직 모른다. 미리 준비할 일이 있으면 이때 한다.
        case tapBegan
        /// (토글 방식) 단축키만 짧게 눌렀다 뗐다.
        case toggled
    }

    /// 좌우 Control·Shift·Command·Option과 Fn.
    static let allModifierBits: UInt64 = 0x1 | 0x2 | 0x4 | 0x8 | 0x10 | 0x20 | 0x40 | 0x2000 | 0x80_0000

    /// 토글 방식에서 이보다 오래 누르고 있었다면 탭으로 보지 않는다. (Command를 누른 채 스크롤하는 경우 등)
    public static let maximumTapDuration: TimeInterval = 0.6

    public let hotkey: HotkeyChoice
    public let mode: HotkeyMode
    public private(set) var isHeld = false
    /// 누르고 있는 사이 다른 입력이 끼어들었다.
    private var interrupted = false
    private var pressedAt: TimeInterval = 0

    public init(hotkey: HotkeyChoice, mode: HotkeyMode = .hold) {
        self.hotkey = hotkey
        self.mode = mode
    }

    /// 보조 키 상태가 바뀌었을 때. `time`은 초 단위 시각(기준점은 무엇이든 좋다).
    public mutating func flagsChanged(keyCode: Int64, flags: UInt64, time: TimeInterval = 0) -> Output? {
        let hotkeyDown = flags & hotkey.flagMask != 0
        let otherModifiers = flags & Self.allModifierBits & ~hotkey.flagMask

        guard isHeld else {
            // 다른 보조 키를 이미 누르고 있었다면 조합 키 입력이다.
            guard keyCode == hotkey.keyCode, hotkeyDown, otherModifiers == 0 else { return nil }
            isHeld = true
            interrupted = false
            pressedAt = time
            return mode == .hold ? .pressed : .tapBegan
        }

        if !hotkeyDown {
            // 단축키의 비트가 꺼졌으면 뗀 것이다. 뗀 이벤트 자체를 놓치고 다른 키의 이벤트로 알게 되어도 같다.
            isHeld = false
            if interrupted { return nil }
            switch mode {
            case .hold:
                return .released
            case .toggle:
                return time - pressedAt <= Self.maximumTapDuration ? .toggled : nil
            }
        }
        // 다른 보조 키가 실제로 눌려 있을 때만 조합 키로 본다.
        // 시스템이 보조 키 상태를 맞추려고 보내는 이벤트에는 반응하지 않는다.
        guard keyCode != hotkey.keyCode, otherModifiers != 0 else { return nil }
        return interrupt()
    }

    /// 일반 키를 눌렀을 때.
    public mutating func keyDown() -> Output? {
        isHeld ? interrupt() : nil
    }

    /// 누르고 있는 사이 다른 입력이 끼어들었다. 처음 한 번만 알린다.
    private mutating func interrupt() -> Output? {
        guard !interrupted else { return nil }
        interrupted = true
        return mode == .hold ? .cancelled : nil
    }

    /// 마우스 버튼을 눌렀을 때. 토글 방식에서 "Command+클릭"을 탭으로 보지 않게 한다.
    /// 누르고 있기 방식에서는 영향을 주지 않는다(누른 채 입력란을 클릭하고 말하는 경우가 있다).
    public mutating func pointerDown() {
        if isHeld, mode == .toggle {
            interrupted = true
        }
    }
}
