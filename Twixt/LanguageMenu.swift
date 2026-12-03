import AppKit
import SwiftUI

/// One language of the pair, picked from every language DeepL translates into: a pop-up like the other choices in
/// Settings, opening a list with a search field instead of a menu.
struct LanguagePicker: View {
    let title: String
    let selection: String
    let codes: [String]
    let choose: (String) -> Void
    @State private var open = false

    var body: some View {
        LabeledContent {
            PopUpButton(title: Language.name(selection), label: title) { open = true }
                .fixedSize()
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    LanguageList(codes: codes.contains(selection) ? codes : [selection] + codes, selection: selection) { code in
                        open = false
                        if let code, code != selection { choose(code) }
                    }
                }
        } label: {
            Text(title)
        }
    }
}

/// The pop-up button of Settings' other choices, showing its list in a popover rather than a menu.
private struct PopUpButton: NSViewRepresentable {
    let title: String
    let label: String
    let press: () -> Void

    func makeNSView(context: Context) -> Button {
        let button = Button(frame: .zero, pullsDown: false)
        button.setAccessibilityLabel(label)
        return button
    }

    func updateNSView(_ button: Button, context: Context) {
        button.press = press
        if button.titleOfSelectedItem != title {
            button.removeAllItems()
            button.addItem(withTitle: title)
        }
    }

    final class Button: NSPopUpButton {
        var press: (() -> Void)?
        override func mouseDown(with event: NSEvent) { press?() }
        override func performClick(_ sender: Any?) { press?() }
        override func accessibilityPerformPress() -> Bool { press?(); return true }
        override func accessibilityPerformShowMenu() -> Bool { press?(); return true }
    }
}

/// The popover: a search field over every language, each with its own name beside it and a check by the one
/// chosen. Up and Down move, Return picks, Esc clears the search and then closes. The size stays put as the
/// list shrinks, so nothing under the pointer moves.
private struct LanguageList: View {
    let codes: [String]
    let selection: String
    let done: (String?) -> Void
    @State private var query = ""
    @State private var active: String?
    /// When the keys last moved the highlight: the rows that scroll under a still pointer don't take it.
    @State private var keyed = Date.distantPast

    var body: some View {
        let rows = Language.matching(query, in: codes)
        VStack(spacing: 0) {
            SearchBox(text: $query, placeholder: L("Search")) { command($0, rows) }
                .padding(10)
            Divider()
            if rows.isEmpty {
                Text("No Results").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(rows, id: \.self) { row($0) }
                        }
                        .padding(5)
                    }
                    .onAppear { scroller.scrollTo(selection, anchor: .center) }
                    .onChange(of: keyed) { if let active { scroller.scrollTo(active) } }
                    .onChange(of: query) { if let first = rows.first { scroller.scrollTo(first, anchor: .top) } }
                }
            }
        }
        .frame(width: 300, height: 340)
        .onAppear { active = selection }
        .onChange(of: query) { active = Language.matching(query, in: codes).first }
    }

    private func row(_ code: String) -> some View {
        let lit = code == active
        return HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .semibold))
                .opacity(code == selection ? 1 : 0)
                .frame(width: 14)
            Text(Language.name(code)).lineLimit(1)
            Spacer(minLength: 12)
            if let own = Language.ownName(code) {
                Text(own).lineLimit(1).foregroundStyle(lit ? Color.white.opacity(0.75) : Color.secondary)
            }
        }
        .foregroundStyle(lit ? Color.white : Color.primary)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 5).fill(lit ? Color.accentColor : Color.clear))
        .contentShape(Rectangle())
        .id(code)
        .onHover { inside in if inside && Date().timeIntervalSince(keyed) > 0.4 { active = code } }
        .onTapGesture { done(code) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Language.name(code))
        .accessibilityAddTraits(code == selection ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { done(code) }
    }

    private func command(_ selector: Selector, _ rows: [String]) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !rows.isEmpty else { return true }
            let index = active.flatMap { rows.firstIndex(of: $0) } ?? -1
            let next = selector == #selector(NSResponder.moveDown(_:)) ? min(index + 1, rows.count - 1) : max(index - 1, 0)
            active = rows[next]
            keyed = Date()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if let pick = active.flatMap({ rows.contains($0) ? $0 : nil }) ?? rows.first { done(pick) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if query.isEmpty { done(nil) } else { query = "" }
            return true
        default:
            return false
        }
    }
}

/// A search field that keeps the keyboard while the list is used: Up, Down, Return and Esc go to command.
private struct SearchBox: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let command: (Selector) -> Bool

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.placeholderString = placeholder
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.box = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Takes the keyboard as soon as the popover shows it.
    final class Field: NSSearchField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeKey()
                window.makeFirstResponder(self)
            }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var box: SearchBox
        init(_ box: SearchBox) { self.box = box }
        /// Typing, and the field's clear button.
        @objc func changed(_ sender: NSSearchField) { if box.text != sender.stringValue { box.text = sender.stringValue } }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { changed(field) }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            box.command(selector)
        }
    }
}
