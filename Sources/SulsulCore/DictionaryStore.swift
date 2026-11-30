import Foundation

/// 사전 파일의 형식(CSV).
///
///     표기,잘못 받아 적히는 말
///     GitHub,깃허브|기터부
///     FHIR,
///
/// 한 줄이 한 항목이다. 첫 칸은 표기, 둘째 칸은 잘못 받아 적히는 말이고 여러 개면 `|`로 나눈다.
/// 손으로 고친 파일은 너그럽게 읽는다.
///
/// - 둘째 칸은 생략해도 된다(`FHIR`).
/// - `|` 대신 칸을 더 늘려 적어도 된다(`GitHub,깃허브,기터부`).
/// - 같은 표기를 여러 줄에 나눠 적으면 한 항목으로 합친다.
/// - 쉼표가 들어가는 표기는 큰따옴표로 감싼다. 스프레드시트가 저장한 파일이 그렇게 되어 있다.
public enum DictionaryCSV {
    static let header = ["표기", "잘못 받아 적히는 말"]
    /// 잘못 받아 적히는 말 여러 개를 나누는 글자. 파일에는 `|`로 쓰고, 읽을 때는 쉼표류도 받는다.
    public static let aliasSeparators: Set<Character> = ["|", ",", "，", "、"]

    public static func parse(_ text: String) -> UserDictionary {
        var entries: [DictionaryEntry] = []
        var isFirstRow = true
        for row in rows(text) {
            let cells = row.map { $0.trimmingCharacters(in: .whitespaces) }
            guard let term = cells.first, cells.contains(where: { !$0.isEmpty }) else { continue }
            let isHeader = isFirstRow && (term == header[0] || term.lowercased() == "term")
            isFirstRow = false
            guard !isHeader, !term.isEmpty else { continue }
            entries.append(DictionaryEntry(term: term, aliases: cells.dropFirst().flatMap(splitAliases)))
        }
        return UserDictionary(entries: entries)
    }

    public static func serialize(_ dictionary: UserDictionary) -> String {
        var lines = [header.joined(separator: ",")]
        for entry in dictionary.normalizedEntries {
            lines.append(escape(entry.term) + "," + escape(entry.aliases.joined(separator: "|")))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 한 칸에 적힌 "잘못 받아 적히는 말"을 낱개로 나눈다.
    public static func splitAliases(_ text: String) -> [String] {
        text.split(whereSeparator: aliasSeparators.contains)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// CSV를 줄과 칸으로 나눈다. 큰따옴표로 감싼 칸 안의 쉼표·줄바꿈·겹따옴표("")를 처리한다.
    static func rows(_ text: String) -> [[String]] {
        var scalars = text.unicodeScalars
        // 엑셀의 "CSV UTF-8"은 파일 맨 앞에 표식(BOM)을 붙인다.
        if scalars.first == "\u{FEFF}" {
            scalars.removeFirst()
        }
        let characters = Array(String(scalars))

        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var quoted = false
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if quoted {
                if character != "\"" {
                    cell.append(character)
                } else if index + 1 < characters.count, characters[index + 1] == "\"" {
                    cell.append("\"")
                    index += 1
                } else {
                    quoted = false
                }
            } else if character == "\"", cell.allSatisfy(\.isWhitespace) {
                // 따옴표는 칸의 맨 앞에 올 때만 감싸는 표시로 본다.
                cell = ""
                quoted = true
            } else if character == "," {
                row.append(cell)
                cell = ""
            } else if character.isNewline {
                row.append(cell)
                rows.append(row)
                row = []
                cell = ""
            } else {
                cell.append(character)
            }
            index += 1
        }
        if !cell.isEmpty || !row.isEmpty {
            row.append(cell)
            rows.append(row)
        }
        return rows
    }

    private static func escape(_ cell: String) -> String {
        let needsQuotes = cell.contains { $0 == "," || $0 == "\"" || $0.isNewline }
            || cell != cell.trimmingCharacters(in: .whitespaces)
        return needsQuotes ? "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : cell
    }
}

/// 사전 파일 읽기·쓰기. 받아쓸 때마다 다시 읽으므로, 파일을 고치면 다음 받아쓰기부터 바로 반영된다.
public struct DictionaryStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = AppPaths.dictionaryFile) {
        self.fileURL = fileURL
    }

    public enum LoadError: Error, LocalizedError {
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable(let detail): return "사전 파일을 읽지 못했습니다: \(detail)"
            }
        }
    }

    /// 파일이 없으면 예시 사전을 만들어 돌려준다. 예전 형식(JSON)의 사전이 있으면 그것을 옮겨 온다.
    public func load() throws -> UserDictionary {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: fileURL.path) {
            if fileManager.fileExists(atPath: legacyFileURL.path) {
                return try migrateLegacyFile()
            }
            try? save(.starter)
            return .starter
        }
        return DictionaryCSV.parse(try readText())
    }

    /// 읽기에 실패하면 빈 사전으로 대신한다. 받아쓰기 도중처럼 오류로 멈추면 안 되는 곳에서 쓴다.
    public func loadOrEmpty() -> UserDictionary {
        do {
            return try load()
        } catch {
            Log.error("사전 읽기 실패: \(error.localizedDescription)")
            return UserDictionary()
        }
    }

    /// 저장한다. 읽을 수 없던 파일을 덮어쓰게 되면 그 전에 사본을 남긴다.
    public func save(_ dictionary: UserDictionary) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: fileURL.path), (try? readText()) == nil {
            let backup = sibling("dictionary.broken.csv")
            try? fileManager.removeItem(at: backup)
            try? fileManager.copyItem(at: fileURL, to: backup)
        }
        try Data(DictionaryCSV.serialize(dictionary).utf8).write(to: fileURL, options: .atomic)
    }

    private func readText() throws -> String {
        let data = try Data(contentsOf: fileURL)
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        // 엑셀에서 그냥 "CSV"로 저장하면 한국어 윈도우 인코딩(CP949)이 된다.
        let korean = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosKorean.rawValue)
        ))
        if let text = String(data: data, encoding: korean) {
            return text
        }
        throw LoadError.unreadable("글자 인코딩을 알 수 없습니다. UTF-8로 저장해 주세요")
    }

    // MARK: - 예전 형식에서 옮기기

    /// 0.1.0까지 쓰던 사전 파일(dictionary.json).
    private var legacyFileURL: URL {
        fileURL.deletingPathExtension().appendingPathExtension("json")
    }

    private struct LegacyFile: Decodable {
        struct Entry: Decodable {
            let term: String
            let aliases: [String]?
        }

        let entries: [Entry]
    }

    private func migrateLegacyFile() throws -> UserDictionary {
        let dictionary: UserDictionary
        do {
            let file = try JSONDecoder().decode(LegacyFile.self, from: Data(contentsOf: legacyFileURL))
            dictionary = UserDictionary(entries: file.entries.map {
                DictionaryEntry(term: $0.term, aliases: $0.aliases ?? [])
            })
        } catch {
            throw LoadError.unreadable("예전 사전 파일(\(legacyFileURL.lastPathComponent))의 형식이 잘못되었습니다")
        }
        try save(dictionary)
        // 어느 파일이 쓰이는지 헷갈리지 않게, 옮긴 뒤에는 예전 파일의 이름을 바꿔 둔다.
        let backup = sibling("dictionary.before-csv.json")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: legacyFileURL, to: backup)
        Log.info("사전을 CSV 파일로 옮김: \(dictionary.entries.count)개 항목")
        return dictionary
    }

    private func sibling(_ name: String) -> URL {
        fileURL.deletingLastPathComponent().appendingPathComponent(name)
    }
}
