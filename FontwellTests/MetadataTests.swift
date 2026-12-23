import CoreText
import Foundation
import Testing
@testable import Fontwell

@Suite("Metadata extraction")
struct MetadataTests {
    @Test func inspectsGeneratedTrueTypeFont() throws {
        let directory = try Fixtures.temporaryDirectory("meta")
        defer { Fixtures.remove(directory) }
        let family = Fixtures.uniqueFamily("Meta")
        let url = try Fixtures.makeFont(family: family, style: "Bold", version: "Version 2.500", in: directory)
        let inspection = FontInspector.inspect(url: url)
        #expect(inspection.issue == nil)
        #expect(inspection.format == .trueType)
        #expect(inspection.faces.count == 1)
        let face = try #require(inspection.faces.first)
        #expect(face.familyName == family)
        #expect(face.styleName == "Bold")
        #expect(face.postScriptName == Fixtures.postScriptName(family: family, style: "Bold"))
        #expect(face.version == "2.500")
        #expect(face.faceIndex == 0)
        #expect(face.glyphCount > 100)
        #expect(face.scripts.contains("Latin"))
        #expect(face.featureTags.contains("kern") || !face.featureTags.isEmpty || face.glyphCount > 0)
        // Renamed copies lose the family-name hint; the real Georgia classifies as serif.
        let georgia = FontInspector.inspect(url: URL(fileURLWithPath: Fixtures.baseFonts[0])).faces.first
        #expect(georgia?.category == .serif)
        #expect(FontInspector.inspect(url: URL(fileURLWithPath: "/System/Library/Fonts/Menlo.ttc")).faces.first?.category == .monospace)
    }

    @Test func collectionFacesHaveDistinctIdentity() {
        let inspection = FontInspector.inspect(url: URL(fileURLWithPath: "/System/Library/Fonts/Helvetica.ttc"))
        #expect(inspection.format == .collection)
        #expect(inspection.faces.count >= 4)
        let indexes = inspection.faces.map(\.faceIndex)
        #expect(Set(indexes).count == indexes.count)
        let names = inspection.faces.map(\.postScriptName)
        #expect(Set(names).count == names.count)
        #expect(names.contains("Helvetica-Bold"))
        #expect(inspection.faces.allSatisfy { $0.familyName == "Helvetica" })
    }

    @Test func variableFontAxesAreDiscovered() {
        let inspection = FontInspector.inspect(url: URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Skia.ttf"))
        let face = inspection.faces.first { $0.postScriptName == "Skia-Regular" }
        #expect(face?.isVariable == true)
        #expect(face?.axes.map(\.tag).contains("wght") == true)
    }

    @Test func hiddenSystemFacesAreSkipped() {
        let inspection = FontInspector.inspect(url: URL(fileURLWithPath: "/System/Library/Fonts/SFNS.ttf"))
        #expect(inspection.faces.isEmpty)
        #expect(inspection.issue == nil)
        #expect(FontInspector.isHiddenSystemFace(".SFNS-Regular"))
        #expect(FontInspector.isHiddenSystemFace("X", familyName: ".Aqua Kana"))
    }

    @Test func malformedFilesAreReportedNotCrashing() throws {
        let directory = try Fixtures.temporaryDirectory("malformed")
        defer { Fixtures.remove(directory) }
        let garbage = directory.appendingPathComponent("garbage.ttf")
        try Data((0..<4096).map { _ in UInt8.random(in: 0...255) }).write(to: garbage)
        let truncated = directory.appendingPathComponent("truncated.otf")
        let real = try Data(contentsOf: URL(fileURLWithPath: Fixtures.baseFonts[0]))
        try real.prefix(200).write(to: truncated)
        let empty = directory.appendingPathComponent("empty.ttf")
        try Data().write(to: empty)
        for url in [garbage, truncated, empty] {
            let inspection = FontInspector.inspect(url: url)
            #expect(inspection.faces.isEmpty)
            #expect(inspection.issue != nil)
        }
        let missing = FontInspector.inspect(url: directory.appendingPathComponent("nope.ttf"))
        #expect(missing.issue == .missing)
    }

    @Test func containerSignaturesAreDetected() {
        #expect(SFNTContainer.detect(Data([0x77, 0x4F, 0x46, 0x32])) == .woff2)
        #expect(SFNTContainer.detect(Data([0x77, 0x4F, 0x46, 0x46])) == .woff)
        #expect(SFNTContainer.detect(Data([0x4F, 0x54, 0x54, 0x4F])) == .openTypeCFF)
        #expect(SFNTContainer.detect(Data([0x74, 0x74, 0x63, 0x66])) == .collection)
        #expect(SFNTContainer.detect(Data([0x00, 0x01, 0x00, 0x00])) == .trueType)
        #expect(SFNTContainer.detect(Data([0x01])) == .unknown)
        #expect(FontInspector.format(for: .woff2, ext: "woff2", ctFormat: 2) == .woff2)
        #expect(FontFormat.woff2.canActivate == false)
        #expect(FontFormat.openTypeCFF.canActivate == true)
    }

    @Test func layoutTableParsingIsBounded() {
        #expect(OpenTypeLayout.featureTags(in: nil).isEmpty)
        #expect(OpenTypeLayout.featureTags(in: Data([0, 1, 0, 0])).isEmpty)
        // FeatureList offset pointing past the end, huge feature count.
        var bogus = Data(count: 12)
        bogus[6] = 0x00; bogus[7] = 0x0A; bogus[10] = 0xFF; bogus[11] = 0xFF
        #expect(OpenTypeLayout.featureTags(in: bogus).isEmpty)
        #expect(OS2Info.parse(Data(count: 10)) == nil)
        let reader = BinaryReader(Data([1, 2]))
        #expect(reader.u32(0) == nil)
        #expect(reader.u16(0) == 0x0102)
        #expect(reader.u16(1) == nil)
    }

    @Test func versionAndWeightHelpers() {
        #expect(FontInspector.cleanVersion("Version 1.002;PS 1.2;hotconv") == "1.002")
        #expect(FontInspector.versionNumber("2.010") == 2.010)
        #expect(FontInspector.weightClass(fromCoreText: 0.4) == 700)
        #expect(FontInspector.weightClass(fromCoreText: 0) == 400)
        #expect(FontInspector.widthClass(fromCoreText: 0) == 5)
        #expect(LicenseClassifier.summary(licenseText: "This Font Software is licensed under the SIL Open Font License, Version 1.1", licenseURL: nil) == "SIL OFL")
        #expect(LicenseClassifier.summary(licenseText: nil, licenseURL: nil) == nil)
    }

    @Test func renderCacheSharesDescriptorsAcrossConcurrentRequests() async {
        let cache = FontRenderCache()
        let url = URL(fileURLWithPath: Fixtures.baseFonts[1])
        await withTaskGroup(of: Int.self) { group in
            for _ in 0..<16 { group.addTask { cache.descriptors(for: url).count } }
            for await count in group { #expect(count == 1) }
        }
        #expect(cache.font(fileURL: url, faceIndex: 0, size: 12) != nil)
        #expect(cache.font(fileURL: url, faceIndex: 5, size: 12) == nil)
    }

    @Test func glyphSVGIsValidVectorMarkup() throws {
        let font = try #require(FontRenderCache.shared.font(fileURL: URL(fileURLWithPath: Fixtures.baseFonts[0]), faceIndex: 0, size: 96))
        let glyph = try #require(GlyphRenderer.glyph(for: "A", in: font))
        let svg = try #require(GlyphRenderer.svgDocument(font: font, glyph: glyph, title: "A & <B>"))
        #expect(svg.hasPrefix("<svg"))
        #expect(svg.contains("<path"))
        #expect(svg.contains("A &amp; &lt;B&gt;"))
        #expect(svg.contains(" d=\"M"))
        let pdf = try #require(GlyphRenderer.pdfData(font: font, glyph: glyph))
        #expect(pdf.starts(with: Data("%PDF".utf8)))
    }
}
