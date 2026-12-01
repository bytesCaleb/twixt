import AppKit
import SnipSnapKit

/// Hosts the upstream SnipSnap capture view on the frozen display the app has just captured.
@MainActor final class SnipPicker {
    enum Intent { case translate, extractText }
    private var window: CaptureWindow?
    private var keyMonitor: Any?
    var isVisible: Bool { window?.isVisible == true }

    /// With translateOnRelease the selection is translated as soon as the mouse
    /// is released. Otherwise SnipSnap's toolbar offers annotation, translation,
    /// text extraction, scrolling capture, pin, save and copy.
    /// finished gets each image the user keeps, and whether it came from Done (copy) or a scrolling capture.
    func show(_ image: NSImage, on screen: NSScreen, translateOnRelease: Bool,
              selected: @escaping (CGImage, NSRect, Intent) -> Void,
              finished: @escaping (NSImage, Bool) -> Void,
              scrollCaptureDenied: @escaping (NSRect) -> Void,
              cancelled: @escaping () -> Void) {
        hide()
        // The capture toolbar names its tools in the app's interface language.
        if I18n.shared.currentLanguage != .system { I18n.shared.setLanguage(.system) }
        let frame = screen.frame
        let window = CaptureWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .popUpMenu
        window.title = L("Select Area")
        window.hasShadow = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let container = CaptureContainerView(frame: NSRect(origin: .zero, size: frame.size))
        let background = NSImageView(frame: container.bounds)
        background.image = image
        background.imageScaling = .scaleAxesIndependently
        background.unregisterDraggedTypes()
        container.addSubview(background)
        let view = CaptureOverlayView(frame: container.bounds)
        view.captureMode = translateOnRelease ? .translate : .normal
        view.magnifierView.customTipText = L("Drag to select · Esc to cancel")
        view.fullScreenImage = image
        view.fullBounds = frame
        view.onClose = cancelled
        var copying = false
        view.onCopy = { _ in copying = true }
        view.onFinish = { image in finished(image, copying); copying = false }
        let hand: (Intent) -> (NSImage, NSRect) -> Void = { intent in
            return { crop, rect in
                guard let pixels = crop.cgImage(forProposedRect: nil, context: nil, hints: nil) else { cancelled(); return }
                selected(pixels, rect, intent)
            }
        }
        view.onTranslateCrop = hand(.translate)
        view.onExtractText = hand(.extractText)
        // The capture view has already closed when this runs. A scrolling
        // capture records the live screen, so this app needs its own permission.
        view.onScrollCapture = { screen, rect in
            if CGPreflightScreenCaptureAccess() {
                ScrollingCaptureSession.shared.onFinish = { images in
                    for (index, image) in images.enumerated() { finished(image, index == images.count - 1) }
                }
                ScrollingCaptureSession.shared.startSession(screen: screen, screenRect: rect)
            } else {
                CGRequestScreenCaptureAccess()
                scrollCaptureDenied(rect)
            }
        }
        #if FIXTURE
        CaptureOverlayView.pasteboard = translationBoard
        #endif
        container.addSubview(view)
        window.contentView = container
        window.setFrame(frame, display: false)
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        guard translateOnRelease else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            if event.keyCode == 53 { cancelled(); return nil }
            // The capture view also has pin, save and annotation shortcuts.
            // Only precision movement is relevant before a translation crop is made.
            return (123...126).contains(event.keyCode) ? event : nil
        }
    }

    func hide() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }
}
