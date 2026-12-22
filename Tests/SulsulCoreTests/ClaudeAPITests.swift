import Foundation
import Testing
@testable import SulsulCore

/// 실제 서버 대신 정해 둔 응답을 돌려주고, 받은 요청을 적어 둔다.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response {
        var status: Int
        var body: String
    }

    nonisolated(unsafe) static var responses: [String: [Response]] = [:]
    nonisolated(unsafe) static var requests: [URLRequest] = []
    static let lock = NSLock()

    static func reset() {
        lock.withLock {
            responses = [:]
            requests = []
        }
    }

    /// 주소 경로(예: /v1/messages)에 차례로 돌려줄 응답.
    static func enqueue(_ path: String, status: Int = 200, body: String) {
        lock.withLock { responses[path, default: []].append(Response(status: status, body: body)) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var recorded = request
        // URLSession은 본문을 스트림으로 바꿔 넘긴다. 읽어서 적어 둔다.
        if recorded.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            recorded.httpBody = data
        }
        let path = request.url?.path ?? ""
        let response = Self.lock.withLock { () -> Response? in
            Self.requests.append(recorded)
            guard var queue = Self.responses[path], !queue.isEmpty else { return nil }
            let first = queue.removeFirst()
            Self.responses[path] = queue
            return first
        } ?? Response(status: 500, body: #"{"type":"error","error":{"type":"api_error","message":"응답이 준비되지 않음"}}"#)
        let http = HTTPURLResponse(url: request.url!, statusCode: response.status, httpVersion: nil, headerFields: ["content-type": "application/json"])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(response.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

@Suite("Claude API", .serialized)
struct ClaudeAPITests {
    private let client = ClaudeAPIClient(apiKey: " sk-ant-test ", session: StubURLProtocol.session)
    private let opus = ClaudeModel(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", supportsLowEffort: true)

    init() {
        StubURLProtocol.reset()
    }

    private func body(of request: URLRequest) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
    }

    @Test("다듬기 요청은 키·버전 헤더와 시스템 프롬프트 캐시, 낮은 생각 수준을 담는다")
    func sendsPolishRequest() async throws {
        StubURLProtocol.enqueue("/v1/messages", body: """
        {"type":"message","content":[{"type":"thinking","thinking":""},{"type":"text","text":"내일 4시에 보자."}],
         "stop_reason":"end_turn","usage":{"input_tokens":900,"output_tokens":42}}
        """)
        let result = try await client.polish(transcript: "어 내일 네 시에 보자", model: opus, systemPrompt: "규칙")
        #expect(result.text == "내일 4시에 보자.")
        #expect(result.outputTokens == 42)

        let request = try #require(StubURLProtocol.requests.last)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        let json = body(of: request)
        #expect(json["model"] as? String == "claude-opus-5-5")
        #expect((json["output_config"] as? [String: Any])?["effort"] as? String == "low")
        let system = try #require((json["system"] as? [[String: Any]])?.first)
        #expect(system["text"] as? String == "규칙")
        #expect((system["cache_control"] as? [String: Any])?["type"] as? String == "ephemeral")
        let message = try #require((json["messages"] as? [[String: Any]])?.first)
        #expect(message["role"] as? String == "user")
        #expect((message["content"] as? String)?.contains("<받아쓰기>\n어 내일 네 시에 보자\n</받아쓰기>") == true)
        // thinking 설정은 보내지 않는다(모델 기본값을 따른다).
        #expect(json["thinking"] == nil)
    }

    @Test("고른 생각 수준을 보내고, 모델이 받지 않거나 기본값(nil)이면 보내지 않는다")
    func sendsChosenEffort() async throws {
        let opusAll = ClaudeModel(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", efforts: ["max", "low", "medium", "high"])
        #expect(opusAll.efforts == ["low", "medium", "high", "max"])
        for (effort, expected) in [("medium", "medium" as String?), ("xhigh", nil), (nil, nil)] as [(String?, String?)] {
            StubURLProtocol.enqueue("/v1/messages", body: #"{"content":[{"type":"text","text":"안녕."}],"stop_reason":"end_turn"}"#)
            _ = try await client.polish(transcript: "안녕", model: opusAll, systemPrompt: "규칙", effort: effort)
            let request = body(of: try #require(StubURLProtocol.requests.last))
            #expect((request["output_config"] as? [String: Any])?["effort"] as? String == expected)
            #expect(request["max_tokens"] as? Int == ClaudeAPIClient.maxTokens(effort: expected))
        }
        #expect(ClaudeAPIClient.maxTokens(effort: "low") < ClaudeAPIClient.maxTokens(effort: "max"))
        #expect(PolishTiming.waits(effort: "low").deadline == PolishTiming.deadline)
        #expect(PolishTiming.waits(effort: "high").deadline > PolishTiming.deadline)
    }

    @Test("예전에 저장한 모델 목록(supportsLowEffort)도 읽는다")
    func decodesLegacyModels() throws {
        let legacy = #"[{"id":"claude-opus-5-5","displayName":"Claude Opus 5.5","supportsLowEffort":true}]"#
        let models = try JSONDecoder().decode([ClaudeModel].self, from: Data(legacy.utf8))
        #expect(models.first?.efforts == ["low"])
        let again = try JSONDecoder().decode([ClaudeModel].self, from: JSONEncoder().encode(models))
        #expect(again == models)
    }

    @Test("생각 수준을 받지 않는 모델에는 effort를 보내지 않는다")
    func omitsEffortWhenUnsupported() async throws {
        StubURLProtocol.enqueue("/v1/messages", body: #"{"content":[{"type":"text","text":"안녕."}],"stop_reason":"end_turn"}"#)
        let haiku45 = ClaudeModel(id: "claude-haiku-4-5", displayName: "Claude Haiku 4.5", supportsLowEffort: false)
        _ = try await client.polish(transcript: "안녕", model: haiku45, systemPrompt: "규칙")
        #expect(body(of: try #require(StubURLProtocol.requests.last))["output_config"] == nil)
    }

    @Test("오류 응답을 다듬기 오류로 바꾼다")
    func mapsErrors() async {
        let cases: [(Int, String, PolishError)] = [
            (401, "authentication_error", .invalidAPIKey("invalid x-api-key")),
            (429, "rate_limit_error", .usageLimit("invalid x-api-key")),
            (529, "overloaded_error", .failed("invalid x-api-key")),
            (400, "invalid_request_error", .failed("invalid x-api-key")),
        ]
        for (status, type, expected) in cases {
            StubURLProtocol.enqueue("/v1/messages", status: status, body: #"{"type":"error","error":{"type":"\#(type)","message":"invalid x-api-key"}}"#)
            await #expect(throws: expected) {
                try await client.polish(transcript: "안녕", model: opus, systemPrompt: "규칙")
            }
        }
    }

    @Test("거절이나 길이 초과로 끝난 답은 쓰지 않는다")
    func rejectsIncompleteAnswers() async {
        StubURLProtocol.enqueue("/v1/messages", body: #"{"content":[],"stop_reason":"refusal"}"#)
        await #expect(throws: PolishError.self) {
            try await client.polish(transcript: "안녕", model: opus, systemPrompt: "규칙")
        }
        StubURLProtocol.enqueue("/v1/messages", body: #"{"content":[{"type":"text","text":"반쯤"}],"stop_reason":"max_tokens"}"#)
        await #expect(throws: PolishError.self) {
            try await client.polish(transcript: "안녕", model: opus, systemPrompt: "규칙")
        }
    }

    @Test("키가 없으면 보내지 않고 알린다")
    func requiresKey() async {
        let noKey = ClaudeAPIClient(apiKey: "  ", session: StubURLProtocol.session)
        await #expect(throws: PolishError.invalidAPIKey("API 키가 없습니다")) {
            try await noKey.listModels()
        }
        #expect(StubURLProtocol.requests.isEmpty)
    }

    @Test("모델 목록을 여러 쪽에 걸쳐 받아 최근 것부터 늘어놓고, 생각 수준 지원 여부를 읽는다")
    func listsModels() async throws {
        StubURLProtocol.enqueue("/v1/models", body: """
        {"data":[{"id":"claude-haiku-4-5-20251001","display_name":"Claude Haiku 4.5","created_at":"2025-10-01T00:00:00Z",
                  "capabilities":{"effort":{"supported":false}}}],
         "has_more":true,"last_id":"claude-haiku-4-5-20251001"}
        """)
        StubURLProtocol.enqueue("/v1/models", body: """
        {"data":[{"id":"claude-opus-5-5","display_name":"Claude Opus 5.5","created_at":"2026-09-01T00:00:00Z",
                  "capabilities":{"effort":{"supported":true,"low":{"supported":true},"max":{"supported":true}}}}],
         "has_more":false}
        """)
        let models = try await client.listModels()
        #expect(models.map(\.id) == ["claude-opus-5-5", "claude-haiku-4-5-20251001"])
        #expect(models.map(\.supportsLowEffort) == [true, false])
        #expect(models[0].efforts == ["low", "max"])
        #expect(models[0].displayName == "Claude Opus 5.5")

        let second = try #require(StubURLProtocol.requests.last?.url)
        let query = URLComponents(url: second, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.contains(URLQueryItem(name: "after_id", value: "claude-haiku-4-5-20251001")))
        #expect(StubURLProtocol.requests.allSatisfy { $0.httpMethod == "GET" })
    }

    @Test("다듬기 한 번은 받아쓴 글을 Claude에 보내 다듬은 글을 돌려준다")
    func runsPolishSession() async throws {
        StubURLProtocol.enqueue("/v1/messages", body: #"{"content":[{"type":"text","text":"GitHub에 올렸어."}],"stop_reason":"end_turn"}"#)
        let session = ClaudeAPI.makePolishSession(client: client, model: opus, systemPrompt: "규칙", hedged: false, warmUp: false)
        let outcome = await PolishPipeline.run(
            "어 깃허브에 올렸어",
            dictionary: UserDictionary(entries: [DictionaryEntry(term: "GitHub", aliases: ["깃허브"])]),
            session: session
        )
        #expect(outcome.text == "GitHub에 올렸어.")
        #expect(outcome.polished)
        // 사전 치환을 먼저 한 글을 보낸다.
        let sent = (body(of: try #require(StubURLProtocol.requests.last))["messages"] as? [[String: Any]])?.first?["content"] as? String
        #expect(sent?.contains("어 GitHub에 올렸어") == true)
    }

    @Test("크레딧 부족과 지출 한도는 400으로 와도 한도 오류로 알린다")
    func mapsCreditErrors() {
        for message in ["Your credit balance is too low to access the Anthropic API.", "You have reached your specified API usage limits."] {
            let body: [String: Any] = ["error": ["type": "invalid_request_error", "message": message]]
            #expect(ClaudeAPIClient.error(status: 400, body: body) == .usageLimit(message))
        }
    }

    @Test("키가 틀렸으면 빠른 모델로 다시 보내지 않고 바로 알린다")
    func invalidKeySkipsBackup() async {
        StubURLProtocol.enqueue("/v1/messages", status: 401, body: #"{"error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)
        let session = ClaudeAPI.makePolishSession(client: client, model: opus, systemPrompt: "규칙", warmUp: false)
        await #expect(throws: PolishError.invalidAPIKey("invalid x-api-key")) {
            try await session.run(transcript: "안녕")
        }
        #expect(StubURLProtocol.requests.count == 1)
    }

    @Test("키를 넣지 않고 API로 다듬으면 받아쓴 글을 그대로 넣고 까닭을 알린다")
    func backendWithoutKey() async {
        let session = PolishBackend.api(key: "", model: opus).makePolishSession(systemPrompt: "규칙")
        let outcome = await PolishPipeline.run("어 안녕", dictionary: UserDictionary(), session: session)
        #expect(outcome.text == "어 안녕")
        #expect(!outcome.polished)
        #expect(outcome.failure?.summary == "Claude API 키를 확인해야 합니다")
    }

    @Test("설정의 모델마다 API 모델이 있고 모두 낮은 생각 수준을 받는다")
    func mapsModels() {
        #expect(PolishModel.allCases.map(\.apiModelID) == ["claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5"])
        #expect(PolishModel.allCases.allSatisfy { ModelChoice.model(id: $0.apiModelID, in: []).supportsLowEffort })
    }

    @Test("키에 쓸 수 없는 글자가 섞이면 받지 않는다(키체인 명령에 그대로 들어간다)")
    func normalizesKeys() {
        #expect(ClaudeAPIKey.normalized("  sk-ant-api03-Ab_9\n") == "sk-ant-api03-Ab_9")
        for bad in ["", "   ", "sk-ant-a b", "sk-ant-\"x", "sk-ant-a\nb", "ANTHROPIC_API_KEY=sk-ant-a", "키"] {
            #expect(ClaudeAPIKey.normalized(bad) == nil)
        }
        #expect(ClaudeAPIKey.hint("sk-ant-api03-Ab_9") == "…Ab_9")
    }

    @Test("요청 헤더에 든 키가 디스크 캐시에 남지 않는 세션을 쓴다")
    func avoidsDiskCache() {
        #expect(ClaudeAPIClient.defaultSession.configuration.urlCache == nil)
    }
}
