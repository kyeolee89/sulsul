import AppKit
import SwiftUI

@MainActor
final class HUDModel: ObservableObject {
    enum Mode: Equatable {
        case hidden
        case recording
        case processing
        case message(String, isError: Bool)
    }

    @Published var mode: Mode = .hidden
    @Published var transcript = ""
    /// 아직 받아쓴 글이 없을 때 보여 주는 말.
    @Published var listeningHint = "듣는 중…"
    /// 음량은 초당 20번 바뀐다. 따로 두어, 바뀔 때 막대만 다시 그리게 한다.
    let meter = HUDMeter()
}

@MainActor
final class HUDMeter: ObservableObject {
    @Published var level: Float = 0
}

/// 화면 아래 가운데에 뜨는 작은 상태 창.
/// 키 입력을 받지 않는 패널이라 글을 쓰던 앱의 포커스를 빼앗지 않는다.
@MainActor
final class HUDController {
    private let model = HUDModel()
    private var panel: NSPanel?
    /// 잠깐 띄운 안내가 사라지면 돌아갈 상태(숨김, 듣는 중, 다듬는 중).
    private var base: HUDModel.Mode = .hidden
    private var messageTimer: Timer?
    private var recordingTimer: Timer?

    private static let recordingDelay: TimeInterval = 0.2
    /// 세 줄에 들어가는 글자 수보다 넉넉한 값.
    private static let visibleCharacters = 240

    private static let panelSize = NSSize(width: 620, height: 150)

    /// 평소 상태를 정한다. 잠깐 띄운 안내가 있으면 녹음을 시작할 때만 그것을 밀어낸다.
    ///
    /// "듣는 중"은 조금 늦게 띄운다. 짧게 스친 입력에 창이 번쩍이지 않게 하려는 것이다.
    /// 그 사이 다른 상태로 바뀌면 띄우지 않는다.
    func setBase(_ base: HUDModel.Mode) {
        guard base == .recording else {
            recordingTimer?.invalidate()
            recordingTimer = nil
            apply(base)
            return
        }
        guard self.base != .recording, recordingTimer == nil else { return }
        recordingTimer = Timer.scheduledTimer(withTimeInterval: Self.recordingDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.recordingTimer = nil
                self.model.transcript = ""
                self.model.meter.level = 0
                self.cancelMessage()
                self.apply(.recording)
            }
        }
    }

    private func apply(_ base: HUDModel.Mode) {
        self.base = base
        if messageTimer == nil {
            render()
        }
    }

    func setListeningHint(_ hint: String) {
        model.listeningHint = hint
    }

    /// 지금까지 받아쓴 글. 창에는 끝의 세 줄만 보이므로 끝부분만 넘긴다. 길게 말해도 그리는 비용이 늘지 않는다.
    func updateTranscript(_ text: String) {
        model.transcript = text.count > Self.visibleCharacters ? "…" + text.suffix(Self.visibleCharacters) : text
    }

    func updateLevel(_ level: Float) {
        model.meter.level = level
    }

    /// 안내를 잠깐 띄운다.
    func flash(_ text: String, isError: Bool = false, duration: TimeInterval = 2.2) {
        cancelMessage()
        model.mode = .message(text, isError: isError)
        showPanel()
        messageTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.messageTimer = nil
                self?.render()
            }
        }
    }

    private func cancelMessage() {
        messageTimer?.invalidate()
        messageTimer = nil
    }

    private func render() {
        model.mode = base
        if base == .hidden {
            panel?.orderOut(nil)
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        let panel = panel ?? makePanel()
        self.panel = panel
        if !panel.isVisible {
            position(panel)
        }
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
        return panel
    }

    /// 마우스가 있는 화면의 아래 가운데.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(x: visible.midX - Self.panelSize.width / 2, y: visible.minY + 6)
        panel.setFrame(NSRect(origin: origin, size: Self.panelSize), display: true)
    }
}

private struct HUDView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if model.mode != .hidden {
                content
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 3)
                    .frame(maxWidth: 560)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var content: some View {
        switch model.mode {
        case .hidden:
            EmptyView()
        case .recording:
            HStack(alignment: .center, spacing: 10) {
                LevelMeter(meter: model.meter)
                Text(model.transcript.isEmpty ? model.listeningHint : model.transcript)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(model.transcript.isEmpty ? 0.7 : 1)
            }
        case .processing:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .colorScheme(.dark)
                Text("다듬는 중…")
            }
        case .message(let text, let isError):
            HStack(spacing: 8) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .foregroundStyle(isError ? .yellow : .white.opacity(0.8))
                Text(text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 마이크가 소리를 받고 있는지 보여 주는 막대.
private struct LevelMeter: View {
    @ObservedObject var meter: HUDMeter

    private static let weights: [CGFloat] = [0.55, 1.0, 0.8, 0.5]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(Self.weights.indices, id: \.self) { index in
                Capsule()
                    .fill(Color.red)
                    .frame(width: 3, height: 4 + CGFloat(meter.level) * 14 * Self.weights[index])
            }
        }
        .frame(width: 20, height: 18)
        .animation(.easeOut(duration: 0.08), value: meter.level)
    }
}
