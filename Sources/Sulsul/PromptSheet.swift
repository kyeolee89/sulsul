import SulsulCore
import SwiftUI

/// "적용되는 프롬프트 보기". 다듬을 때 Claude에 실제로 보내는 지시를 그대로 보여 준다. 스타일 지시와 사전도 지금 저장된 것이 들어간다.
struct PromptSheet: View {
    private struct Item {
        let title: String
        let note: String
        let mode: PolishMode
    }

    private static let items = [
        Item(title: "1. 기본 다듬기", note: "받아쓴 글에 언제나 적용합니다. 군말을 지우고 맞춤법과 잘못 받아 적힌 말을 고칩니다.", mode: .speech),
        Item(title: "2. 프롬프트로 정리", note: "최근 결과에서 \"프롬프트로 다듬어 복사\"를 골랐을 때만 적용합니다. 이미 다듬은 글의 순서를 다시 짭니다.", mode: .prompt),
    ]

    let context: PolishContext
    @State private var selected = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let item = Self.items[selected]
        let text = PromptBuilder.systemPrompt(context, mode: item.mode)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("프롬프트", selection: $selected) {
                    ForEach(Self.items.indices, id: \.self) { Text(Self.items[$0].title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button("복사") { TextInserter.copy(text) }
                Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(item.note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            RawTextView(text: text)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
        }
        .padding(16)
        .frame(minWidth: 640, idealWidth: 760, maxWidth: .infinity, minHeight: 420, idealHeight: 600, maxHeight: .infinity)
    }
}
