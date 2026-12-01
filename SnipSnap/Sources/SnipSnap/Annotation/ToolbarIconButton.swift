import Cocoa

/// One button of the capture toolbar: an icon, or an icon and a short title, on a dark panel. Hovering
/// shows a soft background; a selected tool and the primary action are filled with the accent colour.
public class ToolbarIconButton: NSButton {
    public enum Style { case plain, primary }

    public static let size: CGFloat = 28
    private var titleFont: NSFont { NSFont.systemFont(ofSize: 12.5, weight: style == .primary ? .medium : .regular) }

    public var tipKey: String? = nil
    private var _tipText: String = ""
    public var tipText: String {
        get { tipKey.map { L10n($0) } ?? _tipText }
        set { _tipText = newValue }
    }
    public var keycapText: String? = nil
    /// The colour of a plain button's icon and title.
    public var customTint: NSColor = NSColor.white.withAlphaComponent(0.88) { didSet { refresh() } }
    public var isToolActive: Bool = false { didSet { refresh() } }
    public var isProminentAction: Bool = false { didSet { refresh() } }

    private let label: String?
    private let style: Style
    private var trackingArea: NSTrackingArea?
    private var isHovered = false { didSet { refresh() } }
    private var isPressed = false { didSet { refresh() } }

    public init(icon: String, tip: String = "", tipKey: String? = nil, keycap: String? = nil,
                tint: NSColor = NSColor.white.withAlphaComponent(0.88), title: String? = nil, style: Style = .plain,
                target: AnyObject?, action: Selector) {
        self.tipKey = tipKey
        self._tipText = tip
        self.keycapText = keycap
        self.customTint = tint
        self.label = title
        self.style = style
        super.init(frame: .zero)
        self.target = target
        self.action = action
        setAccessibilityLabel(tipKey.map { L10n($0) } ?? tip)
        bezelStyle = .regularSquare
        isBordered = false
        focusRingType = .none
        image = Self.createNormalizedIcon(named: icon, targetBox: 16, pointSize: 14)
        imageScaling = .scaleNone
        imagePosition = title == nil ? .imageOnly : .imageLeading
        imageHugsTitle = true
        self.title = title ?? ""
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: Self.size).isActive = true
        var width = Self.size
        if let title {
            let text = (title as NSString).size(withAttributes: [.font: titleFont]).width
            width = ceil(16 + 4 + text + 18)
        }
        widthAnchor.constraint(equalToConstant: width).isActive = true
        refresh()
    }

    /// Normalizes and centers any SF Symbol into an optically balanced square bounding box
    public static func createNormalizedIcon(named name: String, targetBox: CGFloat = 14.0, pointSize: CGFloat = 12.0) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
            return nil
        }
        let w = base.size.width
        let h = base.size.height
        guard w > 0, h > 0 else { return base }
        let scale = min(targetBox / max(w, h), 1.15)
        let fittedW = round(w * scale)
        let fittedH = round(h * scale)
        let normalized = NSImage(size: NSSize(width: targetBox, height: targetBox), flipped: false) { _ in
            base.draw(in: NSRect(x: (targetBox - fittedW) / 2.0, y: (targetBox - fittedH) / 2.0, width: fittedW, height: fittedH))
            return true
        }
        normalized.isTemplate = true
        return normalized
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        if let superview = window?.contentView ?? self.superview {
            ToolbarTooltipHUD.shared.show(tip: tipText, keycap: keycapText, above: self, in: superview)
        }
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        ToolbarTooltipHUD.shared.hide(from: self)
    }

    public override func mouseDown(with event: NSEvent) {
        ToolbarTooltipHUD.shared.hide(from: self)
        isPressed = true
        super.mouseDown(with: event)
        isPressed = false
    }

    private func refresh() {
        let accent = NSColor.controlAccentColor
        let tint: NSColor
        let fill: NSColor
        if style == .primary || isProminentAction {
            tint = .white
            fill = isPressed ? accent.blended(withFraction: 0.18, of: .black) ?? accent
                : isHovered ? accent.blended(withFraction: 0.12, of: .white) ?? accent : accent
        } else if isToolActive {
            tint = .white
            fill = isPressed ? accent.blended(withFraction: 0.18, of: .black) ?? accent : accent
        } else {
            tint = isHovered ? .white : customTint
            fill = NSColor.white.withAlphaComponent(isPressed ? 0.18 : isHovered ? 0.10 : 0)
        }
        contentTintColor = tint
        layer?.backgroundColor = fill.cgColor
        if let label {
            attributedTitle = NSAttributedString(string: " " + label, attributes: [.font: titleFont, .foregroundColor: tint])
        }
    }
}

/// The dark floating panel shared by the toolbar and the palette under it.
enum ToolbarPanelStyle {
    static func apply(to view: NSView, cornerRadius: CGFloat = 10) {
        view.wantsLayer = true
        view.appearance = NSAppearance(named: .darkAqua)
        guard let layer = view.layer else { return }
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = false
        layer.backgroundColor = NSColor(calibratedWhite: 0.13, alpha: 0.95).cgColor
        layer.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        layer.borderWidth = 0.5
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.32
        layer.shadowOffset = CGSize(width: 0, height: -2)
        layer.shadowRadius = 10
    }
}

