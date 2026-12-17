import Foundation

/// 설정에 적힌 Claude 로그인(설정 폴더) 목록.
/// 앞의 것부터 쓰고, 사용 한도에 걸리거나 로그인이 만료된 것은 한동안 건너뛴다.
public struct ClaudeAccounts: Sendable, Equatable {
    /// CLAUDE_CONFIG_DIR 값들. 빈 문자열은 기본 프로필(~/.claude)이다.
    public let directories: [String]

    /// 설정 창의 "Claude 설정 폴더"에 적은 글에서 목록을 뽑는다.
    /// 여러 개면 `;`나 줄바꿈으로 나눈다. 비어 있으면 기본 프로필 하나다.
    public init(setting: String) {
        var seen = Set<String>()
        let parts = setting
            .split(whereSeparator: { $0 == ";" || $0.isNewline })
            .map { Self.normalized(String($0)) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        directories = parts.isEmpty ? [""] : parts
    }

    /// 같은 폴더를 같은 글자로 적는다: 앞뒤 공백과 끝의 `/`를 떼고 `~`를 푼다. 빈 문자열(기본 프로필)은 그대로 둔다.
    public static func normalized(_ directory: String) -> String {
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return ((trimmed as NSString).expandingTildeInPath as NSString).standardizingPath
    }

    /// 다듬을 때 써 볼 로그인의 순서.
    /// 고른 로그인(설정에 적힌 것)이 먼저고, `fallback`이 켜져 있으면 이 Mac에서 찾은 나머지 로그인이 뒤따른다.
    public static func order(selected setting: String, found: [String], fallback: Bool) -> [String] {
        var directories = ClaudeAccounts(setting: setting).directories
        if fallback {
            for directory in found.map(normalized) where !directories.contains(directory) {
                directories.append(directory)
            }
        }
        return directories
    }
}

/// 이 Mac에서 찾은 Claude 로그인 하나.
public struct ClaudeLogin: Equatable, Sendable, Identifiable {
    /// CLAUDE_CONFIG_DIR 값. 빈 문자열은 기본 프로필(~/.claude)이다.
    public let directory: String
    public let email: String?
    public let organization: String?

    public var id: String { directory }

    /// 메뉴와 설정 창에 보일 이름: 조직과 이메일, 그리고 어디의 로그인인지.
    /// 같은 계정으로 기본 프로필과 Orca에 따로 로그인해 둔 경우가 있어, 어디 것인지 함께 보여 준다.
    public var title: String {
        let parts = [organization, email].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? source : parts.joined(separator: " · ") + " — " + source
    }

    /// 어디의 로그인인지.
    public var source: String {
        if directory.isEmpty { return "기본 로그인 (~/.claude)" }
        if directory.contains("/orca/claude-profiles/") { return "Orca" }
        return (directory as NSString).abbreviatingWithTildeInPath
    }

    /// Claude Code가 그 설정 폴더에 적어 둔 계정 정보를 읽는다. 로그인한 적이 없으면 이름 없이 돌려준다.
    public init(directory: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.directory = ClaudeAccounts.normalized(directory)
        let account = (try? Data(contentsOf: ClaudeLogins.accountFile(for: self.directory, home: home)))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            .flatMap { $0["oauthAccount"] as? [String: Any] }
        email = account?["emailAddress"] as? String
        organization = account?["organizationName"] as? String
    }
}

/// 이 Mac에 있는 Claude 로그인을 찾는다.
///
/// - 기본 프로필(`~/.claude`)
/// - Orca가 계정마다 따로 만들어 두는 설정 폴더(`~/Library/Application Support/orca/claude-profiles/<계정>/home`).
///   Orca에서 여러 Claude 계정을 바꿔 가며 쓸 때 계정 하나가 폴더 하나다.
public enum ClaudeLogins {
    /// 찾은 로그인의 설정 폴더. 최근에 쓴 것이 앞에 온다. 파일 내용은 읽지 않아 빠르다.
    public static func directories(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        let fileManager = FileManager.default
        var candidates = [""]
        let orca = home.appendingPathComponent("Library/Application Support/orca/claude-profiles")
        for name in (try? fileManager.contentsOfDirectory(atPath: orca.path)) ?? [] {
            candidates.append(ClaudeAccounts.normalized(orca.appendingPathComponent(name).appendingPathComponent("home").path))
        }
        // Claude Code는 실행할 때마다 계정 정보 파일을 고쳐 쓴다. 그 시각으로 최근에 쓴 로그인을 가린다.
        let dated = candidates.compactMap { directory -> (directory: String, used: Date)? in
            let attributes = try? fileManager.attributesOfItem(atPath: accountFile(for: directory, home: home).path)
            return (attributes?[.modificationDate] as? Date).map { (directory, $0) }
        }
        return dated.sorted { $0.used > $1.used }.map(\.directory)
    }

    /// 찾은 로그인을 이름과 함께 돌려준다. 메뉴에 보이기 좋게 이름 순으로 늘어놓는다.
    public static func discover(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [ClaudeLogin] {
        directories(home: home)
            .map { ClaudeLogin(directory: $0, home: home) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// 고를 수 있는 로그인 목록. 지금 고른 것이 찾은 목록에 없으면(직접 적은 폴더) 맨 앞에 넣는다.
    public static func choices(selected: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [ClaudeLogin] {
        let found = discover(home: home)
        let selected = ClaudeAccounts.normalized(selected)
        return found.contains { $0.directory == selected } ? found : [ClaudeLogin(directory: selected, home: home)] + found
    }

    /// Claude Code가 계정 정보를 적어 두는 파일. 기본 프로필은 홈 폴더에, 그 밖에는 설정 폴더 안에 둔다.
    static func accountFile(for directory: String, home: URL) -> URL {
        directory.isEmpty
            ? home.appendingPathComponent(".claude.json")
            : URL(fileURLWithPath: directory).appendingPathComponent(".claude.json")
    }
}

/// 어떤 로그인을 언제까지 건너뛸지 기억한다. 앱이 켜져 있는 동안만 유지된다.
final class AccountAvailability: @unchecked Sendable {
    static let shared = AccountAvailability()

    private let lock = NSLock()
    private var unavailableUntil: [String: Date] = [:]

    /// 시도할 로그인의 순서(목록에서의 위치). 쓸 수 있는 것을 목록 순서대로 돌려준다.
    /// 모두 건너뛰는 중이면, 가장 먼저 풀리는 것 하나만 돌려준다.
    func order(_ directories: [String], now: Date = Date()) -> [Int] {
        lock.withLock {
            let available = directories.indices.filter { (unavailableUntil[directories[$0]] ?? .distantPast) <= now }
            if !available.isEmpty { return available }
            let soonest = directories.indices.min {
                (unavailableUntil[directories[$0]] ?? .distantPast) < (unavailableUntil[directories[$1]] ?? .distantPast)
            }
            return [soonest ?? 0]
        }
    }

    func markUnavailable(_ directory: String, until date: Date) {
        lock.withLock { unavailableUntil[directory] = date }
    }

    /// 그 로그인을 건너뛰는 중이면 언제까지인지.
    func skippedUntil(_ directory: String, now: Date = Date()) -> Date? {
        lock.withLock { unavailableUntil[directory].flatMap { $0 > now ? $0 : nil } }
    }

    /// 그 오류가 난 로그인을 언제 다시 써 볼지 정한다.
    static func retryDate(after error: PolishError, now: Date = Date()) -> Date {
        switch error {
        case .usageLimit(let detail):
            // 풀리는 시각을 알아냈으면 그때까지, 아니면 잠깐 뒤에 다시 써 본다.
            return resetDate(in: detail, now: now) ?? now.addingTimeInterval(15 * 60)
        default:
            // 로그인 만료 등. 다시 로그인하기 전에는 계속 실패하지만, 로그인했을 때 알아채도록 가끔 다시 써 본다.
            return now.addingTimeInterval(30 * 60)
        }
    }

    /// 사용 한도 안내에서 풀리는 시각을 읽는다. 예: "You've hit your 5-hour limit · resets 8:20pm (Asia/Seoul)"
    /// 날짜까지 적힌 안내("resets Dec 3, 9am")는 시각만 읽으므로 실제보다 이를 수 있다. 그때는 다시 한도 오류를 받고 또 미룬다.
    static func resetDate(in detail: String, now: Date = Date()) -> Date? {
        let pattern = #"resets?\b[^0-9]{0,24}?(\d{1,2})(?::(\d{2}))?\s*(am|pm)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: detail, range: NSRange(detail.startIndex..., in: detail)) else {
            return nil
        }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: detail).map { String(detail[$0]) }
        }
        guard var hour = group(1).flatMap(Int.init), (1...12).contains(hour) else { return nil }
        let minute = group(2).flatMap(Int.init) ?? 0
        let isPM = group(3)?.lowercased() == "pm"
        hour = hour % 12 + (isPM ? 12 : 0)

        var calendar = Calendar(identifier: .gregorian)
        // 안내 끝의 괄호에 시간대가 적혀 있으면 그 시간대로 읽는다.
        if let zoneRange = detail.range(of: #"\(([A-Za-z_]+/[A-Za-z_/]+)\)"#, options: .regularExpression),
           let zone = TimeZone(identifier: String(detail[zoneRange].dropFirst().dropLast())) {
            calendar.timeZone = zone
        }
        let time = DateComponents(hour: hour, minute: minute)
        // 한도가 풀린 직후에 쓰도록 조금 여유를 둔다.
        return calendar.nextDate(after: now, matching: time, matchingPolicy: .nextTime)?.addingTimeInterval(60)
    }
}

/// 로그인 여러 개를 차례로 써 본다. 앞의 로그인이 사용 한도에 걸렸거나 만료됐으면 다음 로그인으로 넘어간다.
///
/// 처음에는 쓸 수 있는 첫 로그인의 프로세스만 미리 띄운다. 넘어가야 할 때는 다음 로그인의 프로세스를 그때 띄우므로
/// 그 한 번은 1초쯤 더 걸리고, 그 뒤로는 걸린 로그인을 풀릴 때까지 건너뛰어 처음부터 다음 로그인을 쓴다.
final class FailoverSession: PolishSession, @unchecked Sendable {
    /// 목록의 `account`번째 로그인으로 다듬기 한 번을 준비한다. `isLast`는 더 넘어갈 로그인이 없다는 뜻이다.
    typealias Factory = @Sendable (_ account: Int, _ isLast: Bool) -> PolishSession

    private let directories: [String]
    private let availability: AccountAvailability
    private let makeSession: Factory
    private let order: [Int]

    private let lock = NSLock()
    private var current: PolishSession
    private var cancelled = false

    init(directories: [String], availability: AccountAvailability = .shared, makeSession: @escaping Factory) {
        self.directories = directories
        self.availability = availability
        self.makeSession = makeSession
        order = availability.order(directories)
        current = makeSession(order[0], order.count == 1)
    }

    func run(transcript: String) async throws -> PolishResult {
        let started = Date()
        var firstError: PolishError?
        for (position, account) in order.enumerated() {
            let session: PolishSession
            if position == 0 {
                session = lock.withLock { current }
            } else {
                session = makeSession(account, position == order.count - 1)
                let stop = lock.withLock { () -> Bool in
                    if cancelled { return true }
                    current = session
                    return false
                }
                if stop {
                    session.cancel()
                    throw PolishError.cancelled
                }
            }
            do {
                let result = try await session.run(transcript: transcript)
                return PolishResult(
                    text: result.text,
                    totalMilliseconds: started.elapsedMilliseconds,
                    apiMilliseconds: result.apiMilliseconds,
                    outputTokens: result.outputTokens,
                    usedBackup: result.usedBackup,
                    account: account
                )
            } catch let error as PolishError {
                guard Self.shouldTryNextAccount(after: error) else { throw error }
                let retry = AccountAvailability.retryDate(after: error)
                availability.markUnavailable(directories[account], until: retry)
                Log.info("Claude 로그인 \(account + 1)번째: \(error.localizedDescription). \(Self.clock.string(from: retry))까지 건너뜀")
                firstError = firstError ?? error
            }
        }
        throw firstError ?? PolishError.failed("쓸 수 있는 Claude 로그인이 없습니다")
    }

    func cancel() {
        let session = lock.withLock { () -> PolishSession in
            cancelled = true
            return current
        }
        session.cancel()
    }

    /// 다른 로그인으로는 될 수 있는 오류인지.
    private static func shouldTryNextAccount(after error: PolishError) -> Bool {
        switch error {
        case .usageLimit, .authentication: return true
        case .claudeNotFound, .invalidAPIKey, .timeout, .cancelled, .failed: return false
        }
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}
