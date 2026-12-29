import AppKit
import AVFoundation
import SulsulCore
import SwiftUI

/// 값은 실행 인자 `--show-settings <이름>`에 쓰는 이름이다.
enum SettingsTab: String {
    case general
    case dictionary
    case sync
    case permissions
}

/// 동기화가 덮어쓰기 전에 멈춘 일. 남길 쪽을 고르는 단추를 보인다.
enum SyncPending: Equatable {
    /// 올리려는데 마지막 동기화 뒤 서버도 바뀌었다
    case overwriteServer
    /// 내려받으려는데 마지막 동기화 뒤 이 Mac 도 바뀌었다
    case overwriteLocal
    /// 알아서 맞추려는데 양쪽 다 바뀌었다
    case chooseSide
}

struct DictionaryRow: Identifiable, Equatable {
    let id = UUID()
    var term: String
    /// 쉼표로 구분한 목록.
    var aliasesText: String
}

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var tab: SettingsTab = .general
    @Published var rows: [DictionaryRow] = []
    @Published var dictionaryMessage: String?
    @Published var accessibilityGranted = false
    @Published var microphoneStatus: AVAuthorizationStatus = .notDetermined
    @Published var hotkeyActive = false
    @Published var testResult = ""
    @Published var isTesting = false
    @Published var locales: [String] = ["ko_KR"]
    /// 스타일 지시 입력란의 내용. "저장"을 누르기 전까지는 설정에 반영되지 않는다.
    @Published var styleDraft = ""
    @Published var launchAtLogin = false
    @Published var launchAtLoginMessage: String?
    /// 고를 수 있는 Claude 로그인.
    @Published var logins: [ClaudeLogin] = []
    /// API 키 입력란. 저장하면 비운다. 저장된 키는 입력란에 다시 불러오지 않는다.
    @Published var apiKeyDraft = ""
    @Published var apiKeyMessage: String?
    @Published var isCheckingAPIKey = false
    /// "모델 목록 새로 받기"의 결과.
    @Published var modelMessage: String?
    @Published var isLoadingModels = false
    /// 사전·다듬기 동기화 주소 입력란. 키체인에 저장된 주소를 불러와 둔다(가려서 보인다).
    @Published var syncLink = ""
    @Published var isSyncing = false
    @Published var syncMessage: String?
    /// 덮어쓰기 전에 멈췄다. 남길 쪽을 고르는 단추를 보인다.
    @Published var syncPending: SyncPending?
    @Published var lastSync: Date?
    /// "서버와 비교" 결과
    @Published var syncDiff: SyncDiff?
    @Published var syncDiffDate: Date?
    @Published var syncDiffProblem: String?
    /// 원문 보기에 띄운 글. 닫으면 nil
    @Published var rawTexts: RawTexts?
    /// 메뉴바에서 한 동기화의 결과를 알린다(술술 상태 창)
    var announce: (_ text: String, _ isError: Bool) -> Void = { _, _ in }
    /// 멈췄을 때 무엇이 다른지 보이려고 동기화 탭을 연다
    var showSyncTab: () -> Void = {}

    private let controller: DictationController
    private var savedRows: [DictionaryRow] = []
    /// 사전 파일을 읽거나 쓴 시점의 수정 시각. 그 뒤 밖에서 바뀌었는지 알아보는 데 쓴다.
    private var dictionaryFileDate: Date?
    private var saveTask: Task<Void, Never>?
    private var refreshTimer: Timer?
    /// 키체인에 저장돼 있는 동기화 주소. 입력란이 이것과 다르면 동기화하기 전에 새로 저장한다.
    private var savedSyncLink = ""

    init(controller: DictationController) {
        self.controller = controller
    }

    var dictionaryFileURL: URL {
        controller.dictionaryStore.fileURL
    }

    /// 창을 열 때마다 파일과 권한 상태를 다시 읽는다.
    func reload() {
        reloadDictionary()
        controller.settings.reloadStyleInstructions()
        styleDraft = controller.settings.styleInstructions
        launchAtLogin = LoginItem.isEnabled
        launchAtLoginMessage = nil
        logins = ClaudeLogins.choices(selected: controller.settings.selectedLogin)
        apiKeyMessage = nil
        modelMessage = nil
        refreshPermissions()
        loadSyncLink()
        Task {
            await controller.settings.loadAPIKey()
            await refreshModelsQuietly()
        }
        Task {
            let supported = await SpeechEngine.supportedLocaleIdentifiers()
            if !supported.isEmpty {
                locales = supported
            }
        }
    }

    func startRefreshing() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshPermissions()
                self?.reloadDictionaryIfChangedOutside()
            }
        }
    }

    func stopRefreshing() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        flushDictionary()
    }

    func refreshPermissions() {
        let accessibility = Permissions.accessibilityGranted
        let microphone = Permissions.microphoneStatus
        let hotkey = controller.hotkeyActive
        if accessibility != accessibilityGranted { accessibilityGranted = accessibility }
        if microphone != microphoneStatus { microphoneStatus = microphone }
        if hotkey != hotkeyActive { hotkeyActive = hotkey }
    }

    // MARK: 로그인할 때 실행

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
            launchAtLoginMessage = LoginItem.needsApproval
                ? "시스템 설정 > 일반 > 로그인 항목에서 술술을 허용해 주세요."
                : nil
        } catch {
            launchAtLoginMessage = "로그인 항목을 바꾸지 못했습니다: \(error.localizedDescription)"
        }
        launchAtLogin = LoginItem.isEnabled
    }

    // MARK: 사전

    private func reloadDictionary() {
        do {
            rows = try controller.dictionaryStore.load().normalizedEntries.map {
                DictionaryRow(term: $0.term, aliasesText: $0.aliases.joined(separator: ", "))
            }
            dictionaryMessage = nil
        } catch {
            rows = []
            dictionaryMessage = "사전 파일을 읽지 못했습니다. 여기서 항목을 고치면 기존 파일은 dictionary.broken.csv로 보관됩니다."
        }
        savedRows = rows
        dictionaryFileDate = currentDictionaryFileDate()
    }

    /// 창을 열어 둔 사이 파일이 밖에서 바뀌었으면(직접 고쳤거나 Claude에게 시킨 경우) 다시 읽는다.
    /// 그대로 두면 여기서 다음에 저장할 때 밖에서 고친 내용을 덮어쓰게 된다.
    private func reloadDictionaryIfChangedOutside() {
        guard rows == savedRows, currentDictionaryFileDate() != dictionaryFileDate else { return }
        reloadDictionary()
    }

    private func currentDictionaryFileDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: dictionaryFileURL.path))?[.modificationDate] as? Date
    }

    func addRow() {
        rows.append(DictionaryRow(term: "", aliasesText: ""))
    }

    func removeRow(id: DictionaryRow.ID) {
        rows.removeAll { $0.id == id }
    }

    /// 입력이 잠깐 멈추면 저장한다.
    func rowsChanged() {
        guard rows != savedRows else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.flushDictionary()
        }
    }

    private func flushDictionary() {
        saveTask?.cancel()
        saveTask = nil
        guard rows != savedRows else { return }
        let dictionary = UserDictionary(entries: rows.map { row in
            DictionaryEntry(term: row.term, aliases: DictionaryCSV.splitAliases(row.aliasesText))
        })
        do {
            try controller.dictionaryStore.save(dictionary)
            savedRows = rows
            dictionaryFileDate = currentDictionaryFileDate()
            dictionaryMessage = nil
        } catch {
            dictionaryMessage = "사전을 저장하지 못했습니다: \(error.localizedDescription)"
        }
    }

    // MARK: 사전·다듬기 동기화

    private func loadSyncLink() {
        lastSync = SyncScript.lastSync()
        Task {
            let stored = await SyncScript.storedLink() ?? ""
            // 그 사이 입력란을 고쳤으면 덮어쓰지 않는다.
            if syncLink == savedSyncLink { syncLink = stored }
            savedSyncLink = stored
        }
    }

    /// 지금 쓰는 서버(키와 시크릿 없이). 주소를 넣지 않았으면 nil
    var syncServer: String? {
        SyncLink(savedSyncLink)?.server
    }

    var syncLinkChanged: Bool {
        syncLink.trimmingCharacters(in: .whitespacesAndNewlines) != savedSyncLink
    }

    /// 휴대폰 앱이나 다른 Mac 에 넣을 주소를 클립보드로만 꺼낸다(화면에는 내지 않는다)
    func copySyncLink() {
        Task {
            guard let link = await SyncScript.storedLink() else {
                syncMessage = "저장된 주소가 없습니다."
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
            syncMessage = "주소를 클립보드에 복사했습니다(키와 시크릿이 들어 있습니다). 휴대폰 앱이나 다른 Mac 에 붙여 넣으면 됩니다."
        }
    }

    /// 주소만 저장한다(주고받지 않음)
    func saveSyncLink() {
        guard !isSyncing else { return }
        isSyncing = true
        syncMessage = nil
        Task {
            if await saveLinkIfChanged() {
                syncMessage = "주소를 저장했습니다. 서버가 바뀌었으면 다음 동기화는 처음 동기화처럼 견줍니다."
            }
            isSyncing = false
        }
    }

    /// - Parameter fromMenu: 메뉴바에서 했다. 결과를 술술 상태 창으로도 알린다
    func sync(_ action: SyncScript.Action = .sync, fromMenu: Bool = false) {
        guard !isSyncing else { return }
        isSyncing = true
        syncMessage = nil
        syncPending = nil
        Task {
            await performSync(action, fromMenu: fromMenu)
            isSyncing = false
            // 비교를 보고 있었거나 멈췄으면 지금 상태로 다시 견준다
            if syncDiff != nil || syncPending != nil { compareWithServer() }
        }
    }

    /// 서버와 견주기만 한다
    func compareWithServer() {
        guard !isSyncing else { return }
        isSyncing = true
        Task {
            if await saveLinkIfChanged() {
                flushDictionary()
                let result = await SyncScript.diff()
                if result.succeeded {
                    syncDiff = SyncDiff.parse(result.rawOutput)
                    syncDiffProblem = nil
                } else {
                    syncDiff = nil
                    syncDiffProblem = (["비교하지 못했습니다."] + result.problems).joined(separator: "\n")
                }
                syncDiffDate = Date()
            }
            isSyncing = false
        }
    }

    /// 서버와 이 Mac 의 사전, 다듬기 지시를 그대로 나란히 보인다
    func showRaw() {
        guard !isSyncing else { return }
        isSyncing = true
        Task {
            if await saveLinkIfChanged() {
                flushDictionary()
                let raw = await SyncScript.raw()
                rawTexts = raw.texts
                if raw.texts == nil {
                    syncMessage = (["원문을 받지 못했습니다."] + raw.result.problems).joined(separator: "\n")
                }
            }
            isSyncing = false
        }
    }

    /// 입력란의 주소가 저장된 것과 다르면 저장한다. 주소가 잘못됐거나 저장하지 못했으면 false
    private func saveLinkIfChanged() async -> Bool {
        let link = syncLink.trimmingCharacters(in: .whitespacesAndNewlines)
        // 같은 주소를 다시 붙여 넣은 것이면 저장하지 않는다(저장하면 마지막 동기화 기록이 지워진다).
        guard link != savedSyncLink else { return true }
        guard let parsed = SyncLink(link) else {
            syncMessage = "주소가 올바르지 않습니다. 휴대폰 앱에 넣은 것과 같은 https://…/dictionary.csv?key=…&secret=… 주소를 넣어 주세요."
            return false
        }
        if parsed != SyncLink(savedSyncLink) {
            let saved = await SyncScript.save(parsed)
            guard saved.succeeded else {
                syncMessage = (["주소를 저장하지 못했습니다."] + saved.problems).joined(separator: "\n")
                return false
            }
            Log.info("동기화 주소를 새로 저장함")
        }
        savedSyncLink = link
        syncLink = link
        return true
    }

    private func performSync(_ action: SyncScript.Action, fromMenu: Bool) async {
        guard await saveLinkIfChanged() else { return }

        // 입력 중이라 아직 저장하지 않은 사전 항목을 먼저 저장해야 동기화에 들어가고, 받은 사전을 덮어쓰지 않는다.
        flushDictionary()
        let settings = controller.settings
        let draftSaved = styleDraft == settings.styleInstructions
        let result = await SyncScript.perform(action)

        settings.reloadStyleInstructions()
        if draftSaved { styleDraft = settings.styleInstructions }
        reloadDictionaryIfChangedOutside()
        lastSync = SyncScript.lastSync()
        if result.conflicted {
            syncPending = switch action {
            case .push: .overwriteServer
            case .pull: .overwriteLocal
            default: .chooseSide
            }
        }

        var lines = result.output + result.problems
        if result.conflicted {
            lines.append("덮어쓰지 않고 멈췄습니다. 아래 차이를 보고 남길 쪽을 골라 주세요.")
        } else if !result.succeeded {
            lines.insert("동기화하지 못했습니다.", at: 0)
        }
        if !draftSaved {
            lines.append("저장하지 않은 스타일 지시는 동기화하지 않았습니다.")
        }
        syncMessage = lines.joined(separator: "\n")
        let summary = (result.output + result.problems).joined(separator: " / ")
        if result.succeeded {
            Log.info("동기화(\(action.arguments.joined(separator: " "))): \(summary)")
        } else {
            Log.error("동기화(\(action.arguments.joined(separator: " "))) \(result.conflicted ? "멈춤" : "실패")(\(result.status)): \(summary)")
        }
        if fromMenu {
            if result.conflicted {
                announce("동기화를 멈췄습니다. 설정에서 남길 쪽을 골라 주세요", true)
                showSyncTab()
            } else {
                announce(result.succeeded ? Self.menuSummary(result.output) : "동기화하지 못했습니다", !result.succeeded)
            }
        }
    }

    /// 상태 창에 띄울 짧은 요약. 스크립트 출력에서 괄호 설명과 둘째 문장을 뗀다.
    /// 예: "사전: 올렸습니다 30개 항목 / 다듬기 지시: 이미 같습니다"
    private static func menuSummary(_ output: [String]) -> String {
        let parts = output.map { line in
            var short = line
            if let range = short.range(of: " (") { short = String(short[..<range.lowerBound]) }
            if let range = short.range(of: ". ") { short = String(short[..<range.lowerBound]) }
            return short
        }
        return parts.isEmpty ? "동기화했습니다" : parts.joined(separator: " / ")
    }

    // MARK: Claude API 키

    /// 입력란의 키를 API에 확인하고 저장한다. 서버가 거절한 키는 저장하지 않아, 쓰던 키가 있으면 그대로 남는다.
    func saveAPIKey() {
        guard !isCheckingAPIKey else { return }
        guard let key = ClaudeAPIKey.normalized(apiKeyDraft) else {
            apiKeyMessage = "키 모양이 아닙니다. sk-ant- 로 시작하는 키만 붙여 넣어 주세요."
            return
        }
        isCheckingAPIKey = true
        apiKeyMessage = nil
        let settings = controller.settings
        Task {
            defer { isCheckingAPIKey = false }
            var models: [ClaudeModel] = []
            var problem: String?
            do {
                // 모델 목록 조회는 요금이 나가지 않는다.
                models = try await ClaudeAPIClient(apiKey: key).listModels()
            } catch {
                let reason = Self.reason(error)
                if case PolishError.invalidAPIKey = error {
                    apiKeyMessage = "저장하지 않았습니다. Claude가 이 키를 받지 않습니다. (\(reason))"
                    return
                }
                problem = reason
            }
            guard await settings.saveAPIKey(key) else {
                apiKeyMessage = "키체인에 저장하지 못했습니다."
                return
            }
            apiKeyDraft = ""
            if !models.isEmpty { settings.updateAPIModels(models) }
            apiKeyMessage = problem.map { "저장했지만 확인하지 못했습니다. (\($0))" }
                ?? "키를 확인하고 저장했습니다. 실제로 다듬어지는지는 아래 \"다듬기 확인\"으로 볼 수 있습니다."
        }
    }

    func deleteAPIKey() {
        guard !isCheckingAPIKey else { return }
        isCheckingAPIKey = true
        Task {
            apiKeyMessage = await controller.settings.deleteAPIKey() ? "키를 지웠습니다." : "키를 지우지 못했습니다."
            isCheckingAPIKey = false
        }
    }

    // MARK: 모델 목록

    /// "모델 목록 새로 받기". 결과를 글로 알린다.
    func reloadModels() {
        guard !isLoadingModels else { return }
        isLoadingModels = true
        modelMessage = nil
        Task {
            defer { isLoadingModels = false }
            do {
                try await fetchModels()
                modelMessage = "쓸 수 있는 모델 \(controller.settings.apiModels.count)개를 받았습니다."
            } catch {
                modelMessage = "모델 목록을 받지 못했습니다. (\(Self.reason(error)))"
            }
        }
    }

    /// 설정 창을 열 때 새 모델이 나왔는지 조용히 확인한다. 받지 못하면 전에 받은 목록을 그대로 쓴다.
    func refreshModelsQuietly() async {
        guard controller.settings.polishProvider == .apiKey, !controller.settings.apiKey.isEmpty else { return }
        do {
            try await fetchModels()
        } catch {
            Log.info("모델 목록을 새로 받지 못함: \(Self.reason(error))")
        }
    }

    private func fetchModels() async throws {
        let settings = controller.settings
        let key = settings.apiKey
        let models = try await ClaudeAPIClient(apiKey: key).listModels()
        // 받는 사이 키를 바꿨으면 그 키로 받은 목록을 덮어쓰지 않는다.
        guard key == settings.apiKey, !models.isEmpty else { return }
        settings.updateAPIModels(models)
    }

    private static func reason(_ error: Error) -> String {
        [error.localizedDescription, (error as? LocalizedError)?.failureReason].compactMap { $0 }.joined(separator: ": ")
    }

    // MARK: 다듬기 확인

    func runTest() {
        guard !isTesting else { return }
        isTesting = true
        testResult = ""
        Task {
            testResult = await controller.testPolish()
            isTesting = false
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        TabView(selection: $model.tab) {
            GeneralTab(settings: settings, model: model)
                .tabItem { Label("일반", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            DictionaryTab(model: model)
                .tabItem { Label("사전", systemImage: "character.book.closed") }
                .tag(SettingsTab.dictionary)
            SyncTab(model: model)
                .tabItem { Label("동기화", systemImage: "arrow.triangle.2.circlepath") }
                .tag(SettingsTab.sync)
            PermissionsTab(model: model)
                .tabItem { Label("권한", systemImage: "lock.shield") }
                .tag(SettingsTab.permissions)
        }
        .padding(16)
        .frame(width: 620, height: 560)
    }
}

private struct GeneralTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: SettingsViewModel
    @State private var showsPrompts = false

    var body: some View {
        Form {
            Section("받아쓰기") {
                Picker("단축키", selection: $settings.hotkey) {
                    ForEach(HotkeyChoice.allCases) { choice in
                        Text(choice.displayName).tag(choice)
                    }
                }
                Picker("단축키 동작", selection: $settings.hotkeyMode) {
                    ForEach(HotkeyMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Picker("인식 언어", selection: $settings.localeIdentifier) {
                    ForEach(model.locales, id: \.self) { identifier in
                        Text(Self.localeName(identifier)).tag(identifier)
                    }
                }
                Toggle("넣은 글 뒤에 공백 추가", isOn: $settings.appendTrailingSpace)
                Toggle("로그인할 때 술술 실행", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                if let message = model.launchAtLoginMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }

            Section("다듬기") {
                Toggle("Claude로 다듬기", isOn: $settings.polishEnabled)
                Button("적용되는 프롬프트 보기…") { showsPrompts = true }
                    .sheet(isPresented: $showsPrompts) {
                        PromptSheet(context: PolishContext(
                            dictionary: DictionaryStore().loadOrEmpty(), styleInstructions: settings.styleInstructions
                        ))
                    }
                Picker("다듬는 방법", selection: $settings.polishProvider) {
                    ForEach(PolishProvider.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .onChange(of: settings.polishProvider) { Task { await model.refreshModelsQuietly() } }
                switch settings.polishProvider {
                case .subscription:
                    Picker("Claude 계정", selection: Binding(
                        get: { settings.selectedLogin },
                        set: { settings.claudeConfigDirectory = $0 }
                    )) {
                        ForEach(model.logins) { login in
                            Text(login.title).tag(login.directory)
                        }
                    }
                    Toggle("한도에 걸리면 다른 계정으로 자동 전환", isOn: $settings.claudeAccountFallback)
                    Picker(selection: $settings.model) {
                        ForEach(PolishModel.allCases) { model in
                            Text(model.displayName).tag(model)
                        }
                    } label: {
                        Text("모델")
                        Text("버전은 이 Mac의 Claude Code가 아는 최신으로 정해집니다.")
                    }
                case .apiKey:
                    apiKeyFields
                    apiModelFields
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("스타일 지시")
                        if styleChanged {
                            Text("저장하지 않은 변경이 있습니다")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                    }
                    TextEditor(text: $model.styleDraft)
                        .font(.body)
                        .frame(height: 84)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                    // 아래 버튼들은 입력란만 바꾼다. "저장"을 눌러야 실제로 반영된다.
                    HStack {
                        Button("기본값 불러오기") {
                            model.styleDraft = PromptBuilder.defaultStyleInstructions
                        }
                        if let previous = settings.previousStyleInstructions {
                            Button("이전 값 불러오기") {
                                model.styleDraft = previous
                            }
                            .help("직전에 저장돼 있던 스타일 지시를 입력란에 불러옵니다")
                        }
                        Spacer()
                        Button("되돌리기") {
                            model.styleDraft = settings.styleInstructions
                        }
                        .disabled(!styleChanged)
                        Button("저장") {
                            settings.saveStyleInstructions(model.styleDraft)
                        }
                        .disabled(!styleChanged)
                        .buttonStyle(.borderedProminent)
                    }
                    .controlSize(.small)
                }
                if settings.polishProvider == .subscription {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Claude 설정 폴더", text: $settings.claudeConfigDirectory, prompt: Text("비워 두면 ~/.claude"), axis: .vertical)
                            .lineLimit(1...3)
                        Text("위에서 고른 계정의 폴더입니다. 목록에 없는 로그인을 쓰려면 그 설정 폴더를 직접 적습니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .onChange(of: settings.claudeConfigDirectory) {
                        model.logins = ClaudeLogins.choices(selected: settings.selectedLogin)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button("다듬기 확인") { model.runTest() }
                            .disabled(model.isTesting)
                        if model.isTesting {
                            ProgressView().controlSize(.small)
                        }
                    }
                    if !model.testResult.isEmpty {
                        Text(model.testResult)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Section("기록") {
                Toggle("받아쓴 내용을 로그 파일에 남기기 (문제 추적용)", isOn: $settings.logTranscripts)
            }
        }
        .formStyle(.grouped)
    }

    /// API 키를 넣고, 확인하고, 지우는 칸.
    private var apiKeyFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SecureField("API 키", text: $model.apiKeyDraft, prompt: Text("sk-ant-…"))
                    .onSubmit { model.saveAPIKey() }
                if model.isCheckingAPIKey {
                    ProgressView().controlSize(.small)
                }
                Button("확인하고 저장") { model.saveAPIKey() }
                    .disabled(model.apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isCheckingAPIKey)
            }
            HStack {
                if settings.apiKey.isEmpty {
                    Text("저장된 키가 없습니다. 키를 넣기 전에는 받아쓴 글이 다듬어지지 않은 채 들어갑니다.")
                        .foregroundStyle(.orange)
                } else {
                    Text("저장된 키: \(ClaudeAPIKey.hint(settings.apiKey))")
                    Button("지우기") { model.deleteAPIKey() }
                        .controlSize(.small)
                        .disabled(model.isCheckingAPIKey)
                }
            }
            .font(.callout)
            if let message = model.apiKeyMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Text("키는 platform.claude.com 에서 만들고, 이 Mac의 키체인에만 저장합니다. 구독과 별개로 쓴 만큼 API 요금이 나가며, 실패해도 구독으로 넘어가지 않습니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// API 키로 다듬을 때 쓸 모델. 목록은 Models API에서 받는다.
    private var apiModelFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("모델", selection: $settings.apiModelID) {
                if !settings.apiModels.contains(where: { $0.id == settings.apiModelID }) {
                    Text(ModelChoice.model(id: settings.apiModelID, in: []).displayName).tag(settings.apiModelID)
                }
                ForEach(settings.apiModels) { item in
                    Text(ModelChoice.label(item, in: settings.apiModels)).tag(item.id)
                }
            }
            if let newer = ModelChoice.newer(than: settings.apiModelID, in: settings.apiModels) {
                HStack {
                    Text("새 버전이 있습니다: \(newer.displayName)")
                        .foregroundStyle(.orange)
                    Button("새 버전으로 바꾸기") { settings.apiModelID = newer.id }
                        .controlSize(.small)
                }
                .font(.callout)
            }
            HStack {
                Button("모델 목록 새로 받기") { model.reloadModels() }
                    .disabled(settings.apiKey.isEmpty || model.isLoadingModels)
                if model.isLoadingModels {
                    ProgressView().controlSize(.small)
                }
                if let message = model.modelMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var styleChanged: Bool {
        model.styleDraft != settings.styleInstructions
    }

    private static func localeName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}

/// 사전과 다듬기 지시 동기화: 서버 주소, 올리기, 내려받기, 서버와 비교
private struct SyncTab: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        Form {
            Section {
                SecureField("동기화 주소", text: $model.syncLink, prompt: Text("https://…/dictionary.csv?key=…&secret=…"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("저장") { model.saveSyncLink() }
                        .disabled(model.isSyncing || !model.syncLinkChanged)
                    Button("주소 복사") { model.copySyncLink() }
                        .disabled(model.syncServer == nil)
                        .help("휴대폰 앱이나 다른 Mac 에 넣을 주소를 클립보드에 복사합니다")
                    Spacer()
                }
                LabeledContent("지금 쓰는 서버") {
                    Text(model.syncServer ?? "아직 넣지 않았습니다")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            } header: {
                Text("서버 주소")
            } footer: {
                Text("휴대폰 앱에 넣은 것과 같은 주소입니다. 키와 시크릿이 들어 있어 가려서 보이고, 이 Mac 의 키체인에만 저장합니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button("서버와 비교") { model.compareWithServer() }
                    Button("원문 보기") { model.showRaw() }
                        .help("서버와 이 Mac 의 사전, 다듬기 지시를 그대로 나란히 봅니다")
                    Button("올리기") { model.sync(.push) }
                        .help("이 Mac 의 사전과 다듬기 지시를 서버에 올립니다")
                    Button("내려받기") { model.sync(.pull) }
                        .help("서버 것을 받습니다. 전 사전은 dictionary.backup.csv, 전 스타일 지시는 \"이전 값\"으로 남깁니다")
                    Button("알아서 맞추기") { model.sync(.sync) }
                        .help("마지막 동기화 뒤 바뀐 쪽을 반대쪽으로 옮깁니다")
                    if model.isSyncing {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                }
                .disabled(model.isSyncing || model.syncLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let pending = model.syncPending, !model.isSyncing {
                    HStack {
                        switch pending {
                        case .overwriteServer:
                            Button("서버 것을 덮어쓰고 올리기") { model.sync(.keepMac) }
                                .help("서버는 바로 전 판을 남깁니다")
                        case .overwriteLocal:
                            Button("이 Mac 것을 덮어쓰고 내려받기") { model.sync(.takeServer) }
                                .help("이 Mac 의 전 사전은 dictionary.backup.csv 로, 전 스타일 지시는 \"이전 값\"으로 남깁니다")
                        case .chooseSide:
                            Button("서버 것으로 바꾸기") { model.sync(.takeServer) }
                                .help("이 Mac 의 전 사전은 dictionary.backup.csv 로, 전 스타일 지시는 \"이전 값\"으로 남깁니다")
                            Button("이 Mac 것으로 덮어쓰기") { model.sync(.keepMac) }
                                .help("서버는 바로 전 판을 남깁니다")
                        }
                        Button("그만두기") { model.syncPending = nil }
                        Spacer()
                    }
                }
                if let message = model.syncMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(model.syncPending != nil ? .orange : .secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let last = model.lastSync {
                    Text("마지막 동기화: \(last.formatted(date: .abbreviated, time: .shortened))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("주고받기")
            } footer: {
                Text("올리기와 내려받기는 마지막 동기화 뒤 반대쪽도 바뀌었으면 덮어쓰지 않고 멈춥니다. 알아서 맞추기는 이 Mac 에서 고친 것은 올리고, 아니면 서버 것을 받습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let problem = model.syncDiffProblem {
                Section("서버와 비교") {
                    Text(problem).font(.callout).foregroundStyle(.orange)
                }
            } else if let diff = model.syncDiff {
                ForEach(Array(diff.sections.enumerated()), id: \.offset) { _, section in
                    Section {
                        Text(section.summary)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(section.differs ? .primary : .secondary)
                        ForEach(Array(section.notes.dropFirst(section.lines.isEmpty ? 1 : 0).enumerated()), id: \.offset) { _, note in
                            Text(note).font(.callout).foregroundStyle(.secondary)
                        }
                        if !section.lines.isEmpty {
                            SyncDiffLines(lines: section.lines)
                        }
                    } header: {
                        Text("서버와 비교: \(section.title)" + (model.syncDiffDate.map { " (\($0.formatted(date: .omitted, time: .standard)))" } ?? ""))
                    }
                }
                Text("− 서버에만 있는 줄, + 이 Mac 에만 있는 줄")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(item: $model.rawTexts) { RawTextSheet(texts: $0) }
    }
}

/// 줄 차이. − 는 서버에만, + 는 이 Mac 에만 있는 줄
private struct SyncDiffLines: View {
    let lines: [SyncDiff.Line]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 6) {
                    Text(Self.sign(line.kind)).frame(width: 10).foregroundStyle(Self.color(line.kind))
                    Text(line.text.isEmpty ? " " : line.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11, design: .monospaced))
                .padding(.vertical, 1)
                .padding(.horizontal, 4)
                .background(Self.color(line.kind).opacity(line.kind == .server || line.kind == .local ? 0.16 : 0))
            }
        }
        .textSelection(.enabled)
    }

    private static func sign(_ kind: SyncDiff.Kind) -> String {
        switch kind {
        case .same, .gap: " "
        case .server: "−"
        case .local: "+"
        }
    }

    private static func color(_ kind: SyncDiff.Kind) -> Color {
        switch kind {
        case .same, .gap: .secondary
        case .server: .red
        case .local: .green
        }
    }
}

private struct DictionaryTab: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("자주 쓰는 고유명사와 전문 용어를 등록하면 그 표기로 받아씁니다. 잘못 받아 적히는 말이 있으면 쉼표로 구분해 적어 두세요. 흔한 낱말과 소리가 같은 말은 적지 않고 표기만 등록하는 편이 안전합니다. 사전은 CSV 파일이라 직접 고쳐도 되고, 고친 내용은 다음 받아쓰기부터 반영됩니다.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let message = model.dictionaryMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Text("표기").frame(width: 180, alignment: .leading)
                Text("잘못 받아 적히는 말")
                Spacer()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)

            List {
                ForEach($model.rows) { $row in
                    HStack(spacing: 8) {
                        TextField("예: GitHub", text: $row.term)
                            .frame(width: 180)
                        TextField("예: 깃허브, 깃헙", text: $row.aliasesText)
                        Button {
                            model.removeRow(id: row.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("이 항목 삭제")
                    }
                    .textFieldStyle(.roundedBorder)
                }
            }
            .listStyle(.inset)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))

            HStack {
                Button {
                    model.addRow()
                } label: {
                    Label("항목 추가", systemImage: "plus")
                }
                Spacer()
                Button("사전 파일 보기") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.dictionaryFileURL])
                }
            }
        }
        .padding(.top, 8)
        .onChange(of: model.rows) {
            model.rowsChanged()
        }
    }
}

private struct PermissionsTab: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PermissionRow(
                title: "마이크",
                detail: "말한 내용을 받아쓰는 데 필요합니다. 음성은 이 Mac 안에서 글자로 바뀝니다.",
                granted: model.microphoneStatus == .authorized
            ) {
                if model.microphoneStatus == .notDetermined {
                    Button("허용 요청") {
                        Task {
                            _ = await Permissions.requestMicrophone()
                            model.refreshPermissions()
                        }
                    }
                } else {
                    Button("설정 열기") { Permissions.openSystemSettings(.microphone) }
                }
            }

            PermissionRow(
                title: "손쉬운 사용",
                detail: "단축키를 감지하고 받아쓴 글을 커서 위치에 붙여 넣는 데 필요합니다.",
                granted: model.accessibilityGranted
            ) {
                Button("설정 열기") {
                    Permissions.promptAccessibility()
                    Permissions.openSystemSettings(.accessibility)
                }
            }

            Divider()

            Label(
                model.hotkeyActive ? "단축키를 감지하고 있습니다" : "단축키 감지를 시작하지 못했습니다 (손쉬운 사용 권한 필요)",
                systemImage: model.hotkeyActive ? "keyboard.badge.ellipsis" : "keyboard"
            )
            .foregroundStyle(model.hotkeyActive ? .primary : .secondary)

            Text("권한을 허용했는데도 동작하지 않으면 앱을 종료했다가 다시 실행하세요.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(20)
    }
}

private struct PermissionRow<Action: View>: View {
    let title: String
    let detail: String
    let granted: Bool
    @ViewBuilder let action: () -> Action

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title2)
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if granted {
                Text("허용됨").foregroundStyle(.secondary)
            } else {
                action()
            }
        }
    }
}

/// 설정 창. 메뉴바 전용 앱이라 창을 열 때 앱을 앞으로 가져와야 글자를 입력할 수 있다.
/// 창이 열려 있는 동안은 Dock 과 ⌘Tab 에 나타나고, 닫으면 다시 메뉴바에만 남는다.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private let model: SettingsViewModel
    private var window: NSWindow?

    init(settings: AppSettings, controller: DictationController) {
        self.settings = settings
        self.model = SettingsViewModel(controller: controller)
        super.init()
        model.announce = { [weak controller] text, isError in controller?.announce(text, isError: isError) }
        model.showSyncTab = { [weak self] in self?.show(tab: .sync) }
    }

    /// 메뉴바에서 고른 동기화. 창이 닫혀 있으면 파일을 먼저 읽어 두고 뒤에서 한다
    func runSync(_ action: SyncScript.Action) {
        if window?.isVisible != true { model.reload() }
        model.sync(action, fromMenu: true)
    }

    /// 메뉴바에서 고른 "서버와 비교": 동기화 탭을 열고 견준다
    func compareWithServer() {
        show(tab: .sync)
        model.compareWithServer()
    }

    /// 메뉴바에서 고른 "원문 보기"
    func showRaw() {
        show(tab: .sync)
        model.showRaw()
    }

    var isSyncing: Bool { model.isSyncing }

    /// Dock 아이콘을 눌렀을 때. 창이 이미 떠 있으면 앞으로만 가져온다(다시 읽으면 치던 스타일 지시가 지워진다)
    func reopen() {
        guard let window, window.isVisible || window.isMiniaturized else {
            show(tab: .general)
            return
        }
        Activation.present(window, name: "설정 창")
    }

    /// - Parameter behind: 앞으로 가져오지 않고 다른 창들 뒤에 연다. 작업 중인 화면을 가리지 않고 모양만 확인할 때 쓴다.
    func show(tab: SettingsTab, behind: Bool = false) {
        model.tab = tab
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(settings: settings, model: model))
            let window = NSWindow(contentViewController: hosting)
            window.title = "술술 설정"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        model.reload()
        model.startRefreshing()
        if behind {
            window?.orderBack(nil)
        } else {
            // 창이 열려 있는 동안은 Dock 과 ⌘Tab 에 보통 앱처럼 나타나고, 다른 앱이 앞에 있어도 맨 앞에 온다
            if let window { Activation.present(window, name: "설정 창") }
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.stopRefreshing()
        // 창이 다 닫힌 다음 다시 메뉴바 앱으로(Dock 에서 사라짐)
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
