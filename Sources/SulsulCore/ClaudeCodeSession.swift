import Foundation

/// 이 Mac에 설치된 Claude Code를 `claude -p`로 불러 다듬는다. Claude Code의 로그인(구독 플랜)을 그대로 쓴다.
public enum ClaudeCode {
    /// 주 모델이 늦을 때 함께 달리게 하는 빠른 모델.
    static let fastModel = PolishModel.haiku
    /// 주 모델이 이 시간 안에 답하지 않으면 빠른 모델에도 같은 글을 보낸다.
    public static let hedgeDelay = PolishTiming.hedgeDelay
    /// 다듬기를 기다리는 최대 시간. 넘기면 받아쓴 글을 그대로 쓴다.
    public static let deadline = PolishTiming.deadline
    /// claude 프로세스가 뜨는 데 걸리는 시간(넉넉히 잡은 값). 실제 사용에서는 말하는 동안 지나간다.
    /// 다듬기만 따로 확인할 때 이만큼 기다린 뒤 글을 넘기면 실제와 같은 조건이 된다.
    public static let startupTime: Duration = .milliseconds(1200)

    /// 다듬기 한 번을 준비한다. 부르는 즉시 claude 프로세스를 띄워 두므로, 녹음을 시작할 때 부른다.
    /// - Parameters:
    ///   - configDirectories: 써 볼 로그인의 설정 폴더(CLAUDE_CONFIG_DIR)를 순서대로. 빈 문자열은 기본 프로필(~/.claude)이다.
    ///     앞의 로그인이 사용 한도에 걸렸거나 만료됐으면 다음 로그인으로 넘어간다(`ClaudeAccounts.order`).
    ///   - hedged: 주 모델이 늦을 때 빠른 모델을 함께 쓸지. 가장 빠른 모델을 골랐다면 예비가 따로 없다.
    public static func makePolishSession(
        model: PolishModel,
        configDirectories: [String],
        systemPrompt: String,
        hedged: Bool = true,
        deadline: TimeInterval = ClaudeCode.deadline
    ) -> PolishSession {
        let directories = configDirectories.isEmpty ? [""] : configDirectories
        return FailoverSession(directories: directories) { account, isLast in
            let directory = directories[account]
            let primary = ClaudeCodeSession(model: model, configDirectory: directory, systemPrompt: systemPrompt)
            // 예비 쪽도 미리 띄워 둔다. 쓰이지 않으면 그냥 정리된다.
            let backup = hedged && model != fastModel
                ? ClaudeCodeSession(model: fastModel, configDirectory: directory, systemPrompt: systemPrompt)
                : nil
            return HedgedSession(
                primary: primary, backup: backup, hedgeDelay: hedgeDelay, deadline: deadline,
                // 넘어갈 로그인이 남아 있으면, 한도에 걸렸을 때 빠른 모델로 낮추기보다 다음 로그인의 주 모델을 쓴다.
                triesBackupOnUsageLimit: isLast
            )
        }
    }

    /// 그 로그인이 사용 한도나 만료로 건너뛰는 중이면 언제까지인지. 메뉴에 상태를 보일 때 쓴다.
    public static func skippedUntil(_ configDirectory: String) -> Date? {
        AccountAvailability.shared.skippedUntil(ClaudeAccounts.normalized(configDirectory))
    }

    /// Finder에서 실행한 앱은 셸의 PATH를 물려받지 않으므로 흔한 설치 위치를 직접 확인한다.
    static func locateExecutable() -> String? {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser.path
        var candidates = [
            "\(home)/.local/bin/claude",
            "\(home)/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ]
        for directory in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":") {
            candidates.append("\(directory)/claude")
        }
        return candidates.first { fileManager.isExecutableFile(atPath: $0) }
    }
}

/// claude 프로세스 하나. 만들 때 띄워 두고, 받아쓴 글이 확정되면 표준 입력으로 넘긴다.
/// 프로세스 기동 시간을 말하는 동안 치르게 되어, 키를 뗀 뒤에는 모델 호출 시간만 남는다.
///
/// 기다리는 시간의 상한은 여기서 두지 않는다. 이 세션을 감싸는 `HedgedSession`이 정하고, 넘기면 `cancel()`을 부른다.
final class ClaudeCodeSession: PolishSession, @unchecked Sendable {
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let lock = NSLock()
    private var launchError: PolishError?
    private var isCancelled = false
    private var stderrData = Data()

    init(model: PolishModel, configDirectory: String, systemPrompt: String) {
        guard let path = ClaudeCode.locateExecutable() else {
            launchError = .claudeNotFound
            return
        }

        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = [
            "-p",
            "--model", model.rawValue,
            // 생각을 길게 하지 않게 한다. 받아쓰기는 기다릴 수 있는 시간이 짧다.
            "--effort", "low",
            // CLAUDE.md, 훅, 플러그인, MCP 서버 같은 개인 설정을 읽지 않는다. 로그인은 그대로 쓴다.
            "--safe-mode",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--system-prompt", systemPrompt,
            "--tools", "",
            "--strict-mcp-config",
            "--disable-slash-commands",
            // 받아쓴 내용을 Claude Code 대화 기록에 남기지 않는다.
            "--no-session-persistence",
        ]

        var environment = ProcessInfo.processInfo.environment
        environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        environment.removeValue(forKey: "CLAUDECODE")
        environment.removeValue(forKey: "CLAUDE_CODE_ENTRYPOINT")
        let configDirectory = configDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if configDirectory.isEmpty {
            environment.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        } else {
            environment["CLAUDE_CONFIG_DIR"] = (configDirectory as NSString).expandingTildeInPath
        }
        process.environment = environment
        process.currentDirectoryURL = AppPaths.claudeWorkingDirectory
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            guard let self else { return }
            self.lock.withLock { self.stderrData.append(data) }
        }

        do {
            try process.run()
        } catch {
            launchError = .failed("claude 실행 실패: \(error.localizedDescription)")
        }
    }

    deinit {
        terminate()
    }

    func run(transcript: String) async throws -> PolishResult {
        if let launchError { throw launchError }

        let started = Date()
        let payload: [String: Any] = [
            "type": "user",
            "message": [
                "role": "user",
                "content": [["type": "text", "text": PromptBuilder.userMessage(transcript: transcript)]],
            ],
        ]
        var data = try JSONSerialization.data(withJSONObject: payload)
        data.append(0x0A)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PolishResult, Error>) in
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    let outcome = exchange(data, started: started)
                    terminate()
                    continuation.resume(with: outcome)
                }
            }
        } onCancel: {
            self.cancel()
        }
    }

    /// 프로세스를 끝낸다. 기다리던 `run`은 취소 오류로 끝난다.
    func cancel() {
        lock.withLock { isCancelled = true }
        terminate()
    }

    private func terminate() {
        if process.isRunning {
            process.terminate()
        }
    }

    /// 메시지를 보내고 결과 줄이 나올 때까지 표준 출력을 읽는다. 호출한 스레드를 막는다.
    private func exchange(_ data: Data, started: Date) -> Result<PolishResult, Error> {
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: data)
            try stdinPipe.fileHandleForWriting.close()
        } catch {
            return .failure(describeEarlyExit(fallback: "입력 전달 실패: \(error.localizedDescription)"))
        }

        let handle = stdoutPipe.fileHandleForReading
        var buffer = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)
                if let result = Self.parseResultLine(line, started: started) {
                    return result
                }
            }
        }
        if let result = Self.parseResultLine(buffer, started: started) {
            return result
        }
        return .failure(describeEarlyExit(fallback: "응답 없이 종료됨"))
    }

    private func describeEarlyExit(fallback: String) -> PolishError {
        let (cancelled, stderrText) = lock.withLock {
            (isCancelled, String(decoding: stderrData, as: UTF8.self))
        }
        if cancelled { return .cancelled }
        let detail = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.classify(detail.isEmpty ? fallback : detail)
    }

    /// claude가 알려 준 실패 문구를 보고 어떤 오류인지 가린다.
    static func classify(_ detail: String) -> PolishError {
        let lowered = detail.lowercased()
        if lowered.contains("authenticat") || lowered.contains("login") || lowered.contains("log in") {
            return .authentication(detail)
        }
        // 예: "You've hit your 5-hour limit · resets 8:20pm (Asia/Seoul)"
        // 잠깐의 호출 제한("Rate limit reached")은 다시 하면 되는 것이라 여기에 넣지 않는다.
        if lowered.contains("limit"), lowered.contains("reset") || lowered.contains("usage limit") || lowered.contains("hit your") {
            return .usageLimit(detail)
        }
        return .failed(String(detail.prefix(200)))
    }

    /// stream-json 출력 한 줄을 본다. 결과 줄이 아니면 nil.
    static func parseResultLine(_ line: Data, started: Date) -> Result<PolishResult, Error>? {
        guard !line.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "result" else {
            return nil
        }
        let text = object["result"] as? String ?? ""
        if object["is_error"] as? Bool ?? false {
            return .failure(classify(text.isEmpty ? (object["subtype"] as? String ?? "알 수 없는 오류") : text))
        }
        return .success(PolishResult(
            text: text,
            totalMilliseconds: started.elapsedMilliseconds,
            apiMilliseconds: object["duration_api_ms"] as? Int,
            outputTokens: (object["usage"] as? [String: Any])?["output_tokens"] as? Int
        ))
    }
}
