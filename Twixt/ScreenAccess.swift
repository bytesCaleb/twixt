import AppKit

/// Screen Recording, which screenshots need. macOS asks for it only once. After that the entry it keeps for Twixt
/// can stay off, or look turned on in System Settings and still not work, and nothing asks again. So from the
/// second try on, Twixt says what to do and can clear its own entry for macOS to ask anew.
@MainActor enum ScreenAccess {
    private static let askedKey = "ScreenRecordingAsked"
    private static let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    /// Whether screenshots can start now. If not: the first time, macOS is asked, System Settings opens and
    /// first() runs; every time after that, the help appears.
    static func ready(else first: () -> Void) -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        if UserDefaults.standard.bool(forKey: askedKey) {
            help()
        } else {
            UserDefaults.standard.set(true, forKey: askedKey)
            // macOS shows its own prompt only while it has no entry for Twixt.
            if !CGRequestScreenCaptureAccess() { NSWorkspace.shared.open(settings) }
            first()
        }
        return false
    }

    /// What to do, with Ask Again first and Esc for Cancel.
    static func makeHelp() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = L("Twixt can't take screenshots yet")
        alert.informativeText = L("Screenshots need Screen Recording. If Twixt already looks turned on for it in System Settings, the setting is out of date: choose Ask Again, turn Twixt on when macOS asks, then choose Quit & Reopen.")
        alert.addButton(withTitle: L("Ask Again"))
        alert.addButton(withTitle: L("Open System Settings"))
        alert.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        return alert
    }

    static func help() {
        let front = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        switch makeHelp().runModal() {
        case .alertFirstButtonReturn: askAgain()
        case .alertSecondButtonReturn: NSWorkspace.shared.open(settings)
        default: if let front, front.processIdentifier != getpid() { front.activate() }
        }
    }

    /// Clears Twixt's own Screen Recording entry, and only that, so macOS asks as it did the first time.
    private static func askAgain() {
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "ScreenCapture", Bundle.main.bundleIdentifier ?? "io.github.bytescaleb.twixt"]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        if (try? reset.run()) != nil {
            reset.waitUntilExit()
            if reset.terminationStatus == 0 { _ = CGRequestScreenCaptureAccess(); return }
        }
        NSWorkspace.shared.open(settings)
    }
}
