import AppKit
import SwiftUI
import Testing
@testable import Fontwell

@Suite("Status pill")
@MainActor
struct StatusPillTests {
    // MARK: What the pill says

    @Test("One state for a style or a family")
    func statusFromStates() {
        #expect(FontStatus([.inactive]) == .off)
        #expect(FontStatus([.activeByFontwell]) == .active)
        #expect(FontStatus([.activeTemporarily]) == .activeUntilQuit)
        #expect(FontStatus([.activeExternally]) == .installed)
        #expect(FontStatus([.protectedSystem]) == .system)
        #expect(FontStatus([.conflict]) == .conflict)
        #expect(FontStatus([.unavailable]) == .missing)
        #expect(FontStatus([.unsupported]) == .previewOnly)
        #expect(FontStatus([]) == .off)
        // Every style on: Fontwell's own state wins over until quit, System and Installed.
        #expect(FontStatus([.activeTemporarily, .activeByFontwell]) == .active)
        #expect(FontStatus([.protectedSystem, .activeTemporarily]) == .activeUntilQuit)
        #expect(FontStatus([.activeExternally, .protectedSystem]) == .system)
        // Every style off: a name conflict shows before plain Off, Off before the rest.
        #expect(FontStatus([.inactive, .conflict, .inactive]) == .conflict)
        #expect(FontStatus([.unsupported, .inactive]) == .off)
        #expect(FontStatus([.unavailable, .unsupported]) == .previewOnly)
    }

    @Test("Some styles on and some off says how many")
    func partlyActive() {
        let status = FontStatus([.activeByFontwell, .inactive, .activeTemporarily, .inactive])
        #expect(status == .partlyActive(on: 2, of: 4))
        #expect(status.title == "2 of 4 active")
        #expect(status.isOn)
        #expect(status.mark == .halfDot)
        #expect(FontStatus([.activeExternally, .unsupported]) == .partlyActive(on: 1, of: 2))
    }

    @Test("Every state has its own word and mark; on and off never share a mark")
    func wordsAndMarks() {
        let all: [FontStatus] = [.active, .activeUntilQuit, .partlyActive(on: 2, of: 4), .installed, .system, .off, .conflict, .missing, .previewOnly]
        #expect(Set(all.map(\.title)).count == all.count)
        #expect(all.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
        let onMarks = Set(all.filter(\.isOn).map(\.mark))
        let offMarks = Set(all.filter { !$0.isOn }.map(\.mark))
        #expect(onMarks.isDisjoint(with: offMarks))
        #expect(all.filter(\.isOn) == [.active, .activeUntilQuit, .partlyActive(on: 2, of: 4), .installed, .system])
        #expect(FontStatus.off.title == "Off")
        #expect(FontStatus.active.title == "Active")
        #expect(FontStatus.active.mark == .dot)
        #expect(FontStatus.off.mark == .ring)
        // Installed and System are on but locked: Fontwell can't turn them off.
        #expect(all.filter(\.isLocked) == [.installed, .system])
    }

    // MARK: What a click does

    @Test("A click activates while anything is off, otherwise deactivates what Fontwell turned on")
    func toggle() {
        #expect(FontStatus.toggle(for: [.inactive]) == .activate)
        #expect(FontStatus.toggle(for: [.conflict]) == .activate)
        #expect(FontStatus.toggle(for: [.activeByFontwell]) == .deactivate)
        #expect(FontStatus.toggle(for: [.activeTemporarily]) == .deactivate)
        // Some styles on: the click turns the rest on.
        #expect(FontStatus.toggle(for: [.activeByFontwell, .inactive]) == .activate)
        // Nothing Fontwell can change: the pill is plain status.
        #expect(FontStatus.toggle(for: [.protectedSystem]) == nil)
        #expect(FontStatus.toggle(for: [.activeExternally]) == nil)
        #expect(FontStatus.toggle(for: [.unsupported]) == nil)
        #expect(FontStatus.toggle(for: [.unavailable]) == nil)
        #expect(FontStatus.toggle(for: []) == nil)
        // Fontwell's own styles can still be turned off beside ones it can't change.
        #expect(FontStatus.toggle(for: [.protectedSystem, .activeByFontwell]) == .deactivate)
    }

    @Test("Web fonts, macOS's own fonts and Adobe's are never switched by a click")
    func switchableFaces() {
        let folder = Fixtures.face(family: "Folder", location: .folder(UUID()))
        let system = Fixtures.face(family: "System", location: .system)
        let web = Fixtures.face(family: "Web", location: .folder(UUID()), format: .woff2)
        #expect(FontStatusPill.switchable([folder, system, web]).map(\.familyName) == ["Folder"])
    }

    @Test("The tooltip says what the state means and what a click does")
    func tooltip() {
        #expect(StatusPill.help(.off, toggle: .activate).hasSuffix("Click to activate."))
        #expect(StatusPill.help(.active, toggle: .deactivate).hasSuffix("Click to deactivate."))
        #expect(StatusPill.help(.system, toggle: nil) == FontStatus.system.detail)
    }

    // MARK: How it draws (offscreen; the window is never shown)

    /// Offscreen renders follow the window's Light or Dark appearance. Increase Contrast comes
    /// from the system setting, so it can't be rendered here: `tokenContrast` covers it.
    nonisolated private static let appearances: [(name: String, appearance: NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]

    /// Every band colour: the ten colours, in both tones.
    private static let bands: [Palette.BandTone] = (0..<Palette.bandColourCount).flatMap { index in
        [Palette.BandTone(index: index), Palette.BandTone(index: index, alternate: true)]
    }

    private static let cell = CGSize(width: 150, height: 64)

    /// One row per band colour: the Active pill, then the Off pill, each 20 pt in from the left
    /// of its cell and centred in its height.
    private func grid() -> some View {
        VStack(spacing: 0) {
            ForEach(Array(Self.bands.enumerated()), id: \.offset) { _, band in
                HStack(spacing: 0) {
                    ForEach([FontStatus.active, .off], id: \.title) { status in
                        StatusPill(status: status)
                            .padding(.leading, 20)
                            .frame(width: Self.cell.width, height: Self.cell.height, alignment: .leading)
                    }
                }
                .background(Palette.band(band))
            }
        }
        .fontwellDesign()
    }

    private func render<Content: View>(_ view: Content, appearance: NSAppearance.Name) throws -> NSBitmapImageRep {
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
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

    private func luminance(_ color: NSColor) -> CGFloat {
        func channel(_ value: CGFloat) -> CGFloat { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(color.redComponent) + 0.7152 * channel(color.greenComponent) + 0.0722 * channel(color.blueComponent)
    }

    /// WCAG contrast between two colours.
    private func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let (high, low) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (high + 0.05) / (low + 0.05)
    }

    private func difference(_ a: NSColor, _ b: NSColor) -> CGFloat {
        max(abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
    }

    @Test("On is a solid pill with a green dot and Off an empty outline, on every band colour, Light and Dark",
          arguments: ["light", "dark"])
    func pillOnEveryBand(appearanceName: String) throws {
        let appearance = try #require(Self.appearances.first { $0.name == appearanceName }).appearance
        let rep = try render(grid(), appearance: appearance)
        for (row, band) in Self.bands.enumerated() {
            let name = "colour \(band.index + 1)\(band.alternate ? " (second tone)" : ""), \(appearanceName)"
            let middle = (CGFloat(row) + 0.5) * Self.cell.height
            let bandColor = try color(rep, x: 6, y: middle)

            // Active: the pill starts at x 20; its dot is 9 pt wide from x 29.
            let fill = try color(rep, x: 25, y: middle)
            let dot = try color(rep, x: 33.5, y: middle)
            #expect(contrast(fill, bandColor) >= 3, "The Active pill stands out from the band: \(name)")
            #expect(contrast(dot, fill) >= 3, "The dot stands out from its pill: \(name)")
            #expect(dot.greenComponent > dot.redComponent + 0.15 && dot.greenComponent > dot.blueComponent + 0.1, "The Active dot is green: \(name)")

            // Off: no fill (the band shows through), and a ring you can see.
            let offStart = Self.cell.width + 20
            let inside = try color(rep, x: offStart + 5, y: middle)
            let ringCentre = try color(rep, x: offStart + 13.5, y: middle)
            #expect(difference(inside, bandColor) < 0.02, "The Off pill is empty: \(name)")
            #expect(difference(ringCentre, bandColor) < 0.02, "The Off mark is a ring, not a dot: \(name)")
            var strongest: CGFloat = 1
            for step in stride(from: CGFloat(9), through: 13, by: 0.25) {
                strongest = max(strongest, contrast(try color(rep, x: offStart + step, y: middle), bandColor))
            }
            #expect(strongest >= 3, "The Off ring stands out from the band: \(name)")
            #expect(difference(fill, inside) > 0.2, "Active and Off differ by fill, not only by colour: \(name)")
        }
    }

    /// A token as it resolves in an appearance.
    private func resolved(_ color: NSColor, in appearance: NSAppearance) throws -> NSColor {
        var result: NSColor?
        appearance.performAsCurrentDrawingAppearance { result = color.usingColorSpace(.sRGB) }
        return try #require(result)
    }

    /// A see-through colour as it looks on a background.
    private func blended(_ top: NSColor, over bottom: NSColor) -> NSColor {
        let alpha = top.alphaComponent
        return NSColor(srgbRed: top.redComponent * alpha + bottom.redComponent * (1 - alpha),
                       green: top.greenComponent * alpha + bottom.greenComponent * (1 - alpha),
                       blue: top.blueComponent * alpha + bottom.blueComponent * (1 - alpha), alpha: 1)
    }

    @Test("The pill's colours pass contrast on every band tone in Light, Dark and both Increase Contrast appearances",
          arguments: [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
    func tokenContrast(name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        let ink = try resolved(.fontwellInk, in: appearance)
        let onInk = try resolved(.fontwellOnInk, in: appearance)
        let green = try resolved(.fontwellGreenOnInk, in: appearance)
        let greenOnPaper = try resolved(.fontwellGreen, in: appearance)
        let line = try resolved(.fontwellStatusLine, in: appearance)
        // Inside the pill: the word and the green mark on ink (and on paper, on a selected row).
        #expect(contrast(onInk, ink) >= 4.5, "The word on an Active pill: \(name.rawValue)")
        #expect(contrast(green, ink) >= 3, "The green mark on an Active pill: \(name.rawValue)")
        #expect(contrast(greenOnPaper, onInk) >= 3, "The green mark on a selected row's pill: \(name.rawValue)")
        #expect(green.greenComponent > green.redComponent && green.greenComponent > green.blueComponent)
        for band in Self.bands {
            let tone = try resolved(.fontwellBandColour(band.index, alternate: band.alternate), in: appearance)
            let label = "colour \(band.index + 1)\(band.alternate ? " (second tone)" : ""), \(name.rawValue)"
            #expect(contrast(ink, tone) >= 4.5, "The Active pill, and the word Off, on the band: \(label)")
            #expect(contrast(blended(line, over: tone), tone) >= 3, "The Off pill's outline on the band: \(label)")
        }
    }

    @Test("On a selected list row (ink) the pill swaps to paper and stays readable")
    func pillOnInk() throws {
        for appearance in Self.appearances {
            let view = HStack(spacing: 0) {
                StatusPill(status: .active, onInk: true)
                    .padding(.leading, 20)
                    .frame(width: Self.cell.width, height: Self.cell.height, alignment: .leading)
            }
            .background(Palette.ink)
            .fontwellDesign()
            let rep = try render(view, appearance: appearance.appearance)
            let row = try color(rep, x: 6, y: 32)
            let fill = try color(rep, x: 25, y: 32)
            let dot = try color(rep, x: 33.5, y: 32)
            #expect(contrast(fill, row) >= 3, "The pill stands out from the ink row: \(appearance.name)")
            #expect(contrast(dot, fill) >= 3, "The dot stands out from its pill: \(appearance.name)")
        }
    }

    @Test("In the real band list a font that is on has a solid pill and one that is off an empty outline", arguments: [false, true])
    func pillInTheRealBandList(dark: Bool) async throws {
        // Seven bands at 1180 pt wide: bands 1, 3, 5, 7 are installed (on), 2, 4, 6 are off.
        let width: CGFloat = 1180
        let picture = try await BandRender.picture(dark: dark, width: width, everyOtherOff: true, name: "status-bands")
        // The side column is 420 pt wide and padded 16; the pill is the second line, about 33 to
        // 57 pt below the band's top.
        let pillLeft = width - 420 + 16
        for index in 0..<picture.bandCount {
            let middle = CGFloat(index) * picture.pitch + 45
            let band = try picture.bandColor(index)
            let inside = try color(picture.rep, x: pillLeft + 5, y: middle)
            if index % 2 == 0 {
                #expect(contrast(inside, band) >= 3, "Band \(index + 1) is on: a solid pill")
            } else {
                #expect(difference(inside, band) < 0.02, "Band \(index + 1) is off: an empty pill")
                var strongest: CGFloat = 1
                for step in stride(from: CGFloat(9), through: 13, by: 0.25) {
                    strongest = max(strongest, contrast(try color(picture.rep, x: pillLeft + step, y: middle), band))
                }
                #expect(strongest >= 3, "Band \(index + 1) is off: a ring before the word")
            }
        }
    }

    /// Writes review pictures of the real pill when `FONTWELL_RENDER_DIR` is set (pass it to
    /// xcodebuild as `TEST_RUNNER_FONTWELL_RENDER_DIR`): every state on every band colour, in
    /// Light and Dark.
    @Test("Review pictures", .enabled(if: ProcessInfo.processInfo.environment["FONTWELL_RENDER_DIR"] != nil))
    func reviewPictures() throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FONTWELL_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let states: [FontStatus] = [.active, .off, .partlyActive(on: 2, of: 4), .activeUntilQuit, .installed, .system, .conflict, .missing, .previewOnly]
        // The ten band colours, alternating first and second tone.
        let tones = (0..<Palette.bandColourCount).map { Palette.BandTone(index: $0, alternate: $0 % 2 == 1) }
        for appearance in Self.appearances {
            let view = VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(tones.enumerated()), id: \.offset) { _, tone in
                    HStack(alignment: .top, spacing: 14) {
                        // The band's side column as the list draws it: facts, the pill, the source.
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: "Serif · 4 styles").font(.fw(.small, .semibold)).lineLimit(1)
                            StatusPill(status: states[tone.alternate ? 1 : 0], toggle: .activate)
                            Text(verbatim: "Client Fonts").font(.fw(.small)).padding(.top, 2)
                        }
                        .frame(width: 150, alignment: .leading)
                        ForEach(states.filter { $0 != states[tone.alternate ? 1 : 0] }, id: \.title) { status in
                            StatusPill(status: status).padding(.top, 21)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 16)
                    .padding(.top, 12)
                    .frame(width: 1130, height: 84, alignment: .topLeading)
                    .foregroundStyle(Palette.ink)
                    .background(Palette.band(tone))
                }
                // A selected list row.
                HStack(spacing: 14) {
                    Text(verbatim: "Selected list row").font(.fw(.small, .semibold)).foregroundStyle(Palette.onInk).frame(width: 150, alignment: .leading)
                    ForEach(states, id: \.title) { StatusPill(status: $0, onInk: true) }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .frame(width: 1130, height: 44, alignment: .leading)
                .background(Palette.ink)
            }
            .fontwellDesign()
            let rep = try render(view, appearance: appearance.appearance)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("status-pill-\(appearance.name).png"))
        }
    }
}
