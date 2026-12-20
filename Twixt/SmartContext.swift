import SwiftUI

struct ContextSettings: View {
    @State private var allowed = SmartContext.allowed
    @State private var apps = NSWorkspace.shared.runningApplications

    private var identifiers: [String] {
        let running = apps.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier)
        return allowed.union(running).union([SmartContext.slack])
            .filter { $0 != Bundle.main.bundleIdentifier }
            .sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
    }

    private func name(_ id: String) -> String {
        if id == SmartContext.slack { return "Slack" }
        return apps.first { $0.bundleIdentifier == id }?.localizedName
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose which apps can share context with OpenCodex. When you translate or proofread a selection, Twixt can include nearby text from the same field.")
            Text("Slack drafts can also include up to three visible messages from the current conversation. Your provider receives this context. Twixt excludes it from History.")
                .foregroundStyle(.secondary)
            List(identifiers, id: \.self) { id in
                Toggle(name(id), isOn: Binding(get: { allowed.contains(id) }, set: { enabled in
                    if enabled { allowed.insert(id) } else { allowed.remove(id) }
                    UserDefaults.standard.set(allowed.sorted(), forKey: SmartContext.key)
                })).toggleStyle(.switch).help(id)
            }
            .frame(height: 275)
            Text("Open an app to add it to this list. Browser settings apply to all sites.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .onAppear { apps = NSWorkspace.shared.runningApplications }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            apps = NSWorkspace.shared.runningApplications
        }
    }
}

struct SmartContext: Encodable {
    static let key = "SmartContextApps"
    static let slack = "com.tinyspeck.slackmacgap"
    static var allowed: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }

    var before = ""
    var after = ""
    var messages = [String]()

    mutating func includeNearby(_ value: String, selection: CFRange, text: String) {
        guard selection.location >= 0, selection.length == text.utf16.count,
              selection.location <= value.utf16.count - selection.length,
              let range = Range(NSRange(location: selection.location, length: selection.length), in: value),
              value[range] == text else { return }
        before = String(value[..<range.lowerBound].suffix(500))
        after = String(value[range.upperBound...].prefix(500))
    }

    @MainActor static func read(_ text: String, pid: pid_t?, editor: AXUIElement? = nil) -> SmartContext? {
        guard let pid, let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == pid,
              let id = app.bundleIdentifier, allowed.contains(id),
              let window = WindowContext.current(), window.pid == pid,
              let field = editor ?? Field.focused(), AX.pid(field) == pid, !Field.protected(field),
              Field.same(AX.element(field, kAXWindowAttribute), window.window) else { return nil }
        var context = SmartContext()
        let selection = Field.selection(field)
        if let range = selection.range, range.length > 0, selection.text == nil || selection.text == text,
           let value = AX.string(field, kAXValueAttribute) {
            context.includeNearby(value, selection: range, text: text)
        }
        if id == slack, editor != nil, Field.editable(field) {
            context.messages = recentMessages(field, window: window.frame)
        }
        guard !context.before.isEmpty || !context.after.isEmpty || !context.messages.isEmpty,
              window.same(as: WindowContext.current()), Field.same(field, Field.focused()),
              !Field.protected(field) else { return nil }
        return context
    }

    private static func classes(_ element: AXUIElement) -> [String] {
        AX.value(element, "AXDOMClassList") as? [String] ?? []
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        AX.value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    // Slack's thread composer is inside its list. A channel composer sits beside the message pane.
    private static func messageList(_ field: AXUIElement) -> AXUIElement? {
        var node = field
        var thread = false, channel = false
        for _ in 0..<16 {
            guard let parent = AX.element(node, kAXParentAttribute) else { break }
            let names = classes(parent)
            if names.contains("p-threads_footer__input") { thread = true }
            if names.contains("p-workspace__input") { channel = true }
            if thread, AX.string(parent, kAXRoleAttribute) == "AXList" { return parent }
            if names.contains("p-file_drag_drop__container") {
                guard channel, !thread else { return nil }
                let bodies = children(parent).filter { classes($0).contains("p-workspace__primary_view_body") }
                guard bodies.count == 1, let body = bodies.first,
                      let pane = children(body).first(where: { classes($0).contains("p-message_pane") }) else { return nil }
                let containers = [pane] + children(pane).filter { classes($0).contains("c-scrollbar__hider") }
                let lists = containers.flatMap(children).filter { AX.string($0, kAXRoleAttribute) == "AXList" }
                return lists.count == 1 ? lists.first : nil
            }
            node = parent
        }
        return nil
    }

    private static func recentMessages(_ field: AXUIElement, window: CGRect) -> [String] {
        guard let list = messageList(field), let frame = AX.frame(list), let box = AX.frame(field) else { return [] }
        // Slack can expose the channel list as a 1-point anchor inside its scroll viewport.
        var visible = frame.intersection(window)
        if let parent = AX.element(list, kAXParentAttribute), classes(parent).contains("c-scrollbar__hider"),
           let viewport = AX.frame(parent) {
            visible = viewport.intersection(window)
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.30
        var messages = [String]()
        for row in children(list).suffix(45).reversed() {
            if messages.count == 3 || ProcessInfo.processInfo.systemUptime > deadline { break }
            guard let rect = AX.frame(row), visible.intersects(rect), rect.minY < box.minY,
                  classes(row).contains("c-virtual_list__item") else { continue }
            var parts = [String]()
            var remaining = 80
            func collect(_ node: AXUIElement, inBody: Bool) {
                guard remaining > 0, ProcessInfo.processInfo.systemUptime < deadline else { return }
                remaining -= 1
                let role = AX.string(node, kAXRoleAttribute)
                guard role != "AXTextArea", role != "AXTextField", role != "AXButton", !AX.secure(node) else { return }
                if role == "AXStaticText" {
                    if inBody, let bounds = AX.frame(node), visible.intersects(bounds), bounds.minY < box.minY,
                       let text = AX.string(node, kAXValueAttribute) { parts.append(text) }
                    return
                }
                let body = inBody || classes(node).contains("p-rich_text_section")
                for child in children(node).prefix(80) { collect(child, inBody: body) }
            }
            collect(row, inBody: false)
            let message = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !message.isEmpty { messages.append(String(message.prefix(500))) }
        }
        return messages.reversed()
    }
}
