import Foundation

/// 구독으로 다듬을 때 쓰는 Claude 모델. 값은 Claude Code의 모델 별칭이다. API 키로 다듬을 때는 Models API에서 받은 모델을 쓴다(`ModelChoice`).
public enum PolishModel: String, CaseIterable, Identifiable, Sendable {
    case opus
    case sonnet
    case haiku

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .opus: return "Opus (가장 잘 고침)"
        case .sonnet: return "Sonnet (조금 빠름)"
        case .haiku: return "Haiku (가장 빠름, 덜 고침)"
        }
    }
}

public struct PolishResult: Sendable, Equatable {
    public let text: String
    /// 받아쓴 글을 넘긴 순간부터 결과를 받을 때까지.
    public let totalMilliseconds: Int
    /// 그중 모델 호출에 쓴 시간(알 수 있을 때).
    public let apiMilliseconds: Int?
    /// 모델이 내놓은 토큰 수. 보이지 않는 생각 부분도 포함된다.
    public let outputTokens: Int?
    /// 주 모델이 늦어 예비(빠른) 모델의 결과를 썼는지.
    public let usedBackup: Bool
    /// 설정에 적힌 로그인 가운데 몇 번째를 썼는지(0부터). 앞의 로그인이 한도에 걸리면 뒤의 것을 쓴다.
    public let account: Int

    public init(
        text: String, totalMilliseconds: Int, apiMilliseconds: Int?, outputTokens: Int? = nil,
        usedBackup: Bool = false, account: Int = 0
    ) {
        self.text = text
        self.totalMilliseconds = totalMilliseconds
        self.apiMilliseconds = apiMilliseconds
        self.outputTokens = outputTokens
        self.usedBackup = usedBackup
        self.account = account
    }
}

public enum PolishError: Error, LocalizedError, Equatable {
    case claudeNotFound
    case authentication(String)
    /// Claude API 키가 없거나 틀렸다.
    case invalidAPIKey(String)
    /// 구독 플랜의 사용 한도에 도달했다. 풀리는 시각은 claude가 알려 준 문구(`failureReason`)에 들어 있다.
    case usageLimit(String)
    case timeout
    case cancelled
    case failed(String)

    /// 화면에 띄울 짧은 말.
    public var errorDescription: String? {
        switch self {
        case .claudeNotFound: return "Claude Code를 찾지 못했습니다"
        case .authentication: return "Claude 로그인이 만료되었습니다"
        case .invalidAPIKey: return "Claude API 키를 확인해야 합니다"
        case .usageLimit: return "Claude 사용 한도에 도달했습니다"
        case .timeout: return "다듬기 시간이 초과되었습니다"
        case .cancelled: return "취소했습니다"
        case .failed: return "다듬기에 실패했습니다"
        }
    }

    /// claude가 알려 준 자세한 원인.
    public var failureReason: String? {
        switch self {
        case .authentication(let detail), .invalidAPIKey(let detail), .usageLimit(let detail), .failed(let detail):
            return detail.isEmpty ? nil : detail
        case .claudeNotFound, .timeout, .cancelled: return nil
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .authentication: return "터미널에서 claude auth login을 실행하거나 설정의 Claude 설정 폴더를 확인하세요"
        case .claudeNotFound: return "Claude Code를 설치한 뒤 다시 시도하세요"
        case .invalidAPIKey: return "설정에서 API 키를 다시 넣어 주세요"
        case .usageLimit: return "한도가 풀릴 때까지는 받아쓴 글이 다듬어지지 않은 채 들어갑니다"
        case .timeout, .cancelled, .failed: return nil
        }
    }
}

/// 다듬기를 기다리는 시간. 구독(`ClaudeCode`)과 API 키(`ClaudeAPI`)가 같은 값을 쓴다.
public enum PolishTiming {
    /// 고른 모델이 이 시간 안에 답하지 않으면 빠른 모델에도 같은 글을 보낸다.
    public static let hedgeDelay: TimeInterval = 4
    /// 다듬기를 기다리는 최대 시간. 넘기면 받아쓴 글을 그대로 쓴다.
    public static let deadline: TimeInterval = 8
    /// 최근 결과를 프롬프트로 다듬을 때 기다리는 최대 시간. 이미 넣은 글을 따로 고치는 일이라 더 기다릴 수 있고,
    /// 순서를 다시 짜는 일은 빠른 모델이 잘 못하므로 넘기지 않고 고른 모델의 답을 기다린다.
    public static let refineDeadline: TimeInterval = 30

    /// 생각 수준(`effort`)에 맞춘 기다림. 높게 고르면 생각이 길어지므로 빠른 모델로 넘어가기 전과 포기하기 전까지 더 기다린다.
    /// nil은 모델 기본값(Claude 5.5 모델은 medium)으로 본다.
    public static func waits(effort: String?) -> (hedgeDelay: TimeInterval, deadline: TimeInterval) {
        switch effort ?? "medium" {
        case "low": return (hedgeDelay, deadline)
        case "medium": return (6, 12)
        case "high": return (10, 20)
        default: return (15, 30)
        }
    }
}

/// 다듬기 한 번. 만드는 즉시 준비를 시작하고, 받아쓴 글이 확정되면 `run`을 부른다.
/// Claude Code 호출(`ClaudeCode.makePolishSession`)과 Claude API 호출(`ClaudeAPI.makePolishSession`)이 있고,
/// 무엇을 쓸지는 `PolishBackend`가 정한다. 다른 방식을 더하려면 이 프로토콜을 구현한다.
public protocol PolishSession: AnyObject, Sendable {
    func run(transcript: String) async throws -> PolishResult
    func cancel()
}
