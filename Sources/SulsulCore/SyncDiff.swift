import Foundation

/// `scripts/sync-dictionary.sh diff` 출력을 설정 창에 보이기 좋게 나눈다.
/// 출력은 "== 사전", "== 다듬기 지시" 두 덩어리이고, 다르면 `diff -u --label 서버 --label "이 Mac"` 결과가 이어진다
/// (− 는 서버에만, + 는 이 Mac 에만 있는 줄). 같거나 한쪽이 없으면 "같습니다", "서버에 아직 없습니다" 같은 한 줄이다.
public struct SyncDiff: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// 양쪽에 다 있는 줄(앞뒤 맥락)
        case same
        /// 서버에만 있는 줄
        case server
        /// 이 Mac 에만 있는 줄
        case local
        /// 사이에 같은 줄이 더 있어 줄였다
        case gap
    }

    public struct Line: Equatable, Sendable {
        public let kind: Kind
        public let text: String

        public init(_ kind: Kind, _ text: String) {
            self.kind = kind
            self.text = text
        }
    }

    public struct Section: Equatable, Sendable {
        /// "사전", "다듬기 지시"
        public let title: String
        /// "같습니다"처럼 차이 대신 나온 설명
        public var notes: [String]
        public var lines: [Line]

        public init(title: String, notes: [String] = [], lines: [Line] = []) {
            self.title = title
            self.notes = notes
            self.lines = lines
        }

        /// 서버와 이 Mac 이 다른가
        public var differs: Bool {
            lines.contains { $0.kind == .server || $0.kind == .local } || notes.contains { $0 != "같습니다" }
        }

        /// 한 줄 요약. 예: "서버에만 2줄, 이 Mac 에만 1줄"
        public var summary: String {
            let server = lines.filter { $0.kind == .server }.count
            let local = lines.filter { $0.kind == .local }.count
            if server == 0, local == 0 { return notes.first ?? "같습니다" }
            var parts: [String] = []
            if server > 0 { parts.append("서버에만 \(server)줄") }
            if local > 0 { parts.append("이 Mac 에만 \(local)줄") }
            return parts.joined(separator: ", ")
        }
    }

    public var sections: [Section]

    public init(sections: [Section]) {
        self.sections = sections
    }

    public var differs: Bool { sections.contains(where: \.differs) }

    /// 다듬기 지시를 이 Mac 은 기본값으로 쓸 때 스크립트가 서버 것 앞에 붙이는 말
    static let defaultStyleNote = "이 Mac은 기본값을 씁니다. 서버 것:"

    public static func parse(_ output: String) -> SyncDiff {
        var sections: [Section] = []
        // 이번 덩어리에서 "@@" 를 본 뒤인지(그 전의 "--- 서버", "+++ 이 Mac" 은 머리글이라 뺀다)
        var inHunk = false
        // 기본값 안내 뒤에 오는 줄은 모두 서버 것
        var serverText = false

        for line in output.components(separatedBy: "\n") {
            if line.hasPrefix("== ") {
                sections.append(Section(title: String(line.dropFirst(3))))
                inHunk = false
                serverText = false
                continue
            }
            guard !sections.isEmpty else { continue }
            let index = sections.count - 1
            if serverText {
                sections[index].lines.append(Line(.server, line))
                continue
            }
            if line.hasPrefix("@@") {
                if inHunk { sections[index].lines.append(Line(.gap, "…")) }
                inHunk = true
                continue
            }
            if line.hasPrefix("\\ ") { continue }  // "\ No newline at end of file"
            if inHunk, let first = line.first {
                let text = String(line.dropFirst())
                switch first {
                case " ": sections[index].lines.append(Line(.same, text))
                case "-": sections[index].lines.append(Line(.server, text))
                case "+": sections[index].lines.append(Line(.local, text))
                default: sections[index].notes.append(line)
                }
                continue
            }
            if !inHunk, line.hasPrefix("--- ") || line.hasPrefix("+++ ") { continue }
            if line.isEmpty { continue }
            if line == defaultStyleNote {
                sections[index].notes.append("이 Mac 은 기본 다듬기 지시를 씁니다")
                serverText = true
                continue
            }
            sections[index].notes.append(line)
        }
        // 서버 것을 다 찍은 뒤 붙는 빈 줄은 뺀다
        for index in sections.indices {
            while let last = sections[index].lines.last, last.kind == .server, last.text.isEmpty, serverTextSection(sections[index]) {
                sections[index].lines.removeLast()
            }
        }
        return SyncDiff(sections: sections)
    }

    private static func serverTextSection(_ section: Section) -> Bool {
        section.notes.contains("이 Mac 은 기본 다듬기 지시를 씁니다")
    }
}
