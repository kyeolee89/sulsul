import Foundation
import Testing
@testable import SulsulCore

@Suite("여러 로그인")
struct ClaudeAccountsTests {
    private var seoul: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    @Test("설정에 적은 글에서 폴더 목록을 뽑는다")
    func parsesSetting() {
        #expect(ClaudeAccounts(setting: "").directories == [""])
        #expect(ClaudeAccounts(setting: "  ").directories == [""])
        #expect(ClaudeAccounts(setting: "/tmp/Application Support/a/home").directories == ["/tmp/Application Support/a/home"])
        let home = NSHomeDirectory()
        #expect(ClaudeAccounts(setting: "~/a ; ~/b/\n~/a;").directories == [home + "/a", home + "/b"])
    }

    @Test("사용 한도 안내에서 풀리는 시각을 읽는다")
    func readsResetTime() throws {
        let now = try #require(seoul.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 18, minute: 39)))
        let evening = try #require(AccountAvailability.resetDate(
            in: "You've hit your 5-hour limit · resets 8:20pm (Asia/Seoul)", now: now
        ))
        #expect(seoul.dateComponents([.day, .hour, .minute], from: evening) == DateComponents(day: 30, hour: 20, minute: 21))
        // 이미 지난 시각이면 다음 날로 읽는다.
        let morning = try #require(AccountAvailability.resetDate(in: "Your limit will reset at 3am (Asia/Seoul)", now: now))
        #expect(seoul.dateComponents([.month, .day, .hour], from: morning) == DateComponents(month: 12, day: 1, hour: 3))
        #expect(AccountAvailability.resetDate(in: "Rate limit reached", now: now) == nil)
    }

    @Test("풀리는 시각을 모르면 잠깐 뒤에 다시 써 본다")
    func fallsBackToShortRetry() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(AccountAvailability.retryDate(after: .usageLimit("usage limit reached"), now: now) == now.addingTimeInterval(15 * 60))
        #expect(AccountAvailability.retryDate(after: .authentication("expired"), now: now) == now.addingTimeInterval(30 * 60))
    }

    @Test("건너뛰는 로그인은 순서에서 빠지고, 모두 건너뛰는 중이면 가장 먼저 풀리는 것만 남는다")
    func ordersAvailableAccounts() {
        let availability = AccountAvailability()
        let now = Date()
        #expect(availability.order(["a", "b", "c"], now: now) == [0, 1, 2])
        availability.markUnavailable("a", until: now.addingTimeInterval(600))
        #expect(availability.order(["a", "b", "c"], now: now) == [1, 2])
        // 시간이 지나면 다시 앞의 로그인부터 쓴다.
        #expect(availability.order(["a", "b", "c"], now: now.addingTimeInterval(601)) == [0, 1, 2])
        availability.markUnavailable("b", until: now.addingTimeInterval(300))
        availability.markUnavailable("c", until: now.addingTimeInterval(900))
        #expect(availability.order(["a", "b", "c"], now: now) == [1])
    }
}

@Suite("로그인 찾기")
struct ClaudeLoginsTests {
    /// 계정 정보 파일을 만든다. `age`는 마지막으로 쓴 지 몇 초 지났는지.
    private func writeAccount(_ url: URL, email: String?, organization: String?, age: TimeInterval) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var object: [String: Any] = ["numStartups": 3]
        if let email {
            object["oauthAccount"] = ["emailAddress": email, "organizationName": organization as Any]
        }
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    /// 기본 로그인 하나와 Orca가 만든 계정 폴더 둘(그리고 로그인한 적 없는 빈 폴더 하나)이 있는 홈 폴더.
    private func makeHome() throws -> (home: URL, teamA: String, teamB: String) {
        let home = try makeTemporaryDirectory()
        let profiles = home.appendingPathComponent("Library/Application Support/orca/claude-profiles")
        let teamA = profiles.appendingPathComponent("aaaa/home")
        let teamB = profiles.appendingPathComponent("bbbb/home")
        try writeAccount(home.appendingPathComponent(".claude.json"), email: "me@example.com", organization: nil, age: 3000)
        try writeAccount(teamA.appendingPathComponent(".claude.json"), email: "me@example.com", organization: "Team A", age: 2000)
        try writeAccount(teamB.appendingPathComponent(".claude.json"), email: "me@example.com", organization: "Team B", age: 1000)
        try FileManager.default.createDirectory(at: profiles.appendingPathComponent("cccc/home"), withIntermediateDirectories: true)
        return (home, ClaudeAccounts.normalized(teamA.path), ClaudeAccounts.normalized(teamB.path))
    }

    @Test("기본 로그인과 Orca가 계정마다 만든 폴더를 찾는다. 최근에 쓴 것이 앞에 온다")
    func findsLogins() throws {
        let (home, teamA, teamB) = try makeHome()
        #expect(ClaudeLogins.directories(home: home) == [teamB, teamA, ""])
    }

    @Test("계정 이름은 조직과 이메일로 보여 주고, 이름 순으로 늘어놓는다")
    func labelsLogins() throws {
        let (home, teamA, _) = try makeHome()
        let logins = ClaudeLogins.discover(home: home)
        #expect(logins.map(\.title) == [
            "me@example.com — 기본 로그인 (~/.claude)", "Team A · me@example.com — Orca", "Team B · me@example.com — Orca",
        ])
        #expect(logins[1].directory == teamA)
        // 로그인한 적 없는 폴더는 이름 대신 위치를 보여 준다.
        #expect(ClaudeLogin(directory: "", home: try makeTemporaryDirectory()).title == "기본 로그인 (~/.claude)")
    }

    @Test("직접 적은 폴더가 찾은 목록에 없으면 고를 수 있는 목록 맨 앞에 넣는다")
    func includesCustomSelection() throws {
        let (home, teamA, _) = try makeHome()
        #expect(ClaudeLogins.choices(selected: teamA, home: home).count == 3)
        let custom = ClaudeLogins.choices(selected: "/opt/claude-other", home: home)
        #expect(custom.count == 4)
        #expect(custom[0].directory == "/opt/claude-other")
    }

    @Test("써 볼 순서는 고른 로그인이 먼저고, 자동 전환을 켜면 찾은 나머지가 뒤따른다")
    func ordersSelectedFirst() throws {
        let (home, teamA, teamB) = try makeHome()
        let found = ClaudeLogins.directories(home: home)
        #expect(ClaudeAccounts.order(selected: teamA, found: found, fallback: false) == [teamA])
        #expect(ClaudeAccounts.order(selected: teamA, found: found, fallback: true) == [teamA, teamB, ""])
        #expect(ClaudeAccounts.order(selected: "", found: found, fallback: true) == ["", teamB, teamA])
        // 끝의 "/"처럼 적는 방식만 다른 같은 폴더는 한 번만 넣는다.
        #expect(ClaudeAccounts.order(selected: teamA + "/", found: found, fallback: true) == [teamA, teamB, ""])
    }
}

@Suite("로그인 전환")
struct FailoverSessionTests {
    /// 로그인마다 정해진 결과를 내는 가짜 다듬기를 만들어 주고, 어느 로그인의 것을 만들었는지 적어 둔다.
    private final class Accounts: @unchecked Sendable {
        let availability = AccountAvailability()
        private let outcomes: [Result<String, PolishError>]
        private let lock = NSLock()
        private var made: [(account: Int, isLast: Bool)] = []

        init(_ outcomes: [Result<String, PolishError>]) {
            self.outcomes = outcomes
        }

        var created: [Int] { lock.withLock { made.map(\.account) } }
        var lastFlags: [Bool] { lock.withLock { made.map(\.isLast) } }

        func session() -> FailoverSession {
            FailoverSession(directories: outcomes.indices.map { "login-\($0)" }, availability: availability) { [self] account, isLast in
                lock.withLock { made.append((account, isLast)) }
                return StubSession(outcome: outcomes[account])
            }
        }
    }

    @Test("첫 로그인이 되면 그것만 쓴다")
    func usesFirstAccount() async throws {
        let accounts = Accounts([.success("첫 로그인 결과"), .success("둘째 로그인 결과")])
        let result = try await accounts.session().run(transcript: "원문")
        #expect(result.text == "첫 로그인 결과")
        #expect(result.account == 0)
        #expect(accounts.created == [0])
        // 넘어갈 로그인이 남아 있다는 것을 알려 준다.
        #expect(accounts.lastFlags == [false])
    }

    @Test("첫 로그인이 한도에 걸리면 다음 로그인으로 다듬고, 그 뒤로는 처음부터 다음 로그인을 쓴다")
    func failsOverOnUsageLimit() async throws {
        let accounts = Accounts([.failure(.usageLimit("hit your limit")), .success("둘째 로그인 결과")])
        let result = try await accounts.session().run(transcript: "원문")
        #expect(result.text == "둘째 로그인 결과")
        #expect(result.account == 1)
        #expect(accounts.created == [0, 1])
        #expect(accounts.lastFlags == [false, true])

        // 다음 받아쓰기: 걸린 로그인의 프로세스는 띄우지도 않는다.
        let next = try await accounts.session().run(transcript: "원문")
        #expect(next.account == 1)
        #expect(accounts.created == [0, 1, 1])
    }

    @Test("로그인이 만료된 경우에도 다음 로그인으로 넘어간다")
    func failsOverOnExpiredLogin() async throws {
        let accounts = Accounts([.failure(.authentication("expired")), .success("둘째 로그인 결과")])
        let result = try await accounts.session().run(transcript: "원문")
        #expect(result.account == 1)
    }

    @Test("모든 로그인이 한도에 걸렸으면 첫 로그인의 오류를 알리고, 다음에는 하나만 써 본다")
    func reportsWhenAllAccountsAreLimited() async {
        let accounts = Accounts([.failure(.usageLimit("first")), .failure(.usageLimit("second"))])
        await #expect(throws: PolishError.usageLimit("first")) {
            try await accounts.session().run(transcript: "원문")
        }
        #expect(accounts.created == [0, 1])
        await #expect(throws: PolishError.self) {
            try await accounts.session().run(transcript: "원문")
        }
        #expect(accounts.created.count == 3)
    }

    @Test("그 밖의 실패는 다음 로그인으로 넘기지 않는다")
    func doesNotFailOverOnOtherErrors() async {
        let accounts = Accounts([.failure(.failed("서버 오류")), .success("둘째 로그인 결과")])
        await #expect(throws: PolishError.failed("서버 오류")) {
            try await accounts.session().run(transcript: "원문")
        }
        #expect(accounts.created == [0])
    }

    @Test("주 모델이 한도에 걸렸을 때, 넘어갈 로그인이 있으면 빠른 모델로 낮추지 않는다")
    func skipsBackupModelWhenAnotherAccountExists() async {
        let backup = StubSession(outcome: .success("빠른 결과"))
        let hedged = HedgedSession(
            primary: StubSession(outcome: .failure(.usageLimit("limit"))), backup: backup,
            hedgeDelay: 0.5, deadline: 2, triesBackupOnUsageLimit: false
        )
        await #expect(throws: PolishError.usageLimit("limit")) {
            try await hedged.run(transcript: "원문")
        }
        #expect(!backup.wasStarted)
    }
}
