import ServiceManagement

/// "로그인할 때 술술 실행". 시스템 설정 > 일반 > 로그인 항목에 이 앱을 올리고 내린다.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// 등록은 됐지만 사용자가 시스템 설정에서 허용해야 하는 상태.
    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else if isEnabled || needsApproval {
            // 올라가 있지 않은 것을 내리려 하면 오류가 난다.
            try SMAppService.mainApp.unregister()
        }
    }
}
