import Foundation
import SulsulCore
import os

/// 마이크와 화면 없이 받아쓰기·다듬기 경로를 확인하는 명령줄 모드. 앱과 같은 코드를 지난다.
///
///     Sulsul --selftest transcribe <오디오 파일> [--realtime]
///     Sulsul --selftest polish "<받아쓴 글>" [--no-hedge] [--app <앱 이름>]
///     Sulsul --selftest refine "<글>"                 최근 결과의 "프롬프트로 다듬어 복사"와 같은 다듬기(복사하지 않음)
///     Sulsul --selftest pipeline <오디오 파일>        받아쓰기부터 다듬기까지
///     Sulsul --selftest replace <글 파일>             사전 치환으로 바뀌는 곳만 집계
///     Sulsul --selftest mic [--rounds 5] [--hold 0.1]  마이크를 켰다 꺼 보고 걸리는 시간만 잼(소리는 버림)
///     Sulsul --selftest login-item status|on|off     "로그인할 때 술술 실행"을 보거나 바꿈
///     Sulsul --selftest models                        API 키로 쓸 수 있는 모델 목록(설정의 "모델 목록 새로 받기"와 같다. 저장하지 않음)
///     Sulsul --selftest logins                        이 Mac에서 찾은 Claude 로그인과, 다듬을 때 써 볼 순서
///     Sulsul --selftest sync status|run|diff|setup    설정의 동기화 탭과 같은 길로 동기화한다. run 은 "알아서 맞추기",
///                                                     diff 는 "서버와 비교"(덩어리마다 요약). setup 은 주소를 표준 입력으로 받는다. 주소는 출력하지 않는다
///
/// 모델, Claude 설정 폴더, 스타일 지시, 인식 언어, 사전은 앱에 저장된 것을 쓴다. 바꿔서 확인하려면
/// `--model opus|sonnet|haiku`(API 키로 다듬을 때는 `claude-opus-5-6` 같은 ID도), `--config-dir <경로(여러 개면 ;로 나눔)>`, `--style <지시>`, `--locale <언어>`, `--dictionary <CSV 파일>`을 준다.
/// `--provider subscription|api`로 다듬는 방법을 바꿔 확인한다. API 키는 앱에 저장된 것을 쓰고, 다른 키를 쓰려면
/// 환경 변수 `SULSUL_API_KEY`로 준다(명령줄 인자로는 받지 않는다). 키는 결과에 넣지 않는다.
/// `--out <파일>`을 주면 결과 JSON을 그 파일에도 쓴다.
enum SelfTest {
    /// 값을 받지 않는 옵션. 나머지 옵션은 바로 뒤의 인자를 값으로 가져간다.
    private static let flagNames: Set<String> = ["no-hedge", "realtime"]

    static func run(_ arguments: [String]) async -> Int32 {
        var positional: [String] = []
        var options: [String: String] = [:]
        var flags = Set<String>()
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if !argument.hasPrefix("--") {
                positional.append(argument)
            } else {
                let name = String(argument.dropFirst(2))
                if flagNames.contains(name) {
                    flags.insert(name)
                } else if index + 1 < arguments.count {
                    options[name] = arguments[index + 1]
                    index += 1
                }
            }
            index += 1
        }

        guard let mode = positional.first, ["mic", "logins", "models"].contains(mode) || positional.count >= 2 else {
            emit(["error": "사용법: --selftest <transcribe|polish|refine|pipeline|replace> <입력> [옵션], --selftest mic"], options: options)
            return 2
        }
        let input = positional.count >= 2 ? positional[1] : ""
        var report: [String: Any] = ["mode": mode]

        do {
            switch mode {
            case "transcribe":
                report.merge(try await transcribe(input, options: options, flags: flags)) { $1 }
            case "polish":
                report.merge(await polish(input, options: options, flags: flags)) { $1 }
            case "refine":
                report.merge(await polish(input, mode: .prompt, options: options, flags: flags)) { $1 }
            case "replace":
                report.merge(replace(input, options: options)) { $1 }
            case "mic":
                report.merge(try await microphone(options: options)) { $1 }
            case "login-item":
                report.merge(loginItem(input)) { $1 }
            case "models":
                report.merge(try await models()) { $1 }
            case "logins":
                report.merge(await logins()) { $1 }
            case "sync":
                report.merge(await sync(input)) { $1 }
            case "pipeline":
                let transcription = try await transcribe(input, options: options, flags: flags)
                report.merge(transcription) { $1 }
                let text = (transcription["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                report.merge(await polish(text, options: options, flags: flags)) { $1 }
            default:
                report["error"] = "알 수 없는 모드: \(mode)"
            }
        } catch {
            report["error"] = String(describing: error)
        }

        emit(report, options: options)
        return report["error"] == nil ? 0 : 1
    }

    private static func transcribe(_ path: String, options: [String: String], flags: Set<String>) async throws -> [String: Any] {
        let savedLocale = await MainActor.run { AppSettings.shared.localeIdentifier }
        let locale = options["locale"] ?? savedLocale

        let prepareStart = Date()
        try await SpeechEngine.shared.prepare(localeIdentifier: locale)
        let prepareMs = prepareStart.elapsedMilliseconds

        // 앱처럼 화면 표시용 인식기를 함께 돌리고, 글자가 언제부터 보이는지 적어 둔다.
        let start = Date()
        let timeline = OSAllocatedUnfairLock(initialState: [[String: Int]]())
        let session = TranscriptionSession(
            localeIdentifier: locale,
            contextualStrings: dictionary(options).contextualStrings
        ) { text in
            timeline.withLock { $0.append(["ms": start.elapsedMilliseconds, "chars": text.count]) }
        }
        session.start()
        let url = fileURL(path)
        let realtime = flags.contains("realtime")
        let seconds = try await Task.detached {
            try AudioFileFeeder.feed(url, realtime: realtime) { session.append($0) }
        }.value
        let feedMs = start.elapsedMilliseconds
        let finishStart = Date()
        let text = try await session.finish()

        return [
            "text": text,
            "audio_seconds": (seconds * 100).rounded() / 100,
            "prepare_ms": prepareMs,
            "feed_ms": feedMs,
            "finish_ms": finishStart.elapsedMilliseconds,
            // 시작 후 몇 ms에 몇 글자가 화면에 보였는지
            "partial_timeline": timeline.withLock { $0 },
        ]
    }

    private static func polish(_ transcript: String, mode: PolishMode = .speech, options: [String: String], flags: Set<String>) async -> [String: Any] {
        await AppSettings.shared.loadAPIKey()
        let saved = await MainActor.run {
            let settings = AppSettings.shared
            return (model: settings.model, apiModelID: settings.apiModelID, apiModels: settings.apiModels,
                    provider: settings.polishProvider, logins: settings.polishLogins,
                    key: settings.apiKey, style: settings.styleInstructions)
        }
        let usesAPI: Bool
        switch options["provider"] {
        case nil: usesAPI = saved.provider == .apiKey && options["config-dir"] == nil
        case "subscription": usesAPI = false
        case "api": usesAPI = true
        case let name?: return ["error": "알 수 없는 다듬는 방법: \(name) (subscription, api 중 하나)"]
        }
        var alias = saved.model
        var apiModelID = saved.apiModelID
        if let name = options["model"] {
            if let chosen = PolishModel(rawValue: name) {
                alias = chosen
                apiModelID = chosen.apiModelID
            } else if usesAPI, name.hasPrefix("claude-") {
                apiModelID = name
            } else {
                return ["error": "알 수 없는 모델: \(name) (opus, sonnet, haiku 중 하나. API 키로 다듬을 때는 claude-로 시작하는 모델 ID도)"]
            }
        }
        let backend: PolishBackend = usesAPI
            ? .api(key: saved.key, model: ModelChoice.model(id: apiModelID, in: saved.apiModels))
            : .claudeCode(configDirectories: options["config-dir"].map { ClaudeAccounts(setting: $0).directories } ?? saved.logins, model: alias)
        let dictionary = dictionary(options)
        // --no-hedge: 주 모델만 쓴다. 그 모델을 쓸 수 있는 계정인지 볼 때 쓰며, 느리더라도 답을 끝까지 기다린다.
        // 프롬프트로 다듬을 때는 앱도 주 모델만 쓴다.
        let hedged = mode == .speech && !flags.contains("no-hedge")
        let context = PolishContext(
            appName: options["app"], dictionary: dictionary, styleInstructions: options["style"] ?? saved.style
        )
        let session = backend.makePolishSession(
            systemPrompt: PromptBuilder.systemPrompt(context, mode: mode),
            hedged: hedged,
            deadline: hedged ? PolishTiming.deadline : PolishTiming.refineDeadline
        )
        // 실제 사용에서는 말하는 동안 준비가 끝난다. 그 조건에 맞춘다.
        try? await Task.sleep(for: backend.startupTime)
        let outcome = await PolishPipeline.run(transcript, dictionary: dictionary, session: session)

        var report: [String: Any] = [
            "polish_input": outcome.input,
            "polish_provider": usesAPI ? "api" : "subscription",
            "polish_model": usesAPI ? apiModelID : alias.rawValue,
            "final": outcome.text,
        ]
        if let result = outcome.result {
            report["polish_ms"] = result.totalMilliseconds
            report["polish_api_ms"] = result.apiMilliseconds ?? -1
            report["polish_output_tokens"] = result.outputTokens ?? -1
            report["polish_used_backup"] = result.usedBackup
            // 설정에 적힌 로그인 가운데 몇 번째를 썼는지(1부터)
            report["polish_account"] = result.account + 1
            report["polish_raw_output"] = result.text
        }
        switch outcome.failure {
        case nil:
            report["verdict"] = "accepted"
        case .rejected(let reason):
            report["verdict"] = "rejected: \(reason)"
        case .error(let error):
            report["polish_error"] = error.localizedDescription
            if let detail = (error as? LocalizedError)?.failureReason {
                report["polish_error_detail"] = detail
            }
        }
        return report
    }

    /// API 키로 쓸 수 있는 모델. 계열마다 최신인 것과, 모델마다 받는 생각 수준을 함께 낸다.
    private static func models() async throws -> [String: Any] {
        await AppSettings.shared.loadAPIKey()
        let (key, selected) = await MainActor.run { (AppSettings.shared.apiKey, AppSettings.shared.apiModelID) }
        let models = try await ClaudeAPIClient(apiKey: key).listModels()
        return [
            "selected": selected,
            "newer": ModelChoice.newer(than: selected, in: models)?.id ?? "",
            "models": models.map { ["id": $0.id, "label": ModelChoice.label($0, in: models), "efforts": $0.efforts] as [String: Any] },
        ]
    }

    /// 글 묶음(한 줄에 하나, 또는 문자열 JSON 배열)에 사전 치환을 적용해 무엇이 바뀌는지 센다.
    /// 사전을 고친 뒤 평소 쓰는 글에서 엉뚱한 곳이 바뀌지 않는지 볼 때 쓴다.
    private static func replace(_ path: String, options: [String: String]) -> [String: Any] {
        guard let data = try? Data(contentsOf: fileURL(path)) else {
            return ["error": "파일을 읽지 못했습니다: \(path)"]
        }
        let texts: [String]
        if let array = try? JSONSerialization.jsonObject(with: data) as? [String] {
            texts = array
        } else {
            texts = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
        }

        let replacer = DictionaryReplacer(dictionary(options))
        var counts: [String: Int] = [:]
        var samples: [String: [String]] = [:]
        for text in texts {
            let source = text as NSString
            for replacement in replacer.replacements(in: text) {
                let key = "\(replacement.matched) → \(replacement.term)"
                counts[key, default: 0] += 1
                guard samples[key, default: []].count < 3 else { continue }
                // 앞뒤 문맥을 조금만 보여 주고, 긴 영숫자 덩어리(키·토큰일 수 있음)는 가린다.
                let start = max(0, replacement.range.location - 14)
                let end = min(source.length, replacement.range.location + replacement.range.length + 14)
                let window = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
                let snippet = source.substring(with: window)
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "[A-Za-z0-9_+/=.\\-]{12,}", with: "…", options: .regularExpression)
                samples[key, default: []].append(snippet)
            }
        }
        return ["texts": texts.count, "counts": counts, "samples": samples]
    }

    /// 메뉴의 "Claude 계정"에 나오는 것과 같은 목록.
    private static func logins() async -> [String: Any] {
        let (selected, fallback, order) = await MainActor.run {
            let settings = AppSettings.shared
            return (settings.selectedLogin, settings.claudeAccountFallback, settings.polishLogins)
        }
        let formatter = ISO8601DateFormatter()
        return [
            "logins": ClaudeLogins.choices(selected: selected).map { login -> [String: Any] in
                var item: [String: Any] = ["title": login.title, "directory": login.directory, "selected": login.directory == selected]
                if let until = ClaudeCode.skippedUntil(login.directory) {
                    item["skipped_until"] = formatter.string(from: until)
                }
                return item
            },
            "fallback": fallback,
            // 다듬을 때 써 볼 순서(설정 폴더)
            "order": order,
        ]
    }

    /// 주소에는 시크릿이 들어 있으므로 결과에 넣지 않는다. 설정돼 있는지만 알린다.
    private static func sync(_ action: String) async -> [String: Any] {
        let result: SyncScript.Result
        switch action {
        case "status":
            return [
                "configured": await SyncScript.storedLink() != nil,
                "last_sync": SyncScript.lastSync().map { ISO8601DateFormatter().string(from: $0) } ?? NSNull(),
            ]
        case "run":
            result = await SyncScript.perform(.sync)
        case "diff":
            result = await SyncScript.diff()
            guard result.succeeded else { break }
            let diff = SyncDiff.parse(result.rawOutput)
            return [
                "differs": diff.differs,
                "sections": diff.sections.map { section in
                    ["title": section.title, "summary": section.summary, "differs": section.differs, "lines": section.lines.count]
                },
            ]
        case "setup":
            let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
            guard let link = SyncLink(text) else { return ["error": "주소가 올바르지 않습니다"] }
            result = await SyncScript.save(link)
        default:
            return ["error": "status, run, diff, setup 중 하나를 주세요"]
        }
        var report: [String: Any] = ["status": Int(result.status), "output": result.output, "problems": result.problems]
        if !result.succeeded && !result.conflicted { report["error"] = "동기화하지 못했습니다" }
        return report
    }

    private static func loginItem(_ action: String) -> [String: Any] {
        do {
            switch action {
            case "on": try LoginItem.set(true)
            case "off": try LoginItem.set(false)
            case "status": break
            default: return ["error": "status, on, off 중 하나를 주세요"]
            }
        } catch {
            return ["error": "로그인 항목을 바꾸지 못했습니다: \(error.localizedDescription)"]
        }
        return ["login_item_enabled": LoginItem.isEnabled, "needs_approval": LoginItem.needsApproval]
    }

    /// 앱이 받아쓸 때와 같은 순서로 마이크를 켰다 끈다: 단축키를 누를 때 준비하고, 뗄 때 켜고, 다시 누르면 끝부분까지 받고 끈다.
    /// 소리는 세기만 하고 버린다. `--hold`는 단축키를 누르고 있는 시간(준비와 켜기 사이)이다.
    @MainActor
    private static func microphone(options: [String: String]) async throws -> [String: Any] {
        let rounds = max(1, options["rounds"].flatMap(Int.init) ?? 5)
        let hold = options["hold"].flatMap(Double.init) ?? 0.1
        let capture = AudioCapture()
        var measured: [[String: Any]] = []
        for _ in 0..<rounds {
            let buffers = OSAllocatedUnfairLock(initialState: 0)
            capture.prepare()
            try await Task.sleep(for: .seconds(hold))
            let started = Date()
            try capture.start(onBuffer: { _ in buffers.withLock { $0 += 1 } }, onLevel: { _ in })
            let startMs = started.elapsedMilliseconds
            try await Task.sleep(for: .seconds(1))
            let released = Date()
            let complete = await capture.stop(afterCapturing: released)
            measured.append([
                // 켜 달라고 한 뒤 돌아오기까지(이동안 메인 스레드가 막힌다)
                "start_ms": startMs,
                // 켜 달라고 한 뒤 첫 소리가 잡히기까지(이만큼의 앞부분은 녹음되지 않는다)
                "first_sound_ms": capture.firstSoundDelay.map { Int($0 * 1000) } ?? -1,
                "buffers": buffers.withLock { $0 },
                // 끝부분을 마저 받고 끄는 데 걸린 시간
                "stop_ms": released.elapsedMilliseconds,
                "tail_complete": complete,
            ])
            try await Task.sleep(for: .milliseconds(400))
        }
        return ["rounds": measured]
    }

    /// `--dictionary`로 준 사전, 없으면 앱이 쓰는 사전.
    private static func dictionary(_ options: [String: String]) -> UserDictionary {
        (options["dictionary"].map { DictionaryStore(fileURL: fileURL($0)) } ?? DictionaryStore()).loadOrEmpty()
    }

    private static func fileURL(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    private static func emit(_ report: [String: Any], options: [String: String]) {
        let data = (try? JSONSerialization.data(
            withJSONObject: report,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )) ?? Data("{}".utf8)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
        if let out = options["out"] {
            try? data.write(to: fileURL(out))
        }
    }
}
