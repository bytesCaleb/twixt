import AppKit
import AVFoundation
import Charts
import SwiftUI
import Translation

/// Click to record, press a combination with Control, Option or Command to save it, Esc or leaving the window to
/// cancel. Given tap, a double tap of one modifier key is a shortcut too: the draft translation's.
struct ShortcutField: View {
    @ObservedObject var settings: GlobalShortcut
    /// What accessibility calls the field: "Screenshot Shortcut".
    let name: String
    var tap: Binding<DraftTrigger>? = nil
    @State private var recording = false
    @State private var held = ""
    @State private var hint = ""
    @State private var monitor: Any?
    @State private var taps = DoubleTap()

    private static let recordingStarted = Notification.Name("TwixtShortcutRecording")
    private var shown: String { tap?.wrappedValue.label ?? settings.combo.label }

    private static func symbols(_ flags: NSEvent.ModifierFlags) -> String {
        [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { flags.contains($0.0) }.map(\.1).joined()
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button(action: { recording ? stop(cancelled: true) : start() }) {
                Text(recording ? (held.isEmpty ? L("Type Shortcut") : held) : shown)
                    .font(.system(size: 13, weight: recording ? .regular : .medium))
                    .foregroundStyle(recording && held.isEmpty ? Color.secondary : Color.primary)
                    .frame(minWidth: 92, minHeight: 22)
                    .padding(.horizontal, 8)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(recording ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: recording ? 2 : 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(name))
            .accessibilityValue(recording ? L("Recording") : shown)
            let message = recording ? hint : settings.problem
            if !message.isEmpty {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.recordingStarted)) { event in
            if recording, event.object as? GlobalShortcut !== settings { stop(cancelled: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if recording { stop(cancelled: true) }
        }
        .onDisappear { if recording { stop(cancelled: true) } }
    }

    private func start() {
        settings.problem = ""
        hint = ""
        held = ""
        taps.reset()
        recording = true
        NotificationCenter.default.post(name: Self.recordingStarted, object: settings)
        settings.recording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            MainActor.assumeIsolated { handle(event) }
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if event.type == .flagsChanged {
            held = Self.symbols(mods)
            if let tap, let key = taps.take(event), let picked = DraftTrigger(tapping: Int(key)) {
                if DraftTranslator.Action.allCases.contains(where: { $0.shortcut !== settings && $0.trigger == picked }) {
                    hint = L("Another draft action uses this shortcut")
                    return event
                }
                tap.wrappedValue = picked
                stop(cancelled: true)
            }
            return event
        }
        taps.reset()
        if event.keyCode == 53 && mods.isEmpty {
            stop(cancelled: true)
            return nil
        }
        if mods.intersection([.control, .option, .command]).isEmpty {
            hint = tap == nil ? L("Include ⌃, ⌥ or ⌘") : L("Include ⌃, ⌥ or ⌘, or double-tap a modifier key")
            return nil
        }
        settings.choose(keyCode: event.keyCode, modifiers: mods,
                        key: GlobalShortcut.keyName(event.keyCode, characters: event.charactersIgnoringModifiers))
        if let tap, settings.problem.isEmpty { tap.wrappedValue = .custom }
        stop(cancelled: false)
        return nil
    }

    /// A chosen shortcut is registered by choose itself.
    private func stop(cancelled: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        held = ""
        hint = ""
        if cancelled { settings.recording(false) }
    }
}

/// Notices a double tap of one modifier key while a shortcut is recorded: pressed and let go twice, quickly,
/// with nothing else pressed.
private struct DoubleTap {
    private var key: UInt16?
    private var pressedAt: TimeInterval?
    private var releasedAt: TimeInterval?

    mutating func reset() { key = nil; pressedAt = nil; releasedAt = nil }

    /// The key, on its second tap.
    mutating func take(_ event: NSEvent) -> UInt16? {
        guard let modifier = DraftTrigger(tapping: Int(event.keyCode))?.tap?.modifier else { reset(); return nil }
        let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if mods == modifier {
            if key != event.keyCode { key = event.keyCode; releasedAt = nil }
            pressedAt = event.timestamp
        } else if mods.isEmpty, key == event.keyCode, let pressedAt, event.timestamp - pressedAt <= 0.30 {
            self.pressedAt = nil
            if let releasedAt, event.timestamp - releasedAt <= 0.45 { reset(); return event.keyCode }
            releasedAt = event.timestamp
        } else {
            reset()
        }
        return nil
    }
}

/// What is left of all keys together: one accent-coloured arc over a grey track, from twelve o'clock clockwise.
struct QuotaRing: View {
    let fraction: Double?
    let lineWidth: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: lineWidth)
            if let fraction, fraction > 0 {
                Circle().trim(from: 0, to: min(1, max(0.01, fraction)))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(lineWidth / 2)
        .animation(.easeOut(duration: 0.3), value: fraction)
        .accessibilityHidden(true)
    }
}

/// Characters of one kind sent to DeepL on one day.
struct UsageDay: Identifiable {
    let date: Date
    let kind: HistoryEntry.Kind
    let count: Int
    var id: String { "\(date.timeIntervalSinceReferenceDate)-\(kind.rawValue)" }
}

/// Daily and monthly totals from the translations kept in the history.
enum UsageDays {
    static func color(_ kind: HistoryEntry.Kind) -> Color {
        switch kind {
        case .screenshot: return .teal
        case .selection: return .indigo
        case .writing: return .pink
        }
    }
    static var today: Date { Calendar.current.startOfDay(for: Date()) }
    /// The last 30 days, today included.
    static var start: Date { Calendar.current.date(byAdding: .day, value: -29, to: today)! }
    static var end: Date { Calendar.current.date(byAdding: .day, value: 1, to: today)! }

    static func days(_ entries: [HistoryEntry]) -> [UsageDay] {
        let start = start
        var counts = [Date: [HistoryEntry.Kind: Int]]()
        for entry in entries where entry.date >= start && !entry.translation.isEmpty {
            counts[Calendar.current.startOfDay(for: entry.date), default: [:]][entry.kind, default: 0] += entry.source.count
        }
        let order = HistoryEntry.Kind.allCases
        return counts.flatMap { date, kinds in kinds.map { UsageDay(date: date, kind: $0.key, count: $0.value) } }
            .sorted { ($0.date, order.firstIndex(of: $0.kind)!) < ($1.date, order.firstIndex(of: $1.kind)!) }
    }

    static func month(_ entries: [HistoryEntry]) -> Int {
        let first = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? today
        return entries.reduce(0) { $1.date >= first && !$1.translation.isEmpty ? $0 + $1.source.count : $0 }
    }
}

/// The DeepL keys, in the order they are used, with each key's usage this period.
@MainActor final class KeyRing: ObservableObject {
    struct Row: Identifiable {
        let id: String
        let key: String
        var usage: KeyPool.Usage?
        let restingUntil: Date?
        var free: Bool { KeyPool.isFree(key) }
        var remaining: Int? {
            if case .counted(let used, let limit) = usage { return max(0, limit - used) }
            return nil
        }
        var spent: Bool {
            if case .counted(let used, let limit) = usage { return used >= limit }
            return restingUntil != nil || usage == .rejected
        }
    }
    @Published private(set) var rows = [Row]()
    @Published var problem = ""
    private(set) var loadedAt: Date?

    var activeID: String? { rows.first { !$0.spent && $0.restingUntil == nil }?.id }
    var loading: Bool { rows.contains { $0.usage == nil } }
    private var counts: [(used: Int, limit: Int)] {
        rows.compactMap { row in
            if case .counted(let used, let limit) = row.usage { return (min(used, limit), limit) }
            return nil
        }
    }
    var remaining: Int? { counts.isEmpty ? nil : counts.reduce(0) { $0 + $1.limit - $1.used } }
    var used: Int { counts.reduce(0) { $0 + $1.used } }
    var limit: Int { counts.reduce(0) { $0 + $1.limit } }
    /// The share of all keys' quota still left, once DeepL has answered for at least one key.
    var fraction: Double? { limit > 0 ? Double(remaining ?? 0) / Double(limit) : nil }

    func reload() {
        let since = KeyPool.restingSince()
        // Figures already shown stay until the new ones arrive.
        let previous = Dictionary(rows.map { ($0.id, $0.usage) }, uniquingKeysWith: { first, _ in first })
        rows = KeyPool.keys().map { key in
            let until = KeyPool.isResting(key, since: since) ? since[KeyPool.id(key)].map { $0.addingTimeInterval(KeyPool.rest) } : nil
            return Row(id: KeyPool.id(key), key: key, usage: previous[KeyPool.id(key)] ?? nil, restingUntil: until)
        }
        loadedAt = Date()
        for row in rows {
            Task {
                let usage = await KeyPool.usage(of: row.key)
                if let at = rows.firstIndex(where: { $0.id == row.id }) { rows[at].usage = usage }
            }
        }
    }

    /// Asks DeepL again only when the figures are older than the given age or could not be read.
    func refresh(olderThan age: TimeInterval) {
        if let loadedAt, Date().timeIntervalSince(loadedAt) < age, !rows.contains(where: { $0.usage == .unreachable }) { return }
        reload()
    }

    private func store(_ keys: [String]) {
        problem = ""
        do { try KeyPool.save(keys) } catch { problem = L("Couldn't save the keys") }
        reload()
    }

    func remove(_ row: Row) { store(KeyPool.keys().filter { KeyPool.id($0) != row.id }) }

    func moveToFront(_ row: Row) {
        let keys = KeyPool.keys()
        store(keys.filter { KeyPool.id($0) == row.id } + keys.filter { KeyPool.id($0) != row.id })
    }

    /// Checked keys join the end of the list, so the current one stays in use.
    func add(_ keys: [String]) {
        var seen = Set(KeyPool.keys().map(KeyPool.id))
        store(KeyPool.keys() + keys.filter { seen.insert(KeyPool.id($0)).inserted })
    }

    /// Keys may be pasted one per line or separated by spaces, commas or semicolons.
    static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split { $0.isWhitespace || $0 == "," || $0 == "，" || $0 == ";" || $0 == "；" }
            .map(String.init).filter { seen.insert($0).inserted }
    }
}

/// The usual Mac settings window: a toolbar button per pane, the window titled
/// after the pane and sized to fit it.
@MainActor func makeSettingsWindow(languages: Languages, keys: KeyRing, shortcut: GlobalShortcut) -> NSWindow {
    let tabs = SettingsTabs()
    tabs.tabStyle = .toolbar
    // No crossfade: on macOS 26 a pane faded in the first time is laid out under the toolbar, and its scroll
    // view keeps an 88 pt frosted band from that, covering the top of the pane.
    tabs.transitionOptions = [.allowUserInteraction]
    func pane(_ title: String, _ symbol: String, _ content: some View) -> NSTabViewItem {
        let controller = NSHostingController(rootView: content.frame(width: 480).fixedSize(horizontal: false, vertical: true))
        controller.sizingOptions = .preferredContentSize
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }
    tabs.addTabViewItem(pane(L("General"), "gearshape", GeneralSettings(languages: languages, shortcut: shortcut)))
    tabs.addTabViewItem(pane("Smart Context", "text.bubble", ContextSettings()))
    tabs.addTabViewItem(pane("ChatGPT", "sparkles", ChatGPTSettings(link: .shared)))
    tabs.addTabViewItem(pane("DeepL", "key", KeySettings(ring: keys)))
    let window = NSWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable]
    window.toolbarStyle = .preference
    window.setAccessibilityIdentifier("settings")
    window.isReleasedWhenClosed = false
    return window
}

/// Keeps the window's top edge in place while it grows or shrinks to the selected pane.
private final class SettingsTabs: NSTabViewController {
    override func viewDidAppear() {
        super.viewDidAppear()
        fit(animate: false)
    }

    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        fit(animate: true)
    }

    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        super.preferredContentSizeDidChange(for: viewController)
        fit(animate: true)
    }

    private func fit(animate: Bool) {
        guard selectedTabViewItemIndex >= 0, let window = view.window,
              let size = tabViewItems[selectedTabViewItemIndex].viewController?.preferredContentSize,
              size.width > 0, size.height > 0 else { return }
        let wanted = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
        guard abs(wanted.height - window.frame.height) > 0.5 || abs(wanted.width - window.frame.width) > 0.5 else { return }
        let frame = NSRect(x: window.frame.minX, y: window.frame.maxY - wanted.height, width: wanted.width, height: wanted.height)
        window.setFrame(frame, display: true, animate: animate && window.isVisible)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var languages: Languages
    @ObservedObject var shortcut: GlobalShortcut
    @AppStorage(OpenCodex.preference) private var useOpenCodex = false
    @AppStorage(HistoryStore.keepDaysKey) private var keepDays = 30
    @AppStorage("TranslateOnRelease") private var translateOnRelease = false
    @AppStorage(ShotPreview.enabledKey) private var showPreview = true
    @AppStorage(SelectionWatcher.enabledKey) private var selectionButton = true
    @AppStorage("ProofreadTrigger") private var proofreadTrigger = DraftTrigger.leftCommand
    @AppStorage("BilingualTrigger") private var bilingualTrigger = DraftTrigger.leftOption
    @AppStorage(DraftTrigger.saved) private var draftTrigger = DraftTrigger.leftControl
    @State private var interface = InterfaceLanguage.chosen
    @State private var openAtLogin = LoginItem.on
    @State private var languageList = Language.sorted(Language.all)

    var body: some View {
        Form {
            Section("Screenshot") {
                LabeledContent("Shortcut") { ShortcutField(settings: shortcut, name: L("Screenshot Shortcut")) }
                Toggle("Translate on release", isOn: $translateOnRelease)
                    .accessibilityLabel("Translate on release")
                Toggle("Show preview after capture", isOn: $showPreview)
                    .accessibilityLabel("Show preview after capture")
            }
            Section("Selection") {
                Toggle("Show translate button on selected text", isOn: $selectionButton)
                    .accessibilityLabel("Show translate button on selected text")
            }
            Section("Drafts") {
                LabeledContent("Proofread") {
                    ShortcutField(settings: .proofread, name: "Proofreading Shortcut", tap: $proofreadTrigger)
                }
                .onChange(of: proofreadTrigger) { GlobalShortcut.proofread.enable(proofreadTrigger == .custom) }
                LabeledContent("Mandarin and English") {
                    ShortcutField(settings: .bilingual, name: "Bilingual Shortcut", tap: $bilingualTrigger)
                }
                .onChange(of: bilingualTrigger) { GlobalShortcut.bilingual.enable(bilingualTrigger == .custom) }
                LabeledContent("Translate") {
                    ShortcutField(settings: GlobalShortcut.draft, name: L("Draft Translation Shortcut"), tap: $draftTrigger)
                }
                .onChange(of: draftTrigger) { GlobalShortcut.draft.enable(draftTrigger == .custom) }
            }
            Section("Languages") {
                LanguagePicker(title: L("My language"), selection: languages.preferred, codes: languageList,
                               choose: languages.setPreferred)
                LanguagePicker(title: L("Their language"), selection: languages.alternate,
                               codes: languageList.filter { Language.family($0) != Language.family(languages.preferred) },
                               choose: languages.setAlternate)
                Toggle("Use OpenCodex (GPT-6.2 Sol · Medium)", isOn: $useOpenCodex)
                if !useOpenCodex {
                    BackupTranslationRow(mine: languages.preferred, other: languages.alternate)
                }
                ReadingVoiceRow(language: languages.alternate)
            }
            Section("History") {
                Picker("Keep", selection: $keepDays) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("Forever").tag(0)
                }
                .onChange(of: keepDays) { HistoryStore.shared.reload() }
            }
            Section {
                Toggle("Open at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { LoginItem.set(openAtLogin) }
                Picker("Interface language", selection: $interface) {
                    ForEach(InterfaceLanguage.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: interface) { interface.apply() }
            }
        }
        .formStyle(.grouped)
        .task { if await Language.refresh() { languageList = Language.sorted(Language.all) } }
    }
}

private struct KeySettings: View {
    @ObservedObject var ring: KeyRing
    @ObservedObject private var history = HistoryStore.shared
    @State private var adding = false
    @State private var removing: KeyRing.Row?

    var body: some View {
        Form {
            if !ring.rows.isEmpty {
                Section { QuotaOverview(ring: ring) }
            }
            Section {
                if ring.rows.isEmpty {
                    Text("No keys yet").foregroundStyle(.secondary)
                }
                ForEach(Array(ring.rows.enumerated()), id: \.element.id) { index, row in
                    KeyRow(row: row, active: row.id == ring.activeID, first: index == 0,
                           ring: ring, removing: $removing)
                }
            } header: {
                HStack {
                    Text("Keys")
                    Spacer()
                    Button { ring.problem = ""; adding = true } label: { Label("Add Key", systemImage: "plus") }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Add Key")
                }
            } footer: {
                if !ring.problem.isEmpty && !adding {
                    Text(ring.problem).font(.caption).foregroundStyle(.red)
                }
            }
            UsageHistory(entries: history.entries)
        }
        .formStyle(.grouped)
        .sheet(isPresented: $adding) { AddKeys(ring: ring, shown: $adding) }
        .confirmationDialog(Text(removing.map { L("Delete key \(KeyPool.masked($0.key))?") } ?? ""),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { row in
            Button("Delete", role: .destructive) { ring.remove(row) }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { ring.reload(); history.reload() }
    }
}

/// All keys' remaining quota as one ring, with the total and how much has been used beside it.
private struct QuotaOverview: View {
    /// The ring's outer diameter; its band is 15% of it.
    private static let size: CGFloat = 104
    @ObservedObject var ring: KeyRing

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                QuotaRing(fraction: ring.fraction, lineWidth: Self.size * 0.15)
                center
            }
            .frame(width: Self.size, height: Self.size)
            VStack(alignment: .leading, spacing: 3) {
                Text("Characters left").font(.subheadline).foregroundStyle(.secondary)
                Text(ring.remaining.map { $0.formatted() } ?? "—")
                    .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(summary).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ring.remaining.map { L("\($0.formatted()) characters left in total") } ?? L("Reading quota"))
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .topTrailing) {
            Button { ring.reload() } label: { Label("Refresh Quota", systemImage: "arrow.clockwise") }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Refresh Quota")
                .disabled(ring.loading)
        }
    }

    private var summary: String {
        var parts = [L("\(ring.rows.count) keys")]
        if ring.limit > 0 { parts.append(L("\(ring.used.formatted()) used")) }
        return parts.joined(separator: " · ")
    }

    /// Rounded down, so a key with anything used never reads 100%.
    @ViewBuilder private var center: some View {
        if let fraction = ring.fraction {
            VStack(spacing: 0) {
                Text((floor(fraction * 100) / 100).formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("left").font(.caption2).foregroundStyle(.secondary)
            }
        } else if ring.loading {
            ProgressView().controlSize(.small)
        }
    }
}

private struct KeyRow: View {
    let row: KeyRing.Row
    let active: Bool
    let first: Bool
    @ObservedObject var ring: KeyRing
    @Binding var removing: KeyRing.Row?

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(KeyPool.masked(row.key)).font(.system(.body, design: .monospaced))
                    Text(row.free ? "Free" : "Pro")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                    status
                    Spacer(minLength: 8)
                    figure
                }
                if case .counted(let used, let limit) = row.usage {
                    RemainingBar(remaining: max(0, limit - used), limit: limit)
                        .help("\(used.formatted()) of \(limit.formatted()) used")
                }
            }
            Menu { actions } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("More")
                .accessibilityLabel("Manage \(KeyPool.masked(row.key))")
        }
        .padding(.vertical, 2)
        .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        Button("Move to Top") { ring.moveToFront(row) }.disabled(first)
        Divider()
        Button("Delete…", role: .destructive) { removing = row }
    }

    @ViewBuilder private var status: some View {
        if active {
            tag("In use", Color.accentColor)
        } else if row.usage == .rejected {
            tag("Invalid", .red)
        } else if case .counted(let used, let limit) = row.usage, used >= limit {
            tag("Used up", .orange)
        } else if let until = row.restingUntil {
            tag("Paused", .orange).help("Back at \(until.formatted(date: .omitted, time: .shortened))")
        } else if row.usage != nil {
            tag("Standby", .secondary)
        }
    }

    private func tag(_ title: LocalizedStringKey, _ color: Color) -> some View {
        Text(title).font(.caption.weight(.medium)).foregroundStyle(color)
    }

    @ViewBuilder private var figure: some View {
        switch row.usage {
        case .counted(let used, let limit):
            Text("\(max(0, limit - used).formatted()) left").font(.callout).monospacedDigit().foregroundStyle(.secondary)
        case .unreachable:
            Text("Unavailable").font(.callout).foregroundStyle(.secondary)
        case .rejected:
            EmptyView()
        case nil:
            ProgressView().controlSize(.small)
        }
    }
}

/// Like a battery: the coloured part is what is left this period.
private struct RemainingBar: View {
    let remaining: Int
    let limit: Int

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                if remaining > 0 && limit > 0 {
                    Capsule().fill(Color.accentColor).frame(width: max(4, geometry.size.width * Double(remaining) / Double(limit)))
                }
            }
        }
        .frame(height: 4)
    }
}

/// Characters sent to DeepL per day, from the translations kept in the history.
private struct UsageHistory: View {
    let entries: [HistoryEntry]
    @State private var hovered: Date?

    private typealias Day = UsageDay
    private static func color(_ kind: HistoryEntry.Kind) -> Color { UsageDays.color(kind) }
    private static var start: Date { UsageDays.start }
    private static var end: Date { UsageDays.end }
    private var days: [Day] { UsageDays.days(entries) }

    var body: some View {
        let days = days
        let total = days.reduce(0) { $0 + $1.count }
        let picked = hovered.map { Calendar.current.startOfDay(for: $0) }.flatMap { day in days.contains { $0.date == day } ? day : nil }
        Section {
            Chart {
                ForEach(days) { day in
                    BarMark(x: .value("Date", day.date, unit: .day), y: .value("Characters", day.count), width: .ratio(0.7))
                        .foregroundStyle(by: .value("Type", day.kind.label))
                }
                if let picked {
                    RuleMark(x: .value("Date", picked, unit: .day))
                        .foregroundStyle(Color.primary.opacity(0.12))
                        .zIndex(-1)
                        .annotation(position: .top, spacing: 0,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            tip(picked, days.filter { $0.date == picked })
                        }
                }
            }
            .chartForegroundStyleScale(domain: HistoryEntry.Kind.allCases.map(\.label),
                                       range: HistoryEntry.Kind.allCases.map(Self.color))
            .chartXScale(domain: Self.start ... Self.end)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                }
            }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
            .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        guard case .active(let point) = phase, let frame = proxy.plotFrame else { hovered = nil; return }
                        hovered = proxy.value(atX: point.x - geometry[frame].minX, as: Date.self)
                    }
                }
            }
            .overlay {
                if days.isEmpty { Text("Nothing translated in the last 30 days").font(.callout).foregroundStyle(.secondary) }
            }
            .frame(height: 150)
            .padding(.vertical, 4)
        } header: {
            HStack {
                Text("Last 30 days")
                Spacer()
                if total > 0 { Text("\(total.formatted()) characters").monospacedDigit() }
            }
        }
    }

    private func tip(_ date: Date, _ items: [Day]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(date.formatted(.dateTime.month().day().weekday())).font(.caption.weight(.semibold))
            ForEach(items) { item in
                HStack(spacing: 6) {
                    Circle().fill(Self.color(item.kind)).frame(width: 6, height: 6)
                    Text(item.kind.label).foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(item.count.formatted()).monospacedDigit()
                }
                .font(.caption)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(minWidth: 112)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor))
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1))
    }
}

/// Pasted keys are checked with DeepL as they arrive; only working ones are added.
private struct AddKeys: View {
    @ObservedObject var ring: KeyRing
    @Binding var shown: Bool
    @State private var text = ""
    @State private var results = [String: KeyPool.Usage]()
    @State private var checker: Task<Void, Never>?

    private enum Verdict { case known, checking, usable(Int), spent, rejected, unreachable }

    private var candidates: [String] { KeyRing.parse(text) }
    private func known(_ key: String) -> Bool { ring.rows.contains { $0.id == KeyPool.id(key) } }
    private var addable: [String] {
        candidates.filter { key in
            guard !known(key), case .counted = results[key] else { return false }
            return true
        }
    }
    private var waiting: Bool { candidates.contains { !known($0) && results[$0] == nil } }

    private func verdict(_ key: String) -> Verdict {
        if known(key) { return .known }
        switch results[key] {
        case .counted(let used, let limit): return used >= limit ? .spent : .usable(limit - used)
        case .rejected: return .rejected
        case .unreachable: return .unreachable
        case nil: return .checking
        }
    }

    var body: some View {
        let candidates = candidates
        VStack(alignment: .leading, spacing: 14) {
            Text("Add DeepL Keys").font(.headline)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 4).padding(.vertical, 6)
                    .accessibilityLabel("Keys")
                if text.isEmpty {
                    Text("Paste one or more keys").font(.system(size: 12)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 9).padding(.vertical, 6).allowsHitTesting(false)
                }
            }
            .frame(height: 84)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            if !candidates.isEmpty {
                Group {
                    if candidates.count > 6 {
                        ScrollView { list(candidates) }.frame(height: 6 * 31)
                    } else {
                        list(candidates)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.04)))
            }
            if !ring.problem.isEmpty {
                Text(ring.problem).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { shown = false }.keyboardShortcut(.cancelAction)
                Button(addable.isEmpty ? L("Add") : L("Add \(addable.count)")) {
                    ring.add(addable)
                    if ring.problem.isEmpty { shown = false }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(addable.isEmpty || waiting)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onChange(of: text) { verify() }
        .onDisappear { checker?.cancel() }
    }

    private func list(_ keys: [String]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(keys.enumerated()), id: \.element) { index, key in
                if index > 0 { Divider().padding(.leading, 34) }
                candidate(key)
            }
        }
    }

    private func candidate(_ key: String) -> some View {
        let verdict = verdict(key)
        let (symbol, color, label): (String, Color, String) = switch verdict {
        case .known: ("checkmark.circle", .secondary, L("Already added"))
        case .checking: ("", .secondary, L("Checking"))
        case .usable(let left): ("checkmark.circle.fill", .green, L("Works · \(left.formatted()) left"))
        case .spent: ("exclamationmark.circle.fill", .orange, L("Used up this period"))
        case .rejected: ("xmark.circle.fill", .red, L("Invalid"))
        case .unreachable: ("wifi.exclamationmark", .secondary, L("Can't reach DeepL"))
        }
        return HStack(spacing: 8) {
            Group {
                if symbol.isEmpty { ProgressView().controlSize(.mini) } else { Image(systemName: symbol).foregroundStyle(color) }
            }
            .frame(width: 16)
            Text(KeyPool.masked(key)).font(.system(size: 12, design: .monospaced))
            Spacer(minLength: 8)
            Text(label).font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(KeyPool.masked(key) + " " + label)
    }

    /// Waits for typing to pause, then checks only keys not seen before.
    private func verify() {
        checker?.cancel()
        checker = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled { return }
            let todo = candidates.filter { !known($0) && results[$0] == nil }
            await withTaskGroup(of: (String, KeyPool.Usage).self) { group in
                for key in todo { group.addTask { (key, await KeyPool.usage(of: key)) } }
                for await (key, usage) in group where !Task.isCancelled { results[key] = usage }
            }
        }
    }
}

/// Whether Apple's translation on this Mac can stand in for DeepL with the chosen pair, and a way to download
/// the languages when it can't yet.
private struct BackupTranslationRow: View {
    let mine: String
    let other: String
    var body: some View {
        if #available(macOS 26, *) {
            DownloadableBackup(mine: mine, other: other)
        } else {
            LabeledContent("Backup translation") { Text("Needs macOS 26").foregroundStyle(.secondary) }
                .help("Apple's translation on this Mac takes over when DeepL can't answer")
        }
    }
}

@available(macOS 26, *)
private struct DownloadableBackup: View {
    let mine: String
    let other: String
    @State private var ready: Bool?
    @State private var download: TranslationSession.Configuration?

    var body: some View {
        LabeledContent("Backup translation") {
            switch ready {
            case true?: Text("Ready").foregroundStyle(.secondary)
            case false?:
                Button("Download Languages") {
                    download = .init(source: SystemTranslation.language(other), target: SystemTranslation.language(mine))
                }
            case nil: ProgressView().controlSize(.small)
            }
        }
        .help("Apple's translation on this Mac takes over when DeepL can't answer")
        // macOS asks before downloading; the row is checked again however that ends.
        .translationTask(download) { session in
            try? await session.prepareTranslation()
            ready = await SystemTranslation.ready(other, mine)
        }
        .task(id: mine + other) { ready = await SystemTranslation.ready(other, mine) }
    }
}

/// The voice that reads the other language aloud, and the way to System Settings' voices while only a compact
/// one is installed.
private struct ReadingVoiceRow: View {
    let language: String
    @State private var name = ""
    @State private var compact = false

    var body: some View {
        LabeledContent("Reading voice") {
            HStack(spacing: 10) {
                Text(name).foregroundStyle(.secondary)
                if compact {
                    Button("Download Voices") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent")!)
                    }
                }
            }
        }
        .help("Premium and Enhanced voices sound natural and work offline")
        .task(id: language) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in refresh() }
    }

    private func refresh() {
        let voice = Speaker.bestVoice(for: language)
        name = voice?.name ?? ""
        compact = (voice?.quality ?? .default) == .default
    }
}
