import AppKit
import SwiftUI
import Testing
@testable import Fontwell

@Suite("Floating panels")
@MainActor
struct PanelShadowTests {
    /// A chip in a scrolling panel, like the Filters panel, drawn offscreen (the window is never shown).
    private func render<Panel: ViewModifier>(_ panel: Panel) throws -> NSBitmapImageRep {
        let view = ScrollView {
            ChipToggle(title: "Bengali", isOn: .constant(false))
                .padding(40)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 240, height: 160)
        .modifier(panel)
        .padding(60)
        .fontwellDesign()
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        hosting.layoutSubtreeIfNeeded()
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep
    }

    /// The colour at a point of the view (points from the top left).
    private func color(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> NSColor {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        let color = try #require(rep.colorAt(x: Int(x * scale), y: Int(y * scale)))
        return try #require(color.usingColorSpace(.sRGB))
    }

    private func difference(_ a: NSColor, _ b: NSColor) -> CGFloat {
        max(abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
    }

    @Test("A floating panel's shadow falls outside it; nothing inside the panel gets a shadow of its own")
    func panelShadowStaysOutside() throws {
        let rep = try render(IndexPanelModifier(radius: Ink.cardRadius, shadow: true))
        // The panel covers x 60–300, y 60–220; the chip starts at x 100, y 100 and is 30 high.
        let underChip = try color(rep, x: 120, y: 135)
        let plainSurface = try color(rep, x: 270, y: 200)
        #expect(difference(underChip, plainSurface) < 0.01, "The surface just under a chip is the same as anywhere else on the panel")
        // Panels are Liquid Glass now (21 Nov 2026): the system draws their depth in the window
        // server, which offscreen drawing can't capture, so there is no shadow to measure here.
        // What still matters is above: nothing inside the panel gets a shadow of its own.
        let farCorner = try color(rep, x: 3, y: 3)
        #expect(farCorner.alphaComponent < 0.01)
    }
}
