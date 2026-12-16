import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

/// A shortcut registered with the system as a hot key, which works in any app and needs no privacy permission:
/// the screenshot's, and the draft translation's when Settings asks for a custom one.
@MainActor final class GlobalShortcut: ObservableObject {
    static let screenshot = GlobalShortcut(saved: "ScreenshotShortcut", id: 1, standard: Combo(keyCode: 1, modifiers: Combo.controlOption, key: "S"))
    static let draft = GlobalShortcut(saved: "DraftShortcut", id: 2, standard: Combo(keyCode: 17, modifiers: Combo.controlOption, key: "T"))

    static let proofread = GlobalShortcut(saved: "ProofreadShortcut", id: 3, standard: Combo(keyCode: 35, modifiers: Combo.controlOption, key: "P"))
    static let bilingual = GlobalShortcut(saved: "BilingualShortcut", id: 4, standard: Combo(keyCode: 11, modifiers: Combo.controlOption, key: "B"))
    private static let all = [screenshot, draft, proofread, bilingual]

    struct Combo: Codable, Equatable {
        var keyCode: UInt32
        var modifiers: UInt
        /// What the key shows: "S", "F5", "Space".
        var key: String
        static let controlOption = NSEvent.ModifierFlags([.control, .option]).rawValue
        var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers).intersection([.control, .option, .shift, .command]) }
        var label: String {
            [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
                .filter { flags.contains($0.0) }.map(\.1).joined() + key
        }
    }

    private let saved: String
    private let id: UInt32
    @Published private(set) var combo: Combo
    @Published var problem = ""
    var onPress: (() -> Void)?
    /// Whether the shortcut is in use: the screenshot's always, the draft translation's when chosen in Settings.
    private(set) var enabled = false
    private var hotKey: EventHotKeyRef?
    private static var handler: EventHandlerRef?

    private init(saved: String, id: UInt32, standard: Combo) {
        self.saved = saved
        self.id = id
        combo = UserDefaults.standard.data(forKey: saved).flatMap { try? JSONDecoder().decode(Combo.self, from: $0) } ?? standard
    }

    /// Turns the shortcut on, saying so when it can't be had, or off.
    func enable(_ on: Bool) {
        Self.listen()
        enabled = on
        problem = ""
        guard on else { return unregister() }
        if let taken = taken(combo) { unregister(); problem = taken }
        else if !register(combo) { problem = L("Another app is using this shortcut") }
    }

    /// One handler for both hot keys, which tells them apart by their numbers.
    private static func listen() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &key)
            let number = key.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated { GlobalShortcut.all.first { $0.id == number }?.onPress?() }
            }
            return noErr
        }, 1, &pressed, nil, &handler)
    }

    /// Why a combination can't be this shortcut: the other one already has it.
    private func taken(_ wanted: Combo) -> String? {
        guard let other = Self.all.first(where: {
            $0 !== self && $0.enabled && $0.combo.keyCode == wanted.keyCode && $0.combo.flags == wanted.flags
        }) else { return nil }
        if other === Self.screenshot { return L("Screenshots use this shortcut") }
        if other === Self.draft { return L("Draft translation uses this shortcut") }
        return L("Another draft action uses this shortcut")
    }

    /// The shortcut is off while the settings window records a new one.
    func recording(_ active: Bool) {
        if active { unregister() } else if enabled { _ = register(combo) }
    }

    func choose(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, key: String) {
        let wanted = Combo(keyCode: UInt32(keyCode), modifiers: modifiers.intersection([.control, .option, .shift, .command]).rawValue, key: key)
        if let taken = taken(wanted) {
            if enabled { _ = register(combo) }
            problem = taken
        } else if register(wanted) {
            combo = wanted
            problem = ""
            UserDefaults.standard.set(try? JSONEncoder().encode(wanted), forKey: saved)
            if !enabled { unregister() }
        } else {
            if enabled { _ = register(combo) }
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
        let number = EventHotKeyID(signature: OSType(0x5457_5854), id: id) // "TWXT"
        guard RegisterEventHotKey(combo.keyCode, carbon, number, GetApplicationEventTarget(), 0, &ref) == noErr, let ref else { return false }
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

