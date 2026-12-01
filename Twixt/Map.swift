import AppKit
import VisionKit

private final class PassivePanel: NSPanel {
    var keyboardEnabled=false
    override var canBecomeKey: Bool { keyboardEnabled }
    override var canBecomeMain: Bool { false }
}

@MainActor private func makePanel(_ title: String, keyboard: Bool = false) -> NSPanel {
    let panel = PassivePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.keyboardEnabled = keyboard
    panel.title = title
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
    return panel
}

/// The round dark button beside a selection, and the same circle while a translation runs: 文 and A, as in the
/// app icon, while it waits for a click; a turning arc while it works, with the seconds once it takes a while.
@MainActor final class ProgressMarker: NSView {
    static let side: CGFloat = 30
    /// The app icon's blue.
    static let accent = NSColor(srgbRed: 0x5B / 255.0, green: 0x9B / 255.0, blue: 1, alpha: 1)
    /// What the marker's window is called; the selection button names itself Translate.
    var panelTitle = L("Translation Status")
    private lazy var panel: NSPanel = {
        let panel = makePanel(panelTitle)
        frame = NSRect(x: 0, y: 0, width: Self.side, height: Self.side)
        panel.contentView = self
        panel.hasShadow = true
        return panel
    }()
    private var timer: Timer?
    private var started = 0.0
    private var waiting = false
    var dismiss: (() -> Void)?
    var visibleFrame: CGRect? { panel.isVisible ? panel.frame : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { dismiss?() }
    /// The circle with 文A, waiting for a click: the button beside a selection.
    func offer(at point: NSPoint, top: CGFloat, label: String) {
        timer?.invalidate(); timer = nil; waiting = false
        place(at: point, top: top, label: label)
    }
    func show(at point: NSPoint, top: CGFloat, label: String) {
        place(at: point, top: top, label: label)
        if !waiting {
            waiting = true
            started = ProcessInfo.processInfo.systemUptime
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.needsDisplay = true }
            }
            RunLoop.main.add(timer!, forMode: .common)
        }
        needsDisplay = true
    }
    /// Just under the point, centred on it; above the selection when there is no room below.
    private func place(at point: NSPoint, top: CGFloat, label: String) {
        guard let screen = NSScreen.screens.first(where: {$0.frame.contains(point)}) ?? NSScreen.main else { return }
        let f = screen.visibleFrame, side = Self.side
        let y = point.y - side - 4 >= f.minY ? point.y - side - 4 : top + 6
        let origin = NSPoint(x: max(f.minX + 3, min(point.x - side / 2, f.maxX - side - 3)).rounded(),
                             y: max(f.minY + 3, min(y, f.maxY - side - 3)).rounded())
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: side, height: side)), display: false)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        toolTip = label
        needsDisplay = true
        panel.orderFrontRegardless()
    }
    func ready() {
        timer?.invalidate(); timer = nil; waiting = false
        toolTip = L("Hide Translation"); setAccessibilityLabel(L("Hide Translation")); needsDisplay = true
    }
    func hide() { ready(); panel.orderOut(nil) }
    /// 文 and A, the app icon's two characters, centred in rect.
    static func drawMark(in rect: NSRect, ink: NSColor, accent: NSColor) {
        func draw(_ text: String, _ font: NSFont, _ color: NSColor, _ center: NSPoint) {
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let size = (text as NSString).size(withAttributes: attrs)
            (text as NSString).draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attrs)
        }
        let han = NSFont(name: "PingFangSC-Medium", size: 11) ?? .systemFont(ofSize: 11, weight: .medium)
        let base = NSFont.systemFont(ofSize: 11, weight: .bold)
        let latin = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11) } ?? base
        draw("文", han, ink, NSPoint(x: rect.midX - 3.4, y: rect.midY + 2.6))
        draw("A", latin, accent, NSPoint(x: rect.midX + 4.2, y: rect.midY - 3.2))
    }
    override func draw(_ dirtyRect: NSRect) {
        // The same dark circle on light and dark pages.
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
        NSColor(white: 0.15, alpha: 0.95).setFill()
        circle.fill()
        circle.lineWidth = 1
        NSColor.white.withAlphaComponent(0.14).setStroke()
        circle.stroke()
        let ink = NSColor.white, accent = Self.accent
        guard waiting else { return Self.drawMark(in: bounds, ink: ink, accent: accent) }
        let age = ProcessInfo.processInfo.systemUptime - started
        if age >= 2 {
            let seconds = Int(age)
            let elapsed = NSAttributedString(string: seconds > 99 ? "99+" : "\(seconds)s",
                attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.75), .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)])
            elapsed.draw(at: NSPoint(x: bounds.midX - elapsed.size().width / 2, y: bounds.midY - elapsed.size().height / 2))
        } else {
            Self.drawMark(in: bounds, ink: ink.withAlphaComponent(0.3), accent: accent.withAlphaComponent(0.3))
        }
        // A short arc running round just inside the edge.
        let angle = (age * -300).truncatingRemainder(dividingBy: 360)
        let arc = NSBezierPath()
        arc.appendArc(withCenter: NSPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2 - 3,
                      startAngle: angle, endAngle: angle - 100, clockwise: true)
        arc.lineWidth = 1.8
        arc.lineCapStyle = .round
        accent.setStroke()
        arc.stroke()
    }
}

/// A paragraph's translation laid over the screenshot on the paragraph's own background; a click shows it in the
/// bubble with its original. It draws itself, so the screenshot can also be drawn off screen.
private final class RegionButton: NSButton {
    var reply = Reply.Translation(text: "")
    var original = ""
    var language = ""
    var color = NSColor.white
    var text = NSAttributedString()
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill()
        let width = max(1, bounds.width - 4)
        let height = ceil(text.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        text.draw(with: NSRect(x: 2, y: max(0, (bounds.height - height) / 2), width: width, height: height),
                  options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}

/// Background laid over an original line, and under a translation that has grown past the screenshot.
private final class Patch: NSView {
    var color = NSColor.white
    override func draw(_ dirtyRect: NSRect) { color.setFill(); bounds.fill() }
}

@MainActor final class ScreenshotOverlay: NSObject {
    private let panel = makePanel(L("Screenshot Translation"),keyboard:true)
    private let content = NSView()
    private let imageView = NSImageView()
    private let liveText=ImageAnalysisOverlayView()
    private let analyzer=ImageAnalyzer()
    private var analysisTask: Task<Void,Never>?
    private(set) var originalVisible=false
    var selectionError: ((String)->Void)?
    /// Extract Text: the image's text once the system has read it, empty when it found none.
    var textRead: ((String)->Void)?
    private var analysisFailed=false
    private var pixels: CGImage?
    private func backingColor(for box: CGRect) -> NSColor {
        guard let pixels else { return .windowBackgroundColor }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1,pixelsHigh:1,bitsPerSample:8,samplesPerPixel:4,
            hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:4,bitsPerPixel:32)
        guard let bitmap, let ctx=NSGraphicsContext(bitmapImageRep:bitmap)?.cgContext else { return .windowBackgroundColor }
        let width=CGFloat(pixels.width), height=CGFloat(pixels.height)
        let x=max(0,min(width-1, floor(box.minX*width)))
        let y=max(0,min(height-1, floor((1-box.maxY)*height)-3))
        let strip=CGRect(x:x,y:y,width:max(1,min(width-x,(box.width*width).rounded())),height:1)
        guard let sample=pixels.cropping(to:strip) else { return .windowBackgroundColor }
        ctx.interpolationQuality = .high
        ctx.draw(sample,in:CGRect(x:0,y:0,width:1,height:1))
        return bitmap.colorAt(x:0,y:0)?.usingColorSpace(.sRGB) ?? .windowBackgroundColor
    }
    private var buttons = [RegionButton]()
    private var patches = [Patch]()
    /// The screenshot's place on the screen, as shown before a translation made the window taller.
    private var shot = NSRect.zero
    /// A translated paragraph that was clicked: its translation, its original, the language it was translated into.
    var selected: ((Reply.Translation,String,String,NSRect) -> Void)?
    var frame: NSRect? { panel.isVisible ? panel.frame : nil }
    func show(_ image: CGImage, in rect: CGRect) {
        hide()
        panel.hasShadow = false
        panel.contentView = content
        content.setAccessibilityElement(true)
        content.setAccessibilityRole(.group)
        content.setAccessibilityLabel(L("Selected screenshot"))
        if imageView.superview == nil {
            imageView.setAccessibilityElement(false)
            content.addSubview(imageView)
        }
        if liveText.superview == nil {
            content.addSubview(liveText)
            liveText.trackingImageView=imageView
            liveText.preferredInteractionTypes = .textSelection
            liveText.isSupplementaryInterfaceHidden=true
        }
        liveText.isHidden=true
        pixels=image
        shot=rect
        panel.setFrame(rect, display: false)
        imageView.frame=NSRect(origin:.zero,size:rect.size)
        liveText.frame=imageView.frame
        imageView.imageScaling = .scaleAxesIndependently
        imageView.image = NSImage(cgImage: image, size: rect.size)
        imageView.setAccessibilityLabel(L("Selected screenshot"))
        panel.makeKeyAndOrderFront(nil)
        analysisTask=Task { [weak self] in
            guard let self else {return}
            do {
                let analysis=try await analyzer.analyze(image,orientation:.up,configuration:.init([.text]))
                try Task.checkCancellation()
                liveText.analysis=analysis
                analysisFailed = !analysis.hasResults(for:.text)
            } catch {
                if Task.isCancelled { return }
                analysisFailed=true
            }
            if let textRead { textRead(analysisFailed ? "" : liveText.analysis?.transcript ?? "") }
            else if originalVisible && analysisFailed {selectionError?(L("The text in this image can't be selected yet"))}
        }
    }
    @discardableResult func toggleOriginal() -> Bool {
        guard panel.isVisible else {return false}
        originalVisible.toggle()
        if !originalVisible {liveText.resetSelection()}
        liveText.isHidden = !originalVisible
        for b in buttons {b.isHidden=originalVisible}
        for p in patches where p.frame.minY >= imageView.frame.minY {p.isHidden=originalVisible}
        panel.title = originalVisible ? L("Screenshot Original") : L("Screenshot Translation")
        if originalVisible {
            content.setAccessibilityChildren([liveText])
            panel.makeFirstResponder(liveText)
            if analysisFailed {selectionError?(L("The text in this image can't be selected yet"))}
        } else {
            content.setAccessibilityChildren(buttons)
            panel.makeFirstResponder(content)
        }
        return true
    }
    func copyOriginalSelection() {
        let value=liveText.selectedText
        guard originalVisible, !value.isEmpty else {return}
        translationBoard.clearContents()
        translationBoard.setString(value,forType:.string)
    }
    /// Extract Text: all of the image's text goes to the clipboard and lights up, and part of it can still be
    /// picked and copied.
    @discardableResult func copyAllText() -> Bool {
        guard originalVisible, let value=liveText.analysis?.transcript,
              !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return false}
        translationBoard.clearContents()
        translationBoard.setString(value,forType:.string)
        liveText.selectableItemsHighlighted=true
        return true
    }
    /// Each paragraph's translation where the paragraph was, at the original text's size (ScreenText.place):
    /// the original lines are covered, and when translations need more room than the screenshot has, the
    /// window grows downward, moving up as a whole if it would run off the bottom of the screen.
    func display(_ paragraphs: [ScreenParagraph], translations: [Reply.Translation], target: String) {
        clearTranslation()
        let size = shot.size
        let places = ScreenText.place(paragraphs, translations: translations.map(\.text), size: size)
        let extra = max(0, ceil((places.map(\.rect.maxY).max() ?? 0) - size.height + 4))
        if extra > 0 {
            var frame = NSRect(x: shot.minX, y: shot.minY - extra, width: shot.width, height: shot.height + extra)
            if let screen = NSScreen.screens.first(where: { $0.frame.intersects(shot) }), frame.minY < screen.visibleFrame.minY {
                frame.origin.y = screen.visibleFrame.minY
            }
            panel.setFrame(frame, display: false)
            imageView.frame = NSRect(x: 0, y: extra, width: size.width, height: size.height)
            liveText.frame = imageView.frame
            let below = Patch(frame: NSRect(x: 0, y: 0, width: size.width, height: extra))
            below.color = backingColor(for: CGRect(x: 0, y: 0, width: 1, height: 0.002))
            content.addSubview(below, positioned: .below, relativeTo: imageView)
            patches.append(below)
        }
        // Down from the screenshot's top in its points, to the window's bottom-left coordinates.
        func up(_ r: CGRect) -> NSRect { NSRect(x: r.minX, y: extra + size.height - r.maxY, width: r.width, height: r.height) }
        func down(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height, width: r.width * size.width, height: r.height * size.height)
        }
        let colors = paragraphs.map { backingColor(for: $0.lines.first?.box ?? $0.box) }
        // Every original line is covered first, so a translation that has grown over the next paragraph stays on top.
        for (paragraph, color) in zip(paragraphs, colors) {
            for line in paragraph.lines {
                let patch = Patch(frame: up(down(line.box)).insetBy(dx: -1.5, dy: -1.5))
                patch.color = color
                patch.isHidden = originalVisible
                content.addSubview(patch)
                patches.append(patch)
            }
        }
        for (i, paragraph) in paragraphs.enumerated() where i < translations.count {
            let place = places[i], reply = translations[i], color = colors[i]
            let rgb = color.usingColorSpace(.sRGB) ?? .white
            let luminance = 0.2126*rgb.redComponent + 0.7152*rgb.greenComponent + 0.0722*rgb.blueComponent
            let b = RegionButton(frame: up(place.rect).intersection(content.bounds))
            b.reply = reply; b.original = paragraph.text; b.language = target
            b.title = reply.text; b.toolTip = reply.text
            b.setAccessibilityLabel(reply.text)
            b.isBordered = false
            b.color = color
            b.text = ScreenText.styled(reply.text, fontSize: place.fontSize, lineHeight: place.lineHeight,
                                       color: NSColor(white: luminance > 0.52 ? 0.08 : 0.99, alpha: 1))
            b.target = self; b.action = #selector(openLine(_:))
            b.isHidden = originalVisible
            content.addSubview(b); buttons.append(b)
        }
        if !originalVisible {content.setAccessibilityChildren(buttons)}
    }
    @objc private func openLine(_ b: RegionButton) {
        selected?(b.reply,b.original,b.language,panel.convertToScreen(content.convert(b.frame,to:nil)))
    }
    private func clearTranslation() {
        for b in buttons { b.removeFromSuperview() }; buttons.removeAll()
        for p in patches { p.removeFromSuperview() }; patches.removeAll()
        if panel.frame != shot, shot.width > 0 {
            panel.setFrame(shot, display: false)
            imageView.frame = NSRect(origin: .zero, size: shot.size)
            liveText.frame = imageView.frame
        }
    }
    func hide() {
        analysisTask?.cancel();analysisTask=nil
        liveText.resetSelection();liveText.analysis=nil;liveText.isHidden=true
        liveText.selectableItemsHighlighted=false
        originalVisible=false;analysisFailed=false
        panel.title=L("Screenshot Translation")
        panel.orderOut(nil);imageView.image=nil;pixels=nil
        content.setAccessibilityChildren([])
        clearTranslation()
        shot = .zero
    }
}
