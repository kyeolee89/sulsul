import AppKit
import AVFoundation
import SulsulCore
import SwiftUI

/// 값은 실행 인자 `--show-settings <이름>`에 쓰는 이름이다.
enum SettingsTab: String {
    case general
    case dictionary
    case permissions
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
    /// 사전·다듬기 동기화 주소 입력란. 키체인에 저장된 주소를 불러와 둔다(가려서 보인다).
    @Published var syncLink = ""
    @Published var isSyncing = false
    @Published var syncMessage: String?
    /// 이 Mac과 서버가 둘 다 바뀌어 멈췄다. 남길 쪽을 고르는 단추를 보인다.
    @Published var syncConflict = false
    @Published var lastSync: Date?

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
        refreshPermissions()
        loadSyncLink()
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

    func sync(_ action: SyncScript.Action = .sync) {
        guard !isSyncing else { return }
        isSyncing = true
        syncMessage = nil
        Task {
            await performSync(action)
            isSyncing = false
        }
    }

    private func performSync(_ action: SyncScript.Action) async {
        let link = syncLink.trimmingCharacters(in: .whitespacesAndNewlines)
        // 같은 주소를 다시 붙여 넣은 것이면 저장하지 않는다(저장하면 마지막 동기화 기록이 지워진다).
        if link != savedSyncLink {
            guard let parsed = SyncLink(link) else {
                syncMessage = "주소가 올바르지 않습니다. 휴대폰 앱에 넣은 것과 같은 https://…/dictionary.csv?key=…&secret=… 주소를 넣어 주세요."
                syncConflict = false
                return
            }
            if parsed != SyncLink(savedSyncLink) {
                let saved = await SyncScript.save(parsed)
                guard saved.succeeded else {
                    syncMessage = (["주소를 저장하지 못했습니다."] + saved.problems).joined(separator: "\n")
                    return
                }
                Log.info("사전·다듬기 동기화 주소를 새로 저장함")
            }
            savedSyncLink = link
            syncLink = link
        }

        // 입력 중이라 아직 저장하지 않은 사전 항목을 먼저 저장해야 동기화에 들어가고, 받은 사전을 덮어쓰지 않는다.
        flushDictionary()
        let settings = controller.settings
        let draftSaved = styleDraft == settings.styleInstructions
        let result = await SyncScript.perform(action)

        settings.reloadStyleInstructions()
        if draftSaved { styleDraft = settings.styleInstructions }
        reloadDictionaryIfChangedOutside()
        lastSync = SyncScript.lastSync()
        syncConflict = result.conflicted

        var lines = result.output + result.problems
        if result.conflicted {
            lines.append("이 Mac과 서버의 내용이 서로 달라 덮어쓰지 않고 멈췄습니다. 남길 쪽을 골라 주세요.")
        } else if !result.succeeded {
            lines.insert("동기화하지 못했습니다.", at: 0)
        }
        if !draftSaved {
            lines.append("저장하지 않은 스타일 지시는 동기화하지 않았습니다.")
        }
        syncMessage = lines.joined(separator: "\n")
        let summary = (result.output + result.problems).joined(separator: " / ")
        if result.succeeded {
            Log.info("사전·다듬기 동기화: \(summary)")
        } else {
            Log.error("사전·다듬기 동기화 \(result.conflicted ? "멈춤" : "실패")(\(result.status)): \(summary)")
        }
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
                Picker("모델", selection: $settings.model) {
                    ForEach(PolishModel.allCases) { model in
                        Text(model.displayName).tag(model)
                    }
                }
                Picker("Claude 계정", selection: Binding(
                    get: { settings.selectedLogin },
                    set: { settings.claudeConfigDirectory = $0 }
                )) {
                    ForEach(model.logins) { login in
                        Text(login.title).tag(login.directory)
                    }
                }
                Toggle("한도에 걸리면 다른 계정으로 자동 전환", isOn: $settings.claudeAccountFallback)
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

            Section("사전·다듬기 동기화") {
                SecureField("동기화 주소", text: $model.syncLink, prompt: Text("https://…/dictionary.csv?key=…&secret=…"))
                HStack {
                    Button(model.isSyncing ? "동기화하는 중…" : "동기화") { model.sync() }
                        .disabled(model.isSyncing || model.syncLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if model.isSyncing {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                    if model.syncConflict && !model.isSyncing {
                        Button("서버 것으로 바꾸기") { model.sync(.takeServer) }
                            .help("이 Mac의 전 사전은 dictionary.backup.csv로, 전 스타일 지시는 \"이전 값\"으로 남깁니다")
                        Button("이 Mac 것으로 덮어쓰기") { model.sync(.keepMac) }
                            .help("서버는 바로 전 판을 남깁니다")
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    if let message = model.syncMessage {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(model.syncConflict ? .orange : .secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let last = model.lastSync {
                        Text("마지막 동기화: \(last.formatted(date: .abbreviated, time: .shortened))")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Text("휴대폰 앱에 넣은 것과 같은 주소입니다. 마지막 동기화 뒤 이 Mac에서 사전이나 스타일 지시를 고쳤으면 서버에 올리고, 아니면 서버 것을 받습니다. 양쪽에서 다 고쳤거나, 처음 동기화하는데 서로 다르면 덮어쓰지 않고 멈춥니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("기록") {
                Toggle("받아쓴 내용을 로그 파일에 남기기 (문제 추적용)", isOn: $settings.logTranscripts)
            }
        }
        .formStyle(.grouped)
    }

    private var styleChanged: Bool {
        model.styleDraft != settings.styleInstructions
    }

    private static func localeName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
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
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private let model: SettingsViewModel
    private var window: NSWindow?

    init(settings: AppSettings, controller: DictationController) {
        self.settings = settings
        self.model = SettingsViewModel(controller: controller)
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
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.stopRefreshing()
    }
}
