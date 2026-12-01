import AppKit
import SwiftUI

struct HistoryEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable { case screenshot, selection, writing }
    let id: UUID
    let kind: Kind
    let date: Date
    var source: String
    var translation: String
    var app: String
}

/// Screenshots, selection translations and writing translations, newest first.
/// Images live beside the index.
@MainActor final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    static let folder = supportFolder.appendingPathComponent("History")
    static let keepDaysKey = "HistoryDays"
    @Published private(set) var entries = [HistoryEntry]()
    /// A record to select when the window shows, set by the screenshot preview.
    @Published var focus: UUID?
    private var index: URL { Self.folder.appendingPathComponent("entries.json") }

    private init() {
        UserDefaults.standard.register(defaults: [Self.keepDaysKey: 30])
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? Data(contentsOf: index),
           let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) { entries = saved }
        reload()
    }

    func image(_ entry: HistoryEntry) -> URL { Self.folder.appendingPathComponent(entry.id.uuidString + ".png") }
    func thumbnail(_ entry: HistoryEntry) -> URL { Self.folder.appendingPathComponent(entry.id.uuidString + "-thumb.jpg") }

    /// Drops entries past the retention period.
    func reload() {
        let days = UserDefaults.standard.integer(forKey: Self.keepDaysKey)
        if days > 0 {
            let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
            removeFiles(entries.filter { $0.date < cutoff })
            entries.removeAll { $0.date < cutoff }
        }
        entries.sort { $0.date > $1.date }
        save()
    }

    /// Stores the finished image (with any annotations) and returns its entry.
    @discardableResult func recordScreenshot(_ image: CGImage, app: String) -> UUID {
        let entry = HistoryEntry(id: UUID(), kind: .screenshot, date: Date(), source: "", translation: "", app: app)
        let full = self.image(entry), small = thumbnail(entry)
        Task.detached(priority: .utility) {
            let rep = NSBitmapImageRep(cgImage: image)
            try? rep.representation(using: .png, properties: [:])?.write(to: full)
            let width = min(320, image.width), height = max(1, image.height * width / max(1, image.width))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            if let scaled = context.makeImage() {
                try? NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: small)
            }
            await MainActor.run { HistoryStore.shared.objectWillChange.send() }
        }
        entries.insert(entry, at: 0)
        save()
        return entry.id
    }

    func recordText(_ kind: HistoryEntry.Kind, source: String, translation: String, app: String) {
        entries.insert(HistoryEntry(id: UUID(), kind: kind, date: Date(), source: source, translation: translation, app: app), at: 0)
        save()
    }

    func update(_ id: UUID?, source: String? = nil, translation: String? = nil) {
        guard let id, let at = entries.firstIndex(where: { $0.id == id }) else { return }
        if let source { entries[at].source = source }
        if let translation { entries[at].translation = translation }
        save()
    }

    func delete(_ ids: Set<UUID>) {
        removeFiles(entries.filter { ids.contains($0.id) })
        entries.removeAll { ids.contains($0.id) }
        save()
    }

    func clear() { delete(Set(entries.map(\.id))) }

    private func removeFiles(_ gone: [HistoryEntry]) {
        for entry in gone where entry.kind == .screenshot {
            try? FileManager.default.removeItem(at: image(entry))
            try? FileManager.default.removeItem(at: thumbnail(entry))
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: index, options: .atomic)
    }
}

extension HistoryEntry.Kind {
    var label: String {
        switch self {
        case .screenshot: return L("Screenshot")
        case .selection: return L("Selection")
        case .writing: return L("Typing")
        }
    }
    var symbol: String { ["screenshot": "camera.viewfinder", "selection": "character.cursor.ibeam", "writing": "keyboard"][rawValue]! }
}

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @State private var kind: HistoryEntry.Kind?
    @State private var query = ""
    @State private var selection: UUID?
    @State private var confirmClear = false

    private var visible: [HistoryEntry] {
        store.entries.filter { entry in
            (kind == nil || entry.kind == kind)
                && (query.isEmpty || entry.source.localizedCaseInsensitiveContains(query)
                    || entry.translation.localizedCaseInsensitiveContains(query) || entry.app.localizedCaseInsensitiveContains(query))
        }
    }
    private var days: [(Date, [HistoryEntry])] {
        Dictionary(grouping: visible) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(days, id: \.0) { day, items in
                    Section(Self.dayTitle(day)) {
                        ForEach(items) { entry in
                            HistoryRow(entry: entry, store: store)
                                .tag(entry.id)
                                .contextMenu { Button("Delete", role: .destructive) { store.delete([entry.id]) } }
                        }
                    }
                }
            }
            .overlay { if visible.isEmpty { ContentUnavailableView(query.isEmpty ? "No History" : "No Results", systemImage: "clock") } }
            .searchable(text: $query, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 280, ideal: 320)
            .onDeleteCommand { if let selection { store.delete([selection]) } }
        } detail: {
            if let entry = store.entries.first(where: { $0.id == selection }) {
                HistoryDetail(entry: entry, store: store)
            } else {
                ContentUnavailableView("Select an Item", systemImage: "rectangle.on.rectangle")
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Type", selection: $kind) {
                    Text("All").tag(HistoryEntry.Kind?.none)
                    ForEach(HistoryEntry.Kind.allCases, id: \.self) { Text($0.label).tag(HistoryEntry.Kind?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItem(placement: .primaryAction) {
                Button { confirmClear = true } label: { Label("Clear History", systemImage: "trash") }
                    .help("Clear History")
                    .disabled(store.entries.isEmpty)
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { store.clear(); selection = nil }
            Button("Cancel", role: .cancel) {}
        }
        .frame(minWidth: 760, minHeight: 480)
        .onAppear(perform: applyFocus)
        .onChange(of: store.focus) { applyFocus() }
    }

    private func applyFocus() {
        guard let id = store.focus else { return }
        store.focus = nil
        kind = nil
        query = ""
        selection = id
    }

    private static func dayTitle(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return L("Today") }
        if Calendar.current.isDateInYesterday(day) { return L("Yesterday") }
        return day.formatted(.dateTime.month().day().weekday())
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    @ObservedObject var store: HistoryStore

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if entry.kind == .screenshot, let image = NSImage(contentsOf: store.thumbnail(entry)) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: entry.kind.symbol).font(.system(size: 15)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 52, height: 36)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(firstLine(entry.source).isEmpty ? entry.kind.label : firstLine(entry.source)).lineLimit(1)
                Text(firstLine(entry.translation).isEmpty ? entry.app : firstLine(entry.translation))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(entry.date, format: .dateTime.hour().minute()).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }
}

private struct HistoryDetail: View {
    let entry: HistoryEntry
    @ObservedObject var store: HistoryStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if entry.kind == .screenshot, let image = NSImage(contentsOf: store.image(entry)) {
                    Image(nsImage: image)
                        .resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                }
                if !entry.source.isEmpty { block("Original", copyLabel: "Copy Original", entry.source) }
                if !entry.translation.isEmpty { block("Translation", copyLabel: "Copy Translation", entry.translation) }
                Text([entry.kind.label, entry.app, entry.date.formatted(date: .abbreviated, time: .shortened)]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if entry.kind == .screenshot {
                    Button { copyImage() } label: { Label("Copy Image", systemImage: "photo.on.rectangle") }.help("Copy Image")
                    Button { NSWorkspace.shared.activateFileViewerSelecting([store.image(entry)]) } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }.help("Show in Finder")
                }
                Button(role: .destructive) { store.delete([entry.id]) } label: { Label("Delete", systemImage: "minus.circle") }.help("Delete")
            }
        }
    }

    private func block(_ title: LocalizedStringKey, copyLabel: LocalizedStringKey, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { copy(text) } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless).help(copyLabel)
            }
            Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func copyImage() {
        guard let image = NSImage(contentsOf: store.image(entry)) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}
