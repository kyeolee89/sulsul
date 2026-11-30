import Foundation

/// 개인 사전의 한 항목.
/// `term`은 올바른 표기, `aliases`는 음성 인식이 자주 잘못 받아 적는 형태다.
public struct DictionaryEntry: Equatable, Sendable {
    public var term: String
    public var aliases: [String]

    public init(term: String, aliases: [String] = []) {
        self.term = term
        self.aliases = aliases
    }
}

public struct UserDictionary: Equatable, Sendable {
    public var entries: [DictionaryEntry]

    public init(entries: [DictionaryEntry] = []) {
        self.entries = entries
    }

    /// 처음 실행할 때 넣어 두는 예시.
    public static let starter = UserDictionary(entries: [
        DictionaryEntry(term: "Claude Code", aliases: ["클로드 코드", "클라우드 코드"]),
        DictionaryEntry(term: "GitHub", aliases: ["깃허브", "깃헙"]),
        DictionaryEntry(term: "FHIR"),
    ])

    /// 공백을 다듬고 빈 항목을 뺀 목록. 같은 표기가 여러 번 나오면 한 항목으로 합친다.
    /// (사전 파일 끝에 한 줄을 덧붙이는 식으로 고쳐도 앞의 항목과 합쳐진다.)
    public var normalizedEntries: [DictionaryEntry] {
        var indexByTerm: [String: Int] = [:]
        var result: [DictionaryEntry] = []
        for entry in entries {
            let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else { continue }
            let index: Int
            if let existing = indexByTerm[term] {
                index = existing
            } else {
                index = result.count
                indexByTerm[term] = index
                result.append(DictionaryEntry(term: term))
            }
            for alias in entry.aliases {
                let alias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
                if !alias.isEmpty, alias != term, !result[index].aliases.contains(alias) {
                    result[index].aliases.append(alias)
                }
            }
        }
        return result
    }

    /// 음성 인식기에 힌트로 넘길 표기 목록.
    public var contextualStrings: [String] {
        normalizedEntries.map(\.term)
    }

    /// 잘못 받아 적힌 말을 사전의 표기로 바꾼다. 여러 글에 적용할 때는 `DictionaryReplacer`를 만들어 쓴다.
    public func applyReplacements(to text: String) -> String {
        DictionaryReplacer(self).apply(to: text)
    }

    /// 다듬기 프롬프트에 넣을 용어집. 항목이 없으면 nil.
    public func promptSection() -> String? {
        let entries = normalizedEntries
        guard !entries.isEmpty else { return nil }
        var lines = [
            "<용어집>",
            "아래는 사용자가 자주 쓰는 고유명사와 전문 용어다. 받아쓰기 안에 이 용어를 가리키는 표현(발음이 비슷하게 잘못 받아 적힌 것, 한글로 음차된 것 포함)이 있으면 한글로 풀어 쓰지 말고 아래 표기 그대로 적는다. 문맥상 관계없는 말을 억지로 바꾸지는 않는다.",
        ]
        for entry in entries {
            if entry.aliases.isEmpty {
                lines.append("- \(entry.term)")
            } else {
                lines.append("- \(entry.term) (이렇게 잘못 받아 적히곤 함: \(entry.aliases.joined(separator: ", ")))")
            }
        }
        lines.append("</용어집>")
        return lines.joined(separator: "\n")
    }
}

/// 사전의 "잘못 받아 적히는 말"을 표기로 바꾼다.
/// 규칙을 정규식 하나로 만드는 데 시간이 걸리므로(항목 30개에 10ms쯤), 한 번 만들어 여러 글에 쓴다.
///
/// - 단어가 시작되는 자리에서만 바꾼다. "했을지라도" 안의 "지라"는 건드리지 않는다.
/// - 뒤에는 조사나 "하다" 꼴만 붙을 수 있다. "워크스"를 등록해도 "워크스페이스"는 건드리지 않는다.
/// - 띄어쓰기 차이는 무시한다. "클로드코드"와 "클로드 코드"를 같게 본다.
/// - 한 번에 처리하므로 바꾼 결과가 다른 항목에 다시 걸리지 않는다.
public struct DictionaryReplacer: @unchecked Sendable {
    /// 치환 한 건. `range`는 원문 기준 UTF-16 범위다.
    public struct Replacement: Equatable, Sendable {
        public let matched: String
        public let term: String
        public let range: NSRange
    }

    private let regex: NSRegularExpression?
    /// 정규식의 n번째 묶음이 맞았을 때 쓸 표기.
    private let terms: [String]

    public init(_ dictionary: UserDictionary) {
        var rules: [(body: String, endsWithASCIIWord: Bool, term: String, length: Int)] = []
        for entry in dictionary.normalizedEntries {
            for alias in entry.aliases {
                let characters = alias.filter { !$0.isWhitespace }
                guard let last = characters.last else { continue }
                let body = characters
                    .map { NSRegularExpression.escapedPattern(for: String($0)) }
                    .joined(separator: "\\s*")
                rules.append((body, last.isASCII && (last.isLetter || last.isNumber), entry.term, characters.count))
            }
        }
        // 긴 것부터 맞춰 보도록 정렬한다. ("클로드 코드"가 "클로드"보다 먼저)
        rules.sort { $0.length > $1.length }
        terms = rules.map(\.term)

        // 뒤에 올 수 있는 것이 같은 규칙이 이어지면 그 조건을 한 번만 적는다. 맞춰 보는 순서는 그대로다.
        var groups: [String] = []
        var index = 0
        while index < rules.count {
            let endsWithASCIIWord = rules[index].endsWithASCIIWord
            var bodies: [String] = []
            while index < rules.count, rules[index].endsWithASCIIWord == endsWithASCIIWord {
                bodies.append("(\(rules[index].body))")
                index += 1
            }
            // 영문·숫자로 끝나면 영문 단어가 끝나야 하고, 그 밖에는 조사만 붙을 수 있다.
            groups.append("(?:\(bodies.joined(separator: "|")))" + (endsWithASCIIWord ? "(?![A-Za-z0-9])" : Self.hangulTail))
        }
        // 앞: 글자나 숫자 바로 뒤에서는 시작하지 않는다(단어 중간 방지).
        regex = groups.isEmpty ? nil : try? NSRegularExpression(
            pattern: "(?<![\\p{L}\\p{N}])(?:\(groups.joined(separator: "|")))",
            options: [.caseInsensitive]
        )
    }

    public func apply(to text: String) -> String {
        let found = replacements(in: text)
        guard !found.isEmpty else { return text }
        let source = text as NSString
        var output = ""
        var cursor = 0
        for replacement in found {
            output += source.substring(with: NSRange(location: cursor, length: replacement.range.location - cursor))
            output += replacement.term
            cursor = replacement.range.location + replacement.range.length
        }
        output += source.substring(from: cursor)
        return output
    }

    /// 글에서 바뀔 부분을 앞에서부터 찾는다.
    public func replacements(in text: String) -> [Replacement] {
        guard let regex else { return [] }
        let source = text as NSString
        var found: [Replacement] = []
        regex.enumerateMatches(in: text, range: NSRange(location: 0, length: source.length)) { match, _, _ in
            guard let match else { return }
            for index in terms.indices where match.range(at: index + 1).location != NSNotFound {
                found.append(Replacement(
                    matched: source.substring(with: match.range),
                    term: terms[index],
                    range: match.range
                ))
                break
            }
        }
        return found
    }

    /// 표기 뒤에 붙을 수 있는 조사와 서술격 어미.
    private static let particles: [String] = [
        "은", "는", "이", "가", "을", "를", "의", "에", "에서", "에게", "에게서", "한테", "한테서", "께", "께서",
        "로", "으로", "로서", "으로서", "로써", "으로써", "와", "과", "랑", "이랑", "하고", "도", "만", "뿐",
        "까지", "부터", "마다", "처럼", "같이", "같은", "보다", "조차", "마저", "밖에", "대로", "만큼", "쯤", "씩", "째", "들",
        "이나", "나", "이든", "든", "이며", "며", "이고", "고", "이라", "라", "이라고", "라고", "이라서", "라서",
        "이라는", "라는", "이란", "란", "이라도", "라도", "이야", "야", "이에요", "예요", "입니다", "입니까",
        "인데", "인지", "인가", "이면", "면", "이지만", "지만", "이죠", "죠", "이지", "요",
        "인", "일", "임", "였", "이었", "이다", "다", "이네", "네", "이네요", "네요", "이잖아", "잖아", "에다", "에다가",
    ]

    /// 한글로 끝나는 말 뒤에 올 수 있는 것: 조사가 세 개까지 이어진 뒤 단어가 끝나거나, "하다·되다" 꼴이 붙는 경우.
    private static let hangulTail: String = {
        let alternation = particles
            .sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        return "(?=(?:\(alternation)){0,3}(?![\\p{L}\\p{N}])|[하해했할한함합되돼됐된될됩])"
    }()
}
