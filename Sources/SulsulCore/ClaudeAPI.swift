import Foundation

/// Claude API(https://api.anthropic.com)를 직접 부른다. 설정에서 "Claude API 키"로 다듬기를 골랐을 때 쓴다.
/// 요청을 만드는 부분은 iPhone 앱(sulsul-ios)의 것과 같다.
///
/// Swift용 공식 SDK가 없어 HTTP로 부른다. 요청 모양은 Claude API 문서의 Messages API와 Models API를 따른다.
public struct ClaudeAPIClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://api.anthropic.com")!
    /// `anthropic-version` 헤더 값.
    public static let apiVersion = "2026-10-21"

    /// 요청 헤더에 키가 들어가므로 디스크 캐시를 남기지 않는 세션을 쓴다.
    /// 미리 열어 둔 연결을 이어 쓰도록 앱이 켜져 있는 동안 하나를 함께 쓴다.
    public static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    public let apiKey: String
    public let baseURL: URL
    let session: URLSession

    public init(apiKey: String, baseURL: URL = ClaudeAPIClient.defaultBaseURL, session: URLSession = ClaudeAPIClient.defaultSession) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: - Models API

    /// 이 키로 쓸 수 있는 모델 전체. 최근에 나온 것이 앞에 온다.
    public func listModels() async throws -> [ClaudeModel] {
        var models: [ClaudeModel] = []
        var after: String?
        repeat {
            var components = URLComponents(url: baseURL.appendingPathComponent("v1/models"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "limit", value: "100")] + (after.map { [URLQueryItem(name: "after_id", value: $0)] } ?? [])
            let object = try await send(request(components.url!, method: "GET"))
            let page = (object["data"] as? [[String: Any]] ?? []).compactMap(ClaudeModel.init(json:))
            models += page
            after = (object["has_more"] as? Bool ?? false) ? (object["last_id"] as? String ?? page.last?.id) : nil
        } while after != nil && models.count < 1000
        return models.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    /// 모델 하나의 정보. 과금되지 않아, 녹음을 시작할 때 연결을 미리 열어 두는 데도 쓴다.
    public func retrieveModel(_ id: String) async throws -> ClaudeModel {
        let object = try await send(request(baseURL.appendingPathComponent("v1/models/\(id)"), method: "GET"))
        guard let model = ClaudeModel(json: object) else { throw PolishError.failed("모델 정보를 읽지 못했습니다") }
        return model
    }

    // MARK: - Messages API

    /// 생각(thinking)도 max_tokens 안에 들어간다. 생각 수준이 높으면 생각이 길어 다듬은 글이 잘리지 않게 넉넉히 준다.
    static func maxTokens(effort: String?) -> Int {
        switch effort ?? "medium" {
        case "low": return 4_096
        case "medium": return 8_192
        case "high": return 16_000
        default: return 32_000
        }
    }

    /// 받아쓴 글 하나를 다듬는다.
    /// - Parameter effort: 생각 수준(`output_config.effort`). nil이거나 모델이 받지 않는 값이면 보내지 않고 모델 기본값을 따른다.
    public func polish(transcript: String, model: ClaudeModel, systemPrompt: String, effort: String? = "low") async throws -> PolishResult {
        let started = Date()
        let sentEffort = effort.flatMap { model.efforts.contains($0) ? $0 : nil }
        var body: [String: Any] = [
            "model": model.id,
            // 생각(thinking)도 이 안에 들어간다. 다듬은 글은 짧지만 여유를 둔다.
            "max_tokens": Self.maxTokens(effort: sentEffort),
            // 시스템 프롬프트(규칙, 스타일 지시, 용어집)는 받아쓸 때마다 같으므로 캐시해 둔다.
            "system": [["type": "text", "text": systemPrompt, "cache_control": ["type": "ephemeral"]]],
            "messages": [["role": "user", "content": PromptBuilder.userMessage(transcript: transcript)]],
        ]
        if let sentEffort {
            // 받아쓰기는 기다릴 수 있는 시간이 짧아 보통은 낮게 둔다(설정에서 고른다).
            body["output_config"] = ["effort": sentEffort]
        }
        var request = request(baseURL.appendingPathComponent("v1/messages"), method: "POST")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let object = try await send(request)

        let text = (object["content"] as? [[String: Any]] ?? [])
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        switch object["stop_reason"] as? String {
        case "refusal":
            throw PolishError.failed("Claude가 이 글을 다듬지 않았습니다")
        case "max_tokens":
            throw PolishError.failed("답이 너무 길어 끊겼습니다")
        default:
            break
        }
        let usage = object["usage"] as? [String: Any]
        let elapsed = started.elapsedMilliseconds
        return PolishResult(text: text, totalMilliseconds: elapsed, apiMilliseconds: elapsed, outputTokens: usage?["output_tokens"] as? Int)
    }

    // MARK: - 공통

    private func request(_ url: URL, method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.timeoutInterval = 30
        return request
    }

    private func send(_ request: URLRequest) async throws -> [String: Any] {
        guard !apiKey.isEmpty else { throw PolishError.invalidAPIKey("API 키가 없습니다") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw PolishError.cancelled
            case .timedOut: throw PolishError.timeout
            default: throw PolishError.failed("네트워크 오류: \(error.localizedDescription)")
            }
        } catch is CancellationError {
            throw PolishError.cancelled
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else {
            throw Self.error(status: status, body: object)
        }
        return object
    }

    /// API의 오류 응답을 다듬기 오류로 바꾼다.
    static func error(status: Int, body: [String: Any]) -> PolishError {
        let error = body["error"] as? [String: Any]
        let message = (error?["message"] as? String) ?? "HTTP \(status)"
        switch (status, error?["type"] as? String) {
        case (401, _), (_, "authentication_error"), (403, _), (_, "permission_error"):
            return .invalidAPIKey(message)
        case (429, _), (_, "rate_limit_error"), (402, _), (_, "billing_error"):
            // 짧은 호출 제한, 월 사용 한도, 결제 문제. 어느 쪽이든 한동안 이 키로는 다듬지 못한다.
            return .usageLimit(message)
        case (400, _) where message.lowercased().contains("credit balance") || message.lowercased().contains("usage limits"):
            // 크레딧이 떨어졌거나 콘솔에서 정한 지출 한도에 닿으면 400으로도 온다. 문구가 바뀌면 아래의 일반 오류로 보인다.
            return .usageLimit(message)
        case (404, _), (_, "not_found_error"):
            return .failed("이 키로 쓸 수 없는 모델입니다: \(message)")
        default:
            return .failed(message)
        }
    }
}

/// Models API가 알려 준 모델 하나.
public struct ClaudeModel: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let displayName: String
    public let createdAt: Date?
    /// 이 모델이 받는 생각 수준(`output_config.effort`), 낮은 것부터. 받지 않는 모델은 비어 있다.
    public let efforts: [String]

    /// Claude API의 생각 수준, 낮은 것부터.
    public static let effortLevels = ["low", "medium", "high", "xhigh", "max"]

    public var supportsLowEffort: Bool { efforts.contains("low") }

    public init(id: String, displayName: String, createdAt: Date? = nil, efforts: [String]) {
        self.id = id
        self.displayName = displayName
        self.createdAt = createdAt
        self.efforts = Self.effortLevels.filter(efforts.contains)
    }

    public init(id: String, displayName: String, createdAt: Date? = nil, supportsLowEffort: Bool) {
        self.init(id: id, displayName: displayName, createdAt: createdAt, efforts: supportsLowEffort ? ["low"] : [])
    }

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String else { return nil }
        let effort = (json["capabilities"] as? [String: Any])?["effort"] as? [String: Any]
        let supported = effort?["supported"] as? Bool ?? false
        self.init(
            id: id,
            displayName: json["display_name"] as? String ?? id,
            createdAt: (json["created_at"] as? String).flatMap(Self.parseDate),
            efforts: supported ? Self.effortLevels.filter { (effort?[$0] as? [String: Any])?["supported"] as? Bool == true } : []
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, createdAt, efforts, supportsLowEffort
    }

    /// 예전에 저장한 목록(efforts 대신 supportsLowEffort)도 읽는다.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let efforts = try c.decodeIfPresent([String].self, forKey: .efforts)
            ?? ((try c.decodeIfPresent(Bool.self, forKey: .supportsLowEffort) ?? false) ? ["low"] : [])
        self.init(id: try c.decode(String.self, forKey: .id), displayName: try c.decode(String.self, forKey: .displayName),
                  createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt), efforts: efforts)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(displayName, forKey: .displayName)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encode(efforts, forKey: .efforts)
    }

    private static func parseDate(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: text) ?? fractional.date(from: text)
    }
}

/// Claude API로 다듬기 한 번. 만들 때 연결을 미리 열어 두고, 받아쓴 글이 확정되면 보낸다.
final class ClaudeAPISession: PolishSession, @unchecked Sendable {
    private let client: ClaudeAPIClient
    private let model: ClaudeModel
    private let systemPrompt: String
    private let effort: String?
    private let lock = NSLock()
    private var task: Task<PolishResult, Error>?
    private var cancelled = false

    init(client: ClaudeAPIClient, model: ClaudeModel, systemPrompt: String, effort: String?, warmUp: Bool) {
        self.client = client
        self.model = model
        self.systemPrompt = systemPrompt
        self.effort = effort
        if warmUp {
            // 말하는 동안 서버와의 연결(TLS)을 열어 둔다. 모델 정보 조회는 과금되지 않는다.
            Task.detached(priority: .userInitiated) { [client, id = model.id] in
                _ = try? await client.retrieveModel(id)
            }
        }
    }

    func run(transcript: String) async throws -> PolishResult {
        let task = lock.withLock { () -> Task<PolishResult, Error>? in
            guard !cancelled else { return nil }
            let task = Task { [client, model, systemPrompt, effort] in
                try await client.polish(transcript: transcript, model: model, systemPrompt: systemPrompt, effort: effort)
            }
            self.task = task
            return task
        }
        guard let task else { throw PolishError.cancelled }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func cancel() {
        let task = lock.withLock { () -> Task<PolishResult, Error>? in
            cancelled = true
            return self.task
        }
        task?.cancel()
    }
}

public enum ClaudeAPI {
    /// 고른 모델이 늦을 때 함께 달리게 하는 빠른 모델.
    public static let fastModel = ClaudeModel(id: "claude-haiku-5-5", displayName: "Claude Haiku 5.5", efforts: ClaudeModel.effortLevels)
    /// 모델을 고르기 전에 쓰는 모델. 목록을 받으면 그 목록에 있는 것으로 바꾼다.
    public static let defaultModelID = "claude-opus-5-6"

    /// 다듬기 한 번을 준비한다. 녹음을 시작할 때 부르면 말하는 동안 연결이 열린다.
    /// - Parameters:
    ///   - effort: 고른 모델의 생각 수준(nil이면 모델 기본값). 늦을 때 함께 달리는 빠른 모델은 늘 낮게 둔다.
    ///   - deadline: 기다리는 최대 시간. nil이면 생각 수준에 맞춘 값(`PolishTiming.waits`)을 쓴다.
    public static func makePolishSession(
        client: ClaudeAPIClient,
        model: ClaudeModel,
        effort: String? = "low",
        systemPrompt: String,
        hedged: Bool = true,
        deadline: TimeInterval? = nil,
        warmUp: Bool = true
    ) -> PolishSession {
        let effort = effort.flatMap { model.efforts.contains($0) ? $0 : nil }
        let primary = ClaudeAPISession(client: client, model: model, systemPrompt: systemPrompt, effort: effort, warmUp: warmUp)
        let backup = hedged && model.id != fastModel.id
            ? ClaudeAPISession(client: client, model: fastModel, systemPrompt: systemPrompt, effort: "low", warmUp: false)
            : nil
        let waits = PolishTiming.waits(effort: model.efforts.isEmpty ? "low" : effort)
        return HedgedSession(primary: primary, backup: backup, hedgeDelay: waits.hedgeDelay, deadline: deadline ?? waits.deadline)
    }
}
