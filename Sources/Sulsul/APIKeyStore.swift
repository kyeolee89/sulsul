import Foundation
import SulsulCore

/// Claude API 키를 로그인 키체인에 둔다. 설정 파일이나 로그에는 남기지 않는다.
///
/// 동기화 주소(`SyncScript`)처럼 /usr/bin/security 로 넣고 읽는다. 이 앱은 임시 서명이라 빌드할 때마다 서명이 달라져,
/// 앱이 직접 읽으면 다시 설치할 때마다 키체인 접근 허용 창이 뜬다.
enum APIKeyStore {
    private static let service = "sulsul-claude-api-key"
    private static let account = "default"
    /// 그런 항목이 없을 때의 끝 상태(errSecItemNotFound).
    private static let notFound: Int32 = 44

    /// 저장된 키. 없거나 읽지 못하면 nil.
    static func load() async -> String? {
        let (status, output) = await run(["find-generic-password", "-s", service, "-a", account, "-w"])
        guard status == 0 else {
            if status != notFound { Log.error("키체인에서 API 키를 읽지 못함 (상태 \(status))") }
            return nil
        }
        return ClaudeAPIKey.normalized(output)
    }

    /// 키를 저장한다. 있던 키는 새 키로 바뀐다. 다시 읽어 같은지까지 본다.
    static func save(_ key: String) async -> Bool {
        // 글자 종류를 확인한 키만 명령에 넣는다(따옴표나 줄바꿈이 끼면 다른 명령이 될 수 있다).
        guard let key = ClaudeAPIKey.normalized(key) else { return false }
        // 명령줄 인자는 다른 프로세스가 볼 수 있으므로, 키가 든 명령은 표준 입력으로 넘긴다(-i).
        let command = "add-generic-password -U -s \"\(service)\" -a \"\(account)\" -l \"술술 Claude API 키\" -w \"\(key)\"\n"
        let (status, _) = await run(["-i"], input: command)
        guard status == 0, await load() == key else {
            Log.error("키체인에 API 키를 저장하지 못함 (상태 \(status))")
            return false
        }
        return true
    }

    /// 키를 지운다. 원래 없었어도 성공으로 본다.
    static func delete() async -> Bool {
        let (status, _) = await run(["delete-generic-password", "-s", service, "-a", account])
        guard status == 0 || status == notFound else {
            Log.error("키체인에서 API 키를 지우지 못함 (상태 \(status))")
            return false
        }
        return true
    }

    private static func run(_ arguments: [String], input: String? = nil) async -> (status: Int32, output: String) {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            process.arguments = arguments
            let output = Pipe()
            let stdin = Pipe()
            process.standardOutput = output
            // 오류 문구에 명령이 되풀이될 수 있어 읽지도 남기지도 않는다. 끝 상태로만 판단한다.
            process.standardError = FileHandle.nullDevice
            process.standardInput = stdin
            do {
                try process.run()
            } catch {
                return (126, "")
            }
            if let input {
                try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            }
            try? stdin.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}
