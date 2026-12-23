import AppKit
import SwiftUI
import Testing
@testable import Fontwell

/// A headless benchmark of the band list (21 Nov 2026): 600 families with real font files, in an
/// offscreen window that is never shown. It scrolls the list and opens bands one after another,
/// forcing layout and drawing at each step, and reports the times. The budgets are generous, to
/// catch big regressions rather than to judge frame pacing (that needs Instruments on screen).
///
/// `TEST_RUNNER_FONTWELL_PERF_LOG=<file>` on the xcodebuild line appends the numbers to a file.
@Suite("Band list performance", .serialized)
@MainActor
struct BandScrollPerformanceTests {
    static let familyCount = 600
    static let size = CGSize(width: 1180, height: 800)

    private struct Harness {
        var model: AppModel
        var state: WorkspaceState
        var window: NSWindow
        var hosting: NSView
        var root: URL

        func close() {
            window.contentView = nil
            window.close()
            Fixtures.remove(root)
        }
    }

    private func makeHarness() async throws -> Harness {
        let root = try Fixtures.temporaryDirectory("band-perf")
        let model = AppModel(paths: AppPaths(supportRoot: root))
        var delta = IndexDelta()
        var faces: [FontFace] = []
        let categories: [FontCategory] = [.sansSerif, .serif, .display, .script, .monospace]
        for index in 0..<Self.familyCount {
            let url = URL(fileURLWithPath: Fixtures.baseFonts[index % Fixtures.baseFonts.count])
            var face = Fixtures.face(family: String(format: "Family %04d", index), category: categories[index % categories.count], location: .user, format: .trueType)
            face.fileURL = url
            let file = FontFile(id: face.fileID, url: url, location: .user, format: .trueType, size: 1000, modified: Date(), sha256: nil, faceCount: 1, issue: nil)
            delta.files.append(file)
            delta.faces[file.id] = [face]
            faces.append(face)
        }
        model.catalog.apply(delta)

        let state = WorkspaceState()
        let context = QueryContext(catalog: CatalogSnapshot(version: 1, faces: faces, issueFiles: []), organization: OrganizationSnapshot(), activation: ActivationSnapshot())
        await state.runQuery(BrowserQuery(), context: context, key: 1)
        try #require(state.result.families.count == Self.familyCount)

        let view = FontBandsView(state: state, expandFamilies: false, previewText: "", size: 72)
            .frame(width: Self.size.width, height: Self.size.height)
            .environment(model)
            .fontwellDesign()
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: Self.size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        try await Task.sleep(for: .seconds(1))
        hosting.layoutSubtreeIfNeeded()
        return Harness(model: model, state: state, window: window, hosting: hosting, root: root)
    }

    /// Lays out and draws the whole view once, as a frame would.
    private func drawFrame(_ hosting: NSView) {
        hosting.layoutSubtreeIfNeeded()
        if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
        }
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for subview in view.subviews { if let found = scrollView(in: subview) { return found } }
        return nil
    }

    private func report(_ line: String) {
        print("[perf] " + line)
        if let path = ProcessInfo.processInfo.environment["FONTWELL_PERF_LOG"], !path.isEmpty,
           let data = (line + "\n").data(using: .utf8) {
            if let handle = FileHandle(forWritingAtPath: path) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                FileManager.default.createFile(atPath: path, contents: data)
            }
        }
    }

    private func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    @Test("Scrolling 600 bands: every step lays out and draws quickly")
    func scrolling() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let scroll = try #require(scrollView(in: harness.hosting))
        let clip = scroll.contentView
        let clock = ContinuousClock()
        var steps: [Double] = []
        // 120 steps of 90 pt: about 10,800 pt, some 115 bands.
        for step in 1...120 {
            let start = clock.now
            clip.scroll(to: NSPoint(x: 0, y: CGFloat(step) * 90))
            scroll.reflectScrolledClipView(clip)
            drawFrame(harness.hosting)
            steps.append(milliseconds(clock.now - start))
        }
        let sorted = steps.sorted()
        let mean = steps.reduce(0, +) / Double(steps.count)
        let p95 = sorted[Int(Double(sorted.count) * 0.95)]
        report(String(format: "scroll: mean %.2f ms, p95 %.2f ms, max %.2f ms over %d steps", mean, p95, sorted.last ?? 0, steps.count))
        #expect(clip.bounds.origin.y > 5000, "The list scrolled")
        // Offscreen, a step is mostly CPU rasterising the whole view (about 75 ms in Debug on an
        // M5 after the blur-free shadows; 465 ms with a blurred shadow per band). The budget
        // catches a return of per-band blurs or other big regressions.
        #expect(mean < 150, "Average scroll step (layout and draw) stays well under the budget")
    }

    @Test("Opening bands one after another: each open lays out and draws quickly")
    func openingBands() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let layout = harness.state.bandLayout(catalog: harness.model.catalog, expandFamilies: false)
        try #require(layout.ordered.count == Self.familyCount)
        let clock = ContinuousClock()
        var steps: [Double] = []
        for index in 0..<40 {
            let start = clock.now
            harness.state.jump(to: layout.ordered[index])
            await Task.yield()
            drawFrame(harness.hosting)
            steps.append(milliseconds(clock.now - start))
        }
        let sorted = steps.sorted()
        let mean = steps.reduce(0, +) / Double(steps.count)
        report(String(format: "open: mean %.2f ms, p95 %.2f ms, max %.2f ms over %d opens", mean, sorted[Int(Double(sorted.count) * 0.95)], sorted.last ?? 0, steps.count))
        // About 87 ms in Debug after the blur-free shadows (523 ms before).
        #expect(mean < 170, "Average band open (layout and draw) stays well under the budget")
    }

    /// Draws, then counts the bands that redraw their body after `change`.
    private func redraws(_ harness: Harness, after change: () -> Void) async -> Int {
        drawFrame(harness.hosting)
        await Task.yield()
        drawFrame(harness.hosting)
        BandRenderCounter.count = 0
        change()
        await Task.yield()
        drawFrame(harness.hosting)
        await Task.yield()
        drawFrame(harness.hosting)
        return BandRenderCounter.count
    }

    @Test("Starring one font redraws only its band, not every visible band")
    func starRedrawsOneBand() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let family = try #require(harness.state.result.families.dropFirst(2).first)
        let keys = harness.model.catalog.faces(in: family).map(\.metadataKey)
        let count = await redraws(harness) { harness.model.organization.toggleFavorite(keys) }
        report("star: \(count) band redraws")
        #expect(count >= 1, "The starred band redraws")
        #expect(count <= 2, "Only the starred band redraws (was every visible band: 7 here)")
    }

    @Test("Moving the selection redraws only the bands it leaves and reaches")
    func selectionRedrawsTwoBands() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let layout = harness.state.bandLayout(catalog: harness.model.catalog, expandFamilies: false)
        harness.state.selection = [layout.ordered[1]]
        let count = await redraws(harness) { harness.state.selection = [layout.ordered[3]] }
        report("selection: \(count) band redraws")
        #expect(count >= 2, "The old and the new selected band redraw")
        #expect(count <= 3, "Bands outside the change don't redraw (was every visible band: 6 here)")
    }

    @Test("The band layout for 600 families builds quickly")
    func layoutBuild() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let clock = ContinuousClock()
        let start = clock.now
        for _ in 0..<50 { _ = harness.state.bandLayout(catalog: harness.model.catalog, expandFamilies: false) }
        let each = milliseconds(clock.now - start) / 50
        report(String(format: "bandLayout: %.3f ms per call", each))
        #expect(each < 20)
    }
}
