import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

/// The screenshot shortcut. It is registered with the system as a hot key, which works in any app
/// and needs no privacy permission.
@MainActor final class ScreenshotShortcut: ObservableObject {
    static let shared = ScreenshotShortcut()

    struct Combo: Codable, Equatable {
        var keyCode: UInt32
        var modifiers: UInt
        /// What the key shows: "S", "F5", "Space".
        var key: String
        static let standard = Combo(keyCode: 1, modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue, key: "S")
        var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers).intersection([.control, .option, .shift, .command]) }
        var label: String {
            [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
                .filter { flags.contains($0.0) }.map(\.1).joined() + key
        }
    }

    private static let saved = "ScreenshotShortcut"
    @Published private(set) var combo: Combo
    @Published var problem = ""
    var onPress: (() -> Void)?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    private init() {
        combo = UserDefaults.standard.data(forKey: Self.saved).flatMap { try? JSONDecoder().decode(Combo.self, from: $0) } ?? .standard
    }

    func activate() {
        if handler == nil {
            var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { ScreenshotShortcut.shared.onPress?() } }
                return noErr
            }, 1, &pressed, nil, &handler)
        }
        if !register(combo) { problem = L("Another app is using this shortcut") }
    }

    /// The shortcut is off while the settings window records a new one.
    func recording(_ active: Bool) {
        if active { unregister() } else { _ = register(combo) }
    }

    func choose(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, key: String) {
        let wanted = Combo(keyCode: UInt32(keyCode), modifiers: modifiers.intersection([.control, .option, .shift, .command]).rawValue, key: key)
        if register(wanted) {
            combo = wanted
            problem = ""
            UserDefaults.standard.set(try? JSONEncoder().encode(wanted), forKey: Self.saved)
        } else {
            _ = register(combo)
            problem = L("Another app is using this shortcut")
        }
    }

    /// Names keys that do not type a character; others show their character.
    static func keyName(_ keyCode: UInt16, characters: String?) -> String {
        let named: [UInt16: String] = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
                                       101: "F9", 109: "F10", 103: "F11", 111: "F12", 49: "Space", 36: "↩", 48: "⇥",
                                       51: "⌫", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        return named[keyCode] ?? (characters ?? "").uppercased()
    }

    private func register(_ combo: Combo) -> Bool {
        unregister()
        #if FIXTURE
        // The check app never takes a real shortcut from the installed one.
        return true
        #else
        var carbon: UInt32 = 0
        let flags = combo.flags
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x5457_5854), id: 1) // "TWXT"
        guard RegisterEventHotKey(combo.keyCode, carbon, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref else { return false }
        hotKey = ref
        return true
        #endif
    }

    private func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }
}

/// Captures a whole display straight from the window server. This app's own windows (the selection
/// button, progress capsules) are left out, so nothing has to be hidden first.
@MainActor final class ScreenGrabber {
    private var content: SCShareableContent?

    /// Fetching the list of displays and apps is the slow part, so it is kept between captures.
    func prepare() {
        guard CGPreflightScreenCaptureAccess() else { return }
        Task { _ = try? await refresh() }
    }

    private func refresh() async throws -> SCShareableContent {
        let fresh = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        content = fresh
        return fresh
    }

    func capture(_ screen: NSScreen) async throws -> CGImage {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            throw ReaderError(message: L("Couldn't capture the screen"))
        }
        let displayID = CGDirectDisplayID(number.uint32Value)
        var shareable = content
        if shareable?.displays.contains(where: { $0.displayID == displayID }) != true { shareable = try await refresh() }
        guard let shareable, let display = shareable.displays.first(where: { $0.displayID == displayID }) else {
            throw ReaderError(message: L("Couldn't capture the screen"))
        }
        let own = ProcessInfo.processInfo.processIdentifier
        let filter = SCContentFilter(display: display, excludingApplications: shareable.applications.filter { $0.processID == own },
                                     exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
        configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
        configuration.showsCursor = false
        configuration.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        // Apps come and go; the next capture finds an up-to-date list.
        Task { _ = try? await refresh() }
        return image
    }
}

