import Foundation
@testable import SulsulCore

/// 테스트마다 따로 쓰는 임시 폴더.
func makeTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sulsul-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

/// 정해진 시간 뒤에 정해진 결과를 내는 가짜 다듬기.
final class StubSession: PolishSession, @unchecked Sendable {
    private let delay: TimeInterval
    private let outcome: Result<String, PolishError>
    private let lock = NSLock()
    private var cancelled = false
    private var received: String?

    init(delay: TimeInterval = 0.01, outcome: Result<String, PolishError>) {
        self.delay = delay
        self.outcome = outcome
    }

    var wasCancelled: Bool { lock.withLock { cancelled } }
    var wasStarted: Bool { lock.withLock { received != nil } }
    /// 넘겨받은 글.
    var transcript: String? { lock.withLock { received } }

    func run(transcript: String) async throws -> PolishResult {
        lock.withLock { received = transcript }
        let steps = max(1, Int(delay / 0.01))
        for _ in 0..<steps {
            try? await Task.sleep(for: .milliseconds(10))
            if wasCancelled { throw PolishError.cancelled }
        }
        return PolishResult(text: try outcome.get(), totalMilliseconds: Int(delay * 1000), apiMilliseconds: nil)
    }

    func cancel() {
        lock.withLock { cancelled = true }
    }
}

extension PolishSanitizer.Verdict {
    var isRejected: Bool {
        if case .rejected = self { return true }
        return false
    }
}
