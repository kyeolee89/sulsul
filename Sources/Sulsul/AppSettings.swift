import Combine
import Foundation
import SulsulCore

/// 사용자 설정. 바꾸는 즉시 UserDefaults에 저장한다.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private enum Key {
        static let hotkey = "hotkey"
        static let hotkeyMode = "hotkeyMode"
        static let locale = "localeIdentifier"
        static let polishEnabled = "polishEnabled"
        static let provider = "polishProvider"
        static let model = "model"
        static let apiModelID = "apiModelID"
        static let apiModels = "apiModels"
        static let style = "styleInstructions"
        static let previousStyle = "styleInstructionsPrevious"
        static let configDirectory = "claudeConfigDirectory"
        static let trailingSpace = "appendTrailingSpace"
        static let logTranscripts = "logTranscripts"
        static let accountFallback = "claudeAccountFallback"
    }

    private let defaults = UserDefaults.standard

    @Published var hotkey: HotkeyChoice {
        didSet { defaults.set(hotkey.rawValue, forKey: Key.hotkey) }
    }
    @Published var hotkeyMode: HotkeyMode {
        didSet { defaults.set(hotkeyMode.rawValue, forKey: Key.hotkeyMode) }
    }
    @Published var localeIdentifier: String {
        didSet { defaults.set(localeIdentifier, forKey: Key.locale) }
    }
    @Published var polishEnabled: Bool {
        didSet { defaults.set(polishEnabled, forKey: Key.polishEnabled) }
    }
    /// 다듬는 방법: 구독(Claude Code 로그인) 또는 Claude API 키.
    @Published var polishProvider: PolishProvider {
        didSet { defaults.set(polishProvider.rawValue, forKey: Key.provider) }
    }
    /// 키체인에서 읽어 둔 Claude API 키. 없으면 빈 문자열이다. 키체인 밖에는 저장하지 않고 로그에도 남기지 않는다.
    @Published private(set) var apiKey = ""
    /// 구독으로 다듬을 때 쓰는 모델의 별칭.
    @Published var model: PolishModel {
        didSet { defaults.set(model.rawValue, forKey: Key.model) }
    }
    /// API 키로 다듬을 때 쓰는 모델의 ID. 고른 적이 없으면 `model`에 맞는 것을 쓴다.
    @Published var apiModelID: String {
        didSet { defaults.set(apiModelID, forKey: Key.apiModelID) }
    }
    /// 마지막으로 Models API에서 받아 온 모델 목록.
    @Published private(set) var apiModels: [ClaudeModel] {
        didSet { defaults.set(try? JSONEncoder().encode(apiModels), forKey: Key.apiModels) }
    }
    /// 설정 창에서는 "저장"을 눌러야 바뀐다. `saveStyleInstructions`로만 바꾼다.
    @Published private(set) var styleInstructions: String {
        didSet { defaults.set(styleInstructions, forKey: Key.style) }
    }
    /// 직전에 저장돼 있던 스타일 지시. 실수로 덮어썼을 때 되살리는 데 쓴다.
    @Published private(set) var previousStyleInstructions: String? {
        didSet { defaults.set(previousStyleInstructions, forKey: Key.previousStyle) }
    }
    /// 비우면 기본 프로필(~/.claude)을 쓴다.
    @Published var claudeConfigDirectory: String {
        didSet { defaults.set(claudeConfigDirectory, forKey: Key.configDirectory) }
    }
    @Published var appendTrailingSpace: Bool {
        didSet { defaults.set(appendTrailingSpace, forKey: Key.trailingSpace) }
    }
    /// 고른 Claude 로그인이 사용 한도에 걸렸거나 만료됐을 때, 이 Mac의 다른 로그인으로 다듬을지.
    /// 받아쓴 글이 다른 계정을 거쳐 전송되는 일이라 기본은 꺼 둔다.
    @Published var claudeAccountFallback: Bool {
        didSet { defaults.set(claudeAccountFallback, forKey: Key.accountFallback) }
    }
    /// 켜면 받아쓴 내용까지 로그 파일에 남긴다. 문제를 추적할 때만 쓴다.
    @Published var logTranscripts: Bool {
        didSet { defaults.set(logTranscripts, forKey: Key.logTranscripts) }
    }

    private init() {
        Self.migrateLegacyDefaults(into: defaults)
        hotkey = defaults.string(forKey: Key.hotkey).flatMap(HotkeyChoice.init(rawValue:)) ?? .rightOption
        hotkeyMode = defaults.string(forKey: Key.hotkeyMode).flatMap(HotkeyMode.init(rawValue:)) ?? .toggle
        localeIdentifier = defaults.string(forKey: Key.locale) ?? "ko_KR"
        polishEnabled = defaults.object(forKey: Key.polishEnabled) as? Bool ?? true
        polishProvider = defaults.string(forKey: Key.provider).flatMap(PolishProvider.init(rawValue:)) ?? .subscription
        let model = defaults.string(forKey: Key.model).flatMap(PolishModel.init(rawValue:)) ?? .opus
        self.model = model
        apiModelID = defaults.string(forKey: Key.apiModelID) ?? model.apiModelID
        apiModels = defaults.data(forKey: Key.apiModels).flatMap { try? JSONDecoder().decode([ClaudeModel].self, from: $0) } ?? []
        styleInstructions = defaults.string(forKey: Key.style) ?? PromptBuilder.defaultStyleInstructions
        previousStyleInstructions = defaults.string(forKey: Key.previousStyle)
        claudeConfigDirectory = defaults.string(forKey: Key.configDirectory) ?? ""
        appendTrailingSpace = defaults.object(forKey: Key.trailingSpace) as? Bool ?? true
        logTranscripts = defaults.bool(forKey: Key.logTranscripts)
        claudeAccountFallback = defaults.bool(forKey: Key.accountFallback)
    }

    /// 이름이 바뀌기 전의 식별자로 저장된 설정이 있으면 한 번 옮겨 온다. 옛 설정은 지우지 않는다.
    private static func migrateLegacyDefaults(into defaults: UserDefaults) {
        let marker = "migratedLegacyDefaults"
        guard !defaults.bool(forKey: marker) else { return }
        defaults.set(true, forKey: marker)
        var moved = 0
        for identifier in AppPaths.legacyBundleIdentifiers {
            guard let legacy = defaults.persistentDomain(forName: identifier) else { continue }
            for (key, value) in legacy where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
                moved += 1
            }
        }
        if moved > 0 {
            Log.info("예전 식별자의 설정 \(moved)개를 옮김")
        }
    }

    /// 지금 고른 Claude 로그인의 설정 폴더. 빈 문자열은 기본 로그인(~/.claude)이다.
    var selectedLogin: String {
        ClaudeAccounts(setting: claudeConfigDirectory).directories[0]
    }

    /// 다듬을 때 써 볼 로그인의 순서: 고른 로그인, 그리고 자동 전환을 켰다면 이 Mac에서 찾은 나머지 로그인.
    var polishLogins: [String] {
        ClaudeAccounts.order(
            selected: claudeConfigDirectory,
            found: claudeAccountFallback ? ClaudeLogins.directories() : [],
            fallback: claudeAccountFallback
        )
    }

    /// 지금 고른 다듬는 방법과 거기에 필요한 것.
    var polishBackend: PolishBackend {
        switch polishProvider {
        case .subscription: return .claudeCode(configDirectories: polishLogins, model: model)
        case .apiKey: return .api(key: apiKey, model: ModelChoice.model(id: apiModelID, in: apiModels))
        }
    }

    /// 새로 받은 모델 목록을 저장한다. 고른 모델이 목록에서 빠졌으면 같은 계열의 최신으로 바꾼다.
    func updateAPIModels(_ models: [ClaudeModel]) {
        apiModels = models.filter { $0.id.hasPrefix("claude-") }
        let selection = ModelChoice.selection(apiModelID, in: apiModels)
        if selection != apiModelID { apiModelID = selection }
    }

    /// 키체인의 API 키를 읽어 둔다. 앱을 켤 때와 설정 창을 열 때 부른다.
    /// 시험할 때는 환경 변수 `SULSUL_API_KEY`로 다른 키를 쓸 수 있다(저장하지 않는다).
    func loadAPIKey() async {
        if let testKey = ProcessInfo.processInfo.environment["SULSUL_API_KEY"], !testKey.isEmpty {
            apiKey = testKey
            return
        }
        apiKey = await APIKeyStore.load() ?? ""
    }

    /// 키를 키체인에 저장하고 바로 쓴다. 저장하지 못하면 쓰던 키를 그대로 둔다.
    func saveAPIKey(_ key: String) async -> Bool {
        guard await APIKeyStore.save(key) else { return false }
        apiKey = key
        return true
    }

    func deleteAPIKey() async -> Bool {
        guard await APIKeyStore.delete() else { return false }
        apiKey = ""
        return true
    }

    /// 스타일 지시를 저장한다. 바뀌기 전 값은 한 번 되살릴 수 있게 남겨 둔다.
    /// 앱 밖에서 바꾼 다듬기 지시(`scripts/sync-dictionary.sh pull`이 서버에서 받아 적는다)를 읽어 들인다.
    /// 다듬을 때마다, 설정 창을 열 때마다 부른다.
    func reloadStyleInstructions() {
        let stored = defaults.string(forKey: Key.style) ?? PromptBuilder.defaultStyleInstructions
        if stored != styleInstructions { styleInstructions = stored }
        let previous = defaults.string(forKey: Key.previousStyle)
        if previous != previousStyleInstructions { previousStyleInstructions = previous }
    }

    func saveStyleInstructions(_ text: String) {
        guard text != styleInstructions else { return }
        previousStyleInstructions = styleInstructions
        styleInstructions = text
    }
}
