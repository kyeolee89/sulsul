import AppKit
import ApplicationServices
import AVFoundation

/// 시스템 권한 확인과 요청.
enum Permissions {
    /// 손쉬운 사용. 단축키 감지와 붙여넣기(⌘V 보내기)에 필요하다.
    static var accessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    /// 시스템의 안내 창을 띄운다. 실제 허용은 시스템 설정에서 사용자가 해야 한다.
    static func promptAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static var microphoneStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    enum Pane: String {
        case accessibility = "Privacy_Accessibility"
        case microphone = "Privacy_Microphone"
    }

    static func openSystemSettings(_ pane: Pane) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
