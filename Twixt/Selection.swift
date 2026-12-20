import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit

#if FIXTURE
/// What the checks' copy of the app did with selections, for reading after a failed check.
func trace(_ line: String) {
    let file = URL(fileURLWithPath: "/tmp/twixt-check-trace.log")
    let text = Date().formatted(.dateTime.hour().minute().second()) + " " + line + "\n"
    if let handle = try? FileHandle(forWritingTo: file) { handle.seekToEndOfFile(); handle.write(Data(text.utf8)); try? handle.close() }
    else { try? Data(text.utf8).write(to: file) }
}
#else
@inline(__always) func trace(_ line: @autoclosure () -> String) {}
#endif

/// A selection as it was found: the element and range it covers, or only its text, or "opaque" when the app
/// shows nothing through accessibility and the text has to come from its own Copy.
struct FoundSelection {
    var element: AXUIElement?
    var start = 0, length = 0
    var text: String?
    var bounds: CGRect?
    var opaque = false
}

/// Secure input, which macOS turns on while a password is typed. Twixt reads and captures nothing while it is on,
/// unless it is the lock screen's, left on after the Mac was unlocked: loginwindow sometimes keeps it for hours,
/// through locking and unlocking again, until the next log out. It then stands for no password field, and every app
/// that watches the keyboard stops working. Password fields themselves are still told apart one by one (AX.secure).
enum SecureInput {
    static var on: Bool { IsSecureEventInputEnabled() && !leftOnByLockScreen() }

    private static let loginwindow = "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"

    /// Whether loginwindow holds secure input in this user's session while the screen is unlocked. The session is
    /// read from the I/O Registry, where macOS publishes it as `ioreg -l | grep IOConsoleUsers` shows.
    private static func leftOnByLockScreen() -> Bool {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        guard let users = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [[String: Any]],
              let session = users.first(where: {
                  ($0["kCGSSessionOnConsoleKey"] as? Bool) == true && ($0["kCGSSessionUserIDKey"] as? NSNumber)?.uint32Value == getuid()
              }),
              (session["CGSSessionScreenIsLocked"] as? Bool) != true,
              let pid = (session["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        return path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } == loginwindow
    }
}

/// The front app's focused window, to tell whether the person is still where the selection was made.
struct WindowContext {
    let app: NSRunningApplication
    let window: AXUIElement
    let frame: CGRect
    var pid: pid_t { app.processIdentifier }

    static func current() -> WindowContext? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
              !SecureInput.on else { return nil }
        let owner = AXUIElementCreateApplication(app.processIdentifier)
        // A busy app must not hold up the mouse: its answers are awaited a quarter of a second at most.
        AXUIElementSetMessagingTimeout(owner, 0.25)
        guard let window = AX.element(owner, kAXFocusedWindowAttribute), let frame = AX.frame(window) else { return nil }
        return WindowContext(app: app, window: window, frame: frame)
    }

    func same(as other: WindowContext?) -> Bool {
        guard let other else { return false }
        return pid == other.pid && CFEqual(window, other.window) && frame == other.frame
    }
}

/// Small readers over the accessibility API. Points and frames are in screen coordinates measured down from
/// the top of the main display, as accessibility and Quartz events use them.
enum AX {
    static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    static func string(_ element: AXUIElement, _ name: String) -> String? { value(element, name) as? String }
    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = value(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func pid(_ element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), let size = value(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
    static func range(_ element: AXUIElement) -> CFRange? {
        guard let value = value(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }
    static func bounds(_ element: AXUIElement, _ range: CFRange) -> CGRect? {
        var range = range
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(value as! AXValue, .cgRect, &rect) ? rect : nil
    }
    static func secure(_ element: AXUIElement?) -> Bool {
        element.map { string($0, kAXSubroleAttribute) == kAXSecureTextFieldSubrole } ?? false
    }
    static func focused() -> AXUIElement? { element(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute) }

    /// Whether the app's own Edit > Copy is available, for apps that show their text to nobody else.
    static func copyEnabled(_ pid: pid_t) -> Bool {
        guard let bar = element(AXUIElementCreateApplication(pid), kAXMenuBarAttribute) else { return false }
        let edits: Set<String> = ["Edit", "编辑", "編輯"], copies: Set<String> = ["Copy", "复制", "拷贝", "拷貝", "複製"]
        for top in value(bar, kAXChildrenAttribute) as? [AXUIElement] ?? [] where edits.contains(string(top, kAXTitleAttribute) ?? "") {
            for menu in value(top, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                for item in value(menu, kAXChildrenAttribute) as? [AXUIElement] ?? [] where copies.contains(string(item, kAXTitleAttribute) ?? "") {
                    return (value(item, kAXEnabledAttribute) as? Bool) == true
                }
            }
        }
        return false
    }
}

/// Watches the mouse for selections in other apps. After a drag or a double or triple click that leaves text
/// selected, a small translate button appears beside it; Option-right-click translates the selection at once
/// instead of opening the app's own menu. Text is read only on that click: a plain selection is only looked at.
@MainActor final class SelectionWatcher {
    static let enabledKey = "SelectionButton"
    /// Where the button and the translation go: below the selection, or above it near the bottom of the screen.
    struct Anchor {
        let point: NSPoint
        let top: CGFloat
        /// From coordinates measured down from the top of the main display, as accessibility gives them.
        static func quartz(x: CGFloat, bottom: CGFloat, top: CGFloat) -> Anchor {
            let height = NSScreen.screens.first?.frame.maxY ?? 0
            return Anchor(point: NSPoint(x: x, y: height - bottom), top: height - top)
        }
    }

    var read: ((Anchor) -> Void)?
    var translate: ((String, Anchor, pid_t) -> Void)?
    var failed: ((String, Anchor) -> Void)?
    var escape: (() -> Void)?
    /// A reading was given up, because the person moved on: whatever shows its progress goes away.
    var abandoned: (() -> Void)?
    /// Every event from someone else, before the watcher looks at it: the draft translation's shortcut.
    var observe: ((CGEventType, CGEvent) -> Void)?
    var blocked: () -> Bool = { false }
    private(set) var listening = false

    private static let opaqueRoles: Set<String> = ["AXApplication", "AXWindow", "AXGroup", "AXScrollArea", "AXWebArea",
                                                   "AXStaticText", "AXTextArea", "AXTextField", "AXLayoutArea"]
    private let button = ProgressMarker()
    private var tap: CFMachPort?
    private var retry: Timer?
    private var asked = false
    private var down: (pid: pid_t, origin: CGPoint, multiple: Bool)?
    private var offer: (context: WindowContext, point: CGPoint, selection: FoundSelection, anchor: Anchor)?
    private var inspecting: Timer?
    private var watching: Timer?
    private var pending: (context: WindowContext, point: CGPoint)?
    private var swallowUp = false
    private var generation = 0
    /// The reading whose progress shows now, so a reading given up never takes away a newer one's.
    private var showing: Int?

    private var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }

    init() {
        button.panelTitle = L("Translate")
        button.dismiss = { [weak self] in self?.chosen() }
    }

    /// The tap needs the Accessibility permission; until it is given, the app asks once and checks again every few seconds.
    func start() {
        guard tap == nil else { return }
        // Every accessibility question this app asks gives up after half a second.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
        #if !FIXTURE
        if !AXIsProcessTrusted() {
            if !asked { asked = true; _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) }
            scheduleRetry()
            return
        }
        #endif
        let kinds: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown,
                                    .keyDown, .keyUp, .flagsChanged, .scrollWheel]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let watcher = Unmanaged<SelectionWatcher>.fromOpaque(context).takeUnretainedValue()
            let swallow = MainActor.assumeIsolated { watcher.handle(type, event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            trace("tap refused")
            scheduleRetry()
            return
        }
        trace("tap listening")
        self.tap = tap
        retry?.invalidate(); retry = nil
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        listening = true
    }

    private func scheduleRetry() {
        guard retry == nil else { return }
        retry = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.tap == nil { self?.start() } }
        }
    }

    /// Runs inside the event tap for every click and key, so it only looks at the event; the accessibility
    /// reads happen a moment later. Only Option-right-click asks for the front window at once, to know
    /// whether to keep the click from the app.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // The app's own Copy keystroke and clicks on its own button pass untouched.
        if event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return false }
        observe?(type, event)
        let point = event.location
        if type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape) { escape?() }
        if type == .rightMouseUp && swallowUp {
            swallowUp = false
            if let pending { let id = generation; DispatchQueue.main.async { self.capture(pending, id) } }
            return true
        }
        // Any other click or key ends a reading in progress.
        if ([.rightMouseDown, .rightMouseUp, .leftMouseDown, .otherMouseDown, .keyDown] as [CGEventType]).contains(type) {
            pending = nil
            generation += 1
        }
        if type == .rightMouseDown { trace("right click, flags \(event.flags.rawValue)") }
        if type == .rightMouseDown, !blocked(),
           event.flags.intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift]) == .maskAlternate,
           let context = WindowContext.current(), context.frame.contains(point) {
            hideButton()
            generation += 1
            pending = (context, point)
            swallowUp = true
            return true
        }
        guard enabled, !blocked() else { hideButton(); return false }
        switch type {
        case .leftMouseDown:
            if let frame = button.visibleFrame, frame.contains(Self.cocoa(point)) { return false }
            hideButton()
            if !event.flags.intersection([.maskAlternate, .maskCommand, .maskControl]).isEmpty { return false }
            guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != getpid() else { return false }
            down = (front, point, event.getIntegerValueField(.mouseEventClickState) >= 2)
        case .leftMouseUp:
            guard let start = down else { return false }
            down = nil
            if start.multiple || hypot(point.x - start.origin.x, point.y - start.origin.y) >= 4 {
                inspecting = Timer.scheduledTimer(withTimeInterval: 0.065, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.inspect(start.pid, start.origin, point, retry: true) }
                }
            }
        default:
            hideButton()
        }
        return false
    }

    /// The press and the release must both be in the front window of the app that was in front at the press.
    private func inspect(_ pid: pid_t, _ origin: CGPoint, _ point: CGPoint, retry: Bool) {
        inspecting = nil
        guard enabled, !blocked(), let context = WindowContext.current(), context.pid == pid,
              context.frame.contains(origin), context.frame.contains(point) else { return }
        if let selection = probe(context, point) {
            let anchor = Self.anchor(point, selection.bounds)
            offer = (context, point, selection, anchor)
            button.offer(at: anchor.point, top: anchor.top, label: L("Translate"))
            watching = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let offer = self.offer else { return }
                    if !offer.context.same(as: WindowContext.current()) { self.hideButton() }
                }
            }
        } else if retry {
            inspecting = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.inspect(pid, origin, point, retry: false) }
            }
        }
    }

    func hideButton() {
        inspecting?.invalidate(); inspecting = nil
        watching?.invalidate(); watching = nil
        offer = nil
        down = nil
        button.hide()
    }

    /// The button was clicked. Browsers and similar apps rebuild their accessibility elements all the time,
    /// so the selection is not compared with the one the button was shown for: any click, key or scroll in
    /// between has already taken the button away, and what is highlighted now is read as it is, from the
    /// app if it says, else with its own Copy.
    private func chosen() {
        guard let offer else { return }
        hideButton()
        guard offer.context.same(as: WindowContext.current()) else { return }
        generation += 1
        let id = generation
        showing = id
        read?(offer.anchor)
        take(offer.context, probe(offer.context, offer.point) ?? offer.selection, offer.anchor, id)
    }

    private func capture(_ pending: (context: WindowContext, point: CGPoint), _ id: Int) {
        guard id == generation else { return }
        self.pending = nil
        let anchor = Self.anchor(pending.point, nil)
        guard pending.context.same(as: WindowContext.current()) else { return trace("capture: the window changed") }
        showing = id
        read?(anchor)
        let focused = AX.focused()
        trace("capture: focused \(focused.map { AX.string($0, kAXRoleAttribute) ?? "?" } ?? "none")")
        if AX.secure(focused) { return failed?(L("Select some text to translate first"), anchor) ?? () }
        take(pending.context, FoundSelection(element: focused), anchor, id)
    }

    /// The selected text as the app reports it, or else from the app's own Copy, with the clipboard put back.
    private func take(_ context: WindowContext, _ selection: FoundSelection, _ anchor: Anchor, _ id: Int) {
        if !selection.opaque, let element = selection.element, AX.pid(element) == context.pid,
           let text = AX.string(element, kAXSelectedTextAttribute), text.contains(where: { !$0.isWhitespace }) {
            return deliver(text, context, anchor, id)
        }
        let deadline = Date().addingTimeInterval(4)
        func released() {
            guard id == generation, context.same(as: WindowContext.current()) else { return giveUp(id) }
            let held = CGEventSource.flagsState(.combinedSessionState).intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift])
            if held.isEmpty {
                Self.copy(context) { [weak self] text in self?.deliver(text, context, anchor, id) }
            } else if Date() < deadline {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { released() }
            } else {
                deliver(nil, context, anchor, id)
            }
        }
        released()
    }

    private func deliver(_ text: String?, _ context: WindowContext, _ anchor: Anchor, _ id: Int) {
        guard id == generation else { trace("deliver: superseded"); return giveUp(id) }
        showing = nil
        trace("deliver: \(text?.count ?? -1) characters")
        guard let text, text.contains(where: { !$0.isWhitespace }), context.same(as: WindowContext.current()) else {
            trace("deliver: refused, front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")")
            return failed?(L("Select some text to translate first"), anchor) ?? ()
        }
        guard text.utf8.count <= 120_000, text.count <= 30_000 else {
            return failed?(L("The selection is too long. Translate it in parts."), anchor) ?? ()
        }
        trace("deliver: translating")
        translate?(text, anchor, context.pid)
    }

    private func giveUp(_ id: Int) {
        guard showing == id else { return }
        showing = nil
        abandoned?()
    }

    /// Sends Command-C to the app and reads plain text only; anything else, or a clipboard another app changes
    /// meanwhile, gives nothing. Once the Copy has landed, what was on the clipboard before is put back, also
    /// when the person has moved to another window meanwhile.
    private static func copy(_ context: WindowContext, done: @escaping (String?) -> Void) {
        let board = NSPasteboard.general
        let before = board.changeCount
        guard let saved = SavedClipboard.save() else { return done(nil) }
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let key = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: down)
            key?.flags = .maskCommand
            key?.post(tap: .cghidEventTap)
        }
        let deadline = Date().addingTimeInterval(0.35)
        func inspect() {
            let count = board.changeCount
            guard context.same(as: WindowContext.current()) else {
                saved.finish(restore: count != before)
                return done(nil)
            }
            if count == before {
                if Date() < deadline { DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { inspect() }; return }
                return done(nil)
            }
            let unwanted: Set<NSPasteboard.PasteboardType> = [.fileURL, .tiff, .png, .init("NSFilenamesPboardType")]
            var text = board.string(forType: .string)
            if board.pasteboardItems?.count != 1 || !(board.types ?? []).allSatisfy({ !unwanted.contains($0) }) { text = nil }
            // Another app wrote after the Copy: its text is left alone and nothing is read.
            guard board.changeCount == count else { return done(nil) }
            saved.finish(restore: true)
            done(text.flatMap { $0.isEmpty ? nil : $0 })
        }
        inspect()
    }

    /// Finds a selection under the point where the mouse was released, in the window it was made in.
    private func probe(_ context: WindowContext, _ point: CGPoint) -> FoundSelection? {
        let system = AXUIElementCreateSystemWide()
        let focused = AX.focused()
        var hit: AXUIElement?
        AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit)
        if AX.secure(focused) || AX.secure(hit) { return nil }
        if let hit, AX.pid(hit) != context.pid { return nil }
        let role = hit.flatMap { AX.string($0, kAXRoleAttribute) }
        if let role, !Self.opaqueRoles.contains(role), !["AXLink", "AXHeading", "AXParagraph"].contains(role) { return nil }
        var element = hit, seen = [AXUIElement](), hasTextAPI = false
        for _ in 0..<8 {
            guard let current = element, !seen.contains(where: { CFEqual($0, current) }), AX.pid(current) == context.pid else { break }
            seen.append(current)
            let (found, known) = Self.selected(current, point)
            if let found { return found }
            hasTextAPI = hasTextAPI || known
            if AX.string(current, kAXRoleAttribute) == kAXWindowRole { break }
            element = AX.element(current, kAXParentAttribute)
        }
        if let focused, AX.pid(focused) == context.pid, !seen.contains(where: { CFEqual($0, focused) }) {
            if AX.frame(focused).map({ $0.insetBy(dx: -10, dy: -10).contains(point) }) ?? true {
                let (found, known) = Self.selected(focused, point)
                if let found { return found }
                hasTextAPI = hasTextAPI || known
            }
        }
        // Some editors show nothing to accessibility; their own Copy runs only when the button is clicked.
        if hasTextAPI || context.app.bundleIdentifier == "com.apple.finder" || role.map({ !Self.opaqueRoles.contains($0) }) == true { return nil }
        return AX.copyEnabled(context.pid) ? FoundSelection(opaque: true) : nil
    }

    /// The element's selection, if it has one near the point; the flag says the element shows selections at all.
    private static func selected(_ element: AXUIElement, _ point: CGPoint) -> (FoundSelection?, Bool) {
        if let range = AX.range(element) {
            guard range.length > 0 else { return (nil, true) }
            let bounds = AX.bounds(element, range)
            if let bounds, bounds.width > 0, !bounds.insetBy(dx: -12, dy: -12).contains(point) { return (nil, true) }
            return (FoundSelection(element: element, start: range.location, length: range.length, bounds: bounds), true)
        }
        if let text = AX.string(element, kAXSelectedTextAttribute) {
            return (text.contains(where: { !$0.isWhitespace }) ? FoundSelection(element: element, text: text) : nil, true)
        }
        return (nil, false)
    }

    /// Near the release point, under the selected line when its bounds are known.
    private static func anchor(_ point: CGPoint, _ bounds: CGRect?) -> Anchor {
        if let bounds, bounds.width > 0, bounds.height > 0, bounds.height <= 44 {
            return .quartz(x: max(point.x - 28, min(bounds.midX, point.x + 28)), bottom: bounds.maxY, top: bounds.minY)
        }
        return .quartz(x: point.x, bottom: point.y + 8, top: point.y - 8)
    }

    private static func cocoa(_ point: CGPoint) -> NSPoint {
        NSPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }
}
