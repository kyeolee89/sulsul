import Foundation

/// 모델 ID에서 읽은 계열과 버전. 예: `claude-opus-5-6` → opus, [5, 6]
struct ModelVersion: Equatable {
    let family: String
    /// 앞에서부터 큰 자리. 버전이 없는 이름(예: `claude-mythos-preview`)은 비어 있어 같은 계열에서 가장 낮다.
    let numbers: [Int]

    init?(id: String) {
        let parts = id.split(separator: "-")
        guard parts.first == "claude",
              let family = parts.dropFirst().first(where: { $0.allSatisfy(\.isLetter) }) else { return nil }
        self.family = String(family)
        // `claude-haiku-4-5-20251001`의 여덟 자리 날짜는 버전이 아니다.
        numbers = parts.compactMap { $0.count <= 2 ? Int($0) : nil }
    }

    /// 같은 계열에서 `other`보다 새 버전인지.
    func isNewer(than other: ModelVersion) -> Bool {
        family == other.family && other.numbers.lexicographicallyPrecedes(numbers)
    }
}

/// 받아 온 모델 목록에서 고르는 일을 돕는다. 계열(Opus, Sonnet…)마다 어느 것이 최신인지는 이름의 버전으로 안다.
public enum ModelChoice {
    /// 고른 모델과 같은 계열의 더 새 모델. 이미 최신이거나 목록에 없으면 nil.
    public static func newer(than id: String, in models: [ClaudeModel]) -> ClaudeModel? {
        guard let current = ModelVersion(id: id), let latest = latest(family: current.family, in: models),
              let version = ModelVersion(id: latest.id), version.isNewer(than: current) else { return nil }
        return latest
    }

    /// 새로 받은 목록에서 쓸 모델의 ID. 고른 모델이 목록에 없으면 같은 계열의 최신, 기본 모델, 첫 모델 순으로 바꾼다.
    public static func selection(_ id: String, in models: [ClaudeModel]) -> String {
        if models.isEmpty || models.contains(where: { $0.id == id }) { return id }
        if let family = ModelVersion(id: id)?.family, let latest = latest(family: family, in: models) { return latest.id }
        return (models.first { $0.id == ClaudeAPI.defaultModelID } ?? models[0]).id
    }

    /// 목록에 보일 이름. 계열마다 가장 새 모델에 "(최신)"을 붙인다.
    public static func label(_ model: ClaudeModel, in models: [ClaudeModel]) -> String {
        guard let version = ModelVersion(id: model.id), latest(family: version.family, in: models)?.id == model.id else {
            return model.displayName
        }
        return "\(model.displayName) (최신)"
    }

    /// 고른 모델의 정보. 목록을 아직 받지 않았으면 ID로 만든다.
    /// 그때는 생각 수준을 받는 것으로 아는 모델에만 생각 수준을 보낸다(보내지 않으면 모델 기본값인 "보통"으로 돌아 늦어진다).
    public static func model(id: String, in models: [ClaudeModel]) -> ClaudeModel {
        models.first { $0.id == id }
            ?? ClaudeModel(id: id, displayName: displayName(id: id), efforts: effortModelIDs.contains(id) ? ClaudeModel.effortLevels : [])
    }

    private static let effortModelIDs: Set<String> = [
        ClaudeAPI.defaultModelID, "claude-opus-5-5", "claude-sonnet-5-6", "claude-sonnet-5-5", ClaudeAPI.fastModel.id,
    ]

    private static func latest(family: String, in models: [ClaudeModel]) -> ClaudeModel? {
        models
            .compactMap { model in ModelVersion(id: model.id).map { (model, $0) } }
            .filter { $0.1.family == family }
            .max { a, b in
                a.1.numbers == b.1.numbers
                    ? (a.0.createdAt ?? .distantPast) < (b.0.createdAt ?? .distantPast)
                    : b.1.isNewer(than: a.1)
            }?.0
    }

    private static func displayName(id: String) -> String {
        guard let version = ModelVersion(id: id), !version.numbers.isEmpty else { return id }
        return "Claude \(version.family.capitalized) \(version.numbers.map(String.init).joined(separator: "."))"
    }
}
