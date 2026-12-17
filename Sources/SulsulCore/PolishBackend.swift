import Foundation

/// 설정에서 고르는 다듬는 방법.
public enum PolishProvider: String, CaseIterable, Identifiable, Sendable {
    /// 이 Mac의 Claude Code 로그인(구독 플랜)을 쓴다.
    case subscription
    /// Claude API 키를 쓴다. 쓴 만큼 API 요금이 나간다.
    case apiKey

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .subscription: return "Claude 구독 (Claude Code 로그인)"
        case .apiKey: return "Claude API 키"
        }
    }
}

/// 다듬는 방법과 거기에 필요한 것. 앱과 `--selftest`가 함께 쓴다.
/// 고른 방법이 실패해도 다른 방법으로 넘어가지 않는다(API는 따로 요금이 나간다).
public enum PolishBackend: Sendable {
    /// - Parameter configDirectories: 써 볼 로그인의 설정 폴더를 순서대로(`ClaudeAccounts.order`).
    case claudeCode(configDirectories: [String])
    /// 키가 비어 있어도 된다. 그때는 다듬을 때 `PolishError.invalidAPIKey`로 알린다.
    case api(key: String)

    /// 다듬기 한 번을 준비한다. 녹음을 시작할 때 부르면 말하는 동안 준비가 끝난다.
    /// - Parameters:
    ///   - hedged: 주 모델이 늦을 때 빠른 모델을 함께 쓸지.
    ///   - deadline: 기다리는 최대 시간.
    public func makePolishSession(
        model: PolishModel, systemPrompt: String, hedged: Bool = true, deadline: TimeInterval = PolishTiming.deadline
    ) -> PolishSession {
        switch self {
        case .claudeCode(let directories):
            return ClaudeCode.makePolishSession(
                model: model, configDirectories: directories, systemPrompt: systemPrompt, hedged: hedged, deadline: deadline
            )
        case .api(let key):
            return ClaudeAPI.makePolishSession(
                client: ClaudeAPIClient(apiKey: key), model: model.apiModel, systemPrompt: systemPrompt,
                hedged: hedged, deadline: deadline
            )
        }
    }

    /// 준비(프로세스 띄우기나 서버 연결)에 걸리는 시간. 실제 사용에서는 말하는 동안 지나간다.
    /// 다듬기만 따로 확인할 때 이만큼 기다린 뒤 글을 넘기면 실제와 같은 조건이 된다.
    public var startupTime: Duration {
        switch self {
        case .claudeCode: return ClaudeCode.startupTime
        case .api: return .milliseconds(600)
        }
    }
}

extension PolishModel {
    /// API 키로 다듬을 때 쓰는 모델. Claude Code의 별칭과 달리 새 모델이 나와도 저절로 바뀌지 않으므로 여기서 올린다.
    public var apiModel: ClaudeModel {
        switch self {
        case .opus: return ClaudeModel(id: ClaudeAPI.defaultModelID, displayName: "Claude Opus 5.5", efforts: ClaudeModel.effortLevels)
        case .sonnet: return ClaudeModel(id: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", efforts: ClaudeModel.effortLevels)
        case .haiku: return ClaudeAPI.fastModel
        }
    }
}

public enum ClaudeAPIKey {
    /// 붙여 넣은 글에서 앞뒤 공백을 떼고 키로 쓸 수 있는 모양인지 본다. 아니면 nil.
    /// 실제로 쓸 수 있는 키인지는 API에 물어봐야 안다.
    public static func normalized(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isValid = !key.isEmpty && key.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_")
        }
        return isValid ? key : nil
    }

    /// 화면에 보일 꼬리표. 키 전체는 화면에 내지 않는다.
    public static func hint(_ key: String) -> String {
        "…" + key.suffix(4)
    }
}
