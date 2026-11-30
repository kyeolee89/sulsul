import Testing
@testable import SulsulCore

@Suite("단축키 판정")
struct HotkeyStateMachineTests {
    // 오른쪽 Option: 키 코드 61, 플래그 0x40(오른쪽) + 0x80000(Option 공통)
    private let rightOptionDown: UInt64 = 0x80000 | 0x40
    private let none: UInt64 = 0x100

    @Test("눌렀다 떼면 눌림과 뗌이 차례로 나온다")
    func pressAndRelease() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        #expect(machine.flagsChanged(keyCode: 61, flags: rightOptionDown) == .pressed)
        #expect(machine.isHeld)
        #expect(machine.flagsChanged(keyCode: 61, flags: none) == .released)
        #expect(!machine.isHeld)
    }

    @Test("왼쪽 Option은 무시한다")
    func ignoresLeftSide() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        #expect(machine.flagsChanged(keyCode: 58, flags: 0x80000 | 0x20) == nil)
        #expect(!machine.isHeld)
    }

    @Test("다른 보조 키를 누른 상태에서는 시작하지 않는다")
    func ignoresCombos() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        // 왼쪽 Command(0x8)를 누른 채 오른쪽 Option
        #expect(machine.flagsChanged(keyCode: 61, flags: rightOptionDown | 0x100000 | 0x8) == nil)
        #expect(!machine.isHeld)
    }

    @Test("누른 채 일반 키를 누르면 한 번만 취소하고, 뗄 때는 아무것도 내지 않는다")
    func cancelsOnKeyDown() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        _ = machine.flagsChanged(keyCode: 61, flags: rightOptionDown)
        #expect(machine.keyDown() == .cancelled)
        #expect(machine.keyDown() == nil)
        #expect(machine.flagsChanged(keyCode: 61, flags: none) == nil)
        #expect(!machine.isHeld)
    }

    @Test("누른 채 다른 보조 키를 누르면 취소한다")
    func cancelsOnOtherModifier() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        _ = machine.flagsChanged(keyCode: 61, flags: rightOptionDown)
        // 왼쪽 Shift(0x2)
        #expect(machine.flagsChanged(keyCode: 56, flags: rightOptionDown | 0x20000 | 0x2) == .cancelled)
        #expect(machine.flagsChanged(keyCode: 56, flags: rightOptionDown) == nil)
        #expect(machine.flagsChanged(keyCode: 61, flags: none) == nil)
    }

    @Test("누르지 않은 상태의 키 입력은 무시한다")
    func ignoresTypingWhenIdle() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        #expect(machine.keyDown() == nil)
    }

    @Test("취소 뒤 다시 누르면 새로 시작한다")
    func restartsAfterCancel() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        _ = machine.flagsChanged(keyCode: 61, flags: rightOptionDown)
        _ = machine.keyDown()
        _ = machine.flagsChanged(keyCode: 61, flags: none)
        #expect(machine.flagsChanged(keyCode: 61, flags: rightOptionDown) == .pressed)
        #expect(machine.flagsChanged(keyCode: 61, flags: none) == .released)
    }

    @Test("오른쪽 Command는 눌렀다 떼면 동작하고, 왼쪽 Command나 단축키 조합에는 반응하지 않는다")
    func handlesRightCommand() {
        // 오른쪽 Command: 키 코드 54, 플래그 0x10(오른쪽) + 0x100000(Command 공통)
        var machine = HotkeyStateMachine(hotkey: .rightCommand)
        #expect(machine.flagsChanged(keyCode: 55, flags: 0x100000 | 0x08 | 0x100) == nil)
        #expect(machine.flagsChanged(keyCode: 55, flags: none) == nil)
        #expect(machine.flagsChanged(keyCode: 54, flags: rightCommandDown) == .pressed)
        #expect(machine.flagsChanged(keyCode: 54, flags: none) == .released)
        // 오른쪽 Command + C 같은 단축키는 받아쓰기를 취소한다.
        #expect(machine.flagsChanged(keyCode: 54, flags: rightCommandDown) == .pressed)
        #expect(machine.keyDown() == .cancelled)
        #expect(machine.flagsChanged(keyCode: 54, flags: none) == nil)
    }

    private let rightCommandDown: UInt64 = 0x100000 | 0x10 | 0x100

    // MARK: 토글 방식

    @Test("토글: 단축키만 짧게 눌렀다 떼면 한 번 신호를 낸다")
    func toggleFiresOnCleanTap() {
        var machine = HotkeyStateMachine(hotkey: .rightCommand, mode: .toggle)
        #expect(machine.flagsChanged(keyCode: 54, flags: rightCommandDown, time: 10.0) == .tapBegan)
        #expect(machine.flagsChanged(keyCode: 54, flags: none, time: 10.12) == .toggled)
        // 다시 누르면 또 한 번
        #expect(machine.flagsChanged(keyCode: 54, flags: rightCommandDown, time: 15.0) == .tapBegan)
        #expect(machine.flagsChanged(keyCode: 54, flags: none, time: 15.2) == .toggled)
    }

    @Test("토글: 단축키 조합(⌘C)이나 ⌘+클릭은 신호를 내지 않는다")
    func toggleIgnoresShortcutsAndClicks() {
        var machine = HotkeyStateMachine(hotkey: .rightCommand, mode: .toggle)
        _ = machine.flagsChanged(keyCode: 54, flags: rightCommandDown, time: 1.0)
        #expect(machine.keyDown() == nil)
        #expect(machine.flagsChanged(keyCode: 54, flags: none, time: 1.2) == nil)

        _ = machine.flagsChanged(keyCode: 54, flags: rightCommandDown, time: 2.0)
        machine.pointerDown()
        #expect(machine.flagsChanged(keyCode: 54, flags: none, time: 2.2) == nil)

        // 다른 보조 키와 함께 누른 경우
        _ = machine.flagsChanged(keyCode: 54, flags: rightCommandDown, time: 3.0)
        #expect(machine.flagsChanged(keyCode: 56, flags: rightCommandDown | 0x20000 | 0x2, time: 3.1) == nil)
        #expect(machine.flagsChanged(keyCode: 56, flags: rightCommandDown, time: 3.2) == nil)
        #expect(machine.flagsChanged(keyCode: 54, flags: none, time: 3.3) == nil)

        // 그 뒤의 깨끗한 탭은 다시 동작한다
        _ = machine.flagsChanged(keyCode: 54, flags: rightCommandDown, time: 4.0)
        #expect(machine.flagsChanged(keyCode: 54, flags: none, time: 4.1) == .toggled)
    }

    @Test("토글: 뗀 이벤트 대신 다른 이벤트로 뗀 것을 알게 돼도 탭으로 친다")
    func toggleRecoversFromMissedRelease() {
        var machine = HotkeyStateMachine(hotkey: .rightOption, mode: .toggle)
        #expect(machine.flagsChanged(keyCode: 61, flags: rightOptionDown, time: 1.0) == .tapBegan)
        // 시스템이 보낸 상태 맞춤 이벤트(다른 키 코드, 단축키는 안 눌린 상태)
        #expect(machine.flagsChanged(keyCode: 0, flags: none, time: 1.1) == .toggled)
        // 뒤늦게 온 진짜 뗌 이벤트는 무시한다
        #expect(machine.flagsChanged(keyCode: 61, flags: none, time: 1.12) == nil)
    }

    @Test("토글: 누른 채 상태 맞춤 이벤트가 와도(다른 보조 키는 안 눌림) 탭이 유지된다")
    func toggleIgnoresSyncEvents() {
        var machine = HotkeyStateMachine(hotkey: .rightOption, mode: .toggle)
        _ = machine.flagsChanged(keyCode: 61, flags: rightOptionDown, time: 1.0)
        #expect(machine.flagsChanged(keyCode: 0, flags: rightOptionDown, time: 1.05) == nil)
        #expect(machine.flagsChanged(keyCode: 61, flags: none, time: 1.1) == .toggled)
    }

    @Test("토글: 오래 누르고 있다 떼면 신호를 내지 않는다")
    func toggleIgnoresLongHold() {
        var machine = HotkeyStateMachine(hotkey: .rightCommand, mode: .toggle)
        _ = machine.flagsChanged(keyCode: 54, flags: rightCommandDown, time: 1.0)
        #expect(machine.flagsChanged(keyCode: 54, flags: none, time: 2.5) == nil)
    }

    @Test("누르고 있기 방식에서는 클릭이 받아쓰기를 끊지 않는다")
    func holdIgnoresPointer() {
        var machine = HotkeyStateMachine(hotkey: .rightOption, mode: .hold)
        #expect(machine.flagsChanged(keyCode: 61, flags: rightOptionDown) == .pressed)
        machine.pointerDown()
        #expect(machine.flagsChanged(keyCode: 61, flags: none) == .released)
    }

    @Test("Fn 키도 같은 방식으로 판정한다")
    func handlesFnKey() {
        var machine = HotkeyStateMachine(hotkey: .fn)
        #expect(machine.flagsChanged(keyCode: 63, flags: 0x80_0000 | 0x100) == .pressed)
        #expect(machine.flagsChanged(keyCode: 63, flags: none) == .released)
    }

    @Test("뗀 이벤트를 놓쳐도 다음 이벤트에서 마무리한다")
    func recoversFromMissedRelease() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        _ = machine.flagsChanged(keyCode: 61, flags: rightOptionDown)
        #expect(machine.flagsChanged(keyCode: 56, flags: 0x20000 | 0x2) == .released)
        #expect(!machine.isHeld)
    }
}
