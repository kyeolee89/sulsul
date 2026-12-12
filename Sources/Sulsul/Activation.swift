import AppKit
import SulsulCore

/// 메뉴바 앱의 창(설정 창)을 맨 앞으로 가져온다.
/// macOS 14 부터 NSApp.activate() 는 "부탁"이라 다른 앱이 앞에 있으면 거절되어 창이 그 앱 뒤에 열린다(2026-12-12 로지 플러스에서 재현).
/// activate(ignoringOtherApps:) 는 아직 앞으로 가져온다. deprecated 라 경고 없이 부르려고 런타임으로 부른다(찰칵과 같은 방식).
/// 메뉴바 앱에서 Dock 에 보이는 앱으로 막 바꾼 직후에는 가져오기가 먹지 않을 때가 있어 한 박자 뒤 한 번 더 본다.
@MainActor
enum Activation {
    static func bringToFront() {
        let selector = NSSelectorFromString("activateIgnoringOtherApps:")
        if NSApp.responds(to: selector) {
            typealias Activate = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(NSApp.method(for: selector), to: Activate.self)(NSApp, selector, true)
        } else {
            NSApp.activate()
        }
    }

    /// Dock 과 ⌘Tab 에 보이게 하고 창을 맨 앞에. name 은 로그에 남길 창 이름
    static func present(_ window: NSWindow, name: String) {
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        raise(window)
        DispatchQueue.main.async {
            if !NSApp.isActive || !window.isKeyWindow { raise(window) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "없음"
            Log.info("\(name) 열림: 앞에 \(NSApp.isActive ? "있음" : "없음(앞 앱 \(front))"), 키 창 \(window.isKeyWindow)")
        }
    }

    private static func raise(_ window: NSWindow) {
        bringToFront()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}
