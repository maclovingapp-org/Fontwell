import SwiftUI

/// Fontwell's motion tokens (21 Nov 2026). Every app-authored animation uses one of these, so the
/// same interaction moves the same way everywhere. The house feel is SwiftUI's `.snappy` spring:
/// brisk, a hint of settle, no visible bounce, and it retargets from wherever it is when a
/// second click interrupts it. Nothing here is driven by momentum, so nothing bounces more.
///
/// Reduce Motion: travel (slides, growing glass, opening bands) is replaced by a short
/// crossfade or dropped, through `Motion.gated(_:reduceMotion:)`. Colour-only motion (hover,
/// press) stays: it carries no movement.
enum Motion {
    /// Hover fills and highlights fading in and out. Press feedback stays instant on mouse-down.
    static let hover = Animation.easeOut(duration: 0.12)
    /// A selection moving between segments: category chips, places, the details tabs.
    static let select = Animation.snappy(duration: 0.28)
    /// Chrome and floating panels changing: the search band, Go to, the filter and activity
    /// panels, a glass group growing when a control joins it.
    static let panel = Animation.snappy(duration: 0.24)
    /// Fontwell sheets and dialogs over the dimmed window.
    static let sheet = Animation.snappy(duration: 0.22)
    /// A band opening as another closes.
    static let band = Animation.snappy(duration: 0.26)
    /// Scrolling a band or style into view.
    static let scroll = Animation.snappy(duration: 0.2)
    /// Small reveals: disclosure groups, the expanded grid row.
    static let reveal = Animation.snappy(duration: 0.18)
    /// A switch's knob crossing its track.
    static let toggle = Animation.snappy(duration: 0.22)
    /// The scrubber's marker and counter following play and the arrow keys.
    static let scrub = Animation.snappy(duration: 0.2)
    /// What a moving animation becomes with Reduce Motion: a short, flat crossfade.
    static let reduced = Animation.easeInOut(duration: 0.15)

    /// `animation`, or with Reduce Motion the short crossfade (`fallback`, `nil` for none).
    static func gated(_ animation: Animation, reduceMotion: Bool, fallback: Animation? = reduced) -> Animation? {
        reduceMotion ? fallback : animation
    }

    /// Runs `body` in `animation`, gated on Reduce Motion (read from AppKit, for call sites
    /// outside a view).
    @MainActor
    static func withGated<Result>(_ animation: Animation, fallback: Animation? = reduced, _ body: () throws -> Result) rethrows -> Result {
        try withAnimation(gated(animation, reduceMotion: systemReduceMotion, fallback: fallback), body)
    }

    /// The system Reduce Motion setting, for AppKit code and call sites without an environment.
    @MainActor
    static var systemReduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

// MARK: - Sliding selection

private struct SelectionNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// The namespace a group's selected segment slides in (`.slidingSelection(in:)`); `nil`
    /// draws each segment's selection in place.
    var selectionNamespace: Namespace.ID? {
        get { self[SelectionNamespaceKey.self] }
        set { self[SelectionNamespaceKey.self] = newValue }
    }
}

extension View {
    /// Lets the one selected segment in this group slide from the old segment to the new one
    /// when `value` changes, instead of disappearing from one and appearing on the other. Pass
    /// `isEnabled: false` while more than one segment can be on (the slide needs one source).
    /// With Reduce Motion the selection crossfades in place.
    func slidingSelection<V: Equatable>(in namespace: Namespace.ID, value: V, isEnabled: Bool = true) -> some View {
        modifier(SlidingSelection(namespace: namespace, value: value, isEnabled: isEnabled))
    }

    /// The selected segment's background, matched across the group when it slides.
    func selectionGeometry(_ namespace: Namespace.ID?, fallback: Namespace.ID) -> some View {
        matchedGeometryEffect(id: SelectionGeometryID.selection, in: namespace ?? fallback)
    }
}

private enum SelectionGeometryID: Hashable { case selection }

private struct SlidingSelection<V: Equatable>: ViewModifier {
    var namespace: Namespace.ID
    var value: V
    var isEnabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .environment(\.selectionNamespace, isEnabled && !reduceMotion ? namespace : nil)
            .animation(Motion.gated(Motion.select, reduceMotion: reduceMotion), value: value)
    }
}
