import Foundation

/// 넣은 글 한 건.
public struct HistoryEntry: Codable, Equatable, Sendable {
    public let date: Date
    public let text: String

    public init(date: Date = Date(), text: String) {
        self.date = date
        self.text = text
    }
}

/// 최근에 넣은 글을 파일로 보관한다. 앱을 다시 켜도 "최근 결과"가 남게 하려는 것이다.
/// 파일은 이 Mac의 사용자만 읽을 수 있게 저장하고, 정해진 개수만 남긴다.
public struct HistoryStore: Sendable {
    public let fileURL: URL
    public let limit: Int

    public init(fileURL: URL = AppPaths.historyFile, limit: Int = 10) {
        self.fileURL = fileURL
        self.limit = limit
    }

    /// 최근 것이 앞에 온다. 파일이 없거나 읽을 수 없으면 빈 목록.
    public func load() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let entries = try? decoder.decode([HistoryEntry].self, from: data) else { return [] }
        return Array(entries.prefix(limit))
    }

    /// 새 글을 맨 앞에 넣어 저장하고, 개수를 맞춘 목록을 돌려준다.
    public func add(_ text: String, to entries: [HistoryEntry]) -> [HistoryEntry] {
        let updated = Array(([HistoryEntry(text: text)] + entries).prefix(limit))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        do {
            try encoder.encode(updated).write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            Log.error("최근 결과 저장 실패: \(error.localizedDescription)")
        }
        return updated
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
