import AppKit
import SwiftUI
import Testing
@testable import Fontwell

@Suite("Motion tokens", .serialized)
@MainActor
struct MotionTests {
    @Test("Reduce Motion swaps travel for the short crossfade, or for nothing")
    func gating() {
        #expect(Motion.gated(Motion.panel, reduceMotion: false) == Motion.panel)
        #expect(Motion.gated(Motion.panel, reduceMotion: true) == Motion.reduced)
        #expect(Motion.gated(Motion.band, reduceMotion: true, fallback: nil) == nil)
    }

    @Observable final class Choice {
        var value = 0
    }

    /// Two strip pills in one group, the way the category chips and the details tabs are built:
    /// the real `StripPillStyle` and `.slidingSelection`.
    private struct Pills: View {
        @Bindable var choice: Choice
        @Namespace private var selection
        var body: some View {
            HStack(spacing: 2) {
                Button("Sans") { choice.value = 0 }.buttonStyle(StripPillStyle(isOn: choice.value == 0))
                Button("Serif") { choice.value = 1 }.buttonStyle(StripPillStyle(isOn: choice.value == 1))
            }
            .slidingSelection(in: selection, value: choice.value)
            .stripGroup()
            .fixedSize()
            .fontwellDesign()
        }
    }

    /// Draws the pills offscreen (nothing takes the pointer or focus), changes the selection
    /// with `changes` (each after `gap`), lets the slide settle and reports whether the accent
    /// capsule sits under the first or the second pill.
    private func settledPill(changes: [Int], gap: Duration) async throws -> (first: Bool, second: Bool) {
        let choice = Choice()
        let view = Pills(choice: choice)
        let size = NSHostingView(rootView: view).fittingSize
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        try await Task.sleep(for: .milliseconds(200))
        for value in changes {
            choice.value = value
            try await Task.sleep(for: gap)
        }
        // Longer than the select spring.
        try await Task.sleep(for: .milliseconds(700))
        hosting.layoutSubtreeIfNeeded()
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        func isAccent(atX x: CGFloat) throws -> Bool {
            let color = try #require(rep.colorAt(x: Int(x * scale), y: Int(size.height / 2 * scale))?.usingColorSpace(.sRGB))
            return BandRender.colourfulness(color) > 0.25
        }
        // Inside each end pill, clear of its rounded end and its text.
        let inset = GlassChromeMetrics.segmentInset + 6
        return (try isAccent(atX: inset), try isAccent(atX: size.width - inset))
    }

    @Test("At rest the accent capsule sits under the chosen pill")
    func atRest() async throws {
        let pill = try await settledPill(changes: [], gap: .milliseconds(10))
        #expect(pill.first)
        #expect(!pill.second)
    }

    @Test("The accent capsule slides to the new pill and stops there")
    func slideSettles() async throws {
        let pill = try await settledPill(changes: [1], gap: .milliseconds(10))
        #expect(!pill.first)
        #expect(pill.second)
    }

    @Test("A second click mid-slide turns it back, with one capsule and no leftovers")
    func interruptedSlide() async throws {
        let pill = try await settledPill(changes: [1, 0], gap: .milliseconds(60))
        #expect(pill.first)
        #expect(!pill.second)
    }

    @Test("Rapid clicks end on the last choice")
    func rapidClicks() async throws {
        let pill = try await settledPill(changes: [1, 0, 1, 0, 1], gap: .milliseconds(25))
        #expect(!pill.first)
        #expect(pill.second)
    }
}
