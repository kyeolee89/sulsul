import Foundation

/// 받아쓴 글 하나를 넣을 글로 만든 결과.
public struct PolishOutcome: Sendable {
    /// 다듬은 글을 쓰지 못한 까닭.
    public enum Failure: Sendable {
        /// 모델의 답이 이상해서 버렸다.
        case rejected(String)
        case error(Error)

        /// 사용자에게 보여 줄 짧은 말.
        public var summary: String {
            switch self {
            case .rejected: return "다듬은 결과가 이상합니다"
            case .error(let error): return error.localizedDescription
            }
        }
    }

    /// 사전 치환만 한 글. 모델에는 이 글을 넘긴다.
    public let input: String
    /// 실제로 넣을 글. 다듬지 못했으면 `input`과 같다.
    public let text: String
    public let polished: Bool
    /// 모델이 답했을 때의 기록.
    public let result: PolishResult?
    public let failure: Failure?
}

/// 앱과 `--selftest`가 함께 쓰는 다듬기 경로.
public enum PolishPipeline {
    /// 사전 치환 → 다듬기 → 결과 검사 → 사전 치환.
    /// `session`이 없으면 사전 치환만 한다. 다듬기가 실패하거나 결과가 이상하면 사전 치환만 한 글을 돌려준다.
    public static func run(_ transcript: String, dictionary: UserDictionary, session: PolishSession?) async -> PolishOutcome {
        let replacer = DictionaryReplacer(dictionary)
        let input = replacer.apply(to: transcript)
        guard let session else {
            return PolishOutcome(input: input, text: input, polished: false, result: nil, failure: nil)
        }
        do {
            let result = try await session.run(transcript: input)
            switch PolishSanitizer.sanitize(output: result.text, input: input) {
            case .accepted(let text):
                // 모델이 사전 표기를 놓쳤을 때를 대비해 한 번 더 치환한다.
                return PolishOutcome(input: input, text: replacer.apply(to: text), polished: true, result: result, failure: nil)
            case .rejected(let reason):
                return PolishOutcome(input: input, text: input, polished: false, result: result, failure: .rejected(reason))
            }
        } catch {
            return PolishOutcome(input: input, text: input, polished: false, result: nil, failure: .error(error))
        }
    }
}
