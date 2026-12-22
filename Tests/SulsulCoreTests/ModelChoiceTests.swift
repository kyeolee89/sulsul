import Foundation
import Testing
@testable import SulsulCore

@Suite("모델 고르기")
struct ModelChoiceTests {
    private func model(_ id: String, day: Int = 0) -> ClaudeModel {
        ClaudeModel(id: id, displayName: "이름 \(id)", createdAt: Date(timeIntervalSince1970: Double(day) * 86_400), efforts: ["low"])
    }

    /// 목록은 계열과 상관없이 나온 날짜순이라, 맨 앞이 고른 계열의 최신이 아니다.
    private var models: [ClaudeModel] {
        [model("claude-fable-5-2", day: 9), model("claude-opus-5-5", day: 5), model("claude-opus-5-6", day: 8), model("claude-opus-5", day: 3),
         model("claude-opus-4-5-20251101", day: 1), model("claude-haiku-5-5", day: 6), model("claude-haiku-4-5-20251001", day: 0)]
    }

    @Test("같은 계열의 더 새 모델만 권한다")
    func newer() {
        #expect(ModelChoice.newer(than: "claude-opus-5-5", in: models)?.id == "claude-opus-5-6")
        #expect(ModelChoice.newer(than: "claude-opus-5", in: models)?.id == "claude-opus-5-6")
        #expect(ModelChoice.newer(than: "claude-opus-4-5-20251101", in: models)?.id == "claude-opus-5-6")
        #expect(ModelChoice.newer(than: "claude-opus-5-6", in: models) == nil)
        #expect(ModelChoice.newer(than: "claude-haiku-4-5", in: models)?.id == "claude-haiku-5-5")
        // 목록이 오래돼 고른 모델보다 낮은 것만 있으면 권하지 않는다.
        #expect(ModelChoice.newer(than: "claude-opus-6", in: models) == nil)
        #expect(ModelChoice.newer(than: "claude-sonnet-5-5", in: models) == nil)
        #expect(ModelChoice.newer(than: "claude-opus-5-5", in: []) == nil)
        #expect(ModelChoice.newer(than: "gpt-x", in: models) == nil)
    }

    @Test("두 자리 버전도 숫자로 견준다")
    func comparesNumbers() {
        let models = [model("claude-opus-5-9"), model("claude-opus-5-10")]
        #expect(ModelChoice.newer(than: "claude-opus-5-9", in: models)?.id == "claude-opus-5-10")
    }

    @Test("계열마다 가장 새 모델에만 최신 표시를 붙인다")
    func labels() {
        let latest = models.filter { ModelChoice.label($0, in: models).hasSuffix(" (최신)") }.map(\.id)
        #expect(latest == ["claude-fable-5-2", "claude-opus-5-6", "claude-haiku-5-5"])
        #expect(ModelChoice.label(models[1], in: models) == "이름 claude-opus-5-5")
    }

    @Test("고른 모델이 목록에 없을 때만 바꾸고, 같은 계열의 최신을 먼저 고른다")
    func selection() {
        #expect(ModelChoice.selection("claude-opus-5-5", in: models) == "claude-opus-5-5")
        #expect(ModelChoice.selection("claude-opus-4-1", in: models) == "claude-opus-5-6")
        #expect(ModelChoice.selection("claude-sonnet-4", in: models) == ClaudeAPI.defaultModelID)
        #expect(ModelChoice.selection("claude-sonnet-4", in: [model("claude-haiku-5-5")]) == "claude-haiku-5-5")
        #expect(ModelChoice.selection("claude-opus-5-5", in: []) == "claude-opus-5-5")
    }

    @Test("목록을 받기 전에도 이름을 보이고, 아는 모델에는 낮은 생각 수준을 보낸다")
    func withoutList() {
        for id in [ClaudeAPI.defaultModelID, "claude-opus-5-5", "claude-sonnet-5-6", "claude-haiku-5-5"] {
            #expect(ModelChoice.model(id: id, in: []).supportsLowEffort)
        }
        #expect(ModelChoice.model(id: "claude-opus-5-6", in: []).displayName == "Claude Opus 5.6")
        #expect(ModelChoice.model(id: "claude-haiku-4-5-20251001", in: []).displayName == "Claude Haiku 4.5")
        #expect(ModelChoice.model(id: "claude-haiku-4-5", in: []).efforts.isEmpty)
        #expect(ModelChoice.model(id: "claude-opus-5-5", in: models).displayName == "이름 claude-opus-5-5")
    }
}
