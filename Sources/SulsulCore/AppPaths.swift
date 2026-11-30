import Foundation

/// 앱이 쓰는 파일 위치.
public enum AppPaths {
    public static let bundleIdentifier = "dev.sulsul.Sulsul"
    /// 이름이 "말글(Malgeul)"이던 때의 식별자(최근 것부터). 그때의 설정을 옮겨 오는 데만 쓴다.
    public static let legacyBundleIdentifiers = ["dev.malgeul.Malgeul", "dev.mal.Mal"]

    /// ~/Library
    public static var libraryDirectory: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    }

    /// ~/Library/Application Support/Sulsul
    public static var supportDirectory: URL {
        ensureDirectory(libraryDirectory.appendingPathComponent("Application Support/Sulsul", isDirectory: true))
    }

    /// 개인 사전. 설정 창에서 편집하거나 파일을 직접 고칠 수 있다. 형식은 `DictionaryCSV` 참고.
    public static var dictionaryFile: URL {
        supportDirectory.appendingPathComponent("dictionary.csv")
    }

    /// 최근에 넣은 글. 앱을 다시 켜도 "최근 결과"가 남도록 보관한다.
    public static var historyFile: URL {
        supportDirectory.appendingPathComponent("history.json")
    }

    /// claude를 실행할 빈 폴더. 프로젝트 설정이나 CLAUDE.md가 섞이지 않게 한다.
    public static var claudeWorkingDirectory: URL {
        ensureDirectory(supportDirectory.appendingPathComponent("claude-cwd", isDirectory: true))
    }

    /// ~/Library/Logs/Sulsul/sulsul.log
    public static var logFile: URL {
        ensureDirectory(libraryDirectory.appendingPathComponent("Logs/Sulsul", isDirectory: true))
            .appendingPathComponent("sulsul.log")
    }

    private static func ensureDirectory(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - 예전 이름에서 옮기기

    /// 이름이 "말글(Malgeul)"이던 때의 자료 폴더(사전, 최근 결과)와 로그를 지금 이름의 자리로 옮긴다.
    /// 앱이 켜질 때 다른 일보다 먼저 부른다. 옮길 것이 없으면 아무 일도 하지 않는다.
    public static func migrateLegacyData(library: URL = AppPaths.libraryDirectory) {
        moveContents(
            of: library.appendingPathComponent("Application Support/Malgeul"),
            to: library.appendingPathComponent("Application Support/Sulsul")
        )
        let logs = library.appendingPathComponent("Logs/Sulsul")
        moveContents(of: library.appendingPathComponent("Logs/Malgeul"), to: logs)
        let fileManager = FileManager.default
        for (old, new) in [("malgeul.log", "sulsul.log"), ("malgeul.old.log", "sulsul.old.log")] {
            let source = logs.appendingPathComponent(old)
            let target = logs.appendingPathComponent(new)
            if fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: target.path) {
                try? fileManager.moveItem(at: source, to: target)
            }
        }
    }

    /// 옛 폴더의 내용을 새 폴더로 옮긴다. 새 폴더에 같은 이름의 파일이 이미 있으면 덮어쓰지 않고 옛 것을 남겨 둔다.
    private static func moveContents(of old: URL, to new: URL) {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: old.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
        if !fileManager.fileExists(atPath: new.path) {
            try? fileManager.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fileManager.moveItem(at: old, to: new)) != nil { return }
        }
        for name in (try? fileManager.contentsOfDirectory(atPath: old.path)) ?? [] {
            let source = old.appendingPathComponent(name)
            let target = new.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: target.path) {
                try? fileManager.moveItem(at: source, to: target)
            } else {
                // 양쪽에 같은 이름의 폴더가 있으면 그 안의 것을 옮긴다.
                moveContents(of: source, to: target)
            }
        }
        // 다 옮겨서 남은 것이 없으면 옛 폴더를 지운다.
        let left = (try? fileManager.contentsOfDirectory(atPath: old.path)) ?? [".?"]
        if left.allSatisfy({ $0 == ".DS_Store" }) {
            try? fileManager.removeItem(at: old)
        }
    }
}
