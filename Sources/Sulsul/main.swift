import AppKit
import SulsulCore

// claude 프로세스가 먼저 끝난 뒤 파이프에 쓰면 SIGPIPE로 앱이 죽는다. 오류로 받도록 무시한다.
signal(SIGPIPE, SIG_IGN)
// 이름이 바뀌기 전의 자료를 새 자리로 옮긴다. 로그 파일을 만들기 전에 해야 한다.
AppPaths.migrateLegacyData()
Log.enableFileOutput()

let launchArguments = Array(CommandLine.arguments.dropFirst())

// 마이크와 화면 없이 받아쓰기·다듬기 경로를 확인하는 모드. SelfTest.swift 참고.
if launchArguments.first == "--selftest" {
    Task {
        let code = await SelfTest.run(Array(launchArguments.dropFirst()))
        exit(code)
    }
    dispatchMain()
}

// 최상위 코드는 메인 스레드에서 실행된다.
MainActor.assumeIsolated {
    let application = NSApplication.shared
    let appDelegate = AppDelegate()
    application.delegate = appDelegate
    // Dock에 나타나지 않는 메뉴바 앱.
    application.setActivationPolicy(.accessory)
    application.run()
}
