import AppKit
import SwiftUI

/// What the foot of the menu shows about the draft translation.
@MainActor final class MenuInfo: ObservableObject {
    @Published var status = ""
    @Published var lastTitle = ""
    @Published var lastAt: Date?
    @Published var draft: Int?
}

/// The status item and its menu: undoing the last draft translation, screenshots, history and settings.
@MainActor final class StatusMenu: NSObject, NSMenuDelegate {
    #if FIXTURE
    private static let autosave = "io.github.bytescaleb.twixt.check.status"
    #else
    private static let autosave = "io.github.bytescaleb.twixt.status"
    #endif
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let info = MenuInfo()
    private let keys: KeyRing
    private let history: HistoryStore
    private let shortcut: ScreenshotShortcut
    private let writer: DraftTranslator
    private let screenshot: () -> Void
    private let openSettings: () -> Void
    private let openHistory: () -> Void
    private let summary = NSMenuItem()

    init(keys: KeyRing, history: HistoryStore, shortcut: ScreenshotShortcut, writer: DraftTranslator,
         screenshot: @escaping () -> Void, openSettings: @escaping () -> Void, openHistory: @escaping () -> Void) {
        self.keys = keys
        self.history = history
        self.shortcut = shortcut
        self.writer = writer
        self.screenshot = screenshot
        self.openSettings = openSettings
        self.openHistory = openHistory
        super.init()
        item.autosaveName = Self.autosave
        if let button = item.button {
            button.image = Self.icon()
            button.toolTip = "Twixt"
        }
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        summary.view = NSHostingView(rootView: MenuSummary(info: info, ring: keys, history: history))
        writer.changed = { [weak self] in self?.refresh() }
        // A click on the item is not an edit of the draft it may undo.
        writer.statusItemFrame = { [weak self] in self?.statusFrame() }
        keys.refresh(olderThan: 300)
    }

    /// The status line and the last result, also shown as the item's tooltip.
    private func refresh() {
        let status = writer.currentStatus ?? ""
        info.status = status
        info.lastTitle = writer.last?.title ?? ""
        info.lastAt = writer.last?.at
        item.button?.toolTip = status.isEmpty ? "Twixt" : status
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let state = writer.menuOpened()
        info.draft = state.draft
        refresh()
        history.reload()
        keys.refresh(olderThan: 300)
        menu.removeAllItems()
        #if !FIXTURE
        // Selections, Option-right-click and the draft shortcut need the permission; until it is given, the menu leads to it.
        if !AXIsProcessTrusted() {
            menu.addItem(command(L("Allow Accessibility Access…"), #selector(openAccessibility)))
            menu.addItem(.separator())
        }
        // Screenshots need Screen Recording; until it works, the menu leads to what to do.
        if !CGPreflightScreenCaptureAccess() {
            menu.addItem(command(L("Allow Screen Recording…"), #selector(allowScreenRecording)))
            menu.addItem(.separator())
        }
        #endif
        var recovery = [NSMenuItem]()
        if state.restore { recovery.append(command(L("Restore Original"), #selector(restoreOriginal))) }
        if state.original { recovery.append(command(L("Copy Original"), #selector(copyOriginal))) }
        if state.pending { recovery.append(command(L("Copy Saved Translation"), #selector(copyPending))) }
        recovery.forEach(menu.addItem)
        if !recovery.isEmpty { menu.addItem(.separator()) }
        let shot = command(L("Screenshot"), #selector(takeScreenshot))
        Self.show(shortcut.combo, on: shot)
        menu.addItem(shot)
        menu.addItem(command(L("History…"), #selector(showHistory)))
        menu.addItem(command(L("Settings…"), #selector(showSettings)))
        menu.addItem(.separator())
        if let view = summary.view { view.frame.size = view.fittingSize }
        menu.addItem(summary)
    }

    @objc private func restoreOriginal() { writer.restoreOriginal() }
    @objc private func copyOriginal() { writer.copyOriginal() }
    @objc private func copyPending() { writer.copyPending() }

    private func command(_ title: String, _ selector: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        entry.target = self
        return entry
    }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func allowScreenRecording() { ScreenAccess.help() }

    /// The shortcut as the item's key equivalent, which the menu draws right-aligned.
    private static func show(_ combo: ScreenshotShortcut.Combo, on entry: NSMenuItem) {
        let function: [String: Int] = ["F1": NSF1FunctionKey, "F2": NSF2FunctionKey, "F3": NSF3FunctionKey, "F4": NSF4FunctionKey,
                                       "F5": NSF5FunctionKey, "F6": NSF6FunctionKey, "F7": NSF7FunctionKey, "F8": NSF8FunctionKey,
                                       "F9": NSF9FunctionKey, "F10": NSF10FunctionKey, "F11": NSF11FunctionKey, "F12": NSF12FunctionKey]
        if let code = function[combo.key], let scalar = UnicodeScalar(code) {
            entry.keyEquivalent = String(Character(scalar))
        } else if combo.key == "Space" {
            entry.keyEquivalent = " "
        } else if combo.key.count == 1 {
            entry.keyEquivalent = combo.key.lowercased()
        } else {
            return
        }
        entry.keyEquivalentModifierMask = combo.flags
    }

    @objc private func showHistory() { openHistory() }
    @objc private func showSettings() { openSettings() }
    @objc private func takeScreenshot() { screenshot() }

    /// Measured down from the top of the main display, as events are.
    /// The menu bar icon: the app icon's capture frame around 文, in one colour so the menu bar can tint it.
    static func icon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let frame = CGRect(x: 1.5, y: 1.5, width: 15, height: 15), len: CGFloat = 3.8
            let marks = NSBezierPath()
            for (x, y, dx, dy) in [(frame.minX, frame.maxY, 1.0, -1.0), (frame.maxX, frame.maxY, -1.0, -1.0),
                                   (frame.minX, frame.minY, 1.0, 1.0), (frame.maxX, frame.minY, -1.0, 1.0)] {
                marks.move(to: CGPoint(x: x, y: y + dy * len))
                marks.line(to: CGPoint(x: x, y: y))
                marks.line(to: CGPoint(x: x + dx * len, y: y))
            }
            marks.lineWidth = 1.5
            marks.lineCapStyle = .round
            marks.lineJoinStyle = .round
            NSColor.black.setStroke()
            marks.stroke()
            let font = NSFont(name: "PingFangSC-Semibold", size: 10) ?? .systemFont(ofSize: 10, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
            let size = ("文" as NSString).size(withAttributes: attrs)
            ("文" as NSString).draw(at: CGPoint(x: 9 - size.width / 2, y: 9 - size.height / 2), withAttributes: attrs)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Twixt"
        return image
    }

    private func statusFrame() -> CGRect? {
        guard let button = item.button, let window = button.window, let main = NSScreen.screens.first else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        return CGRect(x: rect.minX, y: main.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// The foot of the menu: what is happening or last happened, the quota left as a ring and a figure, three
/// small figures (this month, today or the hovered day, the draft) and the last 30 days as squares.
struct MenuSummary: View {
    @ObservedObject var info: MenuInfo
    @ObservedObject var ring: KeyRing
    @ObservedObject var history: HistoryStore
    @State private var hovered: Int?

    private static func lastDays() -> [Date] {
        (0..<30).map { Calendar.current.date(byAdding: .day, value: $0 - 29, to: UsageDays.today)! }
    }

    var body: some View {
        let days = Self.lastDays()
        let totals = Dictionary(grouping: UsageDays.days(history.entries), by: \.date).mapValues { $0.reduce(0) { $0 + $1.count } }
        let counts = days.map { totals[$0] ?? 0 }
        VStack(alignment: .leading, spacing: 12) {
            if !info.status.isEmpty || !info.lastTitle.isEmpty { status }
            quota
            VStack(alignment: .leading, spacing: 8) {
                figures(days: days, counts: counts)
                calendar(counts)
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .lineLimit(1)
        .padding(.leading, 20).padding(.trailing, 16).padding(.top, 4).padding(.bottom, 8)
        .frame(width: 260, alignment: .leading)
    }

    private var status: some View {
        HStack(spacing: 8) {
            Text(info.status.isEmpty ? info.lastTitle : info.status)
                .foregroundStyle(info.status.isEmpty ? .secondary : .primary)
            Spacer(minLength: 8)
            if info.status.isEmpty, let at = info.lastAt {
                Text(Calendar.current.isDateInToday(at) ? at.formatted(date: .omitted, time: .shortened)
                        : at.formatted(.dateTime.month().day().hour().minute()))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var quota: some View {
        HStack(spacing: 12) {
            ZStack {
                QuotaRing(fraction: ring.fraction, lineWidth: 4)
                if let fraction = ring.fraction {
                    // Rounded down, so a key with anything used never reads 100%.
                    Text((floor(fraction * 100) / 100).formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                }
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(ring.remaining.map { $0.formatted() } ?? "—")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                Text("characters left").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Quota left: \(ring.remaining.map { $0.formatted() } ?? "—") characters")
    }

    private func figures(days: [Date], counts: [Int]) -> some View {
        let month = UsageDays.month(history.entries)
        return HStack(alignment: .top, spacing: 0) {
            figure(Text("This month"), month)
                .accessibilityLabel("Translated this month: \(month.formatted()) characters")
            if let hovered, days.indices.contains(hovered) {
                figure(Text(days[hovered].formatted(.dateTime.month(.abbreviated).day())), counts[hovered])
            } else {
                figure(Text("Today"), counts.last ?? 0)
                    .accessibilityLabel("Translated today: \((counts.last ?? 0).formatted()) characters")
            }
            if let draft = info.draft {
                figure(Text("Draft"), draft)
                    .accessibilityLabel("Current draft: \(draft.formatted()) characters")
            }
        }
    }

    /// Three fixed columns, so This month and Today keep their places whether a draft shows or not.
    private func figure(_ title: Text, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            title.font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value.formatted()).font(.system(size: 13, weight: .semibold))
        }
        .frame(width: (260 - 36) / 3, alignment: .leading)
        .accessibilityElement(children: .ignore)
    }

    /// The last 30 days as two rows of 15 squares, read like a calendar with today at the lower right: faint
    /// when nothing was translated, deeper the more was. Hovering a day names it in the figures above.
    private func calendar(_ counts: [Int]) -> some View {
        let peak = Double(max(1, counts.max() ?? 0)), columns = counts.count / 2
        return GeometryReader { geometry in
            let slot = geometry.size.width / CGFloat(columns)
            VStack(spacing: 0) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<columns, id: \.self) { column in
                            square(row * columns + column, counts, peak: peak).frame(width: slot - 3, height: slot - 3)
                                .frame(width: slot, height: slot)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard case .active(let point) = phase else { hovered = nil; return }
                let column = min(columns - 1, max(0, Int(point.x / slot))), row = point.y < slot ? 0 : 1
                hovered = row * columns + column
            }
        }
        .frame(height: 2 * (260 - 36) / CGFloat(counts.count / 2))
        .animation(.easeOut(duration: 0.12), value: hovered)
        .accessibilityHidden(true)
    }

    private func square(_ index: Int, _ counts: [Int], peak: Double) -> some View {
        let count = counts[index], today = index == counts.count - 1
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        return shape
            .fill(count == 0 ? Color.primary.opacity(0.1) : Color.accentColor.opacity(0.35 + 0.65 * (Double(count) / peak).squareRoot()))
            .overlay {
                if hovered == index { shape.strokeBorder(Color.primary.opacity(0.7), lineWidth: 1.5) }
                else if today && count == 0 { shape.strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 1) }
            }
    }
}

