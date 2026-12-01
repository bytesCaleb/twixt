import AppKit
import NaturalLanguage

final class ReadingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class BubbleButton: NSButton {
    weak var scrollTarget: NSScrollView?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func scrollWheel(with event: NSEvent) { scrollTarget?.scrollWheel(with: event) }
    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }
}

/// The bubble's rounded surface, drawn rather than set on its layer so the bubble can also be drawn off screen.
final class BubbleSurface: NSView {
    var radius: CGFloat = 13 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSColor(white: dark ? 0.24 : 0.985, alpha: 0.99).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

extension NSAttributedString.Key {
    /// Marks a word of the original that can be clicked for its dictionary entry; the value is the word.
    static let lookUpWord = NSAttributedString.Key("TwixtLookUpWord")
}

/// The bubble's text. Words of the original underline under the pointer and show their entry when clicked.
final class BubbleText: NSTextView {
    var wordClicked: ((String, NSRange) -> Void)?
    private var hovered: NSRange?
    private var tracking: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    private func word(at event: NSEvent) -> (String, NSRange)? {
        guard let manager = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let inside = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = manager.glyphIndex(for: inside, in: container)
        guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(inside) else { return nil }
        var range = NSRange()
        guard let word = storage.attribute(.lookUpWord, at: manager.characterIndexForGlyph(at: glyph), effectiveRange: &range) as? String
        else { return nil }
        return (word, range)
    }
    override func mouseDown(with event: NSEvent) {
        if let (word, range) = word(at: event) { wordClicked?(word, range) }
    }
    override func mouseMoved(with event: NSEvent) { hover(word(at: event)?.1) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    private func hover(_ range: NSRange?) {
        guard range != hovered, let manager = layoutManager else { return }
        if let old = hovered, NSMaxRange(old) <= (textStorage?.length ?? 0) {
            manager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: old)
        }
        hovered = range
        if let range {
            manager.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: range)
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }
    func forgetHover() { hovered = nil }
}

/// The bubble beside a selection: a translation with its copy and speaker buttons, whose foreign side's words
/// show their dictionary entry when clicked; or a short message, with Retry or Restore.
@MainActor final class Bubble {
    enum Action { case none, copy, retry, restore }
    /// The foreign side, whose words are looked up (languages are DeepL codes): the translation itself, when the
    /// selection was in my language; or the original, shown under the translation, when it was in another.
    enum Words {
        case translation(language: String)
        case original(text: String, language: String)
        var language: String {
            switch self { case .translation(let language), .original(_, let language): language }
        }
    }

    private let panel = ReadingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
    private let container = BubbleSurface()
    private let scroll = NSScrollView()
    private let text = BubbleText()
    private let button = BubbleButton()
    /// Reads the foreign side of a translation aloud; shown only beside translations.
    private let speaker = BubbleButton()
    private var speak: (() -> Void)?
    private let font = NSFont.systemFont(ofSize: 14)
    private var anchor = NSPoint.zero
    private var selectionTop: CGFloat = 0
    private var currentAction = Action.none
    private var feedback: Task<Void, Never>?
    // What the bubble shows, kept to show it again with a clicked word's entry.
    private var message = ""
    private var mark: String?
    private var words: Words?
    private var detail: NSAttributedString?
    private var picked: NSRange?
    /// A word's dictionary entry, as shown under a translation; nil when no dictionary has it.
    var lookUp: ((String, String) -> NSAttributedString?)?
    let marker = ProgressMarker()
    func waiting(_ label: String) { panel.orderOut(nil); marker.show(at:anchor,top:selectionTop,label:label) }
    /// A short note that goes by itself, leaving what it was shown over in place.
    func flash(_ message: String, for seconds: Double = 1.6) {
        render(message, action: .none)
        feedback = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }
    func switchScreenshotMode(original:Bool) {
        if !original && currentAction == .retry {panel.orderFrontRegardless()}
        else {panel.orderOut(nil)}
    }
    var onAction: ((Action) -> Void)?
    var frame: NSRect { panel.frame }
    var isVisible: Bool { panel.isVisible }

    init() {
        panel.title = L("Translation")
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // No fade: a note shown right after another would otherwise wait for the old one's fade, at its old place.
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        container.wantsLayer = true
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        panel.contentView = container
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        text.drawsBackground = false
        text.isEditable = false
        text.isSelectable = false
        text.font = font
        text.textColor = .labelColor
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.isVerticallyResizable = true
        text.wordClicked = { [weak self] word, range in self?.show(word, at: range) }
        scroll.documentView = text
        container.addSubview(scroll)
        for control in [button, speaker] {
            control.bezelStyle = .inline
            control.isBordered = false
            control.imagePosition = .imageOnly
            control.contentTintColor = .secondaryLabelColor
            control.target = self
            control.scrollTarget = scroll
            container.addSubview(control)
        }
        button.action = #selector(performAction)
        speaker.action = #selector(performSpeak)
        speaker.isHidden = true
        speaking(false)
    }

    @objc private func performAction() { onAction?(currentAction) }
    @objc private func performSpeak() { speak?() }
    func speaking(_ on: Bool) {
        let name = on ? L("Stop Reading") : L("Read Aloud")
        speaker.image = NSImage(systemSymbolName: on ? "stop.fill" : "speaker.wave.2", accessibilityDescription: name)
        speaker.toolTip = name
        speaker.setAccessibilityLabel(name)
    }
    func place(at point: NSPoint, top: CGFloat? = nil) {
        anchor = point
        selectionTop = top ?? point.y
    }
    /// The copy button turns into a tick for a moment.
    func confirmCopy() {
        feedback?.cancel()
        button.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: L("Copied"))
        button.setAccessibilityLabel(L("Copied"))
        NSAccessibility.post(element: button, notification: .announcementRequested,
                             userInfo: [.announcement: L("Copied"), .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        feedback = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled { clearFeedback() }
        }
    }
    private func clearFeedback() {
        feedback?.cancel()
        feedback = nil
        if currentAction == .copy { copyLook() }
    }
    private func copyLook() {
        button.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: L("Copy Translation"))
        button.toolTip = L("Copy Translation")
        button.setAccessibilityLabel(L("Copy Translation"))
    }

    /// A clicked foreign word: its entry at the bottom, the word picked out; clicked again, the entry goes.
    private func show(_ word: String, at range: NSRange) {
        guard let words else { return }
        if picked == range {
            picked = nil
            detail = nil
        } else {
            picked = range
            detail = lookUp?(word, words.language)
                ?? NSAttributedString(string: L("Not in the dictionary"), attributes: [
                    .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.tertiaryLabelColor])
        }
        text.forgetHover()
        layout(action: currentAction)
    }

    /// detail goes under the message in smaller grey text (a dictionary entry); mark after it in lighter text
    /// (a translation made by the system); words are the foreign side to click; speech adds the speaker.
    func render(_ message: String, action: Action, detail: NSAttributedString? = nil, mark: String? = nil,
                words: Words? = nil, speech: (() -> Void)? = nil) {
        self.message = message
        self.mark = mark
        self.words = words
        self.detail = detail
        picked = nil
        speak = speech
        text.forgetHover()
        layout(action: action)
    }

    private func layout(action: Action) {
        clearFeedback()
        guard let screen = NSScreen.screens.first(where: {NSMouseInRect(anchor, $0.frame, false)}) ?? NSScreen.main else { return }
        let area = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let padding: CGFloat = 11
        let copy = action == .copy
        let icons = (copy ? 1 : 0) + (speak != nil ? 1 : 0) + (action == .retry || action == .restore ? 1 : 0)
        let trailing = CGFloat(icons) * 24
        let maxTextWidth = min(410, area.width - 2 * padding - trailing)
        let body = composed()
        let measured = body.boundingRect(with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading])
        let width = max(19, min(maxTextWidth, ceil(measured.width) + 2))
        let boxWidth = width + 2 * padding + trailing
        text.frame.size = NSSize(width: width, height: 20)
        text.textStorage?.setAttributedString(body)
        guard let tc = text.textContainer, let lm = text.layoutManager else { return }
        tc.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let contentHeight = max(17, ceil(lm.usedRect(for: tc).height))
        let height = min(contentHeight, min(300, area.height * 0.5))
        let oneLine = contentHeight <= ceil(lm.defaultLineHeight(for: font)) + 2
        let vertical: CGFloat = oneLine ? 5 : 9
        let boxHeight = height + 2 * vertical
        let icon = marker.visibleFrame
        // The bubble keeps its top where it was when a clicked word's entry makes it taller.
        let below = (icon?.minY ?? anchor.y) - 5 - boxHeight
        let y = below >= area.minY ? below : min(area.maxY - boxHeight, max(selectionTop,icon?.maxY ?? selectionTop) + 5)
        let x = max(area.minX, min(anchor.x - boxWidth/2, area.maxX - boxWidth))
        panel.setFrame(NSRect(x: x.rounded(), y: max(area.minY, y).rounded(), width: boxWidth, height: boxHeight), display: false)
        container.radius = oneLine ? boxHeight/2 : 13
        container.layer?.cornerRadius = container.radius
        scroll.frame = NSRect(x: padding, y: vertical, width: width, height: height)
        scroll.hasVerticalScroller = contentHeight > height
        text.frame.size = NSSize(width: width, height: contentHeight)
        scroll.contentView.scroll(to: NSPoint.zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        currentAction = action
        // The buttons sit at the right of the first line: copy at the edge, the speaker before it.
        let first = NSRect(x: boxWidth - padding - 21, y: oneLine ? (boxHeight - 22) / 2 : boxHeight - vertical - 19.5, width: 22, height: 22)
        button.isHidden = action == .none
        button.frame = first
        if copy {
            copyLook()
        } else {
            let name = action == .restore ? L("Restore Original") : L("Retry")
            button.image = NSImage(systemSymbolName: action == .restore ? "arrow.uturn.backward" : "arrow.clockwise", accessibilityDescription: name)
            button.toolTip = name
            button.setAccessibilityLabel(name)
        }
        speaker.frame = action == .none ? first : first.offsetBy(dx: -24, dy: 0)
        speaker.isHidden = speak == nil
        speaking(Speaker.shared.speaking)
        container.needsDisplay = true
        panel.orderFrontRegardless()
    }

    /// The translation (and its mark), the foreign original when that is the side to look up, and the entry.
    private func composed() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        let body = NSMutableAttributedString(string: message, attributes: [
            .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
        ])
        if case .translation = words { markWords(in: body, text: message, at: 0) }
        if let mark {
            body.append(NSAttributedString(string: "  " + mark, attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: paragraph
            ]))
        }
        if case .original(let source, _) = words {
            let spaced = NSMutableParagraphStyle()
            spaced.lineSpacing = 2
            spaced.paragraphSpacingBefore = 6
            body.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: paragraph]))
            let start = body.length
            body.append(NSAttributedString(string: source, attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: spaced
            ]))
            markWords(in: body, text: source, at: start)
        }
        if let picked, NSMaxRange(picked) <= body.length {
            body.addAttributes([.foregroundColor: NSColor.labelColor, .underlineStyle: NSUnderlineStyle.single.rawValue], range: picked)
        }
        if let detail, detail.length > 0 {
            body.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: paragraph]))
            body.append(detail)
        }
        return body
    }
    /// Each word of text, which starts at offset in body, made clickable.
    private func markWords(in body: NSMutableAttributedString, text: String, at offset: Int) {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let word = String(text[range])
            if word.contains(where: \.isLetter) {
                let found = NSRange(range, in: text)
                body.addAttribute(.lookUpWord, value: word, range: NSRange(location: offset + found.location, length: found.length))
            }
            return true
        }
    }
    func hide() {
        clearFeedback()
        speak = nil
        words = nil
        picked = nil
        Speaker.shared.stop()
        marker.hide()
        panel.orderOut(nil)
        text.string = ""
        currentAction = .none
    }
}
