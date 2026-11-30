import Foundation
import Testing
@testable import SulsulCore

@Suite("예전 이름의 자료 옮기기")
struct LegacyDataMigrationTests {
    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ url: URL) -> String? {
        try? String(contentsOf: url, encoding: .utf8)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @Test("옛 이름의 자료 폴더와 로그를 새 자리로 옮긴다")
    func movesLegacyDirectories() throws {
        let library = try makeTemporaryDirectory()
        try write("사전", to: library.appendingPathComponent("Application Support/Malgeul/dictionary.csv"))
        try write("[]", to: library.appendingPathComponent("Application Support/Malgeul/history.json"))
        try write("기록", to: library.appendingPathComponent("Logs/Malgeul/malgeul.log"))

        AppPaths.migrateLegacyData(library: library)

        #expect(read(library.appendingPathComponent("Application Support/Sulsul/dictionary.csv")) == "사전")
        #expect(read(library.appendingPathComponent("Application Support/Sulsul/history.json")) == "[]")
        #expect(read(library.appendingPathComponent("Logs/Sulsul/sulsul.log")) == "기록")
        #expect(!exists(library.appendingPathComponent("Application Support/Malgeul")))
        #expect(!exists(library.appendingPathComponent("Logs/Malgeul")))
    }

    @Test("새 폴더가 이미 있으면 없는 것만 옮기고, 있는 것은 덮어쓰지 않는다")
    func mergesWithoutOverwriting() throws {
        let library = try makeTemporaryDirectory()
        let old = library.appendingPathComponent("Application Support/Malgeul")
        let new = library.appendingPathComponent("Application Support/Sulsul")
        try write("옛 사전", to: old.appendingPathComponent("dictionary.csv"))
        try write("옛 기록", to: old.appendingPathComponent("history.json"))
        try FileManager.default.createDirectory(at: old.appendingPathComponent("claude-cwd"), withIntermediateDirectories: true)
        try write("새 사전", to: new.appendingPathComponent("dictionary.csv"))
        try FileManager.default.createDirectory(at: new.appendingPathComponent("claude-cwd"), withIntermediateDirectories: true)

        AppPaths.migrateLegacyData(library: library)

        #expect(read(new.appendingPathComponent("dictionary.csv")) == "새 사전")
        #expect(read(new.appendingPathComponent("history.json")) == "옛 기록")
        // 덮어쓰지 않은 옛 파일은 지우지 않고 남긴다.
        #expect(read(old.appendingPathComponent("dictionary.csv")) == "옛 사전")
        #expect(!exists(old.appendingPathComponent("claude-cwd")))
    }

    @Test("옮길 것이 없으면 아무것도 만들지 않는다")
    func doesNothingWithoutLegacyData() throws {
        let library = try makeTemporaryDirectory()
        AppPaths.migrateLegacyData(library: library)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? ["?"]).isEmpty)
    }
}
