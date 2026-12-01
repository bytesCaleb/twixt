import AppKit
import Carbon.HIToolbox
import NaturalLanguage
import SnipSnapKit
import SwiftUI

struct Language: Identifiable, Hashable {
    let id: String
    let label: String
    static let supported = [
        Language(id: "ZH-HANS", label: L("Chinese (Simplified)")), Language(id: "EN-GB", label: L("English (UK)")),
        Language(id: "ZH-HANT", label: L("Chinese (Traditional)")), Language(id: "EN-US", label: L("English (US)")),
        Language(id: "JA", label: L("Japanese")), Language(id: "KO", label: L("Korean")),
        Language(id: "FR", label: L("French")), Language(id: "DE", label: L("German")),
        Language(id: "ES", label: L("Spanish")), Language(id: "PT-PT", label: L("Portuguese"))
    ]
    static func contains(_ code: String) -> Bool { supported.contains { $0.id == code } }
    static func family(_ code: String) -> String {
        code.split(separator: "-").first.map { $0.uppercased() } ?? ""
    }
    /// The first language whose family differs from code: from candidates, else from the supported list.
    static func other(than code: String, from candidates: [String] = []) -> String {
        (candidates + supported.map(\.id)).first { family($0) != family(code) }!
    }
    /// The languages macOS is set to, as DeepL codes, in the user's order. The global list is read, since
    /// an interface language picked in Settings replaces this app's own list.
    static func fromSystem() -> [String] {
        let global = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                                            kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
        return (global ?? Locale.preferredLanguages).compactMap { identifier in
            let language = Locale(identifier: identifier).language
            guard let base = language.languageCode?.identifier.uppercased() else { return nil }
            let region = language.region?.identifier ?? ""
            let code: String
            switch base {
            case "ZH": code = language.script?.identifier == "Hant" || ["TW", "HK", "MO"].contains(region) ? "ZH-HANT" : "ZH-HANS"
            case "EN": code = region == "US" ? "EN-US" : "EN-GB"
            case "PT": code = "PT-PT"
            default: code = base
            }
            return contains(code) ? code : nil
        }
    }
    /// Text already in the reader's own language goes into the other one of the pair.
    static func target(for text: String, preferred: String, writing: String) -> String {
        // Check the original string locally. DeepL independently detects the source for its request.
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1500)))
        guard let detected = recognizer.dominantLanguage?.rawValue,
              family(detected) == family(preferred) else { return preferred }
        return family(writing) != family(preferred) ? writing : other(than: preferred)
    }
}

/// Twixt's own folder: the DeepL keys, the language pair and History. The check build keeps its own.
let supportFolder: URL = {
    #if FIXTURE
    return FileManager.default.temporaryDirectory.appendingPathComponent("twixt-check")
    #else
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Twixt")
    #endif
}()

/// The two languages every translation moves between, kept as files beside the keys:
/// "mine", and "target", the language of the people being written to.
enum LanguagePair {
    private static func file(_ name: String) -> URL { supportFolder.appendingPathComponent(name) }
    private static func read(_ name: String) -> String? {
        let value = (try? String(contentsOf: file(name), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return value.flatMap { Language.contains($0) ? $0 : nil }
    }

    /// The saved choices first, then the languages macOS is set to.
    static func load() -> (mine: String, other: String) {
        let system = Language.fromSystem()
        let other = read("target")
        var mine = read("mine") ?? other.map { Language.other(than: $0, from: system) } ?? system.first ?? Language.supported[0].id
        if let other, Language.family(other) == Language.family(mine) { mine = Language.other(than: other, from: system) }
        return (mine, other ?? Language.other(than: mine, from: system))
    }

    static func save(mine: String, other: String) {
        try? FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        for (name, value) in [("mine", mine), ("target", other)] where read(name) != value {
            try? Data((value + "\n").utf8).write(to: file(name), options: .atomic)
        }
    }
}

struct Reply: Decodable {
    /// system marks a translation made on this Mac by Apple's translation, when DeepL couldn't answer.
    struct Translation: Decodable { let text: String; var detected_source_language: String? = nil; var system: Bool? = nil }
    let translations: [Translation]
}
struct RequestBody: Encodable { let text: [String]; let target_lang: String }
struct ReaderError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
/// Where a translation is copied: the clipboard, or the checks' own pasteboard in a check build.
var translationBoard: NSPasteboard {
    #if FIXTURE
    return NSPasteboard(name: .init("io.github.bytescaleb.twixt.check.copy"))
    #else
    return .general
    #endif
}

final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
let session: URLSession = {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.urlCache = nil
    cfg.httpCookieStorage = nil
    cfg.timeoutIntervalForRequest = 15
    cfg.timeoutIntervalForResource = 20
    return URLSession(configuration: cfg, delegate: NoRedirect(), delegateQueue: nil)
}()
/// Each text's translation with the language it was found in. DeepL first; when it can't answer (no key,
/// every key used up or rejected, no network, the service down), Apple's translation on this Mac, if it has
/// both languages. When neither can, DeepL's reason is the one shown.
func translations(_ texts: [String], to target: String) async throws -> [Reply.Translation] {
    do { return try await deepL(texts, to: target) }
    catch {
        if Task.isCancelled || error is CancellationError { throw error }
        if let backup = try? await SystemTranslation.translations(texts, to: target) { return backup }
        throw error
    }
}

/// A key that is rejected or used up rests and hands the request to the next one.
private func deepL(_ texts: [String], to target: String) async throws -> [Reply.Translation] {
    #if FIXTURE
    let samples = ["Please confirm the time.", "请确认明天的时间。", "Bonjour tout le monde.", "confirm"]
    guard texts.allSatisfy(samples.contains) else { throw ReaderError(message: "Only the agreed sample texts are accepted") }
    let found = ["Please confirm the time.": "EN", "请确认明天的时间。": "ZH", "Bonjour tout le monde.": "FR", "confirm": "EN"]
    return texts.map { Reply.Translation(text: "TEST " + target + " " + $0, detected_source_language: found[$0]) }
    #else
    let keys = KeyPool.usable()
    guard !keys.isEmpty else {
        throw ReaderError(message: KeyPool.keys().isEmpty ? L("No DeepL key") : L("Every DeepL key is out of quota"))
    }
    var problem = ReaderError(message: L("Every DeepL key is out of quota"))
    for key in keys {
        do { return try await translateBatch(texts, to: target, key: key) }
        catch let rejected as KeyRejected {
            KeyPool.setResting(key)
            problem = rejected.reason
        }
    }
    throw problem
    #endif
}

private func translateBatch(_ texts: [String], to target: String, key: String) async throws -> [Reply.Translation] {
    var request = KeyPool.request("translate", key: key)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(RequestBody(text: texts, target_lang: target))
    guard (request.httpBody?.count ?? 0) <= 128 * 1024 else { throw ReaderError(message: L("The selection is too long. Translate it in parts.")) }
    let (data, response) = try await session.data(for: request)
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200:
        if let result = try? JSONDecoder().decode(Reply.self, from: data), result.translations.count == texts.count,
           result.translations.allSatisfy({ !$0.text.isEmpty }) { return result.translations }
        throw ReaderError(message: L("No translation came back. Try again."))
    case 403: throw KeyRejected(reason: ReaderError(message: L("The DeepL key is invalid")))
    case 429: throw ReaderError(message: L("Too many requests. Try again shortly."))
    case 456: throw KeyRejected(reason: ReaderError(message: L("Every DeepL key is out of quota")))
    default: throw ReaderError(message: L("Translation is unavailable right now. Try again later."))
    }
}

// DeepL keeps the order of text entries but caps an individual request at 50.
func translateLines(_ texts: [String], to target: String) async throws -> [Reply.Translation] {
    var output = [Reply.Translation]()
    var chunk = [String]()
    var bytes = 0
    for text in texts {
        let length = try JSONEncoder().encode(text).count + 1
        guard length < 125_000 else { throw ReaderError(message:L("A line is too long. Select a smaller area.")) }
        if chunk.count == 50 || bytes + length > 125_000 {
            try Task.checkCancellation()
            output += try await translations(chunk,to:target)
            chunk = []; bytes = 0
        }
        chunk.append(text);bytes += length
    }
    if !chunk.isEmpty { try Task.checkCancellation();output += try await translations(chunk,to:target) }
    return output
}

@MainActor final class Languages: ObservableObject {
    /// My language: what reading translates into.
    @Published private(set) var preferred: String
    /// The other side's language: what writing translates into, and reading when the text is already mine.
    @Published private(set) var alternate: String

    init() {
        let pair = LanguagePair.load()
        preferred = pair.mine
        alternate = pair.other
        LanguagePair.save(mine: preferred, other: alternate)
    }
    /// Picks up a pair changed outside the settings window.
    func reload() {
        let pair = LanguagePair.load()
        if pair.mine != preferred { preferred = pair.mine }
        if pair.other != alternate { alternate = pair.other }
    }
    func setPreferred(_ value: String) {
        let old = preferred
        preferred = value
        if Language.family(alternate) == Language.family(value) {
            alternate = Language.other(than: value, from: [old])
        }
        LanguagePair.save(mine: preferred, other: alternate)
    }
    func setAlternate(_ value: String) {
        alternate = value
        LanguagePair.save(mine: preferred, other: alternate)
    }
}

@MainActor final class Provider: NSObject, NSApplicationDelegate {
    private let languages = Languages()
    private let keys = KeyRing()
    private let history = HistoryStore.shared
    private let bubble = Bubble()
    private var settings: NSWindow?
    private var historyWindow: NSWindow?
    private var statusMenu: StatusMenu?
    private let shortcut = ScreenshotShortcut.shared
    private let grabber = ScreenGrabber()
    private var screenshotRecord: UUID?
    private var task: Task<Void, Never>?
    private let overlay = ScreenshotOverlay()
    private let picker = SnipPicker()
    private let preview = ShotPreview()
    private let selection = SelectionWatcher()
    private let writer = DraftTranslator()
    private var notice = 0
    private var noticeShowing = false
    private var capture: CGImage?
    private var screenshotRequested = false
    private var source = ""
    private var result = ""
    private var generation = 0
    private var owner: pid_t?
    private var mouseMonitor: Any?
    private var localMonitor: Any?
    private var settingsRequested = false
    /// Set by twixt://translate?copy=1: the translation is copied as soon as it comes.
    private var copyWhenDone = false
    private var launched = false
    private var pendingLinks = [() -> Void]()
    func applicationDidFinishLaunching(_ notification: Notification) {
        LoginItem.adopt()
        NSApp.mainMenu = editingMenu()
        NSApp.servicesProvider = self
        preview.open = { [weak self] id in self?.openHistory(select: id) }
        PinWindow.hostTranslate = { [weak self] image, region in self?.readPin(image, region, .translate) }
        PinWindow.hostExtractText = { [weak self] image, region in self?.readPin(image, region, .extractText) }
        // Pins are not brought back after a restart, so none are written to disk.
        PinWindowManager.shared.keepsSession = false
        selection.blocked = { [weak self] in self?.picker.isVisible == true }
        selection.escape = { [weak self] in
            guard let self, !picker.isVisible,
                  !source.isEmpty || capture != nil || bubble.marker.visibleFrame != nil else { return }
            dismiss()
        }
        selection.read = { [weak self] anchor in
            guard let self else { return }
            dismiss()
            bubble.place(at: anchor.point, top: anchor.top)
            bubble.waiting(L("Reading selection"))
            watch()
        }
        selection.translate = { [weak self] text, anchor, pid in
            self?.present(text, at: anchor.point, top: anchor.top, owner: pid)
        }
        selection.failed = { [weak self] message, anchor in
            guard let self else { return }
            dismiss()
            bubble.place(at: anchor.point, top: anchor.top)
            bubble.render(message, action: .none)
            watch()
        }
        selection.observe = { [weak self] type, event in self?.writer.observe(type, event) }
        selection.abandoned = { [weak self] in self?.dismiss() }
        // The draft translation's notices sit under the caret and go by themselves, as alerts did.
        writer.notify = { [weak self] message, anchor in
            guard let self else { return }
            if message == nil { if noticeShowing { dismiss() }; return }
            showNotice(message ?? "", .none, at: anchor, for: 3)
        }
        // Right after a replacement: Restore Original under the caret, for a few seconds or until the next edit.
        writer.offer = { [weak self] anchor in
            guard let self else { return }
            showNotice(writer.bySystem ? L("Replaced · System translation") : L("Replaced"), .restore, at: anchor, for: 6) { [weak self] in
                self?.writer.withdrawOffer()
            }
        }
        writer.offerFrame = { [weak self] in
            guard let self, noticeShowing, bubble.isVisible, let main = NSScreen.screens.first else { return nil }
            let r = bubble.frame
            return CGRect(x: r.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height)
        }
        selection.start()
        shortcut.onPress = { [weak self] in self?.screenshot() }
        shortcut.activate()
        grabber.prepare()
        statusMenu = StatusMenu(keys: keys, history: history, shortcut: shortcut, writer: writer,
                                screenshot: { [weak self] in self?.screenshot() },
                                openSettings: { [weak self] in self?.openSettings() },
                                openHistory: { [weak self] in self?.openHistory() })
        bubble.marker.dismiss = { [weak self] in self?.dismiss() }
        overlay.selectionError = { [weak self] message in self?.bubble.render(message,action:.none) }
        overlay.selected = { [weak self] reply, original, target, frame in
            guard let self else { return }
            bubble.place(at:NSPoint(x:frame.midX,y:frame.minY),top:frame.maxY)
            showTranslation(of: original, as: reply, target: target)
        }
        bubble.lookUp = { [weak self] word, language in
            guard let self else { return nil }
            return WordEntry.lookUp(word, language: language, mine: languages.preferred, other: languages.alternate)?.text(for: word)
        }
        bubble.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .copy:
                guard !result.isEmpty else { return }
                translationBoard.clearContents()
                if translationBoard.setString(result, forType: .string) {
                    bubble.confirmCopy()
                }
            case .retry: request()
            case .restore: writer.restoreFromOffer()
            case .none: break
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(dismiss), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        if settingsRequested { openSettings() }
        Speaker.shared.changed = { [weak self] on in self?.bubble.speaking(on) }
        launched = true
        for link in pendingLinks { link() }
        pendingLinks = []
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            #if FIXTURE
            if url.host == "snip", let id = UUID(uuidString: String(url.path.dropFirst())) {
                openScreenshot(id)
                continue
            }
            #endif
            if url.host == "history" && url.path.isEmpty {
                openHistory()
            } else if url.host == "settings" && url.path.isEmpty {
                settingsRequested = true
                openSettings()
            } else if url.host == "translate" {
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let given = query.first { $0.name == "text" }?.value
                // Only the clipboard's own text is copied back translated: a link's text is shown, never copied,
                // so a web page can't put text of its choosing on the clipboard.
                let copy = given == nil && query.contains { $0.name == "copy" && ["1", "true", "yes"].contains($0.value?.lowercased() ?? "") }
                whenLaunched { [weak self] in self?.translateLink(given, copy: copy) }
            } else if url.host == "screenshot" {
                whenLaunched { [weak self] in self?.screenshot() }
            }
        }
    }
    private func whenLaunched(_ action: @escaping () -> Void) {
        if launched { action() } else { pendingLinks.append(action) }
    }
    /// twixt://translate?text=…: the text, or what is on the clipboard when there is none, translated
    /// beside the pointer; with copy=1 the clipboard's text is replaced by its translation.
    private func translateLink(_ given: String?, copy: Bool) {
        let value = given ?? translationBoard.string(forType: .string) ?? ""
        let point = NSEvent.mouseLocation
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return notice(L("Select some text to translate first"), at: point)
        }
        guard value.utf8.count <= 120_000, value.count <= 30_000 else {
            return notice(L("The selection is too long. Translate it in parts."), at: point)
        }
        present(value, at: point, owner: nil, copy: copy)
    }
    func openSettings() {
        dismiss()
        if settings == nil {
            let win = makeSettingsWindow(languages: languages, keys: keys, shortcut: shortcut)
            win.center()
            settings = win
        }
        keys.reload()
        languages.reload()
        settings?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func openHistory(select id: UUID? = nil) {
        dismiss()
        history.reload()
        history.focus = id
        if historyWindow == nil {
            let controller = NSHostingController(rootView: HistoryView(store: history))
            controller.sceneBridgingOptions = [.toolbars, .title]
            let win = NSWindow(contentViewController: controller)
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            win.title = L("History")
            win.setContentSize(NSSize(width: 900, height: 580))
            win.isReleasedWhenClosed = false
            win.center()
            historyWindow = win
        }
        historyWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func activated(_ notification: Notification) {
        guard (!source.isEmpty || capture != nil || picker.isVisible), let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        if capture != nil || picker.isVisible { dismiss(); return }
        if let owner, app.processIdentifier != owner { dismiss() }
        else { owner = app.processIdentifier }
    }
    @objc private func dismiss() {
        noticeShowing = false
        copyWhenDone = false
        let returnFocus=(picker.isVisible || capture != nil) && NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier ? owner : nil
        picker.hide()
        generation += 1
        task?.cancel()
        task = nil
        capture = nil
        screenshotRecord = nil
        screenshotRequested = false
        overlay.hide()
        source = ""
        result = ""
        owner = nil
        bubble.hide()
        if let monitor = mouseMonitor { NSEvent.removeMonitor(monitor); mouseMonitor = nil }
        if let monitor = localMonitor { NSEvent.removeMonitor(monitor); localMonitor = nil }
        if let returnFocus { NSRunningApplication(processIdentifier:returnFocus)?.activate(options:[]) }
    }
    private func contains(_ point: NSPoint) -> Bool {
        (overlay.frame?.contains(point) ?? false) || (bubble.marker.visibleFrame?.contains(point) ?? false)
            || bubble.frame.contains(point)
    }
    private func watch() {
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] event in
            guard let self else { return }
            if event.type != .scrollWheel || !contains(NSEvent.mouseLocation) { dismiss() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else {return event}
            if event.type == .keyDown {
                if event.keyCode == 53 { dismiss();return nil }
                let mods=event.modifierFlags.intersection([.command,.option,.control,.shift])
                if capture != nil {
                    if event.keyCode==49 && mods.isEmpty {
                        if !event.isARepeat, overlay.toggleOriginal() {
                            bubble.switchScreenshotMode(original:overlay.originalVisible)
                            // Text taken with Extract Text is translated only when the user asks for it.
                            if !overlay.originalVisible && !screenshotRequested { request() }
                        }
                        return nil
                    }
                    if overlay.originalVisible && mods == [.command] && event.charactersIgnoringModifiers?.lowercased()=="c" {
                        overlay.copyOriginalSelection();return nil
                    }
                }
            } else if !contains(NSEvent.mouseLocation) { dismiss() }
            return event
        }
    }
    private func request() {
        task?.cancel()
        generation += 1
        let id = generation, text = source, copy = copyWhenDone
        let target = Language.target(for: text, preferred: languages.preferred, writing: languages.alternate)
        result = ""
        if let capture { requestScreenshot(capture, id:id); return }
        bubble.waiting(L("Translating"))
        task = Task {
            do {
                let reply = try await translations([text], to: target)[0]
                guard generation == id, !Task.isCancelled else { return }
                bubble.marker.ready()
                showTranslation(of: text, as: reply, target: target)
                if copy {
                    translationBoard.clearContents()
                    if translationBoard.setString(reply.text, forType: .string) { bubble.confirmCopy() }
                }
                history.recordText(.selection, source: text, translation: reply.text,
                                   app: owner.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName } ?? "")
            } catch {
                guard generation == id, !Task.isCancelled else { return }
                bubble.marker.ready()
                bubble.render((error as? ReaderError)?.message ?? L("Couldn't connect. Check your network and try again."), action: .retry)
            }
        }
    }
    /// The voice for text found in language code: the pair's own variant when it is one of the two.
    private func voice(for code: String?) -> String {
        guard let code, !code.isEmpty else { return languages.alternate }
        return [languages.alternate, languages.preferred].first { Language.family($0) == Language.family(code) } ?? code
    }
    /// A translation in the bubble with its copy and speaker buttons. The foreign side's words show their
    /// dictionary entry when clicked: the translation's, when the selection was in my language; otherwise the
    /// original's, shown under the translation (it is not shown again when it is in my language). A single word
    /// with an entry gets it straight away. The speaker reads the foreign side too.
    private func showTranslation(of text: String, as reply: Reply.Translation, target: String) {
        result = reply.text
        let foreign = Language.family(target) == Language.family(languages.preferred)
        let language = reply.detected_source_language ?? (foreign ? languages.alternate : languages.preferred)
        let entry = WordEntry.word(in: text) == nil ? nil
            : WordEntry.lookUp(text, language: language, mine: languages.preferred, other: languages.alternate)
        let spoken = foreign ? (text, voice(for: language)) : (reply.text, target)
        let words: Bubble.Words? = !foreign ? .translation(language: target)
            : entry == nil ? .original(text: text, language: language) : nil
        bubble.render(reply.text, action: .copy, detail: entry?.text(for: text),
                      mark: reply.system == true ? L("System translation") : nil,
                      words: words, speech: { Speaker.shared.toggle(spoken.0, language: spoken.1) })
    }

    private struct CapturedRegion: Decodable {
        struct Rect: Decodable { let x,y,w,h: Double }
        let region: Rect
        let pid: Int32
        let time: Double
        let auto: Bool?
    }
    /// The shortcut and the menu's Screenshot: freeze the display under the pointer and let the user frame a part.
    func screenshot() {
        if picker.isVisible { return }
        preview.hide(animated: false)
        let point = NSEvent.mouseLocation
        if IsSecureEventInputEnabled() { return notice(L("Leave the password field first"), at: point) }
        guard CGPreflightScreenCaptureAccess() else {
            // The first request shows macOS's own prompt; later ones only lead to System Settings.
            if !CGRequestScreenCaptureAccess() {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            }
            return notice(L("Allow Twixt to record the screen in System Settings"), at: point)
        }
        let front = NSWorkspace.shared.frontmostApplication
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let auto = UserDefaults.standard.bool(forKey: "TranslateOnRelease")
        Task {
            do {
                let pixels = try await grabber.capture(screen)
                showPicker(NSImage(cgImage: pixels, size: screen.frame.size), on: screen,
                           owner: front?.processIdentifier ?? ProcessInfo.processInfo.processIdentifier,
                           appName: front?.localizedName ?? "", auto: auto)
            } catch {
                notice((error as? ReaderError)?.message ?? L("Couldn't capture the screen. Check Screen Recording in System Settings."), at: point)
            }
        }
    }

    private func notice(_ message: String, at point: NSPoint) {
        dismiss()
        bubble.place(at: point, top: point.y + 8)
        bubble.render(message, action: .none)
        watch()
    }
    /// A short message under the draft's caret that goes by itself after a while; gone runs if it timed out.
    private func showNotice(_ message: String, _ action: Bubble.Action, at anchor: SelectionWatcher.Anchor, for seconds: Double,
                            gone: (() -> Void)? = nil) {
        dismiss()
        bubble.place(at: anchor.point, top: anchor.top)
        bubble.render(message, action: action)
        watch()
        noticeShowing = true
        notice += 1
        let shown = notice
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if let self, notice == shown, noticeShowing { dismiss(); gone?() }
        }
    }

    #if FIXTURE
    /// The checks hand over a prepared screen image through a private pasteboard.
    private func openScreenshot(_ id: UUID) {
        let board = NSPasteboard(name:.init("io.github.bytescaleb.twixt.check.screen."+id.uuidString.lowercased()))
        var accepted=false
        defer {
            board.clearContents()
            board.setData(Data((accepted ? "shown" : "ignored").utf8),forType:.init("io.github.bytescaleb.twixt.check.screen-state"))
        }
        guard let data=board.data(forType:.init("io.github.bytescaleb.twixt.check.screen-meta")),
              let meta=try? JSONDecoder().decode(CapturedRegion.self,from:data),
              abs(Date().timeIntervalSince1970-meta.time)<15,meta.pid==NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let first=NSScreen.screens.first else { return }
        let r=meta.region
        guard [r.x,r.y,r.w,r.h].allSatisfy(\.isFinite),r.w>=5,r.h>=5 else { return }
        let rect=NSRect(x:r.x,y:first.frame.maxY-r.y-r.h,width:r.w,height:r.h)
        guard let screen=NSScreen.screens.first(where: {
            abs($0.frame.minX-rect.minX)<1 && abs($0.frame.minY-rect.minY)<1 &&
            abs($0.frame.width-rect.width)<1 && abs($0.frame.height-rect.height)<1
        }), let image=NSImage(pasteboard:board) else { return }
        accepted=true
        showPicker(image,on:screen,owner:meta.pid,appName:NSRunningApplication(processIdentifier:meta.pid)?.localizedName ?? "",auto:meta.auto==true)
    }
    #endif

    private func showPicker(_ image: NSImage, on screen: NSScreen, owner pid: pid_t, appName: String, auto: Bool) {
        dismiss();owner=pid
        picker.show(image,on:screen,translateOnRelease:auto,selected:{ [weak self] pixels, region, intent in
            guard let self else { return }
            picker.hide()
            let record=history.recordScreenshot(pixels,app:appName)
            read(pixels,in:region,intent,record:record)
        },finished:{ [weak self] finishedImage, done in
            guard let self, let pixels=finishedImage.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return }
            let record=history.recordScreenshot(pixels,app:appName)
            if done && ShotPreview.enabled { preview.show(pixels,entry:record,on:screen) }
        },scrollCaptureDenied:{ [weak self] region in
            guard let self else { return }
            bubble.place(at:NSPoint(x:region.midX,y:region.minY),top:region.maxY)
            bubble.render(L("Allow Twixt to record the screen in System Settings, then try the scrolling capture again"),action:.none)
            watch()
        },cancelled:{ [weak self] in self?.dismiss() })
    }
    /// Translates a framed image in place over region, or shows its text to select and copy.
    private func read(_ pixels: CGImage, in region: NSRect, _ intent: SnipPicker.Intent, record: UUID?) {
        capture=pixels
        screenshotRecord=record
        overlay.textRead = intent == .extractText ? { [weak self] text in self?.extracted(text,record:record) } : nil
        overlay.show(pixels,in:region)
        bubble.place(at:NSPoint(x:region.midX,y:region.minY),top:region.maxY)
        watch()
        switch intent {
        case .translate: request()
        case .extractText:
            if overlay.toggleOriginal() {
                bubble.switchScreenshotMode(original:true)
                bubble.waiting(L("Reading text"))
            }
        }
    }
    /// Extract Text has read the image: all of its text is copied at once, with a short note.
    private func extracted(_ text: String, record: UUID?) {
        bubble.marker.hide()
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            bubble.render(L("No text found in this area"),action:.none);return
        }
        history.update(record,source:text)
        if overlay.copyAllText() { bubble.flash(L("Text copied")) }
    }
    /// A pinned screenshot's Translate and Extract Text work over the pin as they do over a fresh selection.
    /// The pin was recorded when it was made, so this adds no record.
    private func readPin(_ image: NSImage, _ region: NSRect, _ intent: SnipPicker.Intent) {
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        dismiss()
        read(pixels, in: region, intent, record: nil)
    }
    private func requestScreenshot(_ image: CGImage, id: Int) {
        screenshotRequested = true
        let record = screenshotRecord
        bubble.waiting(L("Reading text"))
        task = Task {
            do {
                let lines = try await Task.detached(priority:.userInitiated) { try ScreenText.recognize(image) }.value
                guard generation == id, !Task.isCancelled else { return }
                // A wrapped sentence goes to the translator whole: lines are joined into paragraphs first.
                let paragraphs=ScreenText.paragraphs(lines,size:CGSize(width:image.width,height:image.height))
                let values=paragraphs.map(\.text), joined=values.joined(separator:"\n")
                guard !values.isEmpty else { throw ReaderError(message:L("No text found in this area")) }
                guard joined.count<=30_000, joined.utf8.count<=120_000 else { throw ReaderError(message:L("Too much text. Select a smaller area.")) }
                let target=Language.target(for:joined,preferred:languages.preferred,writing:languages.alternate)
                bubble.waiting(L("Translating"))
                let replies=try await translateLines(values,to:target)
                guard generation == id, !Task.isCancelled else { return }
                let translated=replies.map(\.text)
                overlay.display(paragraphs,translations:replies,target:target)
                bubble.marker.ready()
                if replies.contains(where: { $0.system == true }) { bubble.flash(L("System translation")) }
                history.update(record,source:joined,translation:translated.joined(separator:"\n"))
            } catch {
                guard generation == id, !Task.isCancelled else { return }
                bubble.marker.ready()
                bubble.render((error as? ReaderError)?.message ?? L("Couldn't translate the screenshot. Try again."),action:.retry)
            }
        }
    }

    @objc(readSelection:userData:error:)
    func readSelection(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let value = pb.string(forType: .string), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error.pointee = L("Select some text to translate first") as NSString; return
        }
        guard value.utf8.count <= 120_000, value.count <= 30_000 else {
            error.pointee = L("The selection is too long. Translate it in parts.") as NSString; return
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        present(value, at: NSEvent.mouseLocation, owner: front == ProcessInfo.processInfo.processIdentifier ? nil : front)
    }
    private func present(_ value: String, at point: NSPoint, top: CGFloat? = nil, owner pid: pid_t?, copy: Bool = false) {
        dismiss()
        owner = pid
        copyWhenDone = copy
        if let w = settings, w.isVisible { w.orderOut(nil) }
        bubble.place(at: point, top: top)
        source = value
        watch()
        request()
    }
}

/// The app shows no menu bar of its own, but text fields only receive ⌘Z, ⌘X, ⌘C, ⌘V and ⌘A through
/// the Edit items of a main menu, so a hidden one is installed.
@MainActor func editingMenu() -> NSMenu {
    let edit = NSMenu(title: L("Edit"))
    func add(_ title: String, _ action: String, _ key: String, shift: Bool = false) {
        let item = edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
    }
    add(L("Undo"), "undo:", "z")
    add(L("Redo"), "redo:", "z", shift: true)
    edit.addItem(.separator())
    add(L("Cut"), "cut:", "x")
    add(L("Copy"), "copy:", "c")
    add(L("Paste"), "paste:", "v")
    add(L("Select All"), "selectAll:", "a")
    let main = NSMenu()
    let app = NSMenuItem()
    app.submenu = NSMenu(title: "Twixt")
    main.addItem(app)
    let holder = NSMenuItem(title: L("Edit"), action: nil, keyEquivalent: "")
    holder.submenu = edit
    main.addItem(holder)
    return main
}

@main struct TwixtApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let provider = Provider()
        app.setActivationPolicy(.accessory)
        app.delegate = provider
        withExtendedLifetime(provider) { app.run() }
    }
}
