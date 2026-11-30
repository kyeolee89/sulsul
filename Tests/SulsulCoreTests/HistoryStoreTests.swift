import Foundation
import Testing
@testable import SulsulCore

@Suite("최근 결과 보관")
struct HistoryStoreTests {
    private func makeStore(limit: Int = 3) throws -> HistoryStore {
        HistoryStore(fileURL: try makeTemporaryDirectory().appendingPathComponent("history.json"), limit: limit)
    }

    @Test("파일이 없으면 빈 목록이다")
    func emptyWhenMissing() throws {
        #expect(try makeStore().load().isEmpty)
    }

    @Test("저장한 글을 다시 켠 뒤에도 최근 것부터 읽는다")
    func roundTrips() throws {
        let store = try makeStore()
        let entries = store.add("두 번째\n여러 줄", to: store.add("첫 번째", to: []))
        #expect(entries.map(\.text) == ["두 번째\n여러 줄", "첫 번째"])

        let loaded = HistoryStore(fileURL: store.fileURL, limit: 3).load()
        #expect(loaded.map(\.text) == entries.map(\.text))
    }

    @Test("정해진 개수만 남긴다")
    func keepsOnlyLimit() throws {
        let store = try makeStore(limit: 3)
        var entries: [HistoryEntry] = []
        for index in 1...5 {
            entries = store.add("글 \(index)", to: entries)
        }
        #expect(entries.map(\.text) == ["글 5", "글 4", "글 3"])
        #expect(store.load().map(\.text) == ["글 5", "글 4", "글 3"])
    }

    @Test("이 Mac의 사용자만 읽을 수 있게 저장한다")
    func savesWithOwnerOnlyPermission() throws {
        let store = try makeStore()
        _ = store.add("비공개", to: [])
        let permissions = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }

    @Test("예전 판이 남긴 항목(쓰지 않는 값이 더 들어 있음)도 읽는다")
    func readsEntriesWrittenByOlderVersion() throws {
        let store = try makeStore()
        try Data(#"[{"id":"7C0B4E0E-0000-4000-8000-000000000000","date":"2026-11-30T08:00:00Z","text":"예전 글","polished":true}]"#.utf8)
            .write(to: store.fileURL)
        #expect(store.load().map(\.text) == ["예전 글"])
    }

    @Test("파일이 깨져 있으면 빈 목록으로 시작한다")
    func toleratesBrokenFile() throws {
        let store = try makeStore()
        try Data("{ 깨진 내용".utf8).write(to: store.fileURL)
        #expect(store.load().isEmpty)
    }

    @Test("지우면 파일도 없어진다")
    func clears() throws {
        let store = try makeStore()
        _ = store.add("지울 글", to: [])
        store.clear()
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
        #expect(store.load().isEmpty)
    }
}
