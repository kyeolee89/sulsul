import Foundation
import os

/// 통합 로그와 파일(~/Library/Logs/Sulsul/sulsul.log)에 함께 남긴다.
/// 받아쓴 내용은 호출하는 쪽에서 명시적으로 넘길 때만 기록된다.
public enum Log {
    private static let logger = Logger(subsystem: AppPaths.bundleIdentifier, category: "app")
    private static let queue = DispatchQueue(label: "dev.sulsul.log")
    private static let maxBytes: UInt64 = 1_000_000

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    public static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
        append("INFO", message)
    }

    public static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
        append("ERROR", message)
    }

    private static let fileOutput = OSAllocatedUnfairLock(initialState: false)

    /// 파일에도 남기기 시작한다. 앱이 켜질 때 한 번 부른다.
    /// 부르지 않은 프로세스(단위 테스트 등)의 기록은 통합 로그에만 남고 실제 로그 파일에 섞이지 않는다.
    public static func enableFileOutput() {
        fileOutput.withLock { $0 = true }
    }

    private static func append(_ level: String, _ message: String) {
        guard fileOutput.withLock({ $0 }) else { return }
        let date = Date()
        queue.async {
            let line = "\(formatter.string(from: date)) [\(level)] \(message)\n"
            let url = AppPaths.logFile
            let fileManager = FileManager.default
            if let attributes = try? fileManager.attributesOfItem(atPath: url.path),
               let size = attributes[.size] as? UInt64, size > maxBytes {
                let previous = url.deletingLastPathComponent().appendingPathComponent("sulsul.old.log")
                try? fileManager.removeItem(at: previous)
                try? fileManager.moveItem(at: url, to: previous)
            }
            if !fileManager.fileExists(atPath: url.path) {
                fileManager.createFile(atPath: url.path, contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }
}
