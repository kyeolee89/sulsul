import Foundation

/// 휴대폰 앱에 넣는 것과 같은 사전·다듬기 지시 동기화 주소(`https://…/dictionary.csv?key=…&secret=…`).
/// Mac은 이 주소를 서버 주소·키·시크릿으로 나눠 키체인에 넣고(`scripts/sync-dictionary.sh setup`), 주고받을 때는 머리글로 보낸다.
/// 주소에 시크릿이 들어 있으므로 기록이나 오류 문구에 적지 않는다.
public struct SyncLink: Equatable, Sendable {
    /// 서버 주소. `/dictionary.csv` 앞까지다.
    public let server: String
    public let key: String
    public let secret: String

    /// 술술 동기화 서버의 사전 주소가 아니면(키·시크릿이 없거나, https가 아니거나, 경로가 `dictionary.csv`로 끝나지 않으면) nil.
    /// 시험용 로컬 서버(`http://localhost`, `http://127.0.0.1`)는 http도 받는다.
    public init?(_ text: String) {
        guard let components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1"].contains(host)),
              components.path.hasSuffix("/dictionary.csv"),
              let key = Self.value("key", in: components),
              let secret = Self.value("secret", in: components)
        else { return nil }
        var base = components
        base.query = nil
        base.fragment = nil
        base.path = String(components.path.dropLast("/dictionary.csv".count))
        guard let server = base.string else { return nil }
        self.server = server
        self.key = key
        self.secret = secret
    }

    /// `setup`에 표준 입력으로 넘기는 세 줄(주소, 키, 시크릿). 명령줄 인자로 넘기면 다른 프로세스가 볼 수 있다.
    public var setupInput: String {
        "\(server)\n\(key)\n\(secret)\n"
    }

    /// 비었거나 줄바꿈·공백이 든 값은 받지 않는다(`setupInput`의 줄이 어긋난다).
    private static func value(_ name: String, in components: URLComponents) -> String? {
        guard let value = components.queryItems?.first(where: { $0.name == name })?.value,
              !value.isEmpty, !value.contains(where: { $0.isWhitespace }) else { return nil }
        return value
    }
}
