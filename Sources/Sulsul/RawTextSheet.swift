import AppKit
import SwiftUI

/// 서버와 이 Mac 에 있는 글 한 쌍. 없는 쪽은 nil
struct RawPair {
    let title: String
    let server: String?
    let local: String?
    /// 이 Mac 에 글이 없을 때 대신 보일 말
    var localNote = "이 Mac 에 아직 없습니다"
}

/// 동기화 탭의 "원문 보기"가 띄우는 것
struct RawTexts: Identifiable {
    let id = UUID()
    let pairs: [RawPair]
}

/// 원문 보기: 왼쪽에 서버, 오른쪽에 이 Mac 것을 고치지 않은 그대로 보인다
struct RawTextSheet: View {
    let texts: RawTexts
    @State private var selected = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let pair = texts.pairs[selected]
        VStack(spacing: 12) {
            HStack {
                if texts.pairs.count > 1 {
                    Picker("원문", selection: $selected) {
                        ForEach(texts.pairs.indices, id: \.self) { Text(texts.pairs[$0].title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                } else {
                    Text(pair.title).font(.headline)
                }
                Spacer()
                Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 12) {
                pane("서버", pair.server, note: "서버에 아직 없습니다")
                pane("이 Mac", pair.local, note: pair.localNote)
            }
        }
        .padding(16)
        .frame(minWidth: 720, idealWidth: 960, maxWidth: .infinity, minHeight: 420, idealHeight: 620, maxHeight: .infinity)
    }

    private func pane(_ name: String, _ text: String?, note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.callout.weight(.medium))
            Group {
                if let text {
                    RawTextView(text: text)
                } else {
                    Text(note).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
        }
    }
}

/// 고칠 수 없는 글 칸. 수백 줄도 바로 뜨고 글자를 골라 복사할 수 있게 NSTextView 를 쓴다
private struct RawTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isRichText = false
            view.drawsBackground = false
            view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            view.textContainerInset = NSSize(width: 4, height: 8)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
        view.scrollToBeginningOfDocument(nil)
    }
}
