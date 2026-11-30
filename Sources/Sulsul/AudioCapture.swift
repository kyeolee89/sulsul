import Accelerate
import AVFoundation
import CoreAudio
import Foundation
import SulsulCore
import os

/// 기본 마이크에서 오디오를 받아 넘긴다. 받아쓰기 한 번마다 엔진을 새로 만든다.
/// 그 사이에 입력 장치가 바뀌어도(에어팟 연결 등) 현재 장치의 형식으로 다시 시작하기 위해서다.
///
/// 마이크를 켜는 데 드는 시간(이 Mac의 내장 마이크에서 잰 값):
/// 엔진을 만들고 탭을 거는 데 0.09초, 켜는 데 0.05초. 앞의 것은 `prepare()`로 미리 해 둘 수 있다.
/// 마이크는 소리를 0.1초씩 묶어 넘겨주므로, 끌 때는 `stop(afterCapturing:)`으로 끝부분을 마저 받는다.
///
/// 받아쓰는 도중에 입력 장치가 바뀌면 새 장치로 다시 켜서 이어 받는다.
///
/// 모든 메서드는 메인 스레드에서 부른다.
final class AudioCapture {
    enum CaptureError: Error, LocalizedError {
        case noInputDevice

        var errorDescription: String? {
            "사용할 수 있는 마이크가 없습니다"
        }
    }

    /// 탭을 걸고 준비까지 마친 엔진. 아직 켜지 않았을 수도 있다.
    private var engine: AVAudioEngine?
    /// 그 엔진을 만들 때의 기본 입력 장치.
    private var engineDevice: AudioDeviceID?
    private var sink = Sink()
    private var isRunning = false
    /// 켜져 있는 동안 소리를 받는 쪽. 입력 장치가 바뀌어 다시 켤 때 이어서 쓴다.
    private var callbacks: (onBuffer: (AVAudioPCMBuffer) -> Void, onLevel: (Float) -> Void)?
    private var configurationObserver: NSObjectProtocol?
    /// 한 번 켠 뒤 입력 장치 변경으로 다시 켠 횟수. 장치가 계속 흔들릴 때 끝없이 되풀이하지 않게 한다.
    private var restartCount = 0
    private static let maximumRestarts = 3
    private var discardPrepared: DispatchWorkItem?

    /// 시험용. 환경 변수 SULSUL_TEST_AUDIO가 가리키는 파일이 있으면 마이크 대신 그 파일을 실제 속도로 흘려보낸다.
    /// 스피커와 마이크 없이 단축키부터 붙여넣기까지 전체 경로를 확인할 때 쓴다.
    private static let testAudioPath = ProcessInfo.processInfo.environment["SULSUL_TEST_AUDIO"]
    private var testPlaybackStopped: OSAllocatedUnfairLock<Bool>?

    /// 미리 만들어 둔 엔진을 쓰지 않으면 이 시간 뒤에 버린다.
    private static let preparedLifetime: TimeInterval = 1

    /// 곧 켤 것에 대비해 엔진을 미리 만들어 둔다. 마이크는 켜지 않으므로 표시등도 켜지지 않는다.
    /// 단축키를 누르는 순간에 불러 두면, 떼는 순간에는 켜는 일만 남아 첫 음절을 덜 놓친다.
    func prepare() {
        guard !isRunning, Self.testAudioFile == nil else { return }
        // 앞서 만들어 둔 것이 있어도 새로 만든다. 그 사이 입력 장치가 바뀌었을 수 있다.
        discardPrepared?.cancel()
        tearDown()
        // 블루투스 헤드셋은 마이크를 쓸 준비만으로 통화용 연결로 바뀌는지 확인하지 못했다.
        // 그렇다면 단축키를 누를 때마다 듣던 소리가 끊기게 되므로, 미리 준비하지 않고 켤 때 만든다.
        if !Self.defaultInputIsBluetooth() {
            try? buildEngine()
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isRunning else { return }
            self.tearDown()
        }
        discardPrepared = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.preparedLifetime, execute: item)
    }

    /// - Parameters:
    ///   - onBuffer: 오디오 스레드에서 불린다.
    ///   - onLevel: 0~1 사이 음량. 오디오 스레드에서 초당 20회 이내로 불린다.
    func start(onBuffer: @escaping (AVAudioPCMBuffer) -> Void, onLevel: @escaping (Float) -> Void) throws {
        if isRunning {
            stop()
        }
        discardPrepared?.cancel()
        let requestedAt = ProcessInfo.processInfo.systemUptime

        if let file = Self.testAudioFile {
            let sink = Sink()
            sink.open(onBuffer: onBuffer, onLevel: onLevel, requestedAt: nil)
            let stopped = OSAllocatedUnfairLock(initialState: false)
            let thread = Thread {
                _ = try? AudioFileFeeder.feed(file, realtime: true, shouldStop: { stopped.withLock { $0 } }) { buffer in
                    sink.deliver(buffer, endingAt: ProcessInfo.processInfo.systemUptime)
                }
                // 파일이 끝나면 더 올 소리가 없다. 끌 때 기다리지 않게 한다.
                sink.finish()
            }
            thread.name = "dev.sulsul.test-audio"
            thread.start()
            self.sink = sink
            testPlaybackStopped = stopped
            isRunning = true
            Log.info("시험용 오디오를 마이크 대신 사용")
            return
        }

        restartCount = 0
        let hadPrepared = engine != nil
        do {
            try startEngine(onBuffer: onBuffer, onLevel: onLevel, requestedAt: requestedAt)
        } catch where hadPrepared {
            // 미리 만들어 둔 엔진이 그 사이 바뀐 입력 장치와 맞지 않을 수 있다. 새로 만들어 한 번 더 해 본다.
            Log.info("미리 준비한 마이크 엔진으로 시작하지 못해 새로 만듦: \(error.localizedDescription)")
            try startEngine(onBuffer: onBuffer, onLevel: onLevel, requestedAt: requestedAt)
        }
    }

    private func startEngine(
        onBuffer: @escaping (AVAudioPCMBuffer) -> Void,
        onLevel: @escaping (Float) -> Void,
        requestedAt: TimeInterval
    ) throws {
        // 미리 만들어 둔 뒤에 입력 장치가 바뀌었으면(에어팟이 그 사이 연결된 경우 등) 그 엔진은 쓰지 않는다.
        if engine != nil, engineDevice != Self.defaultInputDevice() {
            Log.info("입력 장치가 바뀌어 마이크 엔진을 새로 만듦")
            tearDown()
        }
        if engine == nil {
            try buildEngine()
        }
        sink.open(onBuffer: onBuffer, onLevel: onLevel, requestedAt: requestedAt)
        do {
            try engine?.start()
        } catch {
            tearDown()
            throw error
        }
        callbacks = (onBuffer, onLevel)
        isRunning = true
    }

    /// 엔진이 쓰던 입력 장치나 그 형식이 바뀌었다. 엔진은 이때 스스로 멈춘다.
    private func inputConfigurationChanged() {
        guard isRunning, let callbacks else {
            // 미리 만들어 두기만 한 엔진이다. 버리면 켤 때 새로 만든다.
            tearDown()
            return
        }
        tearDown()
        guard restartCount < Self.maximumRestarts else {
            Log.error("입력 장치가 계속 바뀌어 마이크를 다시 켜지 않음")
            return
        }
        restartCount += 1
        do {
            try startEngine(
                onBuffer: callbacks.onBuffer,
                onLevel: callbacks.onLevel,
                requestedAt: ProcessInfo.processInfo.systemUptime
            )
            Log.info("입력 장치가 바뀌어 마이크를 다시 켬")
        } catch {
            Log.error("입력 장치가 바뀐 뒤 마이크를 다시 켜지 못함: \(error.localizedDescription)")
        }
    }

    /// 바로 끈다. 아직 넘어오지 않은 끝부분(최대 0.1초)은 버려진다.
    func stop() {
        discardPrepared?.cancel()
        tearDown()
    }

    /// 마이크를 켜 달라고 한 때부터 첫 소리가 잡히기까지 걸린 시간. 이만큼의 앞부분은 녹음되지 않는다.
    var firstSoundDelay: TimeInterval? {
        sink.firstSoundDelay
    }

    /// `instant`까지 마이크에 들어온 소리를 다 받은 뒤에 끈다. 다 받았으면 참을 돌려준다.
    @MainActor
    @discardableResult
    func stop(afterCapturing instant: Date) async -> Bool {
        let waitStarted = ProcessInfo.processInfo.systemUptime
        let target = waitStarted - Date().timeIntervalSince(instant)
        // 소리가 넘어오지 않는 경우에도 멈추도록 상한을 둔다. 묶음 하나(0.1초)와 여유.
        let giveUp = max(waitStarted, target) + 0.3
        while isRunning, sink.capturedThrough < target, ProcessInfo.processInfo.systemUptime < giveUp {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let waited = Int((ProcessInfo.processInfo.systemUptime - waitStarted) * 1000)
        let complete = sink.capturedThrough >= target
        if complete {
            Log.info("마이크 끔: 끝부분을 받느라 \(waited)ms 기다림")
        } else {
            Log.error("마이크 끔: 끝부분이 \(waited)ms를 기다려도 넘어오지 않음")
        }
        stop()
        return complete
    }

    private func tearDown() {
        sink.close()
        testPlaybackStopped?.withLock { $0 = true }
        testPlaybackStopped = nil
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        engineDevice = nil
        callbacks = nil
        isRunning = false
    }

    /// 엔진을 만들어 탭을 걸고 켤 준비를 마친다. 마이크는 켜지 않는다.
    private func buildEngine() throws {
        let device = Self.defaultInputDevice()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CaptureError.noInputDevice
        }
        let sink = Sink()
        input.installTap(onBus: 0, bufferSize: AudioFileFeeder.chunkFrames, format: format) { buffer, when in
            let duration = Double(buffer.frameLength) / format.sampleRate
            let start = when.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: when.hostTime)
                : ProcessInfo.processInfo.systemUptime - duration
            sink.deliver(buffer, endingAt: start + duration)
        }
        engine.prepare()
        self.engine = engine
        self.sink = sink
        engineDevice = device
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self, weak engine] _ in
            guard let self, let engine, self.engine === engine else { return }
            self.inputConfigurationChanged()
        }
    }

    private static var testAudioFile: URL? {
        guard let path = testAudioPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private static func defaultInputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr ? device : nil
    }

    private static func defaultInputIsBluetooth() -> Bool {
        guard let device = defaultInputDevice() else { return false }
        var transport = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else {
            return false
        }
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    /// 첫 채널의 평균 음량을 0~1로 바꾼다. -50dB 이하는 0, 0dB는 1.
    fileprivate static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let rms = vDSP.rootMeanSquare(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        guard rms > 0 else { return 0 }
        return max(0, min(1, (20 * log10(rms) + 50) / 50))
    }
}

/// 오디오 스레드가 넘겨주는 버퍼를 받아 듣는 쪽에 전한다. 시각은 모두 `systemUptime` 기준(초)이다.
private final class Sink: @unchecked Sendable {
    private let lock = NSLock()
    private var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    private var onLevel: ((Float) -> Void)?
    private var captured: TimeInterval = 0
    private var lastLevelReport: TimeInterval = 0
    /// 마이크를 켜 달라고 한 시각. 첫 버퍼가 오면 그때까지 걸린 시간을 기록하고 비운다.
    private var requestedAt: TimeInterval?
    private var startDelay: TimeInterval?

    var firstSoundDelay: TimeInterval? {
        lock.withLock { startDelay }
    }

    /// 지금까지 넘어온 소리의 끝 시각.
    var capturedThrough: TimeInterval {
        lock.withLock { captured }
    }

    func open(onBuffer: @escaping (AVAudioPCMBuffer) -> Void, onLevel: @escaping (Float) -> Void, requestedAt: TimeInterval?) {
        lock.withLock {
            self.onBuffer = onBuffer
            self.onLevel = onLevel
            self.requestedAt = requestedAt
            startDelay = nil
        }
    }

    /// 더 넘어올 소리가 없다고 표시한다.
    func finish() {
        lock.withLock { captured = .infinity }
    }

    func close() {
        lock.withLock {
            onBuffer = nil
            onLevel = nil
        }
    }

    func deliver(_ buffer: AVAudioPCMBuffer, endingAt end: TimeInterval) {
        let (onBuffer, onLevel, startDelay) = lock.withLock { () -> (((AVAudioPCMBuffer) -> Void)?, ((Float) -> Void)?, TimeInterval?) in
            captured = max(captured, end)
            let reportLevel = end - lastLevelReport >= 0.05
            if reportLevel {
                lastLevelReport = end
            }
            let duration = Double(buffer.frameLength) / buffer.format.sampleRate
            let startDelay = requestedAt.map { end - duration - $0 }
            if let startDelay {
                self.startDelay = startDelay
            }
            requestedAt = nil
            return (self.onBuffer, reportLevel ? self.onLevel : nil, startDelay)
        }
        onBuffer?(buffer)
        onLevel?(AudioCapture.level(of: buffer))
        if let startDelay {
            // 이만큼의 앞부분은 녹음되지 않는다.
            Log.info("마이크 켜짐: 첫 소리까지 \(Int(startDelay * 1000))ms")
        }
    }
}

/// 오디오 파일을 마이크 입력과 같은 크기의 조각으로 나눠 차례로 넘긴다(시험용).
enum AudioFileFeeder {
    static let chunkFrames: AVAudioFrameCount = 2048

    /// 호출한 스레드를 막는다. 파일 길이(초)를 돌려준다.
    /// - Parameters:
    ///   - realtime: 실제 재생 속도에 맞춰 넘긴다. 끄면 한꺼번에 넘긴다.
    ///   - shouldStop: 참을 돌려주면 남은 부분을 넘기지 않고 끝낸다.
    @discardableResult
    static func feed(
        _ url: URL,
        realtime: Bool,
        shouldStop: () -> Bool = { false },
        onBuffer: (AVAudioPCMBuffer) -> Void
    ) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        while !shouldStop(), file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else { break }
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            onBuffer(buffer)
            if realtime {
                Thread.sleep(forTimeInterval: Double(buffer.frameLength) / format.sampleRate)
            }
        }
        return Double(file.length) / format.sampleRate
    }
}
