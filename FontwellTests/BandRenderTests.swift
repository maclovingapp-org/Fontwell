import AppKit
import SwiftUI
import Testing
@testable import Fontwell

/// The real band list (`FontBandsView`) drawn offscreen: the window is never shown, so nothing
/// takes the pointer, the keyboard or focus.
@MainActor
enum BandRender {
    /// Family names from the top of a real library sorted A to Z, with the categories Fontwell
    /// gives them: most have no category data, so they are "Other".
    static let families: [(name: String, category: FontCategory)] = [
        ("-OC Bartók", .other), ("a Alloy Ink", .other), ("a Auto Signature", .other),
        ("Abitare Sans", .sansSerif), ("Abygaer", .other), ("Academy Engraved LET", .other), ("Achilles", .other),
    ]

    struct Picture {
        var rep: NSBitmapImageRep
        var bandHeight: CGFloat
        /// From one band's top to the next: its height and the gap.
        /// Bands stack (21 Nov 2026): each covers the bottom 32 pt of the one above.
        var pitch: CGFloat { bandHeight - GlassChromeMetrics.bandOverlap }
        var bandCount: Int

        /// The band's own colour, taken at its left edge, clear of the text and the number.
        func bandColor(_ index: Int) throws -> NSColor {
            let scale = CGFloat(rep.pixelsWide) / rep.size.width
            // Bands are rounded and 4 pt apart (Liquid Glass, 21 Nov 2026): sample inside the
            // band, clear of its corner.
            // Clear of the next band's shadow and of the number's circle.
            let y = CGFloat(index) * pitch + pitch - 20
            let color = try #require(rep.colorAt(x: Int(12 * scale), y: Int(y * scale)))
            return try #require(color.usingColorSpace(.sRGB))
        }
    }

    /// Draws the list at the given width in Light or Dark. Each family is a stand-in face backed
    /// by a macOS font file, in a catalog of its own; no real library is touched.
    /// With `everyOtherOff`, every second family sits in a folder and is not active, so the list
    /// shows fonts that are on and fonts that are off.
    static func picture(dark: Bool, width: CGFloat = 1180, size: Double = 72, everyOtherOff: Bool = false, name: String = "bands", fonts: [(name: String, path: String, scripts: [String])] = [], sample: String = "") async throws -> Picture {
        let families = fonts.isEmpty ? families : fonts.map { (name: $0.name, category: FontCategory.sansSerif) }
        let root = try Fixtures.temporaryDirectory("bands")
        defer { Fixtures.remove(root) }
        let model = AppModel(paths: AppPaths(supportRoot: root))
        var delta = IndexDelta()
        var faces: [FontFace] = []
        for (index, family) in families.enumerated() {
            let url = URL(fileURLWithPath: fonts.isEmpty ? Fixtures.baseFonts[index % Fixtures.baseFonts.count] : fonts[index].path)
            let location: FontLocation = everyOtherOff && index % 2 == 1 ? .folder(UUID()) : .user
            var face = Fixtures.face(family: family.name, category: family.category, location: location, format: .trueType)
            face.fileURL = url
            if !fonts.isEmpty { face.scripts = fonts[index].scripts }
            let file = FontFile(id: face.fileID, url: url, location: location, format: .trueType, size: 1000, modified: Date(), sha256: nil, faceCount: 1, issue: nil)
            delta.files.append(file)
            delta.faces[file.id] = [face]
            faces.append(face)
        }
        model.catalog.apply(delta)

        let state = WorkspaceState()
        let context = QueryContext(catalog: CatalogSnapshot(version: 1, faces: faces, issueFiles: []), organization: OrganizationSnapshot(), activation: ActivationSnapshot())
        await state.runQuery(BrowserQuery(), context: context, key: 1)
        try #require(state.result.families.count == families.count)

        let metrics = BandMetrics(size: size)
        let height = (metrics.closedHeight - GlassChromeMetrics.bandOverlap) * CGFloat(families.count) + GlassChromeMetrics.bandOverlap + GlassChromeMetrics.bandGap
        let view = FontBandsView(state: state, expandFamilies: false, previewText: sample, size: size)
            .frame(width: width, height: height)
            .environment(model)
            .fontwellDesign()
        // Let the list lay out and the font previews load.
        let rep = try await bitmap(view, size: CGSize(width: width, height: height), dark: dark, settle: .milliseconds(1200))

        // `TEST_RUNNER_FONTWELL_RENDER_DIR=<folder>` on the xcodebuild line keeps the pictures.
        if let folder = ProcessInfo.processInfo.environment["FONTWELL_RENDER_DIR"], !folder.isEmpty,
           let png = rep.representation(using: .png, properties: [:]) {
            let url = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? png.write(to: url)
        }
        return Picture(rep: rep, bandHeight: metrics.closedHeight, bandCount: families.count)
    }

    /// Any view drawn offscreen in Light or Dark. The bitmap is in the display's colour space,
    /// so compare its colours only with colours drawn the same way, never with hex values.
    static func bitmap(_ view: some View, size: CGSize, dark: Bool, settle: Duration = .milliseconds(300)) async throws -> NSBitmapImageRep {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = hosting
        try await Task.sleep(for: settle)
        hosting.layoutSubtreeIfNeeded()
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep
    }

    static func difference(_ a: NSColor, _ b: NSColor) -> CGFloat {
        max(abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
    }

    /// How far a colour is from grey: 0 for a pure grey.
    static func colourfulness(_ color: NSColor) -> CGFloat {
        let parts = [color.redComponent, color.greenComponent, color.blueComponent]
        return (parts.max() ?? 0) - (parts.min() ?? 0)
    }
}

@Suite("Band list, drawn offscreen", .serialized)
@MainActor
struct BandRenderTests {
    @Test("No band in the list is grey, and no two neighbours share a colour", arguments: [false, true])
    func bandsAreColoured(dark: Bool) async throws {
        let picture = try await BandRender.picture(dark: dark)
        let colors = try (0..<picture.bandCount).map { try picture.bandColor($0) }
        for (index, color) in colors.enumerated() {
            #expect(BandRender.colourfulness(color) > 0.08, "Band \(index + 1) (\(BandRender.families[index].name)) has a colour, not a grey")
        }
        for index in 1..<colors.count {
            #expect(BandRender.difference(colors[index], colors[index - 1]) > 0.04, "Bands \(index) and \(index + 1) differ")
        }
    }
}
