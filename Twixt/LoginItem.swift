import ServiceManagement

/// Twixt starts itself at login: the first launch turns this on once, and Settings can turn it off.
@MainActor enum LoginItem {
    static var on: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch {}
    }

    static func adopt() {
        #if !FIXTURE
        guard !UserDefaults.standard.bool(forKey: "LoginItemAdopted") else { return }
        UserDefaults.standard.set(true, forKey: "LoginItemAdopted")
        set(true)
        #endif
    }
}
