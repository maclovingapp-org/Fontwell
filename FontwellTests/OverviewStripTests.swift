import AppKit
import SwiftUI
import Testing
@testable import Fontwell

/// The window's top strip floats over the Overview as it does over the font lists (owner, 14 Nov
/// 2026): no bar of its own, the first band's white up to the window's top edge, and the other
/// bands scrolling under the pills. The window is drawn offscreen and never shown.
@Suite("Top strip over the Overview")
@MainActor
struct OverviewStripTests {
    @Test("The strip floats over the font lists, the Overview and Google Fonts, and keeps its bar elsewhere")
    func whereTheStripFloats() {
        let id = UUID()
        let floating: [SidebarItem] = [.overview, .google, .allFonts, .systemFonts, .active, .starred, .recents, .adobe, .library(id), .set(id), .folder(id, subpath: nil), .tag(id), .smartFilter(id), .appSet(id)]
        for scope in floating {
            #expect(BandsChromeMetrics.stripFloats(over: scope), "\(scope)")
            #expect(!BandsChromeMetrics.stripHasBar(scope: scope, showsGoTo: false, isSearchOpen: false), "\(scope)")
            // Go to covers the page, so the strip gets its bar back while it is open.
            #expect(BandsChromeMetrics.stripHasBar(scope: scope, showsGoTo: true, isSearchOpen: false), "\(scope)")
        }
        for scope: SidebarItem in [.icons, .smartFilters, .appSets] {
            #expect(!BandsChromeMetrics.stripFloats(over: scope), "\(scope)")
            #expect(BandsChromeMetrics.stripHasBar(scope: scope, showsGoTo: false, isSearchOpen: false), "\(scope)")
            // The search band takes the bar's place.
            #expect(!BandsChromeMetrics.stripHasBar(scope: scope, showsGoTo: false, isSearchOpen: true), "\(scope)")
        }
    }

    @Test("The Overview's white first band reaches the window's top edge under the strip", arguments: [false, true])
    func firstBandReachesTheTop(dark: Bool) throws {
        let window = try OverviewWindow(dark: dark)
        defer { window.close() }
        let rep = try window.snapshot(named: "overview-top")
        // The container starts 28 pt down, below the window buttons (Liquid Glass, 21 Nov 2026).
        let underStrip = try window.color(rep, x: 1000, y: 34)
        let inBand = try window.color(rep, x: 1000, y: 150)
        // The soft fade under the strip lightens the white a touch (0.013), so allow 0.02.
        #expect(difference(underStrip, inBand) < 0.02, "The strip has no bar: behind its pills is the first band")
        // (A soft fade of the container colour now sits under the glass, 21 Nov 2026, so the
        // check above, against the band itself, is the one that matters.)
        #expect(difference(underStrip, try window.rendered(.fontwellPaper)) > 0.02, "No paper bar behind the strip")
        // Right at the container's top edge too.
        #expect(difference(try window.color(rep, x: 200, y: 31), inBand) < 0.02)
    }

    @Test("Overview bands scroll under the floating strip", arguments: [false, true])
    func bandsScrollUnderTheStrip(dark: Bool) throws {
        let window = try OverviewWindow(dark: dark)
        defer { window.close() }
        // 44 pt of strip, then the 150 pt first band: 230 pt down, the category row is under the
        // strip, and its last segment ("Other") is at x 1000.
        let scrolled = try window.scrollOverview(by: 230)
        try #require(abs(scrolled - 230) < 1, "The page is tall enough to scroll")
        let rep = try window.snapshot(named: "overview-scrolled")
        let underStrip = try window.color(rep, x: 1000, y: 34)
        let midStrip = try window.color(rep, x: 1000, y: 60)
        let belowStrip = try window.color(rep, x: 1000, y: 108)
        // A soft fade of the container colour sits under the strip (21 Nov 2026): the band runs
        // on beneath it and shows more and more toward the strip's bottom edge. A solid bar would
        // be the same colour all the way down.
        #expect(difference(midStrip, belowStrip) < difference(underStrip, belowStrip), "A fade over the band, not a bar")
        #expect(difference(underStrip, midStrip) > 0.01, "The colour changes under the strip: the band shows through")
    }

    private func difference(_ a: NSColor, _ b: NSColor) -> CGFloat {
        max(abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
    }
}

/// The main window on the Overview with a made-up library, hosted in a window that is never
/// ordered front. Snapshots are also written as PNGs to the temporary directory, for review.
@MainActor
private struct OverviewWindow {
    static let size = NSSize(width: 1100, height: 640)
    /// Families per category, in the proportions of a real library.
    static let library: [(FontCategory, Int)] = [(.sansSerif, 425), (.serif, 134), (.symbol, 47), (.display, 43), (.script, 41), (.monospace, 29), (.blackletter, 1), (.other, 958)]

    let root: URL
    let model: AppModel
    let window: NSWindow
    let hosting: NSHostingView<AnyView>
    let appearance: NSAppearance
    let dark: Bool

    init(dark: Bool) throws {
        self.dark = dark
        root = try Fixtures.temporaryDirectory("overview-strip")
        model = AppModel(paths: AppPaths(supportRoot: root))
        var delta = IndexDelta()
        for (category, count) in Self.library {
            for index in 0..<count {
                let face = Fixtures.face(family: "\(category.rawValue) \(index)", category: category)
                delta.files.append(FontFile(id: face.fileID, url: face.fileURL, location: face.location, format: face.format, size: face.fileSize, modified: face.dateModified, sha256: nil, faceCount: 1, issue: nil))
                delta.faces[face.fileID] = [face]
            }
        }
        model.catalog.apply(delta)

        appearance = try #require(NSAppearance(named: dark ? .darkAqua : .aqua))
        let view = WorkspaceView()
            .fwOverlayHost()
            .fontwellDesign()
            .environment(model)
            .defaultAppStorage(.fontwell)
            .frame(width: Self.size.width, height: Self.size.height)
        hosting = NSHostingView(rootView: AnyView(view))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = hosting
        settle()
    }

    func close() {
        window.contentView = nil
        window.close()
        Fixtures.remove(root)
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        hosting.layoutSubtreeIfNeeded()
    }

    /// Scrolls the Overview down and returns how far it moved.
    func scrollOverview(by distance: CGFloat) throws -> CGFloat {
        let scrollView = try #require(scrollViews(in: hosting).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
        let clip = scrollView.contentView
        let start = clip.bounds.origin
        clip.scroll(to: NSPoint(x: start.x, y: start.y + distance))
        scrollView.reflectScrolledClipView(clip)
        settle()
        return clip.bounds.origin.y - start.y
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews(in: $0) }
    }

    func snapshot(named name: String) throws -> NSBitmapImageRep {
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FontwellTests-OverviewStrip", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        return rep
    }

    /// The colour at a point of the window (points from the top left).
    func color(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> NSColor {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        let color = try #require(rep.colorAt(x: Int(x * scale), y: Int(y * scale)))
        return try #require(color.usingColorSpace(.sRGB))
    }

    /// A design token's colour as a snapshot shows it in this window's appearance. Snapshots are
    /// drawn in the display's colour profile, so tokens are compared after the same trip.
    func rendered(_ token: NSColor) throws -> NSColor {
        let swatch = NSHostingView(rootView: Color(nsColor: token).frame(width: 20, height: 20))
        let swatchWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 20, height: 20), styleMask: [.borderless], backing: .buffered, defer: false)
        swatchWindow.isReleasedWhenClosed = false
        swatchWindow.appearance = appearance
        swatchWindow.contentView = swatch
        defer { swatchWindow.contentView = nil; swatchWindow.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        swatch.layoutSubtreeIfNeeded()
        let rep = try #require(swatch.bitmapImageRepForCachingDisplay(in: swatch.bounds))
        swatch.cacheDisplay(in: swatch.bounds, to: rep)
        return try color(rep, x: 10, y: 10)
    }
}
