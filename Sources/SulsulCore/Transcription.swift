import AVFoundation
import Speech

public enum TranscriptionError: Error, LocalizedError {
    case unsupportedLocale(String)
    case noCompatibleAudioFormat

    public var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let identifier): return "지원하지 않는 언어입니다: \(identifier)"
        case .noCompatibleAudioFormat: return "음성 분석기가 받을 수 있는 오디오 형식을 찾지 못했습니다"
        }
    }
}

/// 언어 모델 설치와 적재를 맡는다. 앱이 켜질 때 한 번 준비해 두면 이후 받아쓰기가 바로 시작된다.
public actor SpeechEngine {
    public static let shared = SpeechEngine()

    /// 모델을 앱이 켜져 있는 동안 메모리에 두어, 매번 다시 올리는 시간을 없앤다.
    static let analyzerOptions = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)

    /// 언어별 준비 작업. 준비가 끝나기 전에 또 불려도 같은 작업을 기다리게 한다.
    private var preparing: [String: Task<(locale: Locale, format: AVAudioFormat), Error>] = [:]

    /// - Parameter preview: 화면 표시용. 정확도를 조금 내주고 말하는 도중의 임시 결과를 빨리 내놓는다.
    ///   넣을 글을 정하는 쪽은 확정된 결과만 쓰므로 임시 결과를 받지 않는다.
    static func makeTranscriber(locale: Locale, preview: Bool = false) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: preview ? [.volatileResults, .fastResults] : [],
            attributeOptions: []
        )
    }

    static func makeAnalyzer(for transcriber: SpeechTranscriber) -> SpeechAnalyzer {
        SpeechAnalyzer(modules: [transcriber], options: analyzerOptions)
    }

    /// 모델을 설치·적재하고 분석기가 받는 오디오 형식을 돌려준다. 같은 언어의 두 번째 호출부터는 바로 끝난다.
    @discardableResult
    public func prepare(localeIdentifier: String) async throws -> (locale: Locale, format: AVAudioFormat) {
        if let task = preparing[localeIdentifier] {
            return try await task.value
        }
        let task = Task { try await Self.load(localeIdentifier: localeIdentifier) }
        preparing[localeIdentifier] = task
        do {
            return try await task.value
        } catch {
            // 다음에 다시 시도할 수 있게 한다(모델을 내려받다 네트워크가 끊긴 경우 등).
            preparing[localeIdentifier] = nil
            throw error
        }
    }

    private static func load(localeIdentifier: String) async throws -> (locale: Locale, format: AVAudioFormat) {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeIdentifier)) else {
            throw TranscriptionError.unsupportedLocale(localeIdentifier)
        }
        let transcriber = Self.makeTranscriber(locale: locale)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            Log.info("음성 모델 설치 시작: \(locale.identifier)")
            try await request.downloadAndInstall()
            Log.info("음성 모델 설치 완료: \(locale.identifier)")
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriptionError.noCompatibleAudioFormat
        }
        let analyzer = Self.makeAnalyzer(for: transcriber)
        try await analyzer.prepareToAnalyze(in: format)
        await analyzer.cancelAndFinishNow()

        return (locale: locale, format: format)
    }

    /// 이 Mac의 SpeechAnalyzer가 지원하는 언어.
    public static func supportedLocaleIdentifiers() async -> [String] {
        await SpeechTranscriber.supportedLocales.map(\.identifier).sorted()
    }
}

/// 받아쓰기 한 번. 오디오 버퍼를 넣다가 `finish()`를 부르면 확정된 글을 돌려준다.
///
/// 넣을 글을 정하는 인식기는 말이 끝나거나 쉴 때에야 결과를 내놓는다. 그래서 `onPartial`을 주면
/// 화면 표시용 인식기를 별도 분석기에서 함께 돌린다. (한 분석기에 둘을 넣으면 표시용도 느리게 동작한다.)
/// 표시용은 정확도가 낮아 최종 글로 쓰지 않으므로, 실시간 표시를 켜도 넣는 글은 달라지지 않는다.
public final class TranscriptionSession: @unchecked Sendable {
    public typealias PartialHandler = @Sendable (String) -> Void

    private let localeIdentifier: String
    private let contextualStrings: [String]
    private let onPartial: PartialHandler?
    private let inputStream: AsyncStream<AnalyzerInput>
    private let inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    private let previewStream: AsyncStream<AnalyzerInput>
    private let previewContinuation: AsyncStream<AnalyzerInput>.Continuation

    private let lock = NSLock()
    private let converter = AudioBufferConverter()
    private var targetFormat: AVAudioFormat?
    private var pendingBuffers: [AVAudioPCMBuffer] = []
    private var analyzer: SpeechAnalyzer?
    private var previewAnalyzer: SpeechAnalyzer?
    private var resultsTask: Task<String, Error>?
    private var previewTask: Task<Void, Never>?
    private var startTask: Task<Void, Error>?
    private var conversionFailureLogged = false

    /// - Parameters:
    ///   - contextualStrings: 인식기에 힌트로 줄 단어(개인 사전의 표기).
    ///   - onPartial: 말하는 동안 지금까지 받아쓴 전체 글(화면 표시용). 임의의 스레드에서 불린다.
    public init(localeIdentifier: String, contextualStrings: [String] = [], onPartial: PartialHandler? = nil) {
        self.localeIdentifier = localeIdentifier
        self.contextualStrings = contextualStrings
        self.onPartial = onPartial
        (inputStream, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream()
        (previewStream, previewContinuation) = AsyncStream<AnalyzerInput>.makeStream()
    }

    /// 분석기를 띄운다. 바로 돌아오며, 준비가 끝나기 전에 들어온 오디오는 모아 두었다가 넘긴다.
    public func start() {
        startTask = Task { [self] in
            let (locale, format) = try await SpeechEngine.shared.prepare(localeIdentifier: localeIdentifier)
            let transcriber = SpeechEngine.makeTranscriber(locale: locale)
            let analyzer = SpeechEngine.makeAnalyzer(for: transcriber)
            if !contextualStrings.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = contextualStrings
                try await analyzer.setContext(context)
            }
            let results = Task<String, Error> {
                var finalized = ""
                for try await result in transcriber.results where result.isFinal {
                    finalized += String(result.text.characters)
                }
                return finalized
            }

            var previewAnalyzer: SpeechAnalyzer?
            var previewTask: Task<Void, Never>?
            if let onPartial {
                let preview = SpeechEngine.makeTranscriber(locale: locale, preview: true)
                previewAnalyzer = SpeechEngine.makeAnalyzer(for: preview)
                previewTask = Task {
                    var finalized = ""
                    do {
                        for try await result in preview.results {
                            let text = String(result.text.characters)
                            if result.isFinal {
                                finalized += text
                                onPartial(finalized)
                            } else {
                                onPartial(finalized + text)
                            }
                        }
                    } catch {
                        // 표시용이라 실패해도 받아쓰기 자체에는 영향이 없다.
                    }
                }
            }

            lock.withLock {
                self.analyzer = analyzer
                self.previewAnalyzer = previewAnalyzer
                self.resultsTask = results
                self.previewTask = previewTask
                self.targetFormat = format
                // 순서가 뒤바뀌지 않도록 잠근 채로 밀린 버퍼를 먼저 넘긴다.
                for buffer in pendingBuffers {
                    yieldConverted(buffer, to: format)
                }
                pendingBuffers = []
            }

            try await analyzer.start(inputSequence: inputStream)
            // 표시용은 실패해도 받아쓰기를 막지 않는다.
            try? await previewAnalyzer?.start(inputSequence: previewStream)
        }
    }

    /// 오디오 버퍼를 넣는다. 오디오 스레드에서 불러도 된다.
    public func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            if let targetFormat {
                yieldConverted(buffer, to: targetFormat)
            } else if let copy = buffer.deepCopy() {
                pendingBuffers.append(copy)
            }
        }
    }

    /// 입력을 끝내고 확정된 글을 돌려준다.
    public func finish() async throws -> String {
        finishInput()
        try await startTask?.value
        let (analyzer, results, previewAnalyzer) = lock.withLock { (self.analyzer, self.resultsTask, self.previewAnalyzer) }
        // 표시용은 더 필요 없으니 기다리지 않고 끝낸다.
        Task { await previewAnalyzer?.cancelAndFinishNow() }
        try await analyzer?.finalizeAndFinishThroughEndOfInput()
        return try await results?.value ?? ""
    }

    /// 결과를 버리고 끝낸다.
    public func cancel() async {
        finishInput()
        startTask?.cancel()
        _ = try? await startTask?.value
        let (analyzer, results, previewAnalyzer, previewTask) = lock.withLock {
            (self.analyzer, self.resultsTask, self.previewAnalyzer, self.previewTask)
        }
        await analyzer?.cancelAndFinishNow()
        results?.cancel()
        await previewAnalyzer?.cancelAndFinishNow()
        previewTask?.cancel()
    }

    private func finishInput() {
        inputContinuation.finish()
        previewContinuation.finish()
    }

    /// 잠금을 쥔 상태에서만 부른다.
    private func yieldConverted(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) {
        do {
            let converted = try converter.convert(buffer, to: format)
            guard converted.frameLength > 0 else { return }
            inputContinuation.yield(AnalyzerInput(buffer: converted))
            if onPartial != nil {
                previewContinuation.yield(AnalyzerInput(buffer: converted))
            }
        } catch {
            if !conversionFailureLogged {
                conversionFailureLogged = true
                Log.error("오디오 변환 실패: \(error)")
            }
        }
    }
}
