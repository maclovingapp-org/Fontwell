import AppKit
import SwiftUI
import Testing
@testable import Fontwell

/// Band colours (owner decision, 14 Nov 2026): every font band takes one of ten colours from its
/// family's name. Colour no longer means category, and no band is grey.
@Suite("Band colours")
@MainActor
struct BandColourTests {
    private static let light: UInt32 = 0x111111
    private static let dark: UInt32 = 0xF3EFE6

    private static func channels(_ hex: UInt32) -> [Double] {
        [Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255]
    }

    /// WCAG relative luminance.
    private static func luminance(_ hex: UInt32) -> Double {
        let linear = channels(hex).map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (high, low) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (high + 0.05) / (low + 0.05)
    }

    private static func saturation(_ hex: UInt32) -> Double {
        let parts = channels(hex)
        let top = parts.max() ?? 0
        return top == 0 ? 0 : (top - (parts.min() ?? 0)) / top
    }

    @Test("There are ten band colours, all different")
    func tenColours() {
        let tones = NSColor.fontwellBandColourTones
        #expect(tones.count == 10)
        #expect(Palette.bandColourCount == 10)
        #expect(Set(tones.map(\.0)).count == 10)
        #expect(Set(tones.map(\.2)).count == 10)
    }

    @Test("Ink passes WCAG AA (4.5:1) on every band colour and second tone, in Light and Dark")
    func inkContrast() {
        for (index, tones) in NSColor.fontwellBandColourTones.enumerated() {
            #expect(Self.contrast(Self.light, tones.0) >= 4.5, "Light, colour \(index)")
            #expect(Self.contrast(Self.light, tones.1) >= 4.5, "Light, colour \(index), second tone")
            #expect(Self.contrast(Self.dark, tones.2) >= 4.5, "Dark, colour \(index)")
            #expect(Self.contrast(Self.dark, tones.3) >= 4.5, "Dark, colour \(index), second tone")
        }
    }

    @Test("No band colour is a grey or a taupe")
    func noGrey() {
        for (index, tones) in NSColor.fontwellBandColourTones.enumerated() {
            #expect(Self.saturation(tones.0) > 0.2, "Light, colour \(index)")
            #expect(Self.saturation(tones.1) > 0.12, "Light, colour \(index), second tone")
            #expect(Self.saturation(tones.2) > 0.3, "Dark, colour \(index)")
            #expect(Self.saturation(tones.3) > 0.3, "Dark, colour \(index), second tone")
        }
    }

    @Test("A font keeps its colour: it comes from the family name alone")
    func stableByName() {
        // Pinned, so a change to the hash (which would recolour everyone's library) is noticed.
        #expect(Palette.bandColourIndex(for: "-OC Bartók") == 2)
        #expect(Palette.bandColourIndex(for: "A Alloy Ink") == 8)
        #expect(Palette.bandColourIndex(for: "A Auto Signature") == 2)
        #expect(Palette.bandColourIndex(for: "Abitare Sans") == 3)
        #expect(Palette.bandColourIndex(for: "Abygaer") == 7)
        #expect(Palette.bandColourIndex(for: "Helvetica Neue") == 5)
        #expect(Palette.bandColourIndex(for: "") < Palette.bandColourCount)
        // Case and accents don't change the family, so they don't change the colour.
        #expect(Palette.bandColourIndex(for: "ABITARE SANS") == 3)
        #expect(Palette.bandColourIndex(for: "-oc bartok") == 2)
        // The same in any list, whatever is around it, unless the band above has that colour.
        let alone = Palette.bandTones(names: ["Abygaer"])
        let sorted = Palette.bandTones(names: ["A Alloy Ink", "Abygaer", "Helvetica Neue"])
        #expect(alone[0] == sorted[1])
        #expect(alone[0] == Palette.BandTone(index: 7))
    }

    @Test("Every colour is used about as often, even for names that differ only at the end")
    func spreadsOverThePalette() {
        let names = (0..<2000).map { "Family \($0)" }
        var counts = [Int](repeating: 0, count: Palette.bandColourCount)
        for name in names { counts[Palette.bandColourIndex(for: name)] += 1 }
        // Each of the ten colours gets between 7.5% and 12.5% of 2,000 families.
        for (index, count) in counts.enumerated() { #expect((150...250).contains(count), "Colour \(index): \(count)") }
    }

    @Test("Two neighbours never look the same")
    func neighboursDiffer() {
        let names = (0..<3000).map { "Family \($0 % 1500)" }.sorted()
        let tones = Palette.bandTones(names: names)
        #expect(tones.count == names.count)
        for index in 1..<tones.count { #expect(tones[index] != tones[index - 1]) }
        // A band whose own colour matches the band above moves to the next colour.
        #expect(Palette.bandColourIndex(for: "Georgia") == Palette.bandColourIndex(for: "Inter"))
        let clash = Palette.bandTones(names: ["Georgia", "Inter"])
        #expect(clash == [Palette.BandTone(index: 0), Palette.BandTone(index: 1)])
        // The last colour wraps round to the first.
        #expect(Palette.bandColourIndex(for: "Menlo") == 9)
        #expect(Palette.bandTones(names: ["Menlo", "Futura"]) == [Palette.BandTone(index: 9), Palette.BandTone(index: 0)])
    }

    @Test("Styles of one family in a row keep the family's colour and switch tone")
    func stylesOfOneFamily() {
        let tones = Palette.bandTones(names: ["Abygaer", "Abygaer", "Abygaer", "A Alloy Ink", "A Alloy Ink"])
        #expect(tones == [
            Palette.BandTone(index: 7), Palette.BandTone(index: 7, alternate: true), Palette.BandTone(index: 7),
            Palette.BandTone(index: 8), Palette.BandTone(index: 8, alternate: true),
        ])
    }

    @Test("The index wraps, so any number gives a colour")
    func indexWraps() {
        #expect(Palette.band(Palette.BandTone(index: 12)) == Palette.band(Palette.BandTone(index: 2)))
        #expect(Palette.band(Palette.BandTone(index: -1)) == Palette.band(Palette.BandTone(index: 9)))
        #expect(Palette.bandColour(for: "Abygaer") == Palette.band(Palette.BandTone(index: 7)))
        #expect(Palette.bandColour(for: "Abygaer", alternate: true) == Palette.band(Palette.BandTone(index: 7, alternate: true)))
    }

    @Test("The band list draws each family in its own band colour", .serialized, arguments: [false, true])
    func listUsesTheBandColours(dark: Bool) async throws {
        let picture = try await BandRender.picture(dark: dark)
        let expected = Palette.bandTones(names: BandRender.families.map(\.name))
        #expect(expected.map(\.index) == [2, 8, 2, 3, 7, 8, 4], "aqua, pink, aqua, mint, coral, pink (coral twice in a row moves on), olive")
        // The same tones as plain 20 pt stripes, drawn the same way, so the colours compare exactly.
        let stripes = VStack(spacing: 0) {
            ForEach(Array(expected.enumerated()), id: \.offset) { _, tone in Palette.band(tone).frame(width: 40, height: 20) }
        }
        let reference = try await BandRender.bitmap(stripes, size: CGSize(width: 40, height: 20 * CGFloat(expected.count)), dark: dark)
        let scale = CGFloat(reference.pixelsWide) / reference.size.width
        for index in expected.indices {
            let drawn = try picture.bandColor(index)
            let wanted = try #require(reference.colorAt(x: Int(20 * scale), y: Int((CGFloat(index) * 20 + 10) * scale))?.usingColorSpace(.sRGB))
            #expect(BandRender.difference(drawn, wanted) < 0.01, "Band \(index + 1) (\(BandRender.families[index].name))")
        }
    }

    @Test("Onboarding's welcome page shows five sample bands in five band colours", .serialized, arguments: [false, true])
    func onboardingSampleBands(dark: Bool) async throws {
        // The onboarding window itself, never ordered front, so it takes no focus.
        let root = try Fixtures.temporaryDirectory("onboarding")
        defer { Fixtures.remove(root) }
        let window = FontwellOnboarding.makeWindow(model: AppModel(paths: AppPaths(supportRoot: root)), page: 0) {}
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        try await Task.sleep(for: .milliseconds(500))
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["FONTWELL_RENDER_DIR"], !folder.isEmpty,
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("onboarding-welcome-\(dark ? "dark" : "light").png"))
        }
        // Down the right edge, clear of the text: the runs of colour are the sample bands.
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        var bands: [NSColor] = []
        for y in stride(from: CGFloat(2), to: rep.size.height, by: 2) {
            guard let color = rep.colorAt(x: Int((rep.size.width - 6) * scale), y: Int(y * scale))?.usingColorSpace(.sRGB),
                  BandRender.colourfulness(color) > 0.08 else { continue }
            if let last = bands.last, BandRender.difference(last, color) < 0.02 { continue }
            bands.append(color)
        }
        #expect(bands.count == 5, "Five bands, each a different colour from the one above")
        for (index, color) in bands.enumerated() {
            for other in bands[(index + 1)...] { #expect(BandRender.difference(color, other) > 0.04, "No colour is used twice") }
        }
    }
}
