import AppKit
import ApplicationServices
import Vision

// Checks the installed Twixt for real, one scenario per run:
//   textedit, chrome   double-tap left Control in a draft, Restore Original, then a selected sentence only
//   language           switching the interface language in Settings and back
//   annotate           rectangle, arrow and text on a screenshot, then Done & Copy
//   save, pin, scroll  saving a screenshot, pinning it (and translating the pin), a scrolling capture
//   fallback           with only a key DeepL refuses, twixt://translate?copy=1 is translated by the system,
//                      marked, and copied
// Keys and clicks go out only while an app taking part is in front: someone using the Mac ends the check.
// Translations go to DeepL with the user's own keys; the texts are short samples written here.

let bundleID = "io.github.bytescaleb.twixt"
let work = URL(fileURLWithPath: "/tmp/twixt-real")
let chinese = "请确认明天下午三点的会议时间。"
let around = ("Keep this. ", "请确认明天的时间。", " Keep that.")
func log(_ s: String) { print(s); fflush(stdout) }
struct Failure: Error { let message: String; init(_ m: String) { message = m } }

func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, "AXChildren") as? [AXUIElement] ?? [] }
func role(_ e: AXUIElement) -> String { attr(e, "AXRole") as? String ?? "" }
func string(_ e: AXUIElement, _ name: String) -> String { attr(e, name) as? String ?? "" }
func box(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, "AXPosition"), let s = attr(e, "AXSize"),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var pt = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: pt, size: size)
}
func find(_ e: AXUIElement, _ depth: Int = 0, _ test: (AXUIElement) -> Bool) -> AXUIElement? {
    if test(e) { return e }
    guard depth < 18 else { return nil }
    for c in children(e) { if let hit = find(c, depth + 1, test) { return hit } }
    return nil
}
func texts(_ e: AXUIElement) -> [String] {
    var out = [String]()
    _ = find(e) { x in
        for n in ["AXValue", "AXTitle", "AXDescription"] { if let v = attr(x, n) as? String, !v.isEmpty { out.append(v) } }
        return false
    }
    return out
}
func hasHan(_ s: String) -> Bool { s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
func hasLatin(_ s: String) -> Bool { s.unicodeScalars.contains { CharacterSet.letters.contains($0) && $0.isASCII } }
/// A window or control by its English name, or the Chinese one the app shows when its interface is Chinese.
func named(_ english: String) -> [String] {
    let chinese = ["Select Area": "框选", "Done & Copy": "完成并复制", "Scrolling Capture": "长截图", "Selection Translation": "选区翻译",
                   "Screenshot Translation": "截图对位翻译", "Screenshot Preview": "截图预览", "Restore Original": "恢复原文",
                   "Translation": "译文"]
    return [english] + (chinese[english].map { [$0] } ?? [])
}
/// Opening a menu holds the call until the menu closes, so presses that may open one go off the main thread.
func pressAsync(_ e: AXUIElement) { DispatchQueue.global().async { AXUIElementPerformAction(e, kAXPressAction as CFString) } }
func press(_ e: AXUIElement) { AXUIElementPerformAction(e, kAXPressAction as CFString) }

final class Page: NSView {
    var lines = ["Twixt annotation check", "Rectangles, arrows and text", "go on top of this page."]
    override func draw(_ dirty: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.black]
        for (i, line) in lines.enumerated() {
            (line as NSString).draw(at: NSPoint(x: 30, y: bounds.height - 60 - CGFloat(i) * 44), withAttributes: style)
        }
    }
}

@MainActor final class Check: NSObject, NSApplicationDelegate {
    let scenario: String = {
        let a = CommandLine.arguments
        return a.firstIndex(of: "--scenario").map { a[$0 + 1] } ?? ""
    }()
    var allowed = Set<String>()
    var win: NSWindow?
    var savedBoard: [[(NSPasteboard.PasteboardType, Data)]]?
    var cleanups = [() -> Void]()
    let scale = NSScreen.screens[0].backingScaleFactor
    var top: CGFloat { NSScreen.screens[0].frame.maxY }

    func applicationDidFinishLaunching(_ n: Notification) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 3)
        DispatchQueue.global().asyncAfter(deadline: .now() + 170) { log("FAIL \(CommandLine.arguments.last ?? ""): the whole check took too long"); exit(3) }
        Task { @MainActor in
            var outcome = "PASS scenario " + scenario
            do {
                guard AXIsProcessTrusted() else { throw Failure("the checker has no Accessibility permission") }
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                switch scenario {
                case "textedit": try await textEdit()
                case "chrome": try await chrome()
                case "language": try await language()
                case "annotate": try await annotate()
                case "save": try await save()
                case "pin": try await pin()
                case "scroll": try await scroll()
                case "fallback": try await fallback()
                default: throw Failure("unknown scenario")
                }
            } catch let f as Failure { outcome = "FAIL " + scenario + ": " + f.message }
            catch { outcome = "FAIL " + scenario + ": \(error)" }
            for c in cleanups.reversed() { c() }
            restoreClipboard()
            log(outcome)
            exit(outcome.hasPrefix("PASS") ? 0 : 1)
        }
    }

    // MARK: Plumbing

    var twixt: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
    func pid() throws -> pid_t {
        guard let app = twixt else { throw Failure("Twixt is not running") }
        return app.processIdentifier
    }
    func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
    func until(_ timeout: Double, _ what: String, _ check: () throws -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if try check() { return }
            await pause(0.1)
        }
        throw Failure("timed out waiting for " + what)
    }
    func safe() throws {
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        if front.processIdentifier == ProcessInfo.processInfo.processIdentifier || front.bundleIdentifier == bundleID
            || allowed.contains(front.bundleIdentifier ?? "") { return }
        throw Failure("another app came to the front: " + (front.bundleIdentifier ?? "?"))
    }
    func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) throws {
        try safe()
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }
    func type(_ text: String) async throws {
        for scalar in text.unicodeScalars {
            try safe()
            var unit = Array(String(scalar).utf16)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: unit.count, unicodeString: &unit)
                e?.post(tap: .cghidEventTap)
            }
            await pause(0.04)
        }
    }
    func mouse(_ kind: CGEventType, _ p: CGPoint, _ button: CGMouseButton = .left) throws {
        try safe()
        CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: p, mouseButton: button)?.post(tap: .cghidEventTap)
    }
    func click(_ p: CGPoint, right: Bool = false) async throws {
        try mouse(right ? .rightMouseDown : .leftMouseDown, p, right ? .right : .left)
        await pause(0.06)
        try mouse(right ? .rightMouseUp : .leftMouseUp, p, right ? .right : .left)
    }
    func drag(_ a: CGPoint, _ b: CGPoint) async throws {
        try mouse(.leftMouseDown, a)
        for i in 1...10 {
            await pause(0.03)
            let t = CGFloat(i) / 10
            try mouse(.leftMouseDragged, CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y)))
        }
        await pause(0.05)
        try mouse(.leftMouseUp, b)
    }
    /// Two quick presses of the left Control key, as the hardware reports them.
    func doubleControl() async throws {
        for (wait, down) in [(0.0, true), (0.08, false), (0.12, true), (0.08, false)] {
            await pause(wait)
            try safe()
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 59, keyDown: down)
            e?.type = .flagsChanged
            e?.flags = down ? .maskControl : []
            e?.post(tap: .cghidEventTap)
        }
    }
    func saveClipboard() {
        let board = NSPasteboard.general
        savedBoard = (board.pasteboardItems ?? []).map { item in item.types.compactMap { t in item.data(forType: t).map { (t, $0) } } }
    }
    func restoreClipboard() {
        guard let saved = savedBoard else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(saved.map { pairs in
            let item = NSPasteboardItem()
            for (t, d) in pairs { item.setData(d, forType: t) }
            return item
        })
    }
    func axWindows(_ pid: pid_t) -> [AXUIElement] { attr(AXUIElementCreateApplication(pid), "AXWindows") as? [AXUIElement] ?? [] }
    func window(_ title: String, _ pid: pid_t) -> AXUIElement? { axWindows(pid).first { named(title).contains(string($0, "AXTitle")) } }
    func onScreen(_ pid: pid_t) -> [(layer: Int, rect: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard (w[kCGWindowOwnerPID as String] as? Int32) == pid, let b = w[kCGWindowBounds as String] as? [String: Any] else { return nil }
            let r = CGRect(x: b["X"] as? Double ?? 0, y: b["Y"] as? Double ?? 0, width: b["Width"] as? Double ?? 0, height: b["Height"] as? Double ?? 0)
            return ((w[kCGWindowLayer as String] as? Int) ?? 0, r)
        }
    }
    func menuOpen(_ pid: pid_t) -> Bool {
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return onScreen(pid).contains { $0.layer == level && $0.rect.width < 1000 }
    }
    func pickerShown(_ pid: pid_t) -> Bool {
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return onScreen(pid).contains { $0.layer == level && $0.rect.width > 1000 }
    }
    func statusItem(_ pid: pid_t) -> AXUIElement? {
        guard let bar = attr(AXUIElementCreateApplication(pid), "AXExtrasMenuBar") else { return nil }
        return children(bar as! AXUIElement).first
    }
    /// The status item's menu, opened with a real click so the app reads the draft before the menu takes the focus.
    /// When the front app's menus push the item behind the camera housing it cannot be clicked, and is pressed instead.
    func openMenu() async throws -> [AXUIElement] {
        let p = try pid()
        guard let item = statusItem(p), let r = box(item) else { throw Failure("no status item") }
        let screen = NSScreen.screens[0]
        var shown = true
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            shown = (r.minX >= left.minX && r.maxX <= left.maxX) || (r.minX >= right.minX && r.maxX <= right.maxX)
        }
        if shown {
            try await click(CGPoint(x: r.midX, y: r.midY))
            // An app that has just started may not take the click yet.
            if (try? await until(1.5, "the status menu") { menuOpen(p) }) == nil {
                log("NOTE a click on the menu bar icon at x \(Int(r.minX)) opened nothing; it is pressed through accessibility")
                pressAsync(item)
            }
        } else {
            log("NOTE the menu bar icon is behind the camera housing at x \(Int(r.minX)); the menu is opened through accessibility")
            pressAsync(item)
        }
        try await until(4, "the status menu") { menuOpen(p) }
        await pause(0.4)
        guard let menu = find(item, 0, { role($0) == "AXMenu" }) else { throw Failure("the status menu has no items") }
        return children(menu).filter { role($0) == "AXMenuItem" && !string($0, "AXTitle").isEmpty }
    }

    // MARK: Drafts

    func focused(_ app: NSRunningApplication) -> AXUIElement? {
        attr(AXUIElementCreateApplication(app.processIdentifier), "AXFocusedUIElement").map { $0 as! AXUIElement }
    }
    func setRange(_ e: AXUIElement, _ location: Int, _ length: Int) {
        var range = CFRange(location: location, length: length)
        if let v = AXValueCreate(.cfRange, &range) { AXUIElementSetAttributeValue(e, "AXSelectedTextRange" as CFString, v) }
    }
    func restoreFromMenu(_ read: () -> String?, expect original: String) async throws {
        let items = try await openMenu()
        let titles = items.map { string($0, "AXTitle") }
        guard named("Restore Original").contains(titles.first ?? "") else { try? key(53); throw Failure("menu starts with " + titles.joined(separator: "|")) }
        press(items[0])
        try await until(6, "the original back") { read() == original }
        log("PASS Restore Original puts the draft back")
    }

    func textEdit() async throws {
        allowed = ["com.apple.TextEdit"]
        let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").isEmpty
        let file = work.appendingPathComponent("draft-check.txt")
        try Data(chinese.utf8).write(to: file)
        // Tells TextEdit the file is UTF-8, as it does for files it saves itself.
        let encoding = Array("utf-8;134217984".utf8)
        _ = encoding.withUnsafeBytes { setxattr(file.path, "com.apple.TextEncoding", $0.baseAddress, $0.count, 0, 0) }
        let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = true
        _ = try await NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: cfg)
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first else { throw Failure("TextEdit did not open") }
        cleanups.append {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            if let w = (attr(ax, "AXWindows") as? [AXUIElement])?.first(where: { string($0, "AXTitle").hasPrefix("draft-check") }),
               let close = attr(w, "AXCloseButton") { press(close as! AXUIElement) }
            if !wasRunning { app.terminate() }
            try? FileManager.default.removeItem(at: file)
        }
        var area: AXUIElement?
        try await until(10, "the TextEdit draft") {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  let e = focused(app), role(e) == "AXTextArea", string(e, "AXValue") == chinese else { return false }
            area = e
            return true
        }
        guard let area else { return }
        let read = { string(area, "AXValue") }
        setRange(area, (chinese as NSString).length, 0)
        await pause(0.6)
        try await doubleControl()
        try await until(15, "the translated TextEdit draft") { let v = read(); return !hasHan(v) && hasLatin(v) }
        log("PASS TextEdit: double-tapping left Control replaced the whole draft with: " + read())
        try await restoreFromMenu(read, expect: chinese)
        let sentence = around.0 + around.1 + around.2
        AXUIElementSetAttributeValue(area, "AXValue" as CFString, sentence as CFString)
        let r = (sentence as NSString).range(of: around.1)
        setRange(area, r.location, r.length)
        await pause(0.8)
        try await doubleControl()
        try await until(15, "the translated sentence in TextEdit") {
            let v = read(); return v != sentence && v.hasPrefix(around.0) && v.hasSuffix(around.2) && !hasHan(v)
        }
        log("PASS TextEdit: a selected sentence alone was replaced: " + read())
        // The note under the caret puts it back, clicked as a person would.
        let p = try pid()
        var button: AXUIElement?
        try await until(4, "the note under the caret") {
            guard let w = window("Translation", p) else { return false }
            button = find(w, 0) { role($0) == "AXButton" && named("Restore Original").contains(string($0, "AXDescription")) }
            return button != nil
        }
        guard let r = box(button!) else { throw Failure("the note's button has no frame") }
        try await click(CGPoint(x: r.midX, y: r.midY))
        do { try await until(6, "the sentence back from the note") { read() == sentence } }
        catch { throw Failure("timed out waiting for the sentence back from the note; the draft reads: " + read()) }
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" else { throw Failure("the note took the focus") }
        log("PASS TextEdit: the note under the caret put the sentence back, and TextEdit kept the focus")
    }

    func chrome() async throws {
        allowed = ["com.google.Chrome"]
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first else {
            log("NOTE Chrome is not running; it is not opened for this check"); return
        }
        // The page shows its draft in its title; a click in the box puts the caret at the end, or selects the sentence.
        func page(_ name: String, selecting: Bool) throws -> URL {
            let url = work.appendingPathComponent(name)
            let html = """
            <!doctype html><meta charset="utf-8"><title>TDC[]</title>
            <textarea id="t" style="width:640px;height:140px;font-size:20px"></textarea>
            <script>
            const t=document.getElementById('t'), sel=\(selecting);
            t.value=sel?'\(around.0)\(around.1)\(around.2)':'\(chinese)';
            const show=()=>{document.title='TDC['+t.value+']'};
            const place=()=>{ if(sel){const s=t.value.indexOf('\(around.1)');t.setSelectionRange(s,s+\(around.1.count));}
                              else t.setSelectionRange(t.value.length,t.value.length); };
            t.addEventListener('input',show); setInterval(show,150);
            t.addEventListener('mouseup',()=>setTimeout(place,0));
            t.focus(); place(); show();
            </script>
            """
            try Data(html.utf8).write(to: url)
            cleanups.append { try? FileManager.default.removeItem(at: url) }
            return url
        }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        func value() -> String? {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  let w = attr(ax, "AXFocusedWindow") else { return nil }
            let title = string(w as! AXUIElement, "AXTitle")
            guard let a = title.range(of: "TDC["), let b = title.range(of: "]", options: .backwards), a.upperBound <= b.lowerBound else { return nil }
            return String(title[a.upperBound..<b.lowerBound])
        }
        func closeTab() async {
            guard value() != nil else { return }
            try? key(13, .maskCommand)
            await pause(0.8)
        }
        for whole in [true, false] {
            let url = try page(whole ? "draft.html" : "draft-sel.html", selecting: !whole)
            let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = true
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: app.bundleURL!, configuration: cfg)
            let original = whole ? chinese : around.0 + around.1 + around.2
            do {
                try await until(10, "the Chrome page") { value() == original }
                var area: CGRect?
                try await until(6, "the page's text box") {
                    guard let w = attr(ax, "AXFocusedWindow"), let e = find(w as! AXUIElement, 0, { role($0) == "AXTextArea" }) else { return false }
                    area = box(e); return area != nil
                }
                try await click(CGPoint(x: area!.midX, y: area!.midY))
                await pause(0.8)
                try await doubleControl()
                if whole {
                    try await until(15, "the translated Chrome draft") { let v = value() ?? ""; return !hasHan(v) && hasLatin(v) }
                    log("PASS Chrome: double-tapping left Control replaced the whole draft with: " + (value() ?? ""))
                    try await restoreFromMenu(value, expect: original)
                } else {
                    try await until(15, "the translated sentence in Chrome") {
                        let v = value() ?? ""; return v != original && v.hasPrefix(around.0) && v.hasSuffix(around.2) && !hasHan(v)
                    }
                    log("PASS Chrome: a selected sentence alone was replaced: " + (value() ?? ""))
                }
            } catch { await closeTab(); throw error }
            await closeTab()
        }
    }

    // MARK: Interface language

    func settingsWindow(_ pid: pid_t) -> AXUIElement? { axWindows(pid).first { string($0, "AXIdentifier") == "settings" } }
    func openSettings() async throws -> (pid_t, AXUIElement) {
        NSWorkspace.shared.open(URL(string: "twixt://settings")!)
        var found: (pid_t, AXUIElement)?
        try await until(15, "the Settings window") {
            guard let p = try? pid(), let w = settingsWindow(p) else { return false }
            found = (p, w); return true
        }
        let (p, w) = found!
        // The language picker is on the General pane.
        if let bar = find(w, 0, { role($0) == "AXToolbar" }),
           let general = find(bar, 0, { !["AXStaticText", "AXImage", "AXToolbar"].contains(role($0)) && ["General", "通用"].contains(string($0, "AXTitle").isEmpty ? string($0, "AXDescription") : string($0, "AXTitle")) }) {
            press(general); await pause(0.6)
        }
        return (p, w)
    }
    func interfacePicker(_ w: AXUIElement) -> AXUIElement? {
        // The last pop-up on the General pane showing an interface language. The translation pickers above it can
        // show 简体中文 too, and a closed pop-up lists no options through accessibility.
        var last: AXUIElement?
        _ = find(w) { e in
            if role(e) == "AXPopUpButton", ["System", "跟随系统", "English", "简体中文"].contains(string(e, "AXValue")) { last = e }
            return false
        }
        return last
    }
    func choose(_ option: String, in w: AXUIElement, _ p: pid_t) async throws {
        guard let picker = interfacePicker(w) else { throw Failure("no interface language picker; the window shows " + texts(w).prefix(40).joined(separator: "|")) }
        var item: AXUIElement?
        var offered = [String]()
        for attempt in 1...2 {
            pressAsync(picker)
            do {
                try await until(3, "the option " + option) {
                    item = find(picker, 0) { role($0) == "AXMenuItem" && string($0, "AXTitle") == option }
                    return item != nil && menuOpen(p)
                }
                break
            } catch {
                offered = []
                _ = find(picker, 0) { e in if role(e) == "AXMenuItem" { offered.append(string(e, "AXTitle")) }; return false }
                if menuOpen(p) { try? key(53); await pause(0.5) }
                if attempt == 2 { throw Failure("the picker offers " + offered.joined(separator: "|") + ", menu open \(menuOpen(p))") }
            }
        }
        await pause(0.3)
        pressAsync(item!)
    }
    func language() async throws {
        var (p, w) = try await openSettings()
        if let login = find(w, 0, { role($0) == "AXCheckBox" && ["Open at login", "登录时打开"].contains(string($0, "AXTitle").isEmpty ? string($0, "AXDescription") : string($0, "AXTitle")) }) {
            log("NOTE Settings shows Open at login " + ((attr(login, "AXValue") as? Int) == 1 ? "on" : "off"))
        }
        guard texts(w).contains("Interface language") else { throw Failure("Settings is not in English to begin with") }
        try await choose("简体中文", in: w, p)
        try await until(15, "Twixt to restart in Chinese") {
            guard let now = try? pid(), now != p, let s = settingsWindow(now) else { return false }
            (p, w) = (now, s); return texts(s).contains("界面语言")
        }
        log("PASS choosing 简体中文 restarts Twixt into Settings in Chinese")
        let items = try await openMenu()
        let titles = items.map { string($0, "AXTitle") }
        try key(53)
        guard titles.contains(where: { $0.hasPrefix("截图") }) else { throw Failure("the Chinese menu shows " + titles.joined(separator: "|")) }
        log("PASS the menu follows: " + titles.joined(separator: " | "))
        try await until(4, "the menu to close") { !menuOpen(p) }
        await pause(0.6)
        let (p2, w2) = try await openSettings()
        (p, w) = (p2, w2)
        try await choose("跟随系统", in: w, p)
        try await until(15, "Twixt to restart in the system language") {
            guard let now = try? pid(), now != p, let s = settingsWindow(now) else { return false }
            (p, w) = (now, s); return texts(s).contains("Interface language")
        }
        // Only the app's own settings: the system's language list lives in the global domain.
        CFPreferencesAppSynchronize(bundleID as CFString)
        guard CFPreferencesCopyValue("AppleLanguages" as CFString, bundleID as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) == nil else {
            throw Failure("a language is still saved for the app")
        }
        log("PASS choosing System goes back to English and leaves no language saved")
        if let close = attr(w, "AXCloseButton") { press(close as! AXUIElement) }
    }

    // MARK: Screenshots

    /// Shows this checker's page, presses the screenshot shortcut and frames the page; returns the frame
    /// measured down from the top of the main display.
    func frame(_ content: NSView, size: NSSize) async throws -> CGRect {
        saveClipboard()
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "Twixt real check"
        w.isReleasedWhenClosed = false
        w.contentView = content
        w.center()
        win = w
        cleanups.append { w.orderOut(nil) }
        // A picker or a translation left behind by a failed step goes, so the next check starts clean.
        cleanups.append { [weak self] in
            guard let self, let p = try? self.pid() else { return }
            for _ in 0..<2 where self.pickerShown(p) || self.window("Screenshot Translation", p) != nil {
                for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
                usleep(400_000)
            }
        }
        // An app started from a shell is not always let to the front at the first request.
        try await until(8, "the check window in front") {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier && w.isKeyWindow { return true }
            w.makeKeyAndOrderFront(nil)
            NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            return false
        }
        await pause(0.5)
        let p = try pid()
        // The shortcut the user set, else the standard Control-Option-S.
        CFPreferencesAppSynchronize(bundleID as CFString)
        var code: CGKeyCode = 1
        var flags: CGEventFlags = [.maskControl, .maskAlternate]
        if let data = CFPreferencesCopyAppValue("ScreenshotShortcut" as CFString, bundleID as CFString) as? Data,
           let combo = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let k = combo["keyCode"] as? Int, let m = combo["modifiers"] as? UInt {
            code = CGKeyCode(k)
            let mods = NSEvent.ModifierFlags(rawValue: m)
            flags = []
            if mods.contains(.control) { flags.insert(.maskControl) }
            if mods.contains(.option) { flags.insert(.maskAlternate) }
            if mods.contains(.shift) { flags.insert(.maskShift) }
            if mods.contains(.command) { flags.insert(.maskCommand) }
        }
        try key(code, flags)
        try await until(5, "the screenshot picker") { pickerShown(p) && NSWorkspace.shared.frontmostApplication?.processIdentifier == p }
        await pause(0.5)
        let r = w.convertToScreen(content.convert(content.bounds, to: nil))
        let rect = CGRect(x: r.minX + 12, y: top - r.maxY + 12, width: r.width - 24, height: r.height - 24)
        try await drag(CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY))
        await pause(0.7)
        return rect
    }
    func pickerButton(_ label: String) throws -> AXUIElement? {
        let p = try pid()
        guard let picker = window("Select Area", p) else { return nil }
        return find(picker) { role($0) == "AXButton" && named(label).contains(string($0, "AXDescription")) }
    }
    func pickerButtons() -> String {
        guard let p = try? pid(), let picker = window("Select Area", p) else { return "no picker window" }
        var out = [String]()
        _ = find(picker) { e in if role(e) == "AXButton" { out.append(string(e, "AXDescription")) }; return false }
        return out.joined(separator: "|")
    }
    func clipboardImage(after count: Int) -> CGImage? {
        let board = NSPasteboard.general
        guard board.changeCount != count else { return nil }
        let data = board.data(forType: .png) ?? board.data(forType: .tiff)
        return data.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
    }
    /// Pixels per point of an image of the framed area: the display's scale, or 1.
    func factor(_ width: Int, _ rect: CGRect) throws -> CGFloat {
        let f = CGFloat(width) / rect.width
        guard abs(f - scale) < 0.03 || abs(f - 1) < 0.03 else { throw Failure("an image \(width) wide for a frame \(rect.width) wide") }
        return f
    }
    func recognize(_ image: CGImage) throws -> [(String, CGRect)] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { o in o.topCandidates(1).first.map { ($0.string, o.boundingBox) } }
    }
    /// Pixels of a strong colour: the page is black on white, so these are the marks drawn on it.
    func colored(_ image: CGImage, in area: CGRect) -> Int {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let bpp = image.bitsPerPixel / 8, row = image.bytesPerRow
        let alphaFirst = [.first, .premultipliedFirst, .noneSkipFirst].contains(image.alphaInfo)
        let little = image.bitmapInfo.contains(.byteOrder32Little)
        var count = 0
        let a = area.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !a.isNull else { return 0 }
        for y in Int(a.minY)..<Int(a.maxY) { for x in Int(a.minX)..<Int(a.maxX) {
            let i = y * row + x * bpp
            var (r, g, b) = (bytes[i], bytes[i + 1], bytes[i + 2])
            if little { (r, g, b) = alphaFirst ? (bytes[i + 2], bytes[i + 1], bytes[i]) : (bytes[i + 3], bytes[i + 2], bytes[i + 1]) }
            else if alphaFirst { (r, g, b) = (bytes[i + 1], bytes[i + 2], bytes[i + 3]) }
            if Int(max(r, g, b)) - Int(min(r, g, b)) > 90 { count += 1 }
        } }
        return count
    }

    func fallback() async throws {
        let p = try pid()
        saveClipboard()
        // copy=1 replaces the clipboard's own text with its translation.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("Please confirm the time before Friday.", forType: .string)
        NSWorkspace.shared.open(URL(string: "twixt://translate?copy=1")!)
        var shown = ""
        do {
            try await until(15, "the system's translation, marked") {
                guard let w = window("Translation", p) else { return false }
                shown = texts(w).joined(separator: " | ")
                return hasHan(shown) && (shown.contains("System translation") || shown.contains("系统翻译"))
            }
        } catch {
            let all = axWindows(p).map { string($0, "AXTitle") + ": " + texts($0).joined(separator: " | ") }
            throw Failure("no marked system translation; windows: " + all.joined(separator: " || "))
        }
        log("PASS with only a refused key the system translated it, marked: " + shown)
        try await until(4, "the translation on the clipboard") { hasHan(NSPasteboard.general.string(forType: .string) ?? "") }
        log("PASS copy=1 put the clipboard's translation on the clipboard: " + (NSPasteboard.general.string(forType: .string) ?? ""))
        try? key(53)
    }

    func annotate() async throws {
        let rect = try await frame(Page(), size: NSSize(width: 620, height: 380))
        let count = NSPasteboard.general.changeCount
        try key(15)
        await pause(0.3)
        try await drag(CGPoint(x: rect.minX + 30, y: rect.minY + 170), CGPoint(x: rect.minX + 200, y: rect.minY + 260))
        await pause(0.3)
        try key(0)
        await pause(0.3)
        try await drag(CGPoint(x: rect.minX + 260, y: rect.minY + 180), CGPoint(x: rect.minX + 420, y: rect.minY + 270))
        await pause(0.3)
        try key(17)
        await pause(0.3)
        try await click(CGPoint(x: rect.minX + 440, y: rect.minY + 290))
        await pause(0.5)
        try await type("Marked")
        try key(36, .maskCommand)
        await pause(0.5)
        if let done = try pickerButton("Done & Copy") { press(done) } else {
            log("NOTE no Done & Copy button; the picker shows: " + pickerButtons())
            try key(36)
        }
        var shot: CGImage?
        do {
            try await until(6, "the annotated image on the clipboard") { shot = clipboardImage(after: count); return shot != nil }
        } catch {
            let p = try pid()
            throw Failure("nothing copied; picker open \(pickerShown(p)), buttons " + pickerButtons() + ", front " + (NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-"))
        }
        let image = shot!
        let f = try factor(image.width, rect)
        guard abs(CGFloat(image.height) - rect.height * f) < 6 else {
            throw Failure("the copy is \(image.width)x\(image.height), the frame \(rect.width)x\(rect.height) points")
        }
        let words = try recognize(image).map(\.0)
        let box = colored(image, in: CGRect(x: 20 * f, y: 160 * f, width: 190 * f, height: 110 * f))
        let arrow = colored(image, in: CGRect(x: 250 * f, y: 170 * f, width: 180 * f, height: 110 * f))
        guard box > Int(150 * f), arrow > Int(75 * f) else {
            throw Failure("coloured pixels: rectangle \(box), arrow \(arrow), all \(colored(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))); the copy reads " + words.joined(separator: "|"))
        }
        log("PASS the rectangle (\(box) coloured pixels) and the arrow (\(arrow)) are in the copied image")
        guard words.contains(where: { $0.contains("Marked") }) else { throw Failure("the text is missing; read " + words.joined(separator: "|")) }
        guard words.contains(where: { $0.contains("annotation check") }) else { throw Failure("the page text is missing; read " + words.joined(separator: "|")) }
        log("PASS the typed text is in the copied image: " + words.joined(separator: " | "))
        let p = try pid()
        try await until(4, "the preview") { window("Screenshot Preview", p) != nil }
        log("PASS the preview shows after Done & Copy")
    }

    func save() async throws {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let desktopBefore = Set((try? FileManager.default.contentsOfDirectory(atPath: desktop.path)) ?? [])
        var saved: URL?
        cleanups.append {
            if let saved { try? FileManager.default.removeItem(at: saved) }
        }
        let rect = try await frame(Page(), size: NSSize(width: 520, height: 300))
        let p = try pid()
        let windowsBefore = onScreen(p).count
        try key(1, .maskCommand)
        // The panel opens on the save folder, the Desktop unless set otherwise; Return saves under the name it offers.
        try await until(6, "the save panel") { onScreen(p).count > windowsBefore || window("Save", p) != nil }
        await pause(1.5)
        try key(36)
        do {
            try await until(8, "the saved file") {
                let now = Set((try? FileManager.default.contentsOfDirectory(atPath: desktop.path)) ?? [])
                saved = now.subtracting(desktopBefore).first { $0.hasPrefix("SnipSnap_") && $0.hasSuffix(".png") }.map { desktop.appendingPathComponent($0) }
                return saved != nil
            }
        } catch {
            let shown = onScreen(p).map { "layer \($0.layer) \(Int($0.rect.width))x\(Int($0.rect.height))" }
            try? key(53)
            throw Failure("nothing new on the Desktop; Twixt windows " + shown.joined(separator: "; ") + ", titles "
                          + axWindows(p).map { string($0, "AXTitle") }.joined(separator: "|"))
        }
        guard let file = saved, let rep = NSBitmapImageRep(data: try Data(contentsOf: file)),
              (try? factor(rep.pixelsWide, rect)) != nil else { throw Failure("the saved image has the wrong size") }
        log("PASS saved " + file.lastPathComponent + " to the Desktop (\(rep.pixelsWide)x\(rep.pixelsHigh)); the check removes it")
        try await until(4, "the picker to close") { !pickerShown(p) }
    }

    func pin() async throws {
        let rect = try await frame(Page(), size: NSSize(width: 520, height: 300))
        let p = try pid()
        try key(99)
        var pinRect = CGRect.zero
        try await until(5, "the pinned image") {
            guard !pickerShown(p) else { return false }
            guard let hit = onScreen(p).first(where: { abs($0.rect.midX - rect.midX) < 12 && abs($0.rect.midY - rect.midY) < 12
                && $0.rect.width >= rect.width - 4 && $0.rect.width < rect.width + 80 }) else { return false }
            pinRect = hit.rect; return true
        }
        log("PASS F3 pins the framed image where it was (\(Int(pinRect.width))x\(Int(pinRect.height)))")
        win?.orderOut(nil)
        await pause(0.5)
        // Translate from the pin's own menu: Twixt reads it in place with DeepL. A click first brings the
        // pin forward, as a person's would.
        try await click(CGPoint(x: rect.midX, y: rect.midY))
        await pause(0.6)
        try await click(CGPoint(x: rect.midX, y: rect.midY), right: true)
        var item: AXUIElement?
        do {
            try await until(4, "the pin's menu") {
                item = find(AXUIElementCreateApplication(p), 0) { role($0) == "AXMenuItem" && named("Selection Translation").contains(string($0, "AXTitle")) }
                return item != nil && menuOpen(p)
            }
        } catch {
            let shown = onScreen(p).map { "layer \($0.layer) \(Int($0.rect.minX)),\(Int($0.rect.minY)) \(Int($0.rect.width))x\(Int($0.rect.height))" }
            throw Failure("no menu on the pin; menu item found \(item != nil), Twixt windows " + shown.joined(separator: "; ")
                          + ", front " + (NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-"))
        }
        press(item!)
        var shown = [String]()
        try await until(15, "the translation over the pin") {
            guard let w = window("Screenshot Translation", p) else { return false }
            shown = texts(w)
            return shown.contains(where: hasHan)
        }
        log("PASS Selection Translation on a pin shows DeepL's translation over it: " + shown.filter(hasHan).prefix(3).joined(separator: " | "))
        try key(53)
        try await until(4, "the translation to close") { window("Screenshot Translation", p) == nil }
        try await click(CGPoint(x: rect.midX, y: rect.midY))
        await pause(0.4)
        try key(53)
        try await until(4, "the pin to close") { !onScreen(p).contains { $0.rect == pinRect } }
        log("PASS Esc closes the pin")
    }

    func scroll() async throws {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.frame = NSRect(x: 0, y: 0, width: 520, height: 300)
        let text = scrollView.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = false
        text.font = NSFont.monospacedSystemFont(ofSize: 22, weight: .regular)
        text.textContainerInset = NSSize(width: 16, height: 10)
        // Lines as varied as a real page's, each numbered: rows that all look alike would mislead any stitching.
        let words = ["quiet", "harbour", "ledger", "meadow", "copper", "lantern", "orchard", "signal", "timber", "velvet", "glacier", "parcel"]
        text.string = (1...160).map { n in
            let phrase = (0..<(1 + n * 7 % 4)).map { words[(n * 5 + $0 * 3) % words.count] }.joined(separator: " ")
            return String(format: "Row %03d ", n) + phrase + String(repeating: ".", count: n * 11 % 9)
        }.joined(separator: "\n")
        let rect = try await frame(scrollView, size: NSSize(width: 520, height: 300))
        text.layoutManager?.ensureLayout(for: text.textContainer!)
        log("NOTE the page is \(Int(text.frame.height)) points tall")
        let p = try pid()
        let count = NSPasteboard.general.changeCount
        guard let button = try pickerButton("Scrolling Capture") else { throw Failure("no Scrolling Capture button") }
        press(button)
        try await until(5, "the scrolling capture panel") { onScreen(p).contains { abs($0.rect.width - 164) < 4 } }
        await pause(0.4)
        if let w = axWindows(p).first(where: { box($0).map { abs($0.width - 164) < 4 } ?? false }) {
            let hud = texts(w)
            log("NOTE the scrolling capture panel shows: " + hud.joined(separator: " | "))
            guard !hud.contains(where: hasHan) else { throw Failure("the panel shows Chinese in an English interface") }
        } else {
            log("NOTE the scrolling capture panel is not readable through accessibility")
        }
        CGWarpMouseCursorPosition(CGPoint(x: rect.midX, y: rect.midY))
        await pause(0.4)
        // A posted wheel event may count either way round; the first few show which way moves the page down.
        var step: Int32 = -22
        for i in 0..<50 {
            try safe()
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: step, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
            await pause(0.06)
            if i == 4 && scrollView.contentView.bounds.origin.y < 1 { step = -step; log("NOTE the wheel runs the other way round here") }
        }
        await pause(0.8)
        log("NOTE the page scrolled \(Int(scrollView.contentView.bounds.origin.y)) points")
        try key(36)
        var shot: CGImage?
        try await until(10, "the long image on the clipboard") { shot = clipboardImage(after: count); return shot != nil }
        let image = shot!
        let f = try factor(image.width, rect)
        guard CGFloat(image.height) > rect.height * f * 2 else { throw Failure("the long image is only \(image.width)x\(image.height)") }
        let read = try recognize(image)
        let rows = read.compactMap { s, b -> (Int, CGFloat)? in
            guard let r = s.range(of: #"Row \d{3}"#, options: .regularExpression), let n = Int(s[r].dropFirst(4)) else { return nil }
            return (n, b.midY)
        }.sorted { $0.1 > $1.1 }.map(\.0)
        // Everything read, top down with its distance from the top in points, to show what sits where rows are missing.
        let layout = read.sorted { $0.1.midY > $1.1.midY }
            .map { "\(Int((1 - $0.1.maxY) * CGFloat(image.height) / f))pt " + $0.0 }.prefix(24).joined(separator: " / ")
        guard rows.count >= 20 else { throw Failure("read only \(rows.count) rows: \(rows); the image reads " + layout) }
        // Each row once and in order; text recognition may miss a row or two, a stitching error repeats or skips many.
        let steps = zip(rows, rows.dropFirst()).map { $1 - $0 }
        guard steps.allSatisfy({ $0 > 0 }), rows.last! - rows.first! + 1 - rows.count <= 2 else {
            throw Failure("rows out of order, doubled or missing: \(rows); the image reads " + layout)
        }
        log("PASS the long image (\(image.width)x\(image.height)) holds rows \(rows.first!) to \(rows.last!) once each, in order")
    }
}

@main struct Entry {
    @MainActor static func main() {
        let app = NSApplication.shared
        let check = Check()
        app.setActivationPolicy(.regular)
        app.delegate = check
        withExtendedLifetime(check) { app.run() }
    }
}
