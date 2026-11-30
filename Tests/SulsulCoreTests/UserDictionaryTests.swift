import Foundation
import Testing
@testable import SulsulCore

@Suite("개인 사전")
struct UserDictionaryTests {
    let dictionary = UserDictionary(entries: [
        DictionaryEntry(term: "Claude Code", aliases: ["클로드 코드", "클라우드 코드"]),
        DictionaryEntry(term: "Claude", aliases: ["클로드"]),
        DictionaryEntry(term: "GitHub", aliases: ["깃허브", "깃헙"]),
        DictionaryEntry(term: "Jira", aliases: ["지라"]),
        DictionaryEntry(term: "Git", aliases: ["git"]),
        DictionaryEntry(term: "FHIR"),
    ])

    @Test("잘못 받아 적힌 말을 표기로 바꾼다")
    func replacesAliases() {
        #expect(dictionary.applyReplacements(to: "클로드 코드로 깃허브에 올려줘") == "Claude Code로 GitHub에 올려줘")
    }

    @Test("띄어쓰기 차이를 무시한다")
    func ignoresSpacing() {
        #expect(dictionary.applyReplacements(to: "클로드코드 써 봤어") == "Claude Code 써 봤어")
        #expect(dictionary.applyReplacements(to: "깃 허브 주소") == "GitHub 주소")
    }

    @Test("긴 항목이 먼저 맞는다")
    func prefersLongestAlias() {
        #expect(dictionary.applyReplacements(to: "클로드 코드랑 클로드 비교") == "Claude Code랑 Claude 비교")
    }

    @Test("단어 중간은 건드리지 않는다")
    func keepsMidWordText() {
        #expect(dictionary.applyReplacements(to: "늦었을지라도 지라에 올려") == "늦었을지라도 Jira에 올려")
    }

    @Test("영문 항목은 단어 경계를 지킨다")
    func respectsASCIIBoundaries() {
        #expect(dictionary.applyReplacements(to: "digit github git 순서") == "digit github Git 순서")
    }

    @Test("바꾼 결과가 다른 항목에 다시 걸리지 않는다")
    func doesNotChainReplacements() {
        let chained = UserDictionary(entries: [
            DictionaryEntry(term: "코드 리뷰", aliases: ["코리"]),
            DictionaryEntry(term: "Code", aliases: ["코드"]),
        ])
        #expect(chained.applyReplacements(to: "코리 요청") == "코드 리뷰 요청")
    }

    @Test("뒤에 조사가 붙은 말은 바꾸고, 다른 단어의 앞부분은 건드리지 않는다")
    func respectsHangulWordEnd() {
        let dictionary = UserDictionary(entries: [
            DictionaryEntry(term: "웍스", aliases: ["워크스"]),
            DictionaryEntry(term: "DB", aliases: ["디비"]),
            DictionaryEntry(term: "RB", aliases: ["알비"]),
            DictionaryEntry(term: "merge", aliases: ["머지"]),
        ])
        // 조사가 붙은 경우
        #expect(dictionary.applyReplacements(to: "워크스에서도 디비는 알비까지만") == "웍스에서도 DB는 RB까지만")
        #expect(dictionary.applyReplacements(to: "이건 디비입니다. 알비야?") == "이건 DB입니다. RB야?")
        // "하다" 꼴이 붙은 경우
        #expect(dictionary.applyReplacements(to: "디벨롭에 머지해줘, 머지됐어?") == "디벨롭에 merge해줘, merge됐어?")
        // 다른 단어의 앞부분인 경우
        #expect(dictionary.applyReplacements(to: "워크스페이스 디비전 알비노 머지않아") == "워크스페이스 디비전 알비노 머지않아")
    }

    @Test("영문으로 받아써진 말도 표기로 맞춘다")
    func normalizesLatinAliases() {
        let dictionary = UserDictionary(entries: [
            DictionaryEntry(term: "k8s", aliases: ["K8S", "케이에이츠"]),
            DictionaryEntry(term: "xcode", aliases: ["X코드"]),
        ])
        #expect(dictionary.applyReplacements(to: "K8S CLI로 배포, K8S에서 확인") == "k8s CLI로 배포, k8s에서 확인")
        #expect(dictionary.applyReplacements(to: "X코드 버전을 올린다") == "xcode 버전을 올린다")
    }

    @Test("바뀔 부분을 위치와 함께 알려 준다")
    func reportsReplacements() {
        let found = DictionaryReplacer(dictionary).replacements(in: "깃허브랑 클로드 코드")
        #expect(found.map(\.matched) == ["깃허브", "클로드 코드"])
        #expect(found.map(\.term) == ["GitHub", "Claude Code"])
        #expect(found.first?.range == NSRange(location: 0, length: 3))
    }

    @Test("항목이 없으면 그대로 돌려준다")
    func emptyDictionaryIsIdentity() {
        #expect(UserDictionary().applyReplacements(to: "아무 말") == "아무 말")
    }

    @Test("빈 항목을 빼고, 같은 표기는 한 항목으로 합친다")
    func normalizes() {
        let messy = UserDictionary(entries: [
            DictionaryEntry(term: "  Orca ", aliases: [" 오르카 ", "", "Orca", "오르카"]),
            DictionaryEntry(term: ""),
            DictionaryEntry(term: "Orca", aliases: ["올카"]),
        ])
        let normalized = messy.normalizedEntries
        #expect(normalized.count == 1)
        #expect(normalized[0].term == "Orca")
        #expect(normalized[0].aliases == ["오르카", "올카"])
    }

    @Test("용어집에 표기와 잘못 받아 적히는 말이 들어간다")
    func buildsPromptSection() throws {
        let section = try #require(dictionary.promptSection())
        #expect(section.contains("- Claude Code (이렇게 잘못 받아 적히곤 함: 클로드 코드, 클라우드 코드)"))
        #expect(section.contains("- FHIR\n"))
        #expect(UserDictionary().promptSection() == nil)
    }

    @Test("인식기 힌트에는 표기만 넘긴다")
    func contextualStrings() {
        #expect(dictionary.contextualStrings == ["Claude Code", "Claude", "GitHub", "Jira", "Git", "FHIR"])
    }
}

@Suite("사전 파일 형식")
struct DictionaryCSVTests {
    @Test("표기와 잘못 받아 적히는 말을 읽는다")
    func parses() {
        let dictionary = DictionaryCSV.parse("""
        표기,잘못 받아 적히는 말
        GitHub,깃허브|기터부
        Claude Code,클로드 코드
        FHIR,
        Jira
        """)
        #expect(dictionary.entries == [
            DictionaryEntry(term: "GitHub", aliases: ["깃허브", "기터부"]),
            DictionaryEntry(term: "Claude Code", aliases: ["클로드 코드"]),
            DictionaryEntry(term: "FHIR"),
            DictionaryEntry(term: "Jira"),
        ])
    }

    @Test("손으로 적은 여러 꼴을 받아들인다")
    func toleratesHandWrittenRows() {
        let dictionary = DictionaryCSV.parse("""
        GitHub, 깃허브 , 기터부
        Slack,"슬랙, 슬렉"

        ,주인 없는 말
        k8s,케이에이츠 | 쿠버네티스
        """)
        // 머리글이 없어도 되고, 칸을 늘려 적거나 따옴표 안에 쉼표로 적어도 된다. 표기가 빈 줄은 건너뛴다.
        #expect(dictionary.entries == [
            DictionaryEntry(term: "GitHub", aliases: ["깃허브", "기터부"]),
            DictionaryEntry(term: "Slack", aliases: ["슬랙", "슬렉"]),
            DictionaryEntry(term: "k8s", aliases: ["케이에이츠", "쿠버네티스"]),
        ])
    }

    @Test("같은 표기를 여러 줄에 적으면 합쳐진다")
    func mergesRepeatedTerms() {
        let dictionary = DictionaryCSV.parse("GitHub,깃허브\nJira\nGitHub,기터부\n")
        #expect(dictionary.normalizedEntries == [
            DictionaryEntry(term: "GitHub", aliases: ["깃허브", "기터부"]),
            DictionaryEntry(term: "Jira"),
        ])
    }

    @Test("스프레드시트가 저장한 파일을 읽는다")
    func readsSpreadsheetOutput() {
        // 맨 앞의 표식(BOM), 윈도우 줄바꿈, 따옴표로 감싼 칸, 겹따옴표
        let dictionary = DictionaryCSV.parse("\u{FEFF}표기,잘못 받아 적히는 말\r\n\"Hello, World\",\"헬로 월드\"\r\n\"5\"\" 디스크\",\r\n")
        #expect(dictionary.entries == [
            DictionaryEntry(term: "Hello, World", aliases: ["헬로 월드"]),
            DictionaryEntry(term: "5\" 디스크"),
        ])
    }

    @Test("쓴 것을 그대로 다시 읽는다")
    func roundTrips() {
        let dictionary = UserDictionary(entries: [
            DictionaryEntry(term: "GitHub", aliases: ["깃허브", "기터부"]),
            DictionaryEntry(term: "Hello, World", aliases: ["헬로 월드"]),
            DictionaryEntry(term: "말 \"따옴표\""),
            DictionaryEntry(term: "A|B", aliases: ["에이비"]),
        ])
        let text = DictionaryCSV.serialize(dictionary)
        #expect(text.hasPrefix("표기,잘못 받아 적히는 말\nGitHub,깃허브|기터부\n"))
        #expect(DictionaryCSV.parse(text) == dictionary)
    }
}

@Suite("사전 파일")
struct DictionaryStoreTests {
    private func makeStore() throws -> DictionaryStore {
        DictionaryStore(fileURL: try makeTemporaryDirectory().appendingPathComponent("dictionary.csv"))
    }

    private func sibling(_ name: String, of store: DictionaryStore) -> URL {
        store.fileURL.deletingLastPathComponent().appendingPathComponent(name)
    }

    @Test("파일이 없으면 예시 사전을 만든다")
    func createsStarter() throws {
        let store = try makeStore()
        #expect(try store.load() == UserDictionary.starter)
        #expect(try store.load() == UserDictionary.starter)
        #expect(try String(contentsOf: store.fileURL, encoding: .utf8).hasPrefix("표기,잘못 받아 적히는 말\nClaude Code,클로드 코드|클라우드 코드\n"))
    }

    @Test("저장한 내용을 그대로 읽는다")
    func roundTrips() throws {
        let store = try makeStore()
        let dictionary = UserDictionary(entries: [DictionaryEntry(term: "오르카", aliases: ["오르 카", "올카"])])
        try store.save(dictionary)
        #expect(try store.load() == dictionary)
    }

    @Test("파일 끝에 한 줄을 덧붙이면 다음에 읽을 때 반영된다")
    func picksUpAppendedLine() throws {
        let store = try makeStore()
        try store.save(UserDictionary(entries: [DictionaryEntry(term: "GitHub", aliases: ["깃허브"])]))
        let handle = try FileHandle(forWritingTo: store.fileURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("Kubernetes,쿠버네티스|쿠버네티즈\n".utf8))
        try handle.close()
        #expect(try store.load().applyReplacements(to: "쿠버네티즈에 올려") == "Kubernetes에 올려")
    }

    @Test("예전 형식(JSON)의 사전을 옮겨 온다")
    func migratesLegacyFile() throws {
        let store = try makeStore()
        let legacy = sibling("dictionary.json", of: store)
        try Data(#"{"entries":[{"term":"FHIR"},{"term":"Jira","aliases":["지라"]}]}"#.utf8).write(to: legacy)

        let expected = UserDictionary(entries: [DictionaryEntry(term: "FHIR"), DictionaryEntry(term: "Jira", aliases: ["지라"])])
        #expect(try store.load() == expected)
        // 옮긴 뒤에는 CSV만 쓰이고, 예전 파일은 다른 이름으로 남는다.
        #expect(try store.load() == expected)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(FileManager.default.fileExists(atPath: sibling("dictionary.before-csv.json", of: store).path))
    }

    @Test("예전 사전이 깨져 있으면 예시 사전으로 덮지 않고 오류로 알린다")
    func keepsBrokenLegacyFile() throws {
        let store = try makeStore()
        let legacy = sibling("dictionary.json", of: store)
        try Data("{ 깨진 내용".utf8).write(to: legacy)
        #expect(throws: DictionaryStore.LoadError.self) { try store.load() }
        #expect(store.loadOrEmpty().entries.isEmpty)
        #expect(FileManager.default.fileExists(atPath: legacy.path))
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    @Test("엑셀이 한국어 윈도우 인코딩으로 저장한 파일도 읽는다")
    func readsKoreanWindowsEncoding() throws {
        let store = try makeStore()
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        try #require("표기,잘못 받아 적히는 말\r\nGitHub,깃허브\r\n".data(using: cp949)).write(to: store.fileURL)
        #expect(try store.load().entries == [DictionaryEntry(term: "GitHub", aliases: ["깃허브"])])
    }

    @Test("읽을 수 없는 파일은 오류로 알리고, 덮어쓸 때 사본을 남긴다")
    func preservesUnreadableFile() throws {
        let store = try makeStore()
        let garbage = Data([0xFF, 0xFE, 0x00, 0xD8, 0x00, 0xFF, 0x81])
        try garbage.write(to: store.fileURL)
        #expect(throws: DictionaryStore.LoadError.self) { try store.load() }
        #expect(store.loadOrEmpty().entries.isEmpty)

        try store.save(UserDictionary(entries: [DictionaryEntry(term: "새 항목")]))
        #expect(try Data(contentsOf: sibling("dictionary.broken.csv", of: store)) == garbage)
        #expect(try store.load().entries.map(\.term) == ["새 항목"])
    }
}
