import AppKit
import AVFoundation
import SulsulCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = AppSettings.shared
    private var controller: DictationController!
    private var settingsWindow: SettingsWindowController!
    private var statusItem: NSStatusItem!
    private var statusSymbol = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        if anotherInstanceIsRunning() {
            Log.info("이미 실행 중이라 종료합니다")
            NSApp.terminate(nil)
            return
        }

        installMainMenu()

        controller = DictationController(settings: settings)
        settingsWindow = SettingsWindowController(settings: settings, controller: controller)
        installStatusItem()
        controller.onStateChange = { [weak self] in
            self?.refreshStatusIcon()
        }
        controller.start()
        refreshStatusIcon()

        Log.info("술술 시작 (손쉬운 사용: \(Permissions.accessibilityGranted ? "허용" : "미허용"), 마이크: \(Self.describe(Permissions.microphoneStatus)), 최근 결과 \(controller.history.count)개, 로그인할 때 실행: \(LoginItem.isEnabled ? "켬" : "끔"))")

        if CommandLine.arguments.contains("--demo-hud") {
            controller.runHUDDemo()
        } else if let requested = requestedSettingsTab() {
            // 실행 인자 `--show-settings <general|dictionary|permissions>`로 설정 창을 바로 연다.
            // `--behind`를 함께 주면 앞으로 가져오지 않는다.
            settingsWindow.show(tab: requested, behind: CommandLine.arguments.contains("--behind"))
        } else if !permissionsGranted {
            // 권한이 빠져 있으면 무엇을 해야 하는지 바로 보여 준다.
            settingsWindow.show(tab: .permissions)
        }
    }

    private var permissionsGranted: Bool {
        Permissions.accessibilityGranted && Permissions.microphoneStatus == .authorized
    }

    private func requestedSettingsTab() -> SettingsTab? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--show-settings"), index + 1 < arguments.count else {
            return nil
        }
        return SettingsTab(rawValue: arguments[index + 1])
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func anotherInstanceIsRunning() -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .contains { $0 != NSRunningApplication.current }
    }

    // MARK: - 메뉴

    /// 설정 창의 입력란에서 ⌘C, ⌘V, ⌘A 같은 단축키가 동작하려면 편집 메뉴가 있어야 한다.
    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "술술 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "편집")
        editMenu.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "다시 실행", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "윈도우")
        windowMenu.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }

    private func installStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func refreshStatusIcon() {
        let symbol: String
        if !permissionsGranted {
            symbol = "mic.slash"
        } else {
            switch controller.activity {
            case .recording: symbol = "mic.fill"
            case .processing: symbol = "ellipsis.circle"
            case .idle: symbol = "mic"
            }
        }
        guard symbol != statusSymbol else { return }
        statusSymbol = symbol
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "술술")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: statusLine(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let copyLast = addItem("마지막 결과 복사", to: menu, action: #selector(copyHistoryItem(_:)))
        copyLast.representedObject = controller.history.first?.text
        copyLast.isEnabled = !controller.history.isEmpty

        if controller.history.count > 1 {
            let recent = NSMenuItem(title: "최근 결과", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for item in controller.history {
                let title = item.text.count > 44 ? String(item.text.prefix(44)) + "…" : item.text
                addItem(title.replacingOccurrences(of: "\n", with: " "), to: submenu, action: #selector(copyHistoryItem(_:)))
                    .representedObject = item.text
            }
            recent.submenu = submenu
            menu.addItem(recent)
        }
        if !controller.history.isEmpty {
            addItem("최근 결과 지우기", to: menu, action: #selector(clearHistory))
        }
        menu.addItem(.separator())

        addItem("Claude로 다듬기", to: menu, action: #selector(togglePolish)).state = settings.polishEnabled ? .on : .off
        let accounts = NSMenuItem(title: "Claude 계정", action: nil, keyEquivalent: "")
        accounts.submenu = makeAccountMenu()
        menu.addItem(accounts)
        addItem("사전 편집…", to: menu, action: #selector(openDictionary))
        addItem("설정…", to: menu, action: #selector(openSettings), key: ",")
        addItem("로그 보기", to: menu, action: #selector(openLog))
        menu.addItem(.separator())

        menu.addItem(withTitle: "술술 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    /// 이 객체의 메서드를 부르는 메뉴 항목을 더한다.
    @discardableResult
    private func addItem(_ title: String, to menu: NSMenu, action: Selector, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func statusLine() -> String {
        if Permissions.microphoneStatus != .authorized {
            return "마이크 권한이 필요합니다"
        }
        if !Permissions.accessibilityGranted {
            return "손쉬운 사용 권한이 필요합니다"
        }
        if !controller.hotkeyActive {
            return "단축키 감지를 시작하지 못했습니다"
        }
        switch settings.hotkeyMode {
        case .toggle: return "\(settings.hotkey.displayName) 한 번 눌러 시작, 다시 눌러 끝"
        case .hold: return "\(settings.hotkey.displayName) 누른 채 말하기"
        }
    }

    @objc private func copyHistoryItem(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        controller.copyToClipboard(text)
    }

    @objc private func clearHistory() {
        controller.clearHistory()
    }

    @objc private func togglePolish() {
        settings.polishEnabled.toggle()
    }

    /// 다듬는 데 쓸 Claude 로그인을 고르는 메뉴. 이 Mac에서 찾은 로그인을 보여 준다.
    private func makeAccountMenu() -> NSMenu {
        let menu = NSMenu()
        for login in ClaudeLogins.choices(selected: settings.selectedLogin) {
            var title = login.title
            if let until = ClaudeCode.skippedUntil(login.directory) {
                title += "  (\(Self.clock.string(from: until))까지 건너뜀)"
            }
            let item = addItem(title, to: menu, action: #selector(selectLogin(_:)))
            item.representedObject = login.directory
            item.state = login.directory == settings.selectedLogin ? .on : .off
        }
        menu.addItem(.separator())
        addItem("한도에 걸리면 다른 계정으로 자동 전환", to: menu, action: #selector(toggleAccountFallback))
            .state = settings.claudeAccountFallback ? .on : .off
        return menu
    }

    @objc private func selectLogin(_ sender: NSMenuItem) {
        guard let directory = sender.representedObject as? String else { return }
        settings.claudeConfigDirectory = directory
    }

    @objc private func toggleAccountFallback() {
        settings.claudeAccountFallback.toggle()
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    @objc private func openSettings() {
        settingsWindow.show(tab: .general)
    }

    @objc private func openDictionary() {
        settingsWindow.show(tab: .dictionary)
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(AppPaths.logFile)
    }

    private static func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "허용"
        case .denied: return "거부"
        case .restricted: return "제한"
        case .notDetermined: return "미정"
        @unknown default: return "알 수 없음"
        }
    }
}
