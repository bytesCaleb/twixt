import AppKit

/// Text the user sees, in the interface language. The English is the key; zh-Hans.lproj holds the Chinese.
func L(_ key: String.LocalizationValue) -> String { String(localized: key) }

/// The interface language: the system's, or one picked in Settings, which takes effect after a restart.
enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case system, english = "en", chinese = "zh-Hans"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L("System")
        case .english: return "English"
        case .chinese: return "简体中文"
        }
    }

    /// What Settings shows as chosen: a language saved for this app only, or the system's.
    static var chosen: InterfaceLanguage {
        let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        guard let first = (own["AppleLanguages"] as? [String])?.first else { return .system }
        return first.hasPrefix("zh") ? .chinese : .english
    }

    /// The language the app is showing now: "zh" or "en".
    static var shown: String { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? "zh" : "en" }

    /// Saves the choice and restarts into it, back on the settings window.
    func apply() {
        guard self != Self.chosen else { return }
        if self == .system {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.set([rawValue], forKey: "AppleLanguages")
        }
        let types = Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]]
        let scheme = (types?.first?["CFBundleURLSchemes"] as? [String])?.first ?? "twixt"
        let restart = Process()
        restart.executableURL = URL(fileURLWithPath: "/bin/sh")
        restart.arguments = ["-c", "sleep 0.8; /usr/bin/open -b \"$0\" \"$1\"", Bundle.main.bundleIdentifier ?? "", scheme + "://settings"]
        try? restart.run()
        NSApp.terminate(nil)
    }
}

