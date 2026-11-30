import AVFoundation

/// 마이크가 주는 형식(예: 48kHz)을 음성 분석기가 받는 형식(예: 16kHz)으로 바꾼다.
/// 한 스레드에서만 써야 한다.
final class AudioBufferConverter {
    enum ConversionError: Error {
        case converterUnavailable
        case bufferUnavailable
        case failed(String)
    }

    private var converter: AVAudioConverter?

    func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let inputFormat = buffer.format
        if inputFormat == format {
            // 넘겨받은 버퍼는 재사용될 수 있으므로 사본을 넘긴다.
            return buffer.deepCopy() ?? buffer
        }

        if converter == nil || converter?.inputFormat != inputFormat || converter?.outputFormat != format {
            converter = AVAudioConverter(from: inputFormat, to: format)
            // 앞부분 음질을 조금 내주는 대신 시간 밀림을 없앤다.
            converter?.primeMethod = .none
        }
        guard let converter else { throw ConversionError.converterUnavailable }

        let ratio = format.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw ConversionError.bufferUnavailable
        }

        var conversionError: NSError?
        var consumed = false
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            // 이 블록은 여러 번 불릴 수 있지만 버퍼는 한 번만 내준다.
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error {
            throw ConversionError.failed(conversionError?.localizedDescription ?? "알 수 없는 오류")
        }
        return output
    }
}

extension AVAudioPCMBuffer {
    func deepCopy() -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameLength) else { return nil }
        copy.frameLength = frameLength
        let source = UnsafeMutableAudioBufferListPointer(mutableAudioBufferList)
        let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, destination) {
            guard let fromData = from.mData, let toData = to.mData else { continue }
            memcpy(toData, fromData, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        return copy
    }
}
