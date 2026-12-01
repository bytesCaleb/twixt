import Cocoa
import SwiftUI

public class ScrollingCaptureViewModel: ObservableObject, @unchecked Sendable {
    @Published public var totalPixels: Int = 0
    @Published public var frameCount: Int = 0
    @Published public var thumbnail: NSImage? = nil
    @Published public var isCompleted: Bool = false
    @Published public var statusMessage: String = "请手动滑动页面..."
    @Published public var segmentCount: Int = 1
    
    // Bidirectional & Viewport Tracking
    @Published public var scrollDirection: ScrollDirection = .idle
    @Published public var viewportProgress: Double = 0.0 // 0.0 (top) ... 1.0 (bottom)
    @Published public var viewportRatio: Double = 1.0    // Viewport height relative to canvas height
    
    // Adaptive Theme Sensing
    @Published public var isLightBackground: Bool = false
    
    public var onFinish: (() -> Void)?
    public var onCancel: (() -> Void)?
    
    public init() {}
}

/// The scrolling capture's panel: the stitched image so far, with the part on screen marked and its height in a
/// corner, and under it two round dark buttons, Cancel and Finish, which give way to a note once it is copied.
/// No panel around them.
public struct ScrollingCaptureHUDView: View {
    @ObservedObject public var viewModel: ScrollingCaptureViewModel
    
    public init(viewModel: ScrollingCaptureViewModel) {
        self.viewModel = viewModel
    }
    
    public var body: some View {
        VStack(spacing: 10) {
            preview
            if viewModel.totalPixels >= 14000 && !viewModel.isCompleted {
                Label(L10n("scroll.hud.segment_warn"), systemImage: "exclamationmark.triangle")
                    .font(.system(size: 10.5))
                    .lineLimit(2)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .dark(in: Capsule())
            }
            if viewModel.isCompleted {
                Label(viewModel.segmentCount > 1 ? L10n("scroll.hud.copied_segments") : L10n("scroll.hud.copied"),
                      systemImage: "checkmark")
                    .font(.system(size: 11, weight: .medium))
                    .fixedSize()
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .dark(in: Capsule())
            } else {
                HStack(spacing: 14) {
                    RoundButton(icon: "xmark", tinted: false, help: L10n("scroll.hud.cancel")) { viewModel.onCancel?() }
                    RoundButton(icon: "checkmark", tinted: true, help: L10n("scroll.hud.finish_help")) { viewModel.onFinish?() }
                }
            }
        }
        .padding(.top, 2)
        .frame(width: 164)
        .frame(maxHeight: .infinity, alignment: .top)
    }
    
    @ViewBuilder private var preview: some View {
        if let thumb = viewModel.thumbnail {
            // Sized to the image itself, so its edge, shadow and the on-screen mark follow the picture.
            let fit = min(150 / max(thumb.size.width, 1), 200 / max(thumb.size.height, 1))
            Image(nsImage: thumb)
                .resizable()
                .frame(width: thumb.size.width * fit, height: thumb.size.height * fit)
                .overlay {
                    GeometryReader { geo in
                        if !viewModel.isCompleted {
                            // The part of the page on screen now.
                            let totalH = geo.size.height
                            let boxH = min(totalH, max(16, totalH * CGFloat(viewModel.viewportRatio)))
                            let boxY = min(totalH * CGFloat(viewModel.viewportProgress), max(0, totalH - boxH))
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.accentColor.opacity(0.14))
                                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(Color.accentColor, lineWidth: 1))
                                .frame(width: geo.size.width - 4, height: boxH)
                                .offset(x: 2, y: boxY)
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !viewModel.isCompleted {
                        Text("\(viewModel.totalPixels) px")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                            .padding(5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                .shadow(color: Color.black.opacity(0.22), radius: 6, y: 2)
        } else {
            Label(L10n("scroll.hud.hint"), systemImage: "arrow.up.and.down")
                .font(.system(size: 11.5))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .dark(in: Capsule())
        }
    }
}

/// A round button in the selection button's dark style; the confirming one is the app icon's blue.
private struct RoundButton: View {
    let icon: String
    let tinted: Bool
    let help: String
    let action: () -> Void
    
    @State private var hovered = false
    
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .dark(in: Circle(), tint: tinted ? iconBlue : nil)
        .brightness(hovered ? 0.08 : 0)
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The app icon's blue.
private let iconBlue = Color(red: 0x5B / 255.0, green: 0x9B / 255.0, blue: 1)

private extension View {
    /// The dark surface of the selection button, round or a capsule, with white content; tint fills it instead.
    func dark<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        self.foregroundColor(.white)
            .background(shape.fill(tint ?? Color(white: 0.15).opacity(0.95)))
            .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.25), radius: 4, y: 1)
    }
}
