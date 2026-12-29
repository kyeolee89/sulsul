import AppKit
import AVFoundation
import Combine
import SulsulCore

/// 단축키 → 녹음 → 받아쓰기 → 다듬기 → 붙여넣기의 흐름을 조율한다.
@MainActor
final class DictationController {
    /// 밖에서 보는 상태. 메뉴바 아이콘이 이것을 따른다.
    enum Activity {
        case idle
        case recording
        /// 받아쓰기를 확정하거나 다듬는 중이다.
        case processing
    }

    /// 받아쓰기 한 번에 딸린 것들. 녹음을 시작할 때 만들어, 붙여 넣거나 버릴 때까지 이것 하나로 다룬다.
    @MainActor
    private final class Utterance {
        let dictionary: UserDictionary
        /// 녹음을 시작할 때 맨 앞에 있던 앱. 붙여 넣을 때도 그 앱이 맨 앞인지 확인한다.
        let target: NSRunningApplication?
        let startedAt: Date
        /// 말하는 동안 미리 띄워 둔 다듬기 프로세스. 다듬기를 껐으면 없다.
        var polishSession: PolishSession?
        /// 받아쓰기를 끝낸(단축키를 뗀) 시각.
        var releasedAt = Date.distantPast

        init(dictionary: UserDictionary, target: NSRunningApplication?, startedAt: Date) {
            self.dictionary = dictionary
            self.target = target
            self.startedAt = startedAt
        }
    }

    private enum Phase {
        case idle
        /// 받아쓰는 중이다.
        case recording(Utterance, TranscriptionSession)
        /// 받아쓰기를 끝내고 글을 확정하는 중이다. 보통 0.3초 안에 끝나고, 그동안은 새로 시작하지 않는다.
        case finishing
    }

    let settings: AppSettings
    let dictionaryStore = DictionaryStore()
    private let hud = HUDController()
    private let hotkeyMonitor = HotkeyMonitor()
    private let capture = AudioCapture()

    private var phase: Phase = .idle
    /// 받아쓰기를 끝내고 아직 붙여 넣지 않은 것들(말한 순서). 글을 확정하는 동안에도 여기 들어 있다.
    /// Esc를 누르면 비운다. 여기서 빠진 받아쓰기는 붙여 넣지 않는다.
    private var pending: [Utterance] = []
    /// 붙여넣기 순서를 말한 순서대로 유지하기 위한 사슬.
    private var pipelineTail: Task<Void, Never>?
    /// 최근 결과를 프롬프트로 다듬는 중이면 그 세션. 한 번에 하나만 하고, 새로 시키면 앞의 것은 버린다.
    private var refining: PolishSession?
    /// 최근에 넣은 글. 파일로도 보관해 앱을 다시 켜도 남는다.
    private(set) var history: [HistoryEntry] = []
    private let historyStore = HistoryStore()
    var onStateChange: (() -> Void)?

    var hotkeyActive: Bool {
        hotkeyMonitor.isRunning
    }

    var activity: Activity {
        if case .recording = phase { return .recording }
        return pending.isEmpty && refining == nil ? .idle : .processing
    }

    private var hotkeyRetryTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    /// 이보다 짧게 눌렀다 떼면 실수로 본다.
    private let minimumHold: TimeInterval = 0.3
    /// 누르고 있기 방식에서 키를 뗀 뒤 조금 더 듣는 시간. 말을 끝내면서 키를 떼기 때문이다.
    /// 토글 방식은 말을 마친 뒤에 키를 누르므로 뗀 순간까지만 듣는다.
    private let holdTail: TimeInterval = 0.06
    /// 토글 방식에서 한 번에 받아쓰는 최대 시간.
    private let recordingLimit: TimeInterval = 300

    init(settings: AppSettings) {
        self.settings = settings
        history = historyStore.load()
    }

    // MARK: - 시작

    func start() {
        hotkeyMonitor.configure(hotkey: settings.hotkey, mode: settings.hotkeyMode)
        hotkeyMonitor.onEvent = { [weak self] event in
            MainActor.assumeIsolated {
                self?.handle(event)
            }
        }
        startHotkeyMonitorWhenAllowed()

        settings.$hotkey
            .combineLatest(settings.$hotkeyMode)
            .dropFirst()
            .sink { [weak self] hotkey, mode in
                self?.hotkeyMonitor.configure(hotkey: hotkey, mode: mode)
                Log.info("단축키 변경: \(hotkey.rawValue), \(mode.rawValue)")
            }
            .store(in: &cancellables)
        settings.$localeIdentifier
            .dropFirst()
            .sink { [weak self] identifier in self?.prepareSpeech(localeIdentifier: identifier) }
            .store(in: &cancellables)

        prepareSpeech(localeIdentifier: settings.localeIdentifier)

        if Permissions.microphoneStatus == .notDetermined {
            Task {
                let granted = await Permissions.requestMicrophone()
                Log.info("마이크 권한 요청 결과: \(granted ? "허용" : "거부")")
                onStateChange?()
            }
        }
    }

    func shutdown() {
        hotkeyRetryTimer?.invalidate()
        hotkeyMonitor.stop()
        capture.stop()
        if case .recording(let utterance, _) = phase {
            utterance.polishSession?.cancel()
        }
        for utterance in pending {
            utterance.polishSession?.cancel()
        }
        refining?.cancel()
    }

    /// 손쉬운 사용 권한이 생길 때까지 1초마다 다시 시도한다.
    private func startHotkeyMonitorWhenAllowed() {
        guard !tryStartHotkeyMonitor() else { return }
        Log.info("손쉬운 사용 권한을 기다리는 중")
        hotkeyRetryTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                if self?.tryStartHotkeyMonitor() ?? true {
                    timer.invalidate()
                }
            }
        }
    }

    private func tryStartHotkeyMonitor() -> Bool {
        guard Permissions.accessibilityGranted, hotkeyMonitor.start() else { return false }
        Log.info("단축키 감시 시작: \(settings.hotkey.rawValue), \(settings.hotkeyMode.rawValue)")
        onStateChange?()
        return true
    }

    private func prepareSpeech(localeIdentifier: String) {
        Task {
            let started = Date()
            do {
                try await SpeechEngine.shared.prepare(localeIdentifier: localeIdentifier)
                Log.info("음성 모델 준비 완료: \(localeIdentifier), \(started.elapsedMilliseconds)ms")
            } catch {
                Log.error("음성 모델 준비 실패: \(error)")
                hud.flash("음성 모델을 준비하지 못했습니다", isError: true, duration: 4)
            }
        }
    }

    // MARK: - 단축키

    private func handle(_ event: HotkeyEvent) {
        switch event {
        case .key(.pressed): beginRecording()
        case .key(.released): endRecording()
        case .key(.cancelled): cancelRecording()
        case .key(.tapBegan):
            // 탭이 끝나면 바로 녹음할 수 있게 마이크 엔진을 미리 만들어 둔다. 조합 키로 끝나면 그냥 버려진다.
            if case .idle = phase, Permissions.microphoneStatus == .authorized {
                capture.prepare()
            }
        case .key(.toggled):
            // 토글 방식: 쉬고 있으면 시작하고, 받아쓰는 중이면 끝낸다. 글을 확정하는 짧은 동안에는 받지 않는다.
            switch phase {
            case .idle: beginRecording()
            case .recording: endRecording()
            case .finishing: break
            }
        case .escape: cancelEverything()
        }
    }

    private func beginRecording() {
        guard case .idle = phase else { return }

        switch Permissions.microphoneStatus {
        case .authorized:
            break
        case .notDetermined:
            Task { _ = await Permissions.requestMicrophone() }
            return
        default:
            hud.flash("마이크 권한이 필요합니다. 메뉴의 설정에서 확인하세요", isError: true, duration: 3)
            return
        }

        let started = Date()
        let dictionary = dictionaryStore.loadOrEmpty()
        let utterance = Utterance(dictionary: dictionary, target: NSWorkspace.shared.frontmostApplication, startedAt: started)
        // 말하는 동안 받아쓰는 글자를 상태 창에 보여 준다.
        let session = TranscriptionSession(
            localeIdentifier: settings.localeIdentifier,
            contextualStrings: dictionary.contextualStrings
        ) { [weak self, weak utterance] text in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let utterance, self.isRecording(utterance) else { return }
                    self.hud.updateTranscript(text)
                }
            }
        }
        session.start()

        do {
            try capture.start(
                onBuffer: { buffer in session.append(buffer) },
                onLevel: { [weak self] level in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            self?.hud.updateLevel(level)
                        }
                    }
                }
            )
        } catch {
            Log.error("마이크 시작 실패: \(error)")
            hud.flash("마이크를 시작하지 못했습니다", isError: true, duration: 3)
            Task { await session.cancel() }
            return
        }
        phase = .recording(utterance, session)

        // 다듬을 준비(claude 프로세스나 API 연결)는 마이크를 켠 다음에 한다. 첫 음절을 놓치지 않는 쪽이 먼저다.
        if settings.polishEnabled {
            utterance.polishSession = makePolishSession(appName: utterance.target?.localizedName, dictionary: dictionary)
        }
        if settings.hotkeyMode == .toggle {
            hud.setListeningHint("듣는 중… 단축키를 다시 누르면 끝납니다")
            scheduleRecordingLimit(for: utterance)
        } else {
            hud.setListeningHint("듣는 중…")
        }

        Log.info("녹음 시작 (준비 \(started.elapsedMilliseconds)ms, 앱: \(utterance.target?.localizedName ?? "?"))")
        stateChanged()
    }

    private func isRecording(_ utterance: Utterance) -> Bool {
        if case .recording(let current, _) = phase { return current === utterance }
        return false
    }

    private func endRecording() {
        guard case .recording(let utterance, let session) = phase else { return }
        if Date().timeIntervalSince(utterance.startedAt) < minimumHold {
            cancelRecording()
            return
        }

        utterance.releasedAt = Date()
        phase = .finishing
        pending.append(utterance)
        stateChanged()

        Task {
            // 키를 뗀 순간까지(누르고 있기 방식은 조금 더) 마이크에 들어온 소리를 다 받은 뒤에 끈다.
            let tail = settings.hotkeyMode == .hold ? holdTail : 0
            await capture.stop(afterCapturing: utterance.releasedAt.addingTimeInterval(tail))
            let transcript: String?
            do {
                transcript = try await session.finish()
            } catch {
                Log.error("받아쓰기 실패: \(error)")
                transcript = nil
            }
            phase = .idle

            // 그 사이 Esc로 취소했다면 대기 목록에서 이미 빠져 있다.
            guard pending.contains(where: { $0 === utterance }) else { return }
            guard let transcript else {
                hud.flash("받아쓰기에 실패했습니다", isError: true)
                discard(utterance)
                return
            }
            let raw = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            // 아무것도 받아쓰지 못했거나, 잡음이 "어", "음"으로 받아써졌을 뿐이다.
            guard !TranscriptFilter.isOnlyFillers(raw) else {
                Log.info("인식된 말 없음 (키를 뗀 뒤 \(utterance.releasedAt.elapsedMilliseconds)ms)")
                hud.flash("인식된 말이 없습니다")
                discard(utterance)
                return
            }

            Log.info("받아쓰기 확정: \(raw.count)자, 키를 뗀 뒤 \(utterance.releasedAt.elapsedMilliseconds)ms")
            if settings.logTranscripts {
                Log.info("받아쓴 글: \(raw)")
            }
            enqueue(utterance, raw: raw)
        }
    }

    /// 토글 방식에서 끄는 것을 잊고 자리를 떴을 때 마이크가 계속 열려 있지 않게 한다.
    private func scheduleRecordingLimit(for utterance: Utterance) {
        DispatchQueue.main.asyncAfter(deadline: .now() + recordingLimit) { [weak self, weak utterance] in
            MainActor.assumeIsolated {
                guard let self, let utterance, self.isRecording(utterance) else { return }
                Log.info("받아쓰기 시간 상한(\(Int(self.recordingLimit))초)에 도달해 끝냄")
                self.endRecording()
                self.hud.flash("5분이 지나 받아쓰기를 끝냈습니다", duration: 3.5)
            }
        }
    }

    /// 녹음 중인 것을 버린다.
    private func cancelRecording() {
        guard case .recording(let utterance, let session) = phase else { return }
        Log.info("녹음 취소 (\(utterance.startedAt.elapsedMilliseconds)ms 만에)")
        capture.stop()
        Task { await session.cancel() }
        utterance.polishSession?.cancel()
        phase = .idle
        stateChanged()
    }

    /// 녹음 중인 것, 받아쓰기를 끝내고 붙여넣기를 기다리는 것, 프롬프트로 다듬는 것을 모두 버린다.
    private func cancelEverything() {
        let hadWork = activity != .idle
        cancelRecording()
        for utterance in pending {
            utterance.polishSession?.cancel()
        }
        pending = []
        refining?.cancel()
        refining = nil
        stateChanged()
        if hadWork {
            Log.info("사용자가 취소함")
            hud.flash("취소했습니다")
        }
    }

    /// 받아쓰기를 끝낸 것을 붙여 넣지 않고 버린다.
    private func discard(_ utterance: Utterance) {
        utterance.polishSession?.cancel()
        pending.removeAll { $0 === utterance }
        stateChanged()
    }

    // MARK: - 다듬기와 붙여넣기

    private func enqueue(_ utterance: Utterance, raw: String) {
        // 다듬기는 바로 시작하고, 붙여넣기만 앞선 받아쓰기가 끝난 뒤로 미룬다.
        let polishTask = Task.detached { [dictionary = utterance.dictionary, session = utterance.polishSession] in
            await PolishPipeline.run(raw, dictionary: dictionary, session: session)
        }

        let previous = pipelineTail
        pipelineTail = Task {
            await previous?.value
            let outcome = await polishTask.value
            // 그 사이 Esc로 취소했다면 대기 목록에서 이미 빠져 있다.
            guard let index = pending.firstIndex(where: { $0 === utterance }) else { return }
            pending.remove(at: index)
            log(outcome)
            deliver(outcome, for: utterance)
            stateChanged()
        }
    }

    private func log(_ outcome: PolishOutcome) {
        if let result = outcome.result {
            Log.info("다듬기 \(result.totalMilliseconds)ms (모델 호출 \(result.apiMilliseconds.map(String.init) ?? "?")ms, 출력 \(result.outputTokens.map(String.init) ?? "?")토큰\(result.usedBackup ? ", 빠른 모델 결과 사용(주 모델이 늦거나 실패)" : "")\(result.account > 0 ? ", \(result.account + 1)번째 로그인 사용" : "")\(settings.polishProvider == .apiKey ? ", API 키" : ""))")
        }
        switch outcome.failure {
        case .rejected(let reason): Log.error("다듬은 결과를 버림: \(reason)")
        case .error(let error): Log.error("다듬기 실패: \(error)")
        case nil: break
        }
    }

    private func deliver(_ outcome: PolishOutcome, for utterance: Utterance) {
        let (target, releasedAt) = (utterance.target, utterance.releasedAt)
        guard !outcome.text.isEmpty else {
            // 군말이나 잡음만 받아써서 다듬고 나니 남은 것이 없다.
            Log.info("넣을 내용 없음 (키를 뗀 뒤 \(releasedAt.elapsedMilliseconds)ms)")
            hud.flash("넣을 내용이 없습니다")
            return
        }

        if settings.logTranscripts {
            Log.info("넣은 글: \(outcome.text)")
        }

        let output = settings.appendTrailingSpace ? outcome.text + " " : outcome.text
        let frontmost = NSWorkspace.shared.frontmostApplication
        let sameApp = target == nil || frontmost?.processIdentifier == target?.processIdentifier

        if !Permissions.accessibilityGranted {
            TextInserter.copy(output)
            hud.flash("손쉬운 사용 권한이 없어 클립보드에 복사했습니다 (⌘V)", isError: true, duration: 3.5)
        } else if !sameApp {
            // 다듬는 사이 다른 앱으로 넘어갔다. 엉뚱한 곳에 넣지 않는다.
            TextInserter.copy(output)
            hud.flash("앱이 바뀌어 클립보드에 복사했습니다 (⌘V)", duration: 3.5)
        } else {
            TextInserter.paste(output)
            if let failure = outcome.failure {
                hud.flash("\(failure.summary). 받아쓴 그대로 넣었습니다", isError: true, duration: 3.5)
            }
        }
        Log.info("완료: 키를 뗀 뒤 \(releasedAt.elapsedMilliseconds)ms, 다듬기 \(outcome.polished ? "적용" : "미적용")")
        // 파일에 쓰는 일은 붙여 넣은 뒤로 미룬다.
        history = historyStore.add(outcome.text, to: history)
    }

    /// 고른 방법으로 다듬을 준비를 한다: claude 프로세스를 띄우거나 API 서버와 연결해 둔다. 기다리는 시간의 규칙은 `PolishTiming`에 있다.
    private func makePolishSession(appName: String?, dictionary: UserDictionary, mode: PolishMode = .speech) -> PolishSession {
        // 사전처럼 다듬기 지시도 다른 기기와 동기화할 수 있어(scripts/sync-dictionary.sh) 쓸 때마다 다시 읽는다.
        settings.reloadStyleInstructions()
        if settings.polishProvider == .apiKey, settings.apiKey.isEmpty {
            // 키체인이 잠겨 있는 등으로 켤 때 읽지 못했을 수 있다. 다음 받아쓰기부터 쓰도록 다시 읽어 둔다.
            Task { await settings.loadAPIKey() }
        }
        return settings.polishBackend.makePolishSession(
            systemPrompt: PromptBuilder.systemPrompt(PolishContext(
                appName: appName,
                dictionary: dictionary,
                styleInstructions: settings.styleInstructions
            ), mode: mode),
            hedged: mode == .speech,
            deadline: mode == .speech ? PolishTiming.deadline : PolishTiming.refineDeadline
        )
    }

    // MARK: - 최근 결과를 프롬프트로 다듬기

    /// 최근 결과 하나를 AI에 보낼 요청문으로 다시 정리해 클립보드에 둔다. 다듬지 못하면 클립보드를 건드리지 않는다.
    func refineToClipboard(_ text: String) {
        refining?.cancel()
        let dictionary = dictionaryStore.loadOrEmpty()
        let session = makePolishSession(appName: nil, dictionary: dictionary, mode: .prompt)
        refining = session
        stateChanged()
        Log.info("프롬프트로 다듬기 시작: \(text.count)자")
        Task {
            let outcome = await PolishPipeline.run(text, dictionary: dictionary, session: session)
            // 그 사이 Esc로 취소했거나 다른 것을 새로 시켰다.
            guard refining === session else { return }
            refining = nil
            log(outcome)
            if outcome.polished, !outcome.text.isEmpty {
                if settings.logTranscripts {
                    Log.info("프롬프트로 다듬은 글: \(outcome.text)")
                }
                TextInserter.copy(outcome.text)
                history = historyStore.add(outcome.text, to: history)
                hud.flash("프롬프트로 다듬어 클립보드에 복사했습니다 (⌘V)", duration: 3)
            } else {
                hud.flash("\(outcome.failure?.summary ?? "남은 내용이 없습니다"). 클립보드는 그대로입니다", isError: true, duration: 3.5)
            }
            stateChanged()
        }
    }

    // MARK: - 설정 창에서 쓰는 기능

    /// 예문 하나를 받아쓰기와 같은 경로로 다듬어 보고 결과를 한 줄로 돌려준다.
    func testPolish() async -> String {
        let sample = "어 그러니까 내일 회의는 음 세 시 아니 네 시로 옮기는 걸로 하고 참석자한테 메일 좀 보내줘"
        let dictionary = dictionaryStore.loadOrEmpty()
        let session = makePolishSession(appName: nil, dictionary: dictionary)
        // 실제로는 말하는 동안 준비가 끝난다. 그 조건에 맞춰 잰다.
        try? await Task.sleep(for: settings.polishBackend.startupTime)
        let outcome = await PolishPipeline.run(sample, dictionary: dictionary, session: session)
        switch outcome.failure {
        case nil:
            let account = outcome.result.map { $0.account > 0 ? ", \($0.account + 1)번째 로그인" : "" } ?? ""
            return "성공 (\(outcome.result?.totalMilliseconds ?? 0)ms\(account)) → \(outcome.text)"
        case .rejected(let reason):
            return "실패: 다듬은 결과가 이상합니다 (\(reason))"
        case .error(let error):
            let localized = error as? LocalizedError
            return "실패: " + [error.localizedDescription, localized?.failureReason, localized?.recoverySuggestion]
                .compactMap { $0 }
                .joined(separator: ". ")
        }
    }

    /// 상태 창이 제대로 보이는지 확인하는 시연(실행 인자 `--demo-hud`). 마이크와 권한 없이 동작한다.
    func runHUDDemo() {
        Task {
            hud.setBase(.recording)
            try? await Task.sleep(for: .milliseconds(400))
            hud.updateLevel(0.7)
            hud.updateTranscript("내일 회의는 네 시로 옮기는 걸로 하고 참석자한테 메일 좀 보내줘야 될 것 같아")
            try? await Task.sleep(for: .seconds(3))
            // 길게 말할 때: 창이 위로 늘어나고, 화면보다 길어져도 끝부분이 보여야 한다.
            var long = ""
            for number in 1...80 {
                long += "\(number)번째 문장인데 회의 시간을 옮기고 참석자한테 메일도 보내 달라고 했어. "
                hud.updateTranscript(long)
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .seconds(2))
            hud.setBase(.processing)
            try? await Task.sleep(for: .seconds(3))
            hud.setBase(.hidden)
            hud.flash("앱이 바뀌어 클립보드에 복사했습니다 (⌘V)", duration: 3)
        }
    }

    /// 보관한 최근 결과를 모두 지운다.
    func clearHistory() {
        history = []
        historyStore.clear()
        hud.flash("최근 결과를 지웠습니다")
    }

    /// 받아쓰는 중이 아니면 안내를 잠깐 띄운다(메뉴바에서 한 동기화의 결과 등). 받아쓰는 중이면 로그에만 남는다
    func announce(_ text: String, isError: Bool = false) {
        guard case .idle = phase, pending.isEmpty else { return }
        hud.flash(text, isError: isError, duration: 3)
    }

    func copyToClipboard(_ text: String) {
        TextInserter.copy(text)
        hud.flash("클립보드에 복사했습니다")
    }

    // MARK: - 상태

    private func stateChanged() {
        switch activity {
        case .recording: hud.setBase(.recording)
        case .processing: hud.setBase(.processing)
        case .idle: hud.setBase(.hidden)
        }
        hotkeyMonitor.sessionActive = activity != .idle
        onStateChange?()
    }
}
