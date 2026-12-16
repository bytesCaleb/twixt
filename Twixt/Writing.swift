import AppKit
import ApplicationServices
import Carbon.HIToolbox

// The draft translation, double-tap left Control unless Settings says otherwise: the selected text, or the whole
// text box when nothing is selected, is replaced with its translation;
// the menu brings the original back. Every press and every restore leaves a line in
// ~/Library/Logs/Twixt.log (times, lengths and results, never the text).

/// What starts a draft translation, recorded in Settings: a double tap of one modifier key, or a key combination
/// (GlobalShortcut.draft).
enum DraftTrigger: String, CaseIterable, Identifiable {
    case leftControl, rightControl, leftOption, rightOption, leftCommand, rightCommand, leftShift, rightShift, custom
    static let saved = "DraftTrigger"
    static var chosen: DraftTrigger { UserDefaults.standard.string(forKey: saved).flatMap(DraftTrigger.init) ?? .leftControl }
    var id: String { rawValue }

    /// The key whose double tap starts it, and the modifier that key is.
    var tap: (key: Int, modifier: NSEvent.ModifierFlags)? {
        switch self {
        case .leftControl: (kVK_Control, .control)
        case .rightControl: (kVK_RightControl, .control)
        case .leftOption: (kVK_Option, .option)
        case .rightOption: (kVK_RightOption, .option)
        case .leftCommand: (kVK_Command, .command)
        case .rightCommand: (kVK_RightCommand, .command)
        case .leftShift: (kVK_Shift, .shift)
        case .rightShift: (kVK_RightShift, .shift)
        case .custom: nil
        }
    }

    /// The double tap of a key, when the key is one of these.
    init?(tapping key: Int) {
        guard let found = Self.allCases.first(where: { $0.tap?.key == key }) else { return nil }
        self = found
    }

    /// What Settings shows for a double tap: "Double-tap left ⌃".
    var label: String? {
        guard let tap else { return nil }
        let symbol = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].first { $0.0 == tap.modifier }?.1 ?? ""
        let side = [kVK_Control, kVK_Option, kVK_Command, kVK_Shift].contains(tap.key) ? L("left") : L("right")
        return L("Double-tap \(side) \(symbol)")
    }
}

/// The general clipboard saved whole, so it can be put back after the app borrows it for a copy or a paste.
struct SavedClipboard {
    let items: [[(NSPasteboard.PasteboardType, Data)]]

    static func save() -> SavedClipboard? {
        let board = NSPasteboard.general, before = board.changeCount
        let items = (board.pasteboardItems ?? []).map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } }
        return board.changeCount == before ? SavedClipboard(items: items) : nil
    }

    /// Puts the saved items back when asked; callers ask only when the clipboard holds what the app put there.
    func finish(restore: Bool) {
        guard restore else { return }
        let board = NSPasteboard.general
        board.clearContents()
        guard !items.isEmpty else { return }
        board.writeObjects(items.map { pairs in
            let item = NSPasteboardItem()
            pairs.forEach { item.setData($0.1, forType: $0.0) }
            return item
        })
    }

    /// Text put up for one paste, marked so clipboard managers skip it; the count tells later whether it is still ours.
    static func put(_ text: String) -> Int? {
        let board = NSPasteboard.general
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setString("", forType: .init("org.nspasteboard.TransientType"))
        return board.writeObjects([item]) ? board.changeCount : nil
    }
}

/// Keys sent to the app in front. They carry this app's process number, so its own event tap passes them by.
enum Keystroke {
    static func send(_ key: Int, _ flags: CGEventFlags = [], hold: useconds_t = 0) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            if down && hold > 0 { usleep(hold) }
        }
    }
}

/// Timers that also run while a menu is open.
@MainActor enum Wait {
    static func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { work() } }
        RunLoop.main.add(timer, forMode: .common)
    }
    /// Calls done(true) as soon as check() holds, or done(false) after limit seconds.
    static func poll(_ limit: TimeInterval, _ check: @escaping @MainActor () -> Bool, _ done: @escaping @MainActor (Bool) -> Void) {
        if check() { return done(true) }
        let start = Date()
        let timer = Timer(timeInterval: 0.02, repeats: true) { timer in
            MainActor.assumeIsolated {
                let ok = check()
                if ok || Date().timeIntervalSince(start) >= limit { timer.invalidate(); done(ok) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }
}

/// The text box in front and what it shows through accessibility.
enum Field {
    static func same(_ a: AXUIElement?, _ b: AXUIElement?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return CFEqual(x, y)
        default: return false
        }
    }
    static func protected(_ element: AXUIElement?) -> Bool { IsSecureEventInputEnabled() || AX.secure(element) }

    /// The element with the keyboard focus. Most apps say so system-wide. Some Chromium-based apps, the ChatGPT
    /// and Codex app among them, don't: they answer only for themselves, and only once their tree has been read.
    /// For those the front window is searched for a text box that says it is focused, last child first, since
    /// the box being typed in is usually at the bottom. search: false leaves out that walk, for the event tap.
    static func focused(search: Bool = true) -> AXUIElement? {
        if let element = AX.focused() { return element }
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        // Asked for its role, a Chromium-based app keeps its pages' text boxes visible (see wake).
        _ = AX.string(root, kAXRoleAttribute)
        let own = AX.element(root, kAXFocusedUIElementAttribute)
        if let own, textBox(own) { return own }
        guard search, let window = AX.element(root, kAXFocusedWindowAttribute) else { return own }
        return focusedBox(in: window) ?? own
    }

    /// Chromium-based apps (Chrome, Slack, the ChatGPT and Codex app) leave their pages out of accessibility until
    /// an assistive app turns up, and drop them again a while later. Being asked for its role is the sign every
    /// one of them takes; Electron also has a switch of its own. The text boxes appear a moment after.
    /// True when the app is one of them, so its text box is worth waiting for.
    static func wake(_ app: NSRunningApplication) -> Bool {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        _ = AX.string(root, kAXRoleAttribute)
        let manual = AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
        return manual || chromium(app)
    }

    /// Whether there is something to translate in front: an editable text box, or selected text.
    static func ready() -> Bool {
        let element = focused()
        return editable(element) || !(selection(element).text ?? "").isEmpty
    }

    private static var chromiumApps = [String: Bool]()
    /// Whether an app is built on Chromium: Chromium's renderer helper or crash handler sits beside its frameworks
    /// (Electron) or in a framework's Helpers (Chrome, and apps built like it, such as the ChatGPT and Codex app).
    private static func chromium(_ app: NSRunningApplication) -> Bool {
        guard let frameworks = app.bundleURL?.appendingPathComponent("Contents/Frameworks") else { return false }
        if let known = chromiumApps[frameworks.path] { return known }
        func helpers(_ folder: URL) -> Bool {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .contains { $0.hasSuffix("(Renderer).app") || $0.hasSuffix("crashpad_handler") }
        }
        let found = helpers(frameworks) || ((try? FileManager.default.contentsOfDirectory(atPath: frameworks.path)) ?? [])
            .contains { $0.hasSuffix(".framework") && helpers(frameworks.appendingPathComponent($0).appendingPathComponent("Helpers")) }
        chromiumApps[frameworks.path] = found
        return found
    }
    private static func textBox(_ element: AXUIElement) -> Bool {
        ["AXTextField", "AXTextArea", "AXComboBox"].contains(AX.string(element, kAXRoleAttribute) ?? "")
    }
    private static func focusedBox(in window: AXUIElement) -> AXUIElement? {
        let deadline = Date().addingTimeInterval(0.25)
        var visited = 0
        func walk(_ element: AXUIElement, _ depth: Int) -> AXUIElement? {
            visited += 1
            if textBox(element), AX.value(element, kAXFocusedAttribute) as? Bool == true { return element }
            guard depth < 60, visited < 4000, Date() < deadline else { return nil }
            for child in (AX.value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).reversed() {
                if let found = walk(child, depth + 1) { return found }
            }
            return nil
        }
        return walk(window, 0)
    }

    static func editable(_ element: AXUIElement?) -> Bool {
        guard let element, !protected(element) else { return false }
        let role = AX.string(element, kAXRoleAttribute) ?? ""
        let flag = AX.value(element, "AXEditable") as? Bool
        if !["AXTextField", "AXTextArea", "AXComboBox"].contains(role) && flag != true { return false }
        return AX.value(element, kAXEnabledAttribute) as? Bool != false && flag != false
            && (flag == true || settable(element, kAXValueAttribute) || settable(element, kAXSelectedTextAttribute))
    }
    private static func settable(_ element: AXUIElement, _ name: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    static func value(_ element: AXUIElement?) -> String? {
        guard editable(element), let element else { return nil }
        return AX.string(element, kAXValueAttribute)
    }

    static func selection(_ element: AXUIElement?) -> (range: CFRange?, text: String?) {
        guard let element else { return (nil, nil) }
        let range = AX.range(element).flatMap { $0.location >= 0 && $0.length >= 0 ? $0 : nil }
        return (range, AX.string(element, kAXSelectedTextAttribute))
    }

    @discardableResult static func select(_ element: AXUIElement, _ range: CFRange) -> Bool {
        var range = range
        guard let value = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    static func sameRange(_ a: CFRange?, _ b: CFRange?) -> Bool {
        guard let a, let b else { return false }
        return a.location == b.location && a.length == b.length
    }

    /// Selection offsets count UTF-16 code units; a range that splits a character is refused.
    static func slice(_ text: String?, _ range: CFRange?) -> String? {
        guard let text, let range else { return nil }
        let units = Array(text.utf16), end = range.location + range.length
        guard range.location >= 0, range.length >= 0, end <= units.count else { return nil }
        func boundary(_ index: Int) -> Bool { index == 0 || index == units.count || !UTF16.isTrailSurrogate(units[index]) }
        guard boundary(range.location), boundary(end) else { return nil }
        return String(decoding: units[range.location..<end], as: UTF16.self)
    }
}

/// The front app and its focused window, to notice the person moving elsewhere.
struct Place {
    let pid: pid_t?
    let window: AXUIElement?
    static func now() -> Place {
        guard let app = NSWorkspace.shared.frontmostApplication else { return Place(pid: nil, window: nil) }
        return Place(pid: app.processIdentifier,
                     window: AX.element(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute))
    }
    func same(as other: Place) -> Bool { pid == other.pid && Field.same(window, other.window) }
}

/// The draft translation's shortcut in any app (DraftTrigger).
@MainActor final class DraftTranslator {
    enum Action: CaseIterable {
        case translate, proofread, bilingual

        var trigger: DraftTrigger {
            switch self {
            case .translate: return DraftTrigger.chosen
            case .proofread: return UserDefaults.standard.string(forKey: "ProofreadTrigger").flatMap(DraftTrigger.init) ?? .leftCommand
            case .bilingual: return UserDefaults.standard.string(forKey: "BilingualTrigger").flatMap(DraftTrigger.init) ?? .leftOption
            }
        }

        @MainActor var shortcut: GlobalShortcut {
            switch self {
            case .translate: return .draft
            case .proofread: return .proofread
            case .bilingual: return .bilingual
            }
        }

        var instruction: String? {
            switch self {
            case .translate, .bilingual: return nil
            case .proofread: return "Proofread in the original language. Correct only spelling, grammar and punctuation. Preserve voice, facts and meaning. Return already correct text unchanged."
            }
        }

        var progressLabel: String {
            switch self {
            case .translate: return L("Translating")
            case .proofread: return L("Proofreading")
            case .bilingual: return L("Translating to Mandarin and English")
            }
        }
    }
    enum Mode: String { case box, selection }
    enum Outcome { case kept, dispatched, replaced, copied }
    /// What the menu offers when it opens, and the draft's length.
    struct MenuState { let restore: Bool; let original: Bool; let pending: Bool; let draft: Int? }
    typealias Restore = (_ here: @escaping @MainActor () -> Bool, _ done: @escaping @MainActor (Bool) -> Void) -> Void

    private static let maxBox = 3000, maxSelection = 30000
    #if FIXTURE
    nonisolated private static let log = supportFolder.appendingPathComponent("Twixt.log")
    #else
    nonisolated private static let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Twixt.log")
    #endif

    /// A notice near the draft; nil takes it away.
    var notify: ((String?, SelectionWatcher.Anchor) -> Void)?
    /// The menu's status line changed.
    var changed: (() -> Void)?
    /// The status item, measured down from the top of the main display: a click there is not an edit.
    var statusItemFrame: () -> CGRect? = { nil }
    /// Offers Restore Original beside the caret right after a replacement, within reach when the menu bar icon is not.
    var offer: ((SelectionWatcher.Anchor) -> Void)?
    /// Where that offer shows, measured down from the top of the main display: a click there is not an edit either.
    var offerFrame: () -> CGRect? = { nil }
    private var offering = false
    /// The last draft was translated by Apple's translation on this Mac because neither ChatGPT nor DeepL could answer.
    private(set) var bySystem = false
    /// The last draft was translated with the user's ChatGPT plan.
    private(set) var byChatGPT = false

    private let progress = ProgressMarker()
    private(set) var busy = false
    private var generation = 0
    private var inputVersion = 0, lastEditingKey = 0
    private var trackedKey: Int?
    private var pressedAt: Double?, lastRelease: Double?

    private(set) var status: String?
    private var statusExpires: Date?
    private var clearStatus: Timer?
    private(set) var last: (title: String, at: Date)?
    private(set) var original: String?
    private var restoreAction: (() -> (() -> Void)?)?
    private var restoreToken = 0
    private var offered: (token: Int, action: () -> Void)?
    private var forget: Timer?
    private(set) var pending: String?
    private var expirePending: Timer?
    /// The draft's length as the status item was clicked, before its menu took the focus.
    private var draftAtClick: (place: Place, length: Int?)?

    init() {
        progress.panelTitle = L("Translation Status")
        let size = ((try? FileManager.default.attributesOfItem(atPath: Self.log.path))?[.size] as? NSNumber)?.intValue ?? 0
        if size > 200_000 {
            try? FileManager.default.removeItem(at: Self.log.appendingPathExtension("old"))
            try? FileManager.default.moveItem(at: Self.log, to: Self.log.appendingPathExtension("old"))
        }
    }

    private func note(_ text: String) { Self.record(text) }

    /// A line in the log, from anywhere: times, lengths and results, never the text.
    nonisolated static func record(_ text: String) {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = stamp.string(from: Date()) + "  " + text + "\n"
        if let handle = try? FileHandle(forWritingTo: Self.log) {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
        } else {
            try? Data(line.utf8).write(to: Self.log)
        }
    }

    private func say(_ message: String?) { notify?(message, Self.writingAnchor()) }

    private func endWork() {
        busy = false
        progress.hide()
    }

    // MARK: The menu

    var currentStatus: String? {
        if let statusExpires, Date() >= statusExpires { status = nil; self.statusExpires = nil }
        return status
    }

    private func setStatus(_ title: String?, _ seconds: TimeInterval? = nil) {
        clearStatus?.invalidate(); clearStatus = nil
        status = title
        statusExpires = seconds.map { Date().addingTimeInterval($0) }
        if let title { last = (title, Date()) }
        changed?()
        if let seconds {
            let timer = Timer(timeInterval: seconds + 0.02, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.clearStatus = nil; self?.changed?() }
            }
            RunLoop.main.add(timer, forMode: .common)
            clearStatus = timer
        }
    }

    private func success(_ length: Int, _ ms: Int, _ outcome: Outcome) {
        let label = switch outcome {
        case .kept: L("Translation saved")
        case .dispatched: L("Pasted")
        case .replaced: L("Replaced")
        case .copied: L("Copied")
        }
        setStatus(L("\(label) · \(length) chars · \((Double(ms) / 1000).formatted(.number.precision(.fractionLength(2)))) s"), 4)
    }

    private func keepTranslation(_ text: String) {
        expirePending?.invalidate()
        pending = text
        expirePending = Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.pending = nil; self?.expirePending = nil }
        }
    }

    private func keepOriginal(_ text: String?, _ prepare: (() -> (() -> Void)?)?) {
        forget?.invalidate(); forget = nil
        offering = false
        original = text
        restoreAction = prepare
        restoreToken += 1
        guard text != nil else { return }
        forget = Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepOriginal(nil, nil) }
        }
    }

    /// Asked as the menu opens: whether the last translation can be undone right now (that answer is kept for
    /// the click that may follow), and how long the draft in front is.
    func menuOpened() -> MenuState {
        if let prepare = restoreAction, let action = prepare() { offered = (restoreToken, action) } else { offered = nil }
        // Once the menu is open the focus is the menu's, so the length measured at the click comes first.
        let clicked = draftAtClick.flatMap { $0.place.same(as: Place.now()) ? $0.length : nil }
        draftAtClick = nil
        let draft = clicked ?? Field.value(Field.focused())?.count ?? 0
        return MenuState(restore: offered != nil, original: original != nil, pending: pending != nil, draft: draft > 0 ? draft : nil)
    }

    func restoreOriginal() { if let offered, offered.token == restoreToken { offered.action() } }
    /// The offer beside the caret was clicked: the same checks as the menu's Restore Original, made at the click.
    func restoreFromOffer() {
        guard offering, let prepare = restoreAction, let action = prepare() else {
            return note("restore  offer no longer valid" + (offering ? "" : ": withdrawn"))
        }
        offering = false
        action()
    }
    /// The offer went away by itself.
    func withdrawOffer() {
        if offering { note("restore  offer timed out") }
        offering = false
    }
    /// Where the note offering Restore Original is, for the log.
    private func offerPlace() -> String {
        offerFrame().map { "note at \(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "no note shown"
    }
    func copyOriginal() { if let original { Self.copy(original) } }
    func copyPending() { if let pending { Self.copy(pending) } }
    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: The shortcut

    /// Every event from someone else, seen by the selection watcher's tap: a double tap of the key chosen in
    /// Settings starts a translation, and any click or key while one runs or can be undone counts as an edit.
    func observe(_ type: CGEventType, _ event: CGEvent) {
        let onStatusItem = type == .leftMouseDown && (statusItemFrame()?.contains(event.location) ?? false)
        if onStatusItem { draftAtClick = (Place.now(), Field.value(Field.focused(search: false))?.count) }
        let onOffer = offering && type == .leftMouseDown && (offerFrame()?.contains(event.location) ?? false)
        if (busy || restoreAction != nil) && ([.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown] as [CGEventType]).contains(type) {
            if busy || !(onStatusItem || onOffer) {
                inputVersion += 1
                progress.hide()
                // Typing on or clicking elsewhere ends the offer: the draft is no longer what was pasted.
                if offering {
                    offering = false
                    note("restore  offer ended by " + (type == .keyDown ? "a key" : "a click at \(Int(event.location.x)),\(Int(event.location.y)), " + offerPlace()))
                    DispatchQueue.main.async { [weak self] in self?.say(nil) }
                }
                // Return and the vertical arrows can choose a native menu item.
                if type == .keyDown, ![36, 125, 126].contains(event.getIntegerValueField(.keyboardEventKeycode)) { lastEditingKey = inputVersion }
            }
        }
        // Twixt's own windows are left alone, so Settings can record a double tap.
        guard type == .flagsChanged, let trigger = DraftTrigger(tapping: Int(event.getIntegerValueField(.keyboardEventKeycode))),
              let tap = trigger.tap,
              let action = Action.allCases.first(where: { $0.trigger == trigger }),
              NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() else {
            pressedAt = nil; lastRelease = nil
            return
        }
        if trackedKey != tap.key {
            pressedAt = nil
            lastRelease = nil
            trackedKey = tap.key
        }
        // The modifier flags have the same bits in AppKit and Quartz.
        let flag = CGEventFlags(rawValue: UInt64(tap.modifier.rawValue))
        let flags = event.flags, now = Double(event.timestamp) / 1e9
        let others = CGEventFlags([.maskCommand, .maskShift, .maskAlternate, .maskControl, .maskSecondaryFn]).subtracting(flag)
        if !flags.intersection(others).isEmpty {
            pressedAt = nil; lastRelease = nil
        } else if flags.contains(flag) {
            pressedAt = now
        } else if let pressedAt, now - pressedAt <= 0.30 {
            if let lastRelease, now - lastRelease <= 0.45 {
                self.lastRelease = nil
                // The key event goes back to the app before any text is read.
                DispatchQueue.main.async { self.run(action) }
            } else {
                lastRelease = now
            }
            self.pressedAt = nil
        } else {
            pressedAt = nil; lastRelease = nil
        }
    }

    /// The custom key combination chosen in Settings was pressed; it never reaches the app in front.
    func shortcutPressed(_ action: Action) { run(action) }

    private func run(_ action: Action = .translate) {
        if busy { note("busy"); return say(L("Still translating the last one")) }
        busy = true
        offering = false
        let version = inputVersion, origin = Place.now()
        let anchor = Self.writingAnchor()
        progress.show(at: anchor.point, top: anchor.top, label: L("Reading draft"))
        setStatus(L("Reading draft…"), 3)
        generation += 1
        let mine = generation
        // Whatever happens, the shortcut works again after a while (a draft may take two requests).
        Wait.after(40) { [weak self] in if self?.generation == mine { self?.endWork() } }
        // Keys sent while Control or Option is still down would reach the app as other shortcuts.
        Wait.poll(2, { CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty }) { [weak self] released in
            guard let self else { return }
            if !released { endWork(); note("keys held"); return say(L("Release the keys and try again")) }
            if version != inputVersion || !origin.same(as: Place.now()) { endWork(); return setStatus(L("The cursor moved"), 3) }
            start(action, retried: false)
        }
    }

    private func start(_ action: Action, retried: Bool) {
        let place = Place.now(), version = inputVersion
        let element = Field.focused()
        func stop(_ message: String, _ mode: Mode, _ detail: String) {
            endWork()
            note(mode.rawValue + "  " + detail)
            setStatus(message, 4)
            say(message)
        }
        if Field.protected(element) { return stop(L("Secure input is on"), .box, "secure") }
        let value = Field.value(element)
        let (range, selected) = Field.selection(element)
        let writable = Field.editable(element)
        let app = NSWorkspace.shared.frontmostApplication
        let isWeChat = app?.bundleIdentifier == "com.tencent.xinWeChat"
        if isWeChat && place.window == nil { return stop(L("Open a WeChat chat first"), .box, "WeChat window missing") }
        // Chromium-based apps show their text boxes only once woken, a moment later.
        if !isWeChat, !retried, !writable, (selected ?? "").isEmpty, let app, Field.wake(app) {
            return Wait.poll(1, { [weak self] in
                guard let self, version == inputVersion, place.same(as: Place.now()) else { return true }
                return Field.ready()
            }) { [weak self] _ in
                guard let self else { return }
                if version != inputVersion || !place.same(as: Place.now()) { return stop(L("The cursor moved. Try again."), .box, "capture cancelled") }
                start(action, retried: true)
            }
        }
        let sameEditor: @MainActor () -> Bool = { place.same(as: Place.now()) && Field.same(Field.focused(), element) && !Field.protected(element) }
        let stillHere: @MainActor () -> Bool = { [weak self] in self?.inputVersion == version && sameEditor() }
        let chat = isWeChat ? app.map { WeChatDraft(app: $0, here: stillHere) } : nil

        func send(_ mode: Mode, _ text: String) {
            let length = text.count
            let pair = LanguagePair.load()
            let target = pair.other
            let mine: String? = Language.family(pair.mine) == Language.family(target) ? nil : pair.mine
            if !text.contains(where: { !$0.isWhitespace }) { return stop(L("Nothing to translate"), mode, "empty") }
            if length > (mode == .box ? Self.maxBox : Self.maxSelection) {
                return stop(mode == .box ? L("Too much text. Select the part to translate.") : L("Too much text selected"), mode, "too long")
            }
            func label(_ to: String) -> String { L("\(mode == .box ? L("Whole draft") : L("Selected text")) · \(length) chars → \(to)") }
            let requestGeneration = generation
            setStatus(action == .translate ? L("Translating · \(label(target))") : action.progressLabel, 16)
            let anchor = Self.writingAnchor()
            progress.show(at: anchor.point, top: anchor.top, label: action.progressLabel)
            let started = Date()
            var initialBoard = NSPasteboard.general.changeCount

            func translated(_ translation: String?, _ reason: String?, _ outcome: String) {
                say(nil)
                let ms = max(0, Int(Date().timeIntervalSince(started) * 1000))
                let detail = "\(length) chars, \(outcome), \(ms) ms"
                guard let translation else { return stop(reason ?? L("Couldn't connect. Check your network and try again."), mode, detail + ", failed") }
                HistoryStore.shared.recordText(.writing, source: text, translation: translation,
                                               app: NSWorkspace.shared.frontmostApplication?.localizedName ?? "")
                progress.show(at: anchor.point, top: anchor.top, label: L("Replacing"))

                func copied(_ why: String) {
                    if NSPasteboard.general.changeCount != initialBoard {
                        keepTranslation(translation)
                        endWork()
                        note(mode.rawValue + "  " + detail + ", kept: " + why)
                        success(length, ms, .kept)
                        return say(L("Translation saved. Copy it from the menu bar icon."))
                    }
                    Self.copy(translation)
                    endWork()
                    note(mode.rawValue + "  " + detail + ", copied: " + why)
                    success(length, ms, .copied)
                    say(chat != nil ? L("The draft changed. Translation copied.")
                        : !writable ? L("This text is read-only. Translation copied.") : L("Couldn't replace safely. Translation copied."))
                }
                func targetOK() -> Bool { stillHere() && writable && Field.value(element) == value }

                if let chat {
                    if !stillHere() { return copied("WeChat draft or focus changed") }
                    return chat.replace(mode, original: text, translation: translation) { [weak self] dispatched in
                        guard let self else { return }
                        if !dispatched { return copied("WeChat draft or selection changed") }
                        remember(text, version, sameEditor) { here, done in
                            guard let app else { return done(false) }
                            WeChatDraft(app: app, here: here).restore(mode, translation: translation, original: text, done)
                        }
                        endWork()
                        note(mode.rawValue + "  " + detail + ", WeChat paste dispatched")
                        success(length, ms, .dispatched)
                    }
                }
                guard let element, let value, writable else { return copied("read only") }
                if !stillHere() { return copied("focus or input changed") }
                if Field.value(element) != value { return copied("draft changed") }
                let (current, highlight) = Field.selection(element)
                if let range, !Field.sameRange(range, current) { return copied("original range changed") }
                func matches() -> Bool {
                    let (now, shown) = Field.selection(element)
                    if mode == .selection, let range, !Field.sameRange(range, now) { return false }
                    if let shown, !shown.isEmpty { return shown == text }
                    return Field.slice(value, now) == text
                }

                func paste() {
                    guard targetOK() else { return copied("draft changed before paste") }
                    var expected: String?
                    if mode == .box {
                        expected = translation
                    } else if let range, Field.slice(value, range) == text {
                        let before = Field.slice(value, CFRange(location: 0, length: range.location)) ?? ""
                        let units = value.utf16.count, end = range.location + range.length
                        expected = before + translation + (Field.slice(value, CFRange(location: end, length: units - end)) ?? "")
                    }
                    guard let saved = SavedClipboard.save() else { return copied("clipboard changed") }
                    guard let ours = SavedClipboard.put(translation) else {
                        saved.finish(restore: true)
                        initialBoard = NSPasteboard.general.changeCount
                        return copied("clipboard unavailable")
                    }
                    Keystroke.send(kVK_ANSI_V, .maskCommand)
                    // Editors may apply a paste on the next turn of their event loop.
                    func verified() -> Bool {
                        let actual = Field.value(element)
                        if let expected { return actual == expected }
                        return actual.map { $0 != value && $0.contains(translation) } ?? false
                    }
                    Wait.poll(0.65, { verified() || !stillHere() }) { [weak self] _ in
                        guard let self else { return }
                        let confirmed = verified()
                        let own = NSPasteboard.general.changeCount == ours
                        saved.finish(restore: own)
                        if !confirmed && targetOK() {
                            if own { initialBoard = NSPasteboard.general.changeCount }
                            return copied("editor did not apply paste")
                        }
                        var restore: Restore?
                        if confirmed, let expected {
                            let target = CFRange(location: mode == .box ? 0 : (range?.location ?? 0), length: translation.utf16.count)
                            restore = { [weak self] here, done in
                                self?.restoreField(element, here, expected: expected, before: value, target: target, original: text, done) ?? done(false)
                            }
                        }
                        remember(text, version, sameEditor, restore)
                        endWork()
                        note(mode.rawValue + "  " + detail + (confirmed ? ", replaced" : ", paste dispatched"))
                        success(length, ms, .replaced)
                        if !confirmed { setStatus(L("Pasted · Please check"), 4) }
                    }
                }

                // Confirms the live selection in editors whose accessibility ranges are stale or incomplete.
                func checkByCopy() {
                    guard targetOK() else { return copied("input changed before selection check") }
                    if mode == .selection, let range, !Field.sameRange(range, Field.selection(element).range) { return copied("selection moved") }
                    guard let saved = SavedClipboard.save() else { return copied("clipboard changed") }
                    let before = NSPasteboard.general.changeCount
                    Keystroke.send(kVK_ANSI_C, .maskCommand)
                    Wait.poll(0.25, { !targetOK() || NSPasteboard.general.changeCount != before }) { _ in
                        // What the editor copied goes back to what was there before, also when the check fails.
                        let landed = NSPasteboard.general.changeCount != before
                        let same = landed && NSPasteboard.general.string(forType: .string) == text
                        saved.finish(restore: landed)
                        if landed { initialBoard = NSPasteboard.general.changeCount }
                        if !targetOK() { return copied("input changed during selection check") }
                        if !same { return copied("selection content mismatch") }
                        paste()
                    }
                }

                if mode == .selection { return matches() ? paste() : checkByCopy() }
                if !(highlight ?? "").isEmpty || (current?.length ?? 0) > 0 { return copied("new selection") }
                Field.select(element, CFRange(location: 0, length: text.utf16.count))
                if matches() { return paste() }
                // Command-A only inside the same confirmed text box with the whole draft unchanged.
                if !targetOK() || value != text { return copied("field no longer matches") }
                Keystroke.send(kVK_ANSI_A, .maskCommand)
                Wait.poll(0.16, { !targetOK() || matches() }) { _ in
                    if !targetOK() { return copied("input changed during selection") }
                    if matches() { return paste() }
                    checkByCopy()
                }
            }

            // A draft already in the target language goes the other way, into my language.
            Task { @MainActor in
                do {
                    let useContext = action != .translate || UserDefaults.standard.bool(forKey: OpenCodex.preference)
                    let context = useContext ? SmartContext.read(text, pid: place.pid, editor: element) : nil
                    guard busy, generation == requestGeneration, stillHere() else {
                        if generation == requestGeneration { endWork() }
                        return
                    }
                    if action == .bilingual {
                        let result = try await OpenCodex.bilingual(text, context: context)
                        guard busy, generation == requestGeneration else { return }
                        bySystem = false
                        byChatGPT = false
                        return translated(result, nil, "bilingual")
                    }
                    if let instruction = action.instruction {
                        let edited = try await OpenCodex.edit(text, instruction: instruction, context: context)
                        guard busy, generation == requestGeneration else { return }
                        bySystem = false
                        byChatGPT = false
                        if edited == text {
                            return stop(L("No changes needed"), mode, "unchanged")
                        }
                        return translated(edited, nil, "proofread")
                    }
                    let first = try await translations([text], to: target, context: context)[0]
                    if let mine, Language.family(first.detected_source_language ?? "") == Language.family(target) {
                        setStatus(L("Translating · \(label(mine))"), 16)
                        let second = try await translations([text], to: mine, context: context)[0]
                        bySystem = second.system == true
                        byChatGPT = second.chatGPT == true
                        return translated(second.text, nil, "200")
                    }
                    bySystem = first.system == true
                    byChatGPT = first.chatGPT == true
                    translated(first.text, nil, "200")
                } catch {
                    guard busy, generation == requestGeneration else { return }
                    bySystem = false
                    byChatGPT = false
                    translated(nil, (error as? ReaderError)?.message, "error")
                }
            }
        }

        if let chat {
            return chat.capture { mode, text, detail in
                guard let text else {
                    return stop(L("Put the cursor in the WeChat draft"), mode, "WeChat draft not confirmed: " + (detail ?? "scope"))
                }
                send(mode, text)
            }
        }
        if let selected, !selected.isEmpty { return send(.selection, selected) }
        if let range, range.length > 0 {
            if let part = Field.slice(value, range), !part.isEmpty { return send(.selection, part) }
            return stop(L("Couldn't read the selection. Select it again."), .selection, "unreadable selection")
        }
        if writable, let value, (range?.length == 0) || selected == "" { return send(.box, value) }
        stop(L("Click into a text field or select text first"), .selection, retried ? "unknown scope after waking" : "unknown scope")
    }

    /// Kept for the menu's Restore Original. Whether it can still run is decided as the menu opens: any edit
    /// before then, or typing since the paste, leaves the draft as it is.
    private func remember(_ text: String, _ pasteVersion: Int, _ sameEditor: @escaping @MainActor () -> Bool, _ restore: Restore?) {
        keepOriginal(text) { [weak self] in
            guard let self else { return nil }
            let unchangedAtOpen = inputVersion == pasteVersion
            return { [weak self] in
                guard let self else { return }
                if busy { return say(L("Busy. Try again in a moment.")) }
                busy = true
                generation += 1
                // As with a translation, the shortcut works again after a while whatever happens.
                let mine = generation
                Wait.after(40) { [weak self] in
                    guard let self, generation == mine, busy else { return }
                    endWork()
                    note("restore  gave up after 40 s")
                }
                let version = inputVersion
                let typedSincePaste = lastEditingKey > pasteVersion
                let here: @MainActor () -> Bool = { [weak self] in self?.inputVersion == version && sameEditor() }
                let finish: @MainActor (Bool) -> Void = { [weak self] ok in
                    guard let self else { return }
                    endWork()
                    if ok { keepOriginal(nil, nil) }
                    note("restore  " + (ok ? "done" : "not done"))
                    let message = ok ? L("Original restored") : L("The draft has changed. Copy the original from the menu.")
                    setStatus(message, 4)
                    say(message)
                }
                // After the menu closes, so the editor has its keyboard focus back.
                Wait.after(0.1) {
                    guard unchangedAtOpen, !typedSincePaste, let restore, here() else {
                        self.note("restore  refused: " + (!unchangedAtOpen ? "edited before" : typedSincePaste ? "typed since the paste"
                                                          : restore == nil ? "paste unconfirmed" : "focus moved"))
                        return finish(false)
                    }
                    restore(here, finish)
                }
            }
        }
        if restore != nil {
            offering = true
            offer?(Self.writingAnchor())
            note("restore  offered, " + offerPlace())
        }
    }

    private func restoreField(_ element: AXUIElement, _ here: @escaping @MainActor () -> Bool, expected: String, before: String,
                              target: CFRange, original: String, _ done: @escaping @MainActor (Bool) -> Void) {
        let unchanged: @MainActor () -> Bool = { here() && Field.value(element) == expected }
        guard unchanged() else { note("restore  the draft is no longer the pasted one" + (here() ? "" : " (focus moved)")); return done(false) }
        let previous = Field.selection(element).range
        let finish: @MainActor (Bool) -> Void = { ok in
            if !ok, let previous, unchanged(), Field.sameRange(Field.selection(element).range, target) { Field.select(element, previous) }
            done(ok)
        }
        Field.select(element, target)
        let selected: @MainActor () -> Bool = {
            let (range, shown) = Field.selection(element)
            return Field.sameRange(range, target) && (shown == nil || shown == Field.slice(expected, target))
        }
        if !selected() && target.location == 0 && target.length == expected.utf16.count && unchanged() {
            Keystroke.send(kVK_ANSI_A, .maskCommand)
        }
        Wait.poll(0.2, { !unchanged() || selected() }) { [weak self] _ in
            guard unchanged(), selected() else {
                self?.note("restore  " + (unchanged() ? "the translation could not be selected" : "the draft changed while selecting"))
                return finish(false)
            }
            guard let saved = SavedClipboard.save() else { self?.note("restore  the clipboard was busy"); return finish(false) }
            guard unchanged(), selected() else { return finish(false) }
            guard let ours = SavedClipboard.put(original) else { saved.finish(restore: true); return finish(false) }
            Keystroke.send(kVK_ANSI_V, .maskCommand)
            Wait.poll(0.65, { !here() || Field.value(element) == before }) { [weak self] _ in
                let ok = here() && Field.value(element) == before
                if !ok { self?.note("restore  the paste " + (here() ? "did not give the original back" : "was interrupted")) }
                saved.finish(restore: NSPasteboard.general.changeCount == ours)
                finish(ok)
            }
        }
    }

    /// Under the caret when it can be measured, else under the text box, else low in the window.
    static func writingAnchor() -> SelectionWatcher.Anchor {
        if let element = Field.focused(), !AX.secure(element) {
            if let range = AX.range(element), let bounds = AX.bounds(element, range), bounds.height > 0 {
                return .quartz(x: bounds.minX + min(bounds.width / 2, 40), bottom: bounds.maxY, top: bounds.minY)
            }
            if let frame = AX.frame(element), frame.height < 250, frame.width > 0 {
                return .quartz(x: frame.minX + min(frame.width / 2, 90), bottom: frame.maxY, top: frame.minY)
            }
        }
        let window = Place.now().window.flatMap(AX.frame)
        let main = NSScreen.screens.first?.frame ?? .zero
        let frame = window ?? CGRect(x: main.minX, y: 0, width: main.width, height: main.height)
        return .quartz(x: frame.midX, bottom: frame.maxY - 66, top: frame.maxY - 66)
    }
}

/// WeChat 4's rich editor shows nothing to accessibility, but its copy format and its Edit menu tell whether the
/// caret is in the draft and whether anything in it is selected.
/// Each one is made for a single job and nothing else holds it, so its steps keep it alive until the job is done.
@MainActor final class WeChatDraft {
    private static let editorType = NSPasteboard.PasteboardType("com.trolltech.anymime.WeChat_RichEdit_Format")
    private static let attachments: Set<NSPasteboard.PasteboardType> = [.fileURL, .png, .tiff, .init("NSFilenamesPboardType")]
    private let app: NSRunningApplication
    private let here: @MainActor () -> Bool
    private var names: (edit: String, cut: String, copy: String)?

    init(app: NSRunningApplication, here: @escaping @MainActor () -> Bool) {
        self.app = app
        self.here = here
        for triple in [("Edit", "Cut", "Copy"), ("编辑", "剪切", "复制"), ("編輯", "剪下", "拷貝"), ("编辑", "剪切", "拷贝"), ("編輯", "剪下", "複製")]
        where item(triple.0, triple.1) != nil && item(triple.0, triple.2) != nil {
            names = (triple.0, triple.1, triple.2)
            break
        }
    }

    private func menu(_ title: String) -> AXUIElement? {
        guard let bar = AX.element(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute) else { return nil }
        return (AX.value(bar, kAXChildrenAttribute) as? [AXUIElement] ?? []).first { AX.string($0, kAXTitleAttribute) == title }
    }
    private func item(_ menuTitle: String, _ title: String) -> AXUIElement? {
        guard let top = menu(menuTitle) else { return nil }
        for list in AX.value(top, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            if let found = (AX.value(list, kAXChildrenAttribute) as? [AXUIElement] ?? []).first(where: { AX.string($0, kAXTitleAttribute) == title }) {
                return found
            }
        }
        return nil
    }
    private static func enabled(_ element: AXUIElement?) -> Bool? { element.flatMap { AX.value($0, kAXEnabledAttribute) as? Bool } }

    /// editable: something in the draft is selected; empty: the caret is in a text field with nothing selected.
    func state() -> String {
        guard here(), let names, let cut = Self.enabled(item(names.edit, names.cut)), let copy = Self.enabled(item(names.edit, names.copy)) else { return "unknown" }
        if cut && copy { return "editable" }
        if !cut && !copy { return "empty" }
        return "other"
    }

    private func key(_ key: Int, _ flags: CGEventFlags = []) -> Bool {
        guard here() else { return false }
        Keystroke.send(key, flags, hold: 15000)
        return true
    }

    /// Opens the Edit menu for a moment, since its items show their real state only once it opens.
    private func confirmEditor() -> Bool {
        if state() == "editable" { return true }
        guard here(), let names, let top = menu(names.edit),
              let list = (AX.value(top, kAXChildrenAttribute) as? [AXUIElement])?.first,
              AXUIElementPerformAction(top, kAXPressAction as CFString) == .success else { return false }
        var cut: Bool?, copy: Bool?
        for action in AX.value(list, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            let title = AX.string(action, kAXTitleAttribute)
            if title == names.cut { cut = Self.enabled(action) }
            if title == names.copy { copy = Self.enabled(action) }
        }
        AXUIElementPerformAction(list, kAXCancelAction as CFString)
        return here() && cut == true && copy == true
    }

    private func copy(_ done: @escaping @MainActor (String?, String) -> Void) {
        guard here(), let saved = SavedClipboard.save() else { return done(nil, "changed") }
        let board = NSPasteboard.general, before = board.changeCount
        _ = key(kVK_ANSI_C, .maskCommand)
        Wait.poll(0.25, { [here] in !here() || board.changeCount != before }) { [self] _ in
            guard here(), board.changeCount != before else {
                // A Copy that landed after the person moved on is still put back.
                saved.finish(restore: board.changeCount != before)
                return done(nil, here() ? "empty" : "changed")
            }
            let owned = board.changeCount
            let types = Set(board.types ?? [])
            let text = types.contains(Self.editorType) && types.isDisjoint(with: Self.attachments) ? board.string(forType: .string) : nil
            guard board.changeCount == owned else { saved.finish(restore: false); return done(nil, "changed") }
            saved.finish(restore: true)
            if let text, !text.isEmpty, !text.contains("\u{FFFC}"), confirmEditor() { return done(text, "editor") }
            done(nil, "unknown")
        }
    }

    private func collapse() { _ = key(kVK_RightArrow) }

    /// Requiring a live, editable one-character selection before Command-A keeps it from selecting a
    /// conversation, a search result or the whole window.
    private func whole(keep: Bool, _ done: @escaping @MainActor (String?, String) -> Void) {
        guard state() == "empty" else { return done(nil, "caret unconfirmed") }
        func anchor(_ direction: Int) {
            _ = key(direction, .maskShift)
            copy { [self] piece, why in
                guard let piece else {
                    if direction == kVK_LeftArrow && why == "empty" { return anchor(kVK_RightArrow) }
                    if here() && (state() == "editable" || state() == "other") { collapse() }
                    return done(nil, "anchor " + why)
                }
                if piece.utf8.count > 64 || !here() {
                    if here() { collapse() }
                    return done(nil, "anchor too broad or changed")
                }
                // The one-character probe goes before the box is selected, so an early copy never returns it as the draft.
                collapse()
                _ = key(kVK_ANSI_A, .maskCommand)
                let captured: @MainActor (String?) -> Void = { [self] text in
                    if (text == nil || !keep) && here() { collapse() }
                    done(text, text != nil ? "box captured" : "whole selection unconfirmed")
                }
                copy { [self] text, reason in
                    if text == nil && reason == "empty" && here() { return copy { text, _ in captured(text) } }
                    captured(text)
                }
            }
        }
        anchor(kVK_LeftArrow)
    }

    func capture(_ done: @escaping @MainActor (DraftTranslator.Mode, String?, String?) -> Void) {
        let current = state()
        if current == "unknown" || current == "other" { return done(.selection, nil, "menu " + current) }
        // The original selection first, even while the Edit menu is still updating.
        copy { [self] text, why in
            if let text { return done(.selection, text, nil) }
            if current != "empty" || why != "empty" || state() != "empty" { return done(.selection, nil, "initial copy " + why) }
            whole(keep: false) { full, detail in done(.box, full, detail) }
        }
    }

    func replace(_ mode: DraftTranslator.Mode, original: String, translation: String, _ done: @escaping @MainActor (Bool) -> Void) {
        let apply: @MainActor (String?) -> Void = { [self] text in
            guard let text, text == original, here() else {
                if text != nil && mode == .box && here() { collapse() }
                return done(false)
            }
            guard let saved = SavedClipboard.save() else {
                if mode == .box { collapse() }
                return done(false)
            }
            guard let owned = SavedClipboard.put(translation) else {
                saved.finish(restore: true)
                if mode == .box { collapse() }
                return done(false)
            }
            guard key(kVK_ANSI_V, .maskCommand) else {
                saved.finish(restore: NSPasteboard.general.changeCount == owned)
                return done(false)
            }
            Wait.after(0.55) {
                saved.finish(restore: NSPasteboard.general.changeCount == owned)
                done(true)
            }
        }
        if mode == .box { return whole(keep: true) { text, _ in apply(text) } }
        if here() { return copy { text, _ in apply(text) } }
        done(false)
    }

    /// A paste leaves the caret right after what it inserted; the caller also guards the app, the window and edits.
    func restore(_ mode: DraftTranslator.Mode, translation: String, original: String, _ done: @escaping @MainActor (Bool) -> Void) {
        if mode == .box { return replace(.box, original: translation, translation: original, done) }
        guard state() == "empty" else { return done(false) }
        // A caret step is a composed character.
        var remaining = translation.count
        func extend() {
            guard here() else { return done(false) }
            let steps = min(remaining, 24)
            for _ in 0..<steps { Keystroke.send(kVK_LeftArrow, .maskShift) }
            remaining -= steps
            if remaining > 0 { return Wait.after(0.01) { extend() } }
            replace(.selection, original: translation, translation: original) { [self] ok in
                if !ok, here(), state() == "editable" { collapse() }
                done(ok)
            }
        }
        extend()
    }
}
