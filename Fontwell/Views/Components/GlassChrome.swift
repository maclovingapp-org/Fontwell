import AppKit
import SwiftUI

// Liquid Glass chrome (owner decision, 21 Nov 2026): the same Bands layout, in the Macloving
// window profile with real Liquid Glass controls. The approved mockup is
// <https://claude.ai/artifact/E7KYxWauYauGiNi2UJz4Bq>.
//
// - Edge to edge (owner, 22 Nov 2026): no frame, margins or title strip around the content; the
//   bands fill the window to its corners and the window buttons float over the top strip.
// - The top strip and the bottom bar float over the bands, 14 pt from the window's edges.
// - The sample text in every band stack drifts a little slower than its band (`bandParallax`).
// - Controls are glass capsules, 36 pt in the strip and 48 pt in the bottom bar. Related
//   controls share one capsule; inside it the selected segment is an accent capsule inset 3 pt.
// - Selection and the one prominent action use the system accent colour.

enum GlassChromeMetrics {
    /// Room on the left of the top strip for the window's close, minimise and zoom buttons,
    /// which float over it now the window has no title strip (owner, 22 Nov 2026).
    /// The close button sits as far from the left edge as from the top, so the three buttons are
    /// balanced in the corner (owner, 25 Nov 2026); the strip's first group starts 14 pt after
    /// the zoom button.
    static let windowButtonsInset: CGFloat = 100
    /// Bands are rounded (owner, 21 Nov 2026) and run from window edge to window edge, with no
    /// side inset (owner, 22 Nov 2026).
    static let bandRadius: CGFloat = 12
    /// Room under the last band in a stack.
    static let bandGap: CGFloat = 4
    /// Bands stack like cards (owner, 21 Nov 2026): each is drawn this far over the bottom of
    /// the band above it, with no gap between them.
    static let bandOverlap: CGFloat = 32
    /// Spacing for a stack of bands.
    static let bandSpacing: CGFloat = -bandOverlap
    /// Closed bands are this much taller, so they show about as much sample as before.
    static let bandStackExtra: CGFloat = 20

    /// A band's rounded shape.
    static var bandShape: RoundedRectangle { RoundedRectangle(cornerRadius: bandRadius, style: .continuous) }
    /// Distance from the window's edges to the floating bars.
    static let barInset: CGFloat = 14
    /// The chrome's glass: plain regular Liquid Glass, which keeps its own legibility over the
    /// content (a neutral tint made it read as a flat white fill; owner, 21 Nov 2026).
    static let barGlass = Glass.regular
    /// Height of a strip control or group.
    static let control: CGFloat = 36
    /// Height of a bottom-bar control or group.
    static let bottomControl: CGFloat = 48
    /// Gap between a group's edge and its selected segment.
    static let segmentInset: CGFloat = 3
    /// Space between neighbouring groups.
    static let groupSpacing: CGFloat = 10
}

/// The frame colour around the container: the window background macOS draws for a Tahoe window.
extension Palette {
    static let frame = Color(nsColor: .windowBackgroundColor)
    /// The opaque container the bands sit in.
    static let container = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.118, alpha: 1) : .white
    })
}

private struct StripGroupKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether a strip pill sits inside a shared glass capsule (`.stripGroup()`), where it draws
    /// only its selection and hover instead of its own glass.
    var isInStripGroup: Bool {
        get { self[StripGroupKey.self] }
        set { self[StripGroupKey.self] = newValue }
    }
}

extension View {
    /// The window profile: the opaque container fills the whole window, edge to edge.
    func glassWindowContainer() -> some View {
        modifier(GlassWindowContainer())
    }

    /// Related strip controls in one glass capsule, `height` tall, with the selected segment
    /// inset 3 pt from its edge.
    func stripGroup(height: CGFloat = GlassChromeMetrics.control) -> some View {
        self
            .environment(\.isInStripGroup, true)
            .padding(GlassChromeMetrics.segmentInset)
            .frame(height: height)
            .glassEffect(GlassChromeMetrics.barGlass, in: Capsule())
    }

    /// A single control's glass capsule or circle in the chrome.
    func chromeGlass<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        glassEffect((tint.map { Glass.regular.tint($0) } ?? GlassChromeMetrics.barGlass).interactive(), in: shape)
    }
}

private struct GlassWindowContainer: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Palette.container)
            // The content measures from the window's top edge itself (the strip leaves room for
            // the window buttons), so it ignores the title bar's safe area; nothing inside may
            // ignore it again. The window clips it to its own rounded corners.
            .ignoresSafeArea()
            .background(WindowButtonsPlacement())
            .containerBackground(Palette.container, for: .window)
    }
}

/// Centres the window's close, minimise and zoom buttons on the top strip's controls (14 pt
/// from the top, 36 pt high), now that the window has no title strip of its own. The title bar
/// area grows to the strip's height and the buttons move to its middle, as Electron's
/// `trafficLightPosition` does. AppKit lays the title bar out again on resizes, full screen and
/// key changes, so the placement is applied again after each of them.
private struct WindowButtonsPlacement: NSViewRepresentable {
    func makeNSView(context: Context) -> PlacementView { PlacementView() }
    func updateNSView(_ view: PlacementView, context: Context) { view.place() }

    final class PlacementView: NSView {
        private var observers: [NSObjectProtocol] = []
        /// The buttons' centre, from the window's top edge.
        static let centre = GlassChromeMetrics.barInset + GlassChromeMetrics.control / 2

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Leaving the window (closing it) removes the observers.
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                              NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification,
                                              NSWindow.didResignKeyNotification, NSWindow.didBecomeMainNotification]
            for name in names {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                })
            }
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        override func layout() {
            super.layout()
            place()
        }

        func place() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let titlebar = close.superview, let container = titlebar.superview else { return }
            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
            let height = (Self.centre * 2).rounded()
            let frame = NSRect(x: 0, y: window.frame.height - height, width: container.frame.width, height: height)
            if container.frame != frame { container.frame = frame }
            // Same distance from the left edge as from the top (centre to edge), keeping the
            // system's spacing between the three buttons.
            let spacing = buttons.count > 1 ? buttons[1].frame.minX - buttons[0].frame.minX : 20
            for (index, button) in buttons.enumerated() {
                let x = (Self.centre - button.frame.width / 2 + CGFloat(index) * spacing).rounded()
                let y = ((height - button.frame.height) / 2).rounded()
                if button.frame.origin != NSPoint(x: x, y: y) { button.setFrameOrigin(NSPoint(x: x, y: y)) }
            }
        }
    }
}

/// A soft fade of the container colour under a floating bar, so the busy text scrolling beneath
/// the glass is calmer. Only where controls float over content; it ignores the pointer.
struct ScrollEdgeFade: View {
    enum Edge { case top, bottom }
    var edge: Edge
    var height: CGFloat

    var body: some View {
        LinearGradient(stops: [.init(color: Palette.container.opacity(0.9), location: 0),
                               .init(color: Palette.container.opacity(0.6), location: 0.55),
                               .init(color: Palette.container.opacity(0), location: 1)],
                       startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Parallax for a band's sample (owner, 22 Nov 2026): as the stack scrolls, the type moves a
    /// little slower than its band, so it seems to sit deeper than the card. `rate` is how much
    /// of the band's distance from the middle of the view the content lags by, up to `limit`.
    /// It runs in the render pass (`visualEffect`), so scrolling never redraws a band; Reduce
    /// Motion turns it off.
    func bandParallax(_ rate: CGFloat = 0.03, limit: CGFloat = 10) -> some View {
        modifier(BandParallax(rate: rate, limit: limit))
    }
}

private struct BandParallax: ViewModifier {
    var rate: CGFloat
    var limit: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let rate = reduceMotion ? 0 : rate
        let limit = limit
        content.visualEffect { effect, proxy in
            let viewport = proxy.bounds(of: .scrollView(axis: .vertical))?.height ?? 0
            let midY = proxy.frame(in: .scrollView(axis: .vertical)).midY
            let shift = viewport > 0 ? (viewport / 2 - midY) * rate : 0
            return effect.offset(y: min(max(shift, -limit), limit))
        }
    }
}

/// A band's fill in the stack (owner, 21 Nov 2026): its colour in the rounded shape, a glass
/// edge (a thin specular highlight along the top curve) and a soft shadow onto the band above.
/// The open band lifts: a deeper shadow. Colours stay solid so samples stay crisp; only the
/// shape is shadowed, never the text.
///
/// Performance (21 Nov 2026): the shadow is a short gradient drawn above the band's top edge,
/// not a blurred `.shadow`. A blur per band cost an offscreen pass for every visible band on
/// every frame (66% of CPU in the scroll benchmark); the gradient looks the same along the
/// straight edge and costs a plain fill.
struct StackedBandBackground: View {
    var fill: Color
    var extraTop: CGFloat = 0
    var isLifted = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = GlassChromeMetrics.bandShape
        let depth: CGFloat = isLifted ? 22 : 12
        let strength = isLifted ? 0.22 : (colorScheme == .dark ? 0.32 : 0.11)
        shape.fill(fill)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(stops: [.init(color: .white.opacity(colorScheme == .dark ? 0.32 : 0.7), location: 0),
                                           .init(color: .white.opacity(0), location: 0.18)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            }
            // The soft shadow onto the band above: dark at the edge, fading upward, inset by
            // the corner radius so it follows the rounded top.
            .background(alignment: .top) {
                LinearGradient(stops: [.init(color: .black.opacity(strength), location: 0),
                                       .init(color: .black.opacity(strength * 0.35), location: 0.4),
                                       .init(color: .black.opacity(0), location: 1)],
                               startPoint: .bottom, endPoint: .top)
                    .frame(height: depth)
                    .padding(.horizontal, GlassChromeMetrics.bandRadius * 0.6)
                    .offset(y: -depth + GlassChromeMetrics.bandRadius * 0.5)
                    .allowsHitTesting(false)
            }
            .padding(.top, -extraTop)
    }
}
