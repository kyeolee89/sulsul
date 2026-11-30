import CoreGraphics
import Foundation
import SulsulCore

enum HotkeyEvent {
    /// 단축키 동작.
    case key(HotkeyStateMachine.Output)
    /// 받아쓰기나 다듬기가 진행 중일 때 Esc를 눌렀다.
    case escape
}

/// 전역 키 이벤트를 지켜보다가 단축키 동작을 알린다. 손쉬운 사용 권한이 있어야 시작된다.
///
/// 이벤트 탭을 둘 쓴다.
/// - 지켜보는 탭: 보조 키, 일반 키, 마우스 버튼을 보고 단축키만 눌렀는지 조합 키인지 가린다.
///   듣기 전용이라 이 앱이 느려지거나 멈춰도 시스템의 키 입력이 밀리지 않는다.
/// - Esc를 가로채는 탭: 받아쓰기나 다듬기가 진행 중일 때만 켠다. Esc를 취소로 쓰고 다른 앱에는 넘기지 않는다.
///
/// 둘 다 전용 스레드에서 돈다.
final class HotkeyMonitor: @unchecked Sendable {
    /// 메인 스레드에서 불린다.
    var onEvent: ((HotkeyEvent) -> Void)?

    private let lock = NSLock()
    private var machine = HotkeyStateMachine(hotkey: .rightOption, mode: .toggle)
    private var sessionActiveFlag = false
    private var observerTap: CFMachPort?
    private var escapeTap: CFMachPort?
    private var runLoop: CFRunLoop?
    /// 환경 변수 SULSUL_DEBUG_KEYS=1 이면 키 이벤트를 로그에 남긴다. 어떤 키가 무엇을 보내는지 볼 때 쓴다.
    private let debugKeys = ProcessInfo.processInfo.environment["SULSUL_DEBUG_KEYS"] == "1"

    private static let escapeKeyCode: Int64 = 53

    var isRunning: Bool {
        lock.withLock { observerTap != nil }
    }

    /// 받아쓰기나 다듬기가 진행 중인지. 참인 동안 Esc를 가로채 취소로 쓴다.
    var sessionActive: Bool {
        get { lock.withLock { sessionActiveFlag } }
        set {
            let tap = lock.withLock { () -> CFMachPort? in
                sessionActiveFlag = newValue
                return escapeTap
            }
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: newValue)
            }
        }
    }

    func configure(hotkey: HotkeyChoice, mode: HotkeyMode) {
        lock.withLock { machine = HotkeyStateMachine(hotkey: hotkey, mode: mode) }
    }

    /// 권한이 없으면 false를 돌려준다.
    @discardableResult
    func start() -> Bool {
        if isRunning { return true }

        // 나중에 만든 탭이 이벤트를 먼저 받는다. 지켜보는 탭이 모든 이벤트를 보도록 뒤에 만든다.
        guard let escapeTap = makeTap(options: .defaultTap, events: [.keyDown], callback: escapeTapCallback) else {
            return false
        }
        // 마우스 버튼은 토글 방식에서 "Option+클릭"을 단축키 탭과 구분하는 데만 쓴다.
        let observed: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        var observerTap = makeTap(options: .listenOnly, events: observed, callback: observerTapCallback)
        if observerTap == nil {
            // 듣기 전용 탭을 시스템이 허락하지 않으면 일반 탭으로 지켜본다. 이벤트는 그대로 흘려보낸다.
            Log.info("듣기 전용 키 감시를 만들지 못해 일반 감시로 대신함")
            observerTap = makeTap(options: .defaultTap, events: observed, callback: observerTapCallback)
        }
        guard let observerTap else {
            CFMachPortInvalidate(escapeTap)
            return false
        }
        let escapeEnabled = lock.withLock { () -> Bool in
            self.observerTap = observerTap
            self.escapeTap = escapeTap
            return sessionActiveFlag
        }

        let sources = [observerTap, escapeTap].map { CFMachPortCreateRunLoopSource(kCFAllocatorDefault, $0, 0) }
        let thread = Thread { [weak self] in
            let current = CFRunLoopGetCurrent()
            self?.lock.withLock { self?.runLoop = current }
            for source in sources {
                CFRunLoopAddSource(current, source, .commonModes)
            }
            CGEvent.tapEnable(tap: observerTap, enable: true)
            CGEvent.tapEnable(tap: escapeTap, enable: escapeEnabled)
            CFRunLoopRun()
        }
        thread.name = "dev.sulsul.hotkey"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    func stop() {
        let (taps, runLoop) = lock.withLock { () -> ([CFMachPort], CFRunLoop?) in
            let current = ([observerTap, escapeTap].compactMap { $0 }, self.runLoop)
            observerTap = nil
            escapeTap = nil
            self.runLoop = nil
            return current
        }
        for tap in taps {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
        }
    }

    private func makeTap(options: CGEventTapOptions, events: [CGEventType], callback: CGEventTapCallBack) -> CFMachPort? {
        CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: options,
            eventsOfInterest: events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) },
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
    }

    /// 지켜보는 탭. 이벤트 탭 스레드에서 불린다.
    fileprivate func observe(type: CGEventType, event: CGEvent) {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        var output: HotkeyStateMachine.Output?

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap = lock.withLock({ observerTap }) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            lock.withLock { machine.pointerDown() }
            if debugKeys {
                Log.info("마우스 버튼 이벤트")
            }
        case .flagsChanged:
            let now = ProcessInfo.processInfo.systemUptime
            output = lock.withLock { machine.flagsChanged(keyCode: keyCode, flags: event.flags.rawValue, time: now) }
            if debugKeys {
                Log.info("보조 키 이벤트: 키 코드 \(keyCode), 플래그 0x\(String(event.flags.rawValue, radix: 16)), 판정 \(output.map { "\($0)" } ?? "없음")")
            }
        case .keyDown:
            // 키보드에서 온 입력만 조합 키로 본다. 다른 프로세스가 만들어 보낸 키 입력
            // (이 앱이 붙여 넣으려고 보내는 ⌘V, Option을 두 번 누르면 Gemini가 보내는 ⌘C 등)은 사용자가 누른 것이 아니다.
            let senderPID = event.getIntegerValueField(.eventSourceUnixProcessID)
            if senderPID == 0 {
                output = lock.withLock { () -> HotkeyStateMachine.Output? in
                    let output = machine.keyDown()
                    // 진행 중에 누른 Esc는 가로채는 탭이 취소로 알린다. 여기서 또 알리지 않는다.
                    return keyCode == Self.escapeKeyCode && sessionActiveFlag ? nil : output
                }
            }
            if debugKeys {
                // 어떤 키인지는 남기지 않는다.
                let sender = senderPID == 0 ? "키보드" : "다른 프로세스(pid \(senderPID))"
                Log.info("일반 키 이벤트: \(sender)에서 옴, 판정 \(output.map { "\($0)" } ?? "없음")")
            }
        default:
            break
        }

        if let output {
            emit(.key(output))
        }
    }

    /// Esc를 가로채는 탭. 이벤트 탭 스레드에서 불린다. 이벤트를 삼켜야 하면 true.
    fileprivate func interceptEscape(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            let (tap, enabled) = lock.withLock { (escapeTap, sessionActiveFlag) }
            if let tap, enabled {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        case .keyDown:
            guard event.getIntegerValueField(.keyboardEventKeycode) == Self.escapeKeyCode,
                  lock.withLock({ sessionActiveFlag }) else {
                return false
            }
            emit(.escape)
            return true
        default:
            return false
        }
    }

    private func emit(_ event: HotkeyEvent) {
        DispatchQueue.main.async { [weak self] in
            self?.onEvent?(event)
        }
    }
}

private func observerTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let userInfo {
        Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue().observe(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}

private func escapeTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    return monitor.interceptEscape(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
}
