import Foundation

/// 다듬은 결과를 그대로 써도 되는지 검사한다.
/// 모델이 받아쓴 질문에 답해 버리거나, 내용을 크게 줄이거나, 엉뚱한 표시를 덧붙였을 때 원문으로 되돌리기 위한 장치다.
public enum PolishSanitizer {
    public enum Verdict: Equatable, Sendable {
        /// 빈 문자열이면 "넣을 내용이 없다"는 뜻이다.
        case accepted(String)
        case rejected(reason: String)
    }

    /// 군말만 받아써서 남는 내용이 없을 때 모델이 내놓기로 한 표시. 프롬프트의 마지막 규칙과 짝을 이룬다.
    public static let emptySentinel = "[없음]"

    /// 이 길이 이하의 받아쓰기만 "남는 내용 없음"을 받아들인다. 긴 글을 통째로 비우는 것은 오류로 본다.
    static let fillerOnlyInputLimit = 15

    public static func sanitize(output: String, input: String) -> Verdict {
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let inputTrimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let inputLength = inputTrimmed.count

        // 프롬프트의 태그를 그대로 따라 붙인 경우
        for tag in ["<받아쓰기>", "</받아쓰기>"] {
            text = text.replacingOccurrences(of: tag, with: "")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // "어", "음" 같은 군말만 받아쓴 경우에는 지우고 남는 것이 없는 게 맞다.
        if text.isEmpty || text == emptySentinel {
            if inputLength <= fillerOnlyInputLimit {
                return .accepted("")
            }
            return .rejected(reason: "빈 응답")
        }

        // 전체를 따옴표로 감싼 경우. 원문이 따옴표로 시작하지 않을 때만 벗긴다.
        let quotePairs: [(Character, Character)] = [("\"", "\""), ("“", "”"), ("'", "'"), ("‘", "’"), ("「", "」")]
        for (open, close) in quotePairs where text.count >= 2 {
            if text.first == open, text.last == close, inputTrimmed.first != open,
               !text.dropFirst().dropLast().contains(open) {
                text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        // 말로 하지 않은 서식 표시가 생겼다면 모델이 교정 말고 다른 것을 한 것이다.
        if text.contains("```"), !inputTrimmed.contains("```") {
            return .rejected(reason: "원문에 없는 코드 블록 표시")
        }
        if !inputTrimmed.contains("<"), text.range(of: "<[^<>\\n]{1,40}>", options: .regularExpression) != nil {
            return .rejected(reason: "원문에 없는 태그")
        }

        // 교정은 길이를 크게 바꾸지 않는다. 음차를 원어로 바꾸며 늘어나는 정도만 허용한다.
        let outputLength = text.count
        if outputLength > inputLength * 3 / 2 + 12 {
            return .rejected(reason: "원문보다 지나치게 김(\(inputLength)자 → \(outputLength)자)")
        }
        if inputLength >= 40, outputLength * 10 < inputLength * 3 {
            return .rejected(reason: "원문보다 지나치게 짧음(\(inputLength)자 → \(outputLength)자)")
        }
        return .accepted(text)
    }
}

/// 받아쓴 글에 군말 말고 내용이 있는지 본다.
/// 잡음이나 숨소리가 "어", "음"으로 받아써지는 일이 잦아, 이런 것은 다듬기로 보내지 않고 바로 버린다.
public enum TranscriptFilter {
    private static let fillers: Set<String> = ["어", "음", "아", "으", "흠", "에", "엄", "어어", "음음"]

    public static func isOnlyFillers(_ transcript: String) -> Bool {
        let words = transcript
            .split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
            .map(String.init)
        return words.allSatisfy { fillers.contains($0) }
    }
}
