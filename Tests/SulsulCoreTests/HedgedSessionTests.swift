import Foundation
import Testing
@testable import SulsulCore

@Suite("느린 응답 대비")
struct HedgedSessionTests {
    private func session(
        primary: StubSession, backup: StubSession?, hedgeDelay: TimeInterval = 0.1, deadline: TimeInterval = 1
    ) -> HedgedSession {
        HedgedSession(primary: primary, backup: backup, hedgeDelay: hedgeDelay, deadline: deadline)
    }

    @Test("주 모델이 제때 답하면 그 결과를 쓰고 예비는 쓰지 않는다")
    func usesPrimaryWhenFast() async throws {
        let primary = StubSession(delay: 0.03, outcome: .success("정확한 결과"))
        let backup = StubSession(delay: 0.03, outcome: .success("빠른 결과"))
        let result = try await session(primary: primary, backup: backup).run(transcript: "원문")
        #expect(result.text == "정확한 결과")
        #expect(!result.usedBackup)
        #expect(!backup.wasStarted)
    }

    @Test("주 모델이 늦으면 예비 결과를 쓰고 주 모델은 멈춘다")
    func usesBackupWhenPrimaryIsSlow() async throws {
        let primary = StubSession(delay: 0.8, outcome: .success("정확한 결과"))
        let backup = StubSession(delay: 0.05, outcome: .success("빠른 결과"))
        let started = Date()
        let result = try await session(primary: primary, backup: backup).run(transcript: "원문")
        #expect(result.text == "빠른 결과")
        #expect(result.usedBackup)
        #expect(Date().timeIntervalSince(started) < 0.5)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(primary.wasCancelled)
    }

    @Test("예비를 시작한 뒤에도 주 모델이 먼저 답하면 주 모델 결과를 쓴다")
    func prefersWhicheverFinishesFirst() async throws {
        let primary = StubSession(delay: 0.2, outcome: .success("정확한 결과"))
        let backup = StubSession(delay: 0.6, outcome: .success("빠른 결과"))
        let result = try await session(primary: primary, backup: backup).run(transcript: "원문")
        #expect(result.text == "정확한 결과")
        #expect(!result.usedBackup)
    }

    @Test("주 모델이 실패하면 기다리지 않고 예비로 넘어간다")
    func fallsBackOnPrimaryFailure() async throws {
        let primary = StubSession(delay: 0.02, outcome: .failure(.failed("서버 오류")))
        let backup = StubSession(delay: 0.03, outcome: .success("빠른 결과"))
        let started = Date()
        let result = try await session(primary: primary, backup: backup, hedgeDelay: 0.5).run(transcript: "원문")
        #expect(result.text == "빠른 결과")
        #expect(Date().timeIntervalSince(started) < 0.4)
    }

    @Test("로그인 만료는 예비를 시도하지 않고 바로 알린다")
    func reportsAuthenticationImmediately() async {
        let primary = StubSession(delay: 0.02, outcome: .failure(.authentication("만료")))
        let backup = StubSession(delay: 0.02, outcome: .success("빠른 결과"))
        await #expect(throws: PolishError.authentication("만료")) {
            try await session(primary: primary, backup: backup, hedgeDelay: 0.5).run(transcript: "원문")
        }
        #expect(!backup.wasStarted)
    }

    @Test("주 모델만 사용 한도에 걸렸으면 예비 결과를 쓰고, 둘 다 걸렸으면 한도라고 알린다")
    func handlesUsageLimit() async throws {
        let limited = { StubSession(delay: 0.02, outcome: .failure(.usageLimit("weekly limit"))) }
        let result = try await session(primary: limited(), backup: StubSession(delay: 0.03, outcome: .success("빠른 결과")), hedgeDelay: 0.5)
            .run(transcript: "원문")
        #expect(result.text == "빠른 결과")
        #expect(result.usedBackup)
        await #expect(throws: PolishError.usageLimit("weekly limit")) {
            try await session(primary: limited(), backup: limited(), hedgeDelay: 0.5).run(transcript: "원문")
        }
    }

    @Test("둘 다 실패하면 주 모델의 오류를 알린다")
    func reportsFailureWhenBothFail() async {
        let primary = StubSession(delay: 0.02, outcome: .failure(.failed("주 오류")))
        let backup = StubSession(delay: 0.02, outcome: .failure(.failed("예비 오류")))
        await #expect(throws: PolishError.failed("주 오류")) {
            try await session(primary: primary, backup: backup).run(transcript: "원문")
        }
    }

    @Test("둘 다 제한 시간을 넘기면 시간 초과로 끝내고 둘 다 멈춘다")
    func timesOut() async {
        let primary = StubSession(delay: 5, outcome: .success("정확한 결과"))
        let backup = StubSession(delay: 5, outcome: .success("빠른 결과"))
        let started = Date()
        await #expect(throws: PolishError.timeout) {
            try await session(primary: primary, backup: backup, hedgeDelay: 0.05, deadline: 0.3).run(transcript: "원문")
        }
        #expect(Date().timeIntervalSince(started) < 1)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(primary.wasCancelled && backup.wasCancelled)
    }

    @Test("취소하면 둘 다 멈추고 취소로 끝난다")
    func cancels() async {
        let primary = StubSession(delay: 5, outcome: .success("정확한 결과"))
        let backup = StubSession(delay: 5, outcome: .success("빠른 결과"))
        let hedged = session(primary: primary, backup: backup, hedgeDelay: 0.05, deadline: 3)
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            hedged.cancel()
        }
        await #expect(throws: PolishError.cancelled) {
            try await hedged.run(transcript: "원문")
        }
    }

    @Test("예비가 없으면 주 모델만 기다리다 제한 시간에 끝낸다")
    func timesOutWithoutBackup() async {
        let primary = StubSession(delay: 5, outcome: .success("정확한 결과"))
        await #expect(throws: PolishError.timeout) {
            try await session(primary: primary, backup: nil, hedgeDelay: 0.05, deadline: 0.3).run(transcript: "원문")
        }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(primary.wasCancelled)
    }

    @Test("예비가 없으면 주 모델의 실패를 바로 알린다")
    func reportsFailureWithoutBackup() async {
        let primary = StubSession(delay: 0.02, outcome: .failure(.failed("서버 오류")))
        let started = Date()
        await #expect(throws: PolishError.failed("서버 오류")) {
            try await session(primary: primary, backup: nil, deadline: 3).run(transcript: "원문")
        }
        #expect(Date().timeIntervalSince(started) < 1)
    }
}
