import Testing
@testable import SulsulCore

@Suite("동기화 주소")
struct SyncLinkTests {
    @Test("휴대폰에 넣는 주소를 서버 주소, 키, 시크릿으로 나눈다")
    func splitsLink() throws {
        let link = try #require(SyncLink("  https://sync.example.workers.dev/dictionary.csv?key=sulsul-ab12&secret=Zx_9-q \n"))
        #expect(link.server == "https://sync.example.workers.dev")
        #expect(link.key == "sulsul-ab12")
        #expect(link.secret == "Zx_9-q")
        #expect(link.setupInput == "https://sync.example.workers.dev\nsulsul-ab12\nZx_9-q\n")
    }

    @Test("경로 앞부분과 포트, 순서가 다른 쿼리도 받는다")
    func keepsPathPrefixAndPort() throws {
        let link = try #require(SyncLink("https://example.com:8443/sulsul/dictionary.csv?secret=s%2Fx&key=k"))
        #expect(link.server == "https://example.com:8443/sulsul")
        #expect(link.key == "k")
        #expect(link.secret == "s/x")
    }

    @Test("시험용 로컬 서버만 http를 받는다")
    func httpOnlyForLocalhost() {
        #expect(SyncLink("http://localhost:8799/dictionary.csv?key=k&secret=s")?.server == "http://localhost:8799")
        #expect(SyncLink("http://127.0.0.1:8799/dictionary.csv?key=k&secret=s") != nil)
        #expect(SyncLink("http://sync.example.com/dictionary.csv?key=k&secret=s") == nil)
    }

    @Test("술술 사전 주소가 아니면 받지 않는다", arguments: [
        "",
        "sync.example.com/dictionary.csv?key=k&secret=s",
        "https://sync.example.com/style.txt?key=k&secret=s",
        "https://sync.example.com/dictionary.csv",
        "https://sync.example.com/dictionary.csv?key=k",
        "https://sync.example.com/dictionary.csv?key=&secret=s",
        "https://sync.example.com/dictionary.csv?key=k&secret=a%0Ab",
        "https://sync.example.com/dictionary.csv?key=k%20x&secret=s",
    ])
    func rejects(_ text: String) {
        #expect(SyncLink(text) == nil)
    }
}
