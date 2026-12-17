import Foundation

/// 다듬기를 기다리는 시간을 관리한다.
/// 정확한 모델을 먼저 쓰되, 답이 늦으면 빠른 모델에도 같은 글을 보내 먼저 오는 쪽을 쓴다.
///
/// 모델 응답은 보통 1~2초지만 가끔 5~10초씩 걸린다. 받아쓰기는 그 시간을 기다리기 어려우므로,
/// 정해진 시간(`hedgeDelay`) 안에 답이 없으면 예비 모델을 함께 달리게 하고,
/// 전체 제한 시간(`deadline`)을 넘기면 포기해 받아쓴 글을 그대로 쓰게 한다.
/// 예비(`backup`)가 없으면 제한 시간만 적용한다.
final class HedgedSession: PolishSession, @unchecked Sendable {
    private let primary: PolishSession
    private let backup: PolishSession?
    private let hedgeDelay: TimeInterval
    private let deadline: TimeInterval
    /// 주 모델이 사용 한도에 걸렸을 때 예비 모델을 써 볼지. 한도는 모델별로 따로 걸리기도 해서 빠른 모델로는 될 수 있다.
    private let triesBackupOnUsageLimit: Bool

    private let lock = NSLock()
    private var finished = false
    private var backupStarted = false
    private var primaryError: Error?
    private var backupError: Error?
    private var continuation: CheckedContinuation<PolishResult, Error>?
    private var timers: [Task<Void, Never>] = []

    init(
        primary: PolishSession, backup: PolishSession?, hedgeDelay: TimeInterval, deadline: TimeInterval,
        triesBackupOnUsageLimit: Bool = true
    ) {
        self.primary = primary
        self.backup = backup
        self.hedgeDelay = hedgeDelay
        self.deadline = deadline
        self.triesBackupOnUsageLimit = triesBackupOnUsageLimit
    }

    func run(transcript: String) async throws -> PolishResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PolishResult, Error>) in
            lock.withLock { self.continuation = continuation }

            let timers = [
                Task {
                    try? await Task.sleep(for: .seconds(self.hedgeDelay))
                    self.startBackup(transcript: transcript)
                },
                Task {
                    try? await Task.sleep(for: .seconds(self.deadline))
                    self.fail(PolishError.timeout)
                },
            ]
            lock.withLock { self.timers = timers }

            Task {
                do {
                    let result = try await self.primary.run(transcript: transcript)
                    self.succeed(result, usedBackup: false)
                } catch {
                    self.primaryFailed(error, transcript: transcript)
                }
            }
        }
    }

    func cancel() {
        fail(PolishError.cancelled)
    }

    private func startBackup(transcript: String) {
        let shouldStart = lock.withLock { () -> Bool in
            guard backup != nil, !finished, !backupStarted else { return false }
            backupStarted = true
            return true
        }
        guard shouldStart, let backup else { return }
        Task {
            do {
                let result = try await backup.run(transcript: transcript)
                self.succeed(result, usedBackup: true)
            } catch {
                self.backupFailed(error)
            }
        }
    }

    private func primaryFailed(_ error: Error, transcript: String) {
        // 로그인 만료나 실행 파일 없음은 예비 쪽도 똑같이 실패하므로 바로 알린다.
        if let polishError = error as? PolishError {
            switch polishError {
            case .authentication, .invalidAPIKey, .claudeNotFound, .cancelled:
                fail(error)
                return
            case .usageLimit where !triesBackupOnUsageLimit:
                fail(error)
                return
            case .usageLimit, .timeout, .failed:
                break
            }
        }
        let canStillHedge = lock.withLock { () -> Bool in
            primaryError = error
            return backup != nil && backupError == nil
        }
        if canStillHedge {
            // 기다릴 이유가 없으니 예비 쪽을 바로 시작한다.
            startBackup(transcript: transcript)
        } else {
            fail(error)
        }
    }

    private func backupFailed(_ error: Error) {
        let primaryAlreadyFailed = lock.withLock { () -> Error? in
            backupError = error
            return primaryError
        }
        if let primaryAlreadyFailed {
            fail(primaryAlreadyFailed)
        }
        // 주 모델이 아직 달리는 중이면 그 결과나 제한 시간을 기다린다.
    }

    private func succeed(_ result: PolishResult, usedBackup: Bool) {
        guard let continuation = claim() else { return }
        let unused = usedBackup ? primary : backup
        unused?.cancel()
        continuation.resume(returning: PolishResult(
            text: result.text,
            totalMilliseconds: result.totalMilliseconds,
            apiMilliseconds: result.apiMilliseconds,
            outputTokens: result.outputTokens,
            usedBackup: usedBackup
        ))
    }

    private func fail(_ error: Error) {
        guard let continuation = claim() else { return }
        primary.cancel()
        backup?.cancel()
        continuation.resume(throwing: error)
    }

    /// 결과를 한 번만 돌려주도록, 처음 부른 쪽에만 continuation을 넘긴다. 남은 타이머도 여기서 멈춘다.
    private func claim() -> CheckedContinuation<PolishResult, Error>? {
        let (continuation, timers) = lock.withLock { () -> (CheckedContinuation<PolishResult, Error>?, [Task<Void, Never>]) in
            guard !finished, let continuation else { return (nil, []) }
            finished = true
            self.continuation = nil
            defer { self.timers = [] }
            return (continuation, self.timers)
        }
        for timer in timers {
            timer.cancel()
        }
        return continuation
    }
}
