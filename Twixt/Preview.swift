import AppKit

/// After a screenshot is finished, a small copy waits in the lower-right corner of its screen, like macOS's
/// own floating thumbnail: drag it into a chat or a folder, click it to see the record in History, swipe it
/// away, or let it slide out after a few seconds. Hovering keeps it.
@MainActor final class ShotPreview: NSObject {
    static let enabledKey = "ShowPreview"
    private static let longest: CGFloat = 176, margin: CGFloat = 16, stay: TimeInterval = 5
    private let panel = PreviewPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let view = PreviewView()
    private var timer: Timer?
    private var generation = 0
    private var entry: UUID?
    private var pixels: CGImage?
    private var file: URL?
    var open: ((UUID) -> Void)?
    var isVisible: Bool { panel.isVisible }
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    override init() {
        super.init()
        panel.title = L("Screenshot Preview")
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = view
        view.owner = self
    }

    func show(_ image: CGImage, entry: UUID, on screen: NSScreen) {
        generation += 1
        timer?.invalidate()
        self.entry = entry
        pixels = image
        file = nil
        let scale = screen.backingScaleFactor
        let full = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, Self.longest / max(full.width, full.height, 1))
        let size = NSSize(width: max(24, (full.width * fit).rounded()), height: max(24, (full.height * fit).rounded()))
        let area = screen.visibleFrame
        let end = NSRect(x: area.maxX - Self.margin - size.width, y: area.minY + Self.margin, width: size.width, height: size.height)
        view.show(image)
        panel.setFrame(end.offsetBy(dx: 14, dy: 0), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.invalidateShadow()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 1
        }
        schedule(Self.stay)
    }

    func hide(animated: Bool) {
        timer?.invalidate(); timer = nil
        guard panel.isVisible else { return }
        generation += 1
        let mine = generation
        guard animated else { finish(); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(panel.frame.offsetBy(dx: 14, dy: 0), display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { if self?.generation == mine { self?.finish() } }
        })
    }

    private func finish() {
        panel.orderOut(nil)
        view.clear()
        pixels = nil
    }

    fileprivate func schedule(_ seconds: TimeInterval = 2.5) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide(animated: true) }
        }
    }
    fileprivate func pause() { timer?.invalidate(); timer = nil }

    fileprivate func clicked() {
        guard let entry else { return }
        hide(animated: false)
        open?(entry)
    }

    /// A PNG in the temporary folder, so dropping it in Finder moves a copy and the record stays.
    fileprivate func fileForDrag() -> URL? {
        if let file { return file }
        guard let pixels,
              let png = NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Twixt", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let url = folder.appendingPathComponent(L("Screenshot") + " " + stamp.string(from: Date()) + ".png")
        guard (try? png.write(to: url, options: .atomic)) != nil else { return nil }
        file = url
        return url
    }
}

private final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class PreviewView: NSView, NSDraggingSource {
    weak var owner: ShotPreview?
    private var picture: CGImage?
    private var down: NSPoint?
    private var dragging = false
    private var swipe: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.black.withAlphaComponent(0.18).cgColor
        layer?.contentsGravity = .resizeAspectFill
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L("Screenshot Preview"))
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ image: CGImage) { picture = image; layer?.contents = image }
    func clear() { picture = nil; layer?.contents = nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { owner?.pause() }
    override func mouseExited(with event: NSEvent) { if !dragging { owner?.schedule() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { down = event.locationInWindow; dragging = false; owner?.pause() }
    override func mouseDragged(with event: NSEvent) {
        guard !dragging, let down, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) > 4,
              let url = owner?.fileForDrag() else { return }
        dragging = true
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: picture.map { NSImage(cgImage: $0, size: bounds.size) })
        beginDraggingSession(with: [item], event: event, source: self)
    }
    override func mouseUp(with event: NSEvent) {
        if !dragging, down != nil { owner?.clicked() }
        down = nil
    }
    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began { swipe = 0 }
        swipe += event.scrollingDeltaX
        if abs(swipe) > 40 { swipe = 0; owner?.hide(animated: true) }
    }
    override func accessibilityPerformPress() -> Bool { owner?.clicked(); return true }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .generic] : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
        down = nil
        if operation.isEmpty { owner?.schedule() } else { owner?.hide(animated: false) }
    }
}
