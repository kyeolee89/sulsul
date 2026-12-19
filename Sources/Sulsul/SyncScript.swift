import Foundation
import SulsulCore

/// 사전·다듬기 지시 동기화. 앱 묶음에 넣은 `scripts/sync-dictionary.sh`를 실행한다.
/// 마지막 동기화 기록과 충돌 판정을 명령줄(Claude Code가 사전을 고칠 때 쓴다)과 한 곳에서 다루려는 것이다.
/// 주소·키·시크릿은 그 스크립트가 /usr/bin/security 로 키체인에 넣고 읽는다. 앱이 직접 읽으면 키체인 접근 허용 창이 뜬다.
enum SyncScript {
    enum Action {
        /// 마지막 동기화 뒤 이 Mac에서 바뀐 것은 올리고, 아니면 받는다. 양쪽이 다 바뀌었거나,
        /// 처음 동기화하는데 양쪽 내용이 다르면 멈춘다.
        case sync
        /// 이 Mac 것을 올린다. 마지막 동기화 뒤 서버도 바뀌었으면 덮어쓰지 않고 멈춘다.
        case push
        /// 서버 것을 받는다. 마지막 동기화 뒤 이 Mac 도 바뀌었으면 덮어쓰지 않고 멈춘다.
        case pull
        /// 양쪽이 다 바뀌었을 때 서버 것을 받는다. 이 Mac 사전은 dictionary.backup.csv, 스타일 지시는 "이전 값"으로 남는다.
        case takeServer
        /// 양쪽이 다 바뀌었을 때 이 Mac 것을 올린다. 서버는 바로 전 판을 남긴다.
        case keepMac

        var arguments: [String] {
            switch self {
            case .sync: ["sync"]
            case .push: ["push"]
            case .pull: ["pull"]
            case .takeServer: ["pull", "--force"]
            case .keepMac: ["push", "--force"]
            }
        }
    }

    struct Result {
        let status: Int32
        /// 표준 출력의 줄. "사전: 이미 같습니다 (30개 항목)" 같은 결과다.
        let output: [String]
        /// 표준 오류의 줄. 앞의 ✖ 는 뗀다.
        let problems: [String]
        /// 표준 출력 그대로(diff 처럼 줄 앞 공백과 빈 줄이 뜻을 갖는 출력에 쓴다)
        var rawOutput = ""

        var succeeded: Bool { status == 0 }
        /// 이 Mac과 서버가 둘 다 바뀌어 멈췄다(스크립트의 끝 상태 3).
        var conflicted: Bool { status == 3 }
    }

    /// 시험할 때는 `SULSUL_SYNC_SCRIPT`로 다른 스크립트를 쓸 수 있다.
    private static var scriptURL: URL? {
        if let path = ProcessInfo.processInfo.environment["SULSUL_SYNC_SCRIPT"] {
            return URL(fileURLWithPath: path)
        }
        return Bundle.main.url(forResource: "sync-dictionary", withExtension: "sh")
    }

    /// 키체인에 저장된 동기화 주소. 설정하지 않았으면 nil. 시크릿이 들어 있으니 기록에 남기지 않는다.
    static func storedLink() async -> String? {
        let result = await run(["url"])
        guard result.succeeded, let line = result.output.first, !line.isEmpty else { return nil }
        return line
    }

    /// 주소를 키체인에 저장한다. 서버 주소가 바뀌면 마지막 동기화 기록이 지워져, 다음 동기화는 처음 동기화처럼 한다
    /// (양쪽이 같거나 한쪽이 없으면 맞추고, 서로 다르면 멈춘다).
    static func save(_ link: SyncLink) async -> Result {
        await run(["setup"], input: link.setupInput)
    }

    static func perform(_ action: Action) async -> Result {
        await run(action.arguments)
    }

    /// 서버와 이 Mac 의 사전, 다듬기 지시가 어떻게 다른지(아무것도 바꾸지 않는다)
    static func diff() async -> Result {
        await run(["diff"])
    }

    /// 서버와 이 Mac 의 사전, 다듬기 지시 원문(아무것도 바꾸지 않는다). 받지 못했으면 nil 과 까닭
    static func raw() async -> (texts: RawTexts?, result: Result) {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("sulsul-raw-\(UUID().uuidString)")
        defer { try? files.removeItem(at: directory) }
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return (nil, Result(status: 1, output: [], problems: ["임시 폴더를 만들지 못했습니다: \(error.localizedDescription)"]))
        }
        let result = await run(["raw", directory.path])
        guard result.succeeded else { return (nil, result) }
        let text = { (name: String) in
            (try? Data(contentsOf: directory.appendingPathComponent(name))).map { String(decoding: $0, as: UTF8.self) }
        }
        return (RawTexts(pairs: [
            RawPair(title: "사전", server: text("dictionary.server"), local: text("dictionary.local")),
            RawPair(title: "다듬기 지시", server: text("style.server"), local: text("style.local"), localNote: "이 Mac 은 기본 다듬기 지시를 씁니다"),
        ]), result)
    }

    /// 마지막으로 서버와 주고받은 때. 스크립트가 남기는 기록 파일의 수정 시각이다.
    static func lastSync() -> Date? {
        let directory = ProcessInfo.processInfo.environment["SULSUL_SUPPORT_DIR"].map { URL(fileURLWithPath: $0) }
            ?? AppPaths.supportDirectory
        return ["dictionary.sync", "style.sync"]
            .compactMap { name in
                (try? FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(name).path))?[.modificationDate] as? Date
            }
            .max()
    }

    private static func run(_ arguments: [String], input: String? = nil) async -> Result {
        guard let script = scriptURL else {
            return Result(status: 127, output: [], problems: ["동기화 스크립트를 찾지 못했습니다. 술술을 다시 설치해 주세요."])
        }
        return await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script.path] + arguments
            var environment = ProcessInfo.processInfo.environment
            // 사용자가 깐 다른 판의 grep·sed 등이 끼지 않게 시스템 명령만 쓴다.
            environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
            // 멈췄을 때 명령줄 안내(push --force 등) 대신 설정 창의 단추를 쓰게 한다.
            environment["SULSUL_SYNC_FROM_APP"] = "1"
            process.environment = environment
            let output = Pipe()
            let errors = Pipe()
            let stdin = Pipe()
            process.standardOutput = output
            process.standardError = errors
            process.standardInput = stdin
            do {
                try process.run()
            } catch {
                return Result(status: 126, output: [], problems: ["동기화 스크립트를 실행하지 못했습니다: \(error.localizedDescription)"])
            }
            if let input {
                stdin.fileHandleForWriting.write(Data(input.utf8))
            }
            try? stdin.fileHandleForWriting.close()
            // 스크립트가 내는 글은 몇 줄뿐이라 출력과 오류를 차례로 읽어도 막히지 않는다.
            let outputData = output.fileHandleForReading.readDataToEndOfFile()
            let errorData = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return Result(
                status: process.terminationStatus,
                output: lines(outputData),
                problems: lines(errorData).map { $0.hasPrefix("✖ ") ? String($0.dropFirst(2)) : $0 },
                rawOutput: String(decoding: outputData, as: UTF8.self)
            )
        }.value
    }

    private static func lines(_ data: Data) -> [String] {
        String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
