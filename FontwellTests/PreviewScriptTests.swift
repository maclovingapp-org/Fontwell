import AppKit
import CoreText
import Testing
@testable import Fontwell

@Suite("Preview scripts")
struct PreviewScriptTests {
    private func primary(_ scripts: String, _ name: String = "Test") -> PreviewScript? {
        PreviewScript.primary(scripts: scripts.split(separator: ",").map(String.init), names: [name])
    }

    @Test("Fonts made for one script preview in it, even when they have Latin letters")
    func ownScript() {
        #expect(primary("Latin,Bengali", "Siyam Rupali") == .bengali)
        #expect(primary("Latin,Latin Extended,Bengali", "Baloo Da 2") == .bengali)
        #expect(primary("Latin,Cyrillic,Thai", "Thonburi") == .thai)
        #expect(primary("Arabic", "Geeza Pro") == .arabic)
        #expect(primary("Cyrillic") == .cyrillic)
    }

    @Test("Latin and broad text families stay Latin")
    func latin() {
        #expect(primary("Latin,Latin Extended") == nil)
        #expect(primary("Latin,Greek,Cyrillic,Hebrew", "Times New Roman") == nil)
        #expect(primary("Latin,Greek,Cyrillic,Hebrew,Arabic", "Arial") == nil)
        #expect(primary("Latin,Greek,Cyrillic,Georgian", "Helvetica Neue") == nil)
        #expect(primary("Latin,Latin Extended,Devanagari", "Poppins") == nil)
        #expect(primary(ScriptCoverage.allScripts.joined(separator: ","), "Arial Unicode MS") == nil)
        #expect(primary("Emoji") == nil)
    }

    @Test("East Asian fonts are told apart")
    func eastAsian() {
        let japanese = "Latin,Greek,Cyrillic,Hiragana,Katakana,Han"
        #expect(primary(japanese, "Hiragino Sans") == .japanese)
        #expect(primary(japanese, "Hiragino Sans GB") == .simplifiedChinese)
        #expect(primary(japanese, "Heiti TC") == .traditionalChinese)
        #expect(primary("Latin,Han", "PingFang SC") == .simplifiedChinese)
        #expect(primary("Latin,Greek,Cyrillic,Hangul,Hiragana,Katakana,Han", "AppleGothic") == .korean)
        #expect(primary("Latin,Hiragana,Katakana") == .kana)
    }

    @Test("Google Fonts families use their subsets")
    func google() {
        #expect(PreviewScript.primary(googleSubsets: ["menu", "bengali", "latin", "latin-ext"], family: "Tiro Bangla") == .bengali)
        #expect(PreviewScript.primary(googleSubsets: ["menu", "chinese-simplified", "latin", "cyrillic", "vietnamese"], family: "Noto Sans SC") == .simplifiedChinese)
        #expect(PreviewScript.primary(googleSubsets: ["menu", "japanese", "latin"], family: "Zen Maru Gothic") == .japanese)
        #expect(PreviewScript.primary(googleSubsets: ["menu", "sinhala", "latin"], family: "Abhaya Libre") == .sinhala)
        #expect(PreviewScript.primary(googleSubsets: ["menu", "latin", "latin-ext", "vietnamese"], family: "Inter") == nil)
    }

    @Test("Built-in samples change script; typed text, Symbols and Multilingual don't")
    func samples() throws {
        let bangla = PreviewScript.bengali.sample
        func preset(_ name: Int) -> String { PreviewPreset.builtIns[name].text }
        #expect(bangla.text(for: PreviewPreset.sentence.text) == bangla.sentence)
        #expect(bangla.text(for: PreviewPreset.alphabet.text) == bangla.letters)
        #expect(bangla.text(for: preset(5)) == "০১২৩৪৫৬৭৮৯")
        #expect(bangla.text(for: preset(6)) == preset(6))
        #expect(bangla.text(for: preset(7)) == preset(7))
        #expect(bangla.text(for: preset(10)) == bangla.paragraph)
        #expect(bangla.text(for: "My own words") == "My own words")
        #expect(PreviewScript.tamil.sample.text(for: preset(5)) == preset(5))
    }

    @Test("macOS's own fonts have every letter of their sentence")
    func coverage() throws {
        let files = try FileManager.default.subpathsOfDirectory(atPath: "/System/Library/Fonts").filter { $0.hasSuffix(".ttc") || $0.hasSuffix(".ttf") || $0.hasSuffix(".otf") }
        var seen: Set<PreviewScript> = []
        for file in files {
            let url = URL(fileURLWithPath: "/System/Library/Fonts/" + file)
            for descriptor in (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []).prefix(1) {
                let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
                let family = CTFontCopyFamilyName(font) as String
                let set = CTFontCopyCharacterSet(font) as CharacterSet
                guard let script = PreviewScript.primary(scripts: ScriptCoverage.scripts(in: set), names: [family, CTFontCopyPostScriptName(font) as String]) else { continue }
                seen.insert(script)
                let missing = script.sample.sentence.unicodeScalars.filter { !set.contains($0) && !$0.properties.isWhitespace && $0 != "," }
                #expect(missing.isEmpty, "\(family) (\(script)) lacks \(missing.map { String($0.value, radix: 16) })")
            }
        }
        #expect(seen.isSuperset(of: [.bengali, .devanagari, .arabic, .thai, .hebrew, .japanese, .korean]), "\(seen)")
    }

    @Test("A font for a script without a sample shows its own letters; symbol fonts don't")
    func ownLetters() throws {
        let cherokee = CharacterSet(charactersIn: Unicode.Scalar(0x13A0)!...Unicode.Scalar(0x13F4)!)
        let sample = try #require(OwnLetters.sample(in: cherokee))
        #expect(sample.letter == "\u{13A0}")
        #expect(OwnLetters.sample(in: CharacterSet(charactersIn: Unicode.Scalar(0x0B05)!...Unicode.Scalar(0x0B39)!)) == PreviewScript.oriya.sample)
        #expect(OwnLetters.sample(in: CharacterSet(charactersIn: Unicode.Scalar(0xE000)!...Unicode.Scalar(0xF000)!)) == nil)
        #expect(OwnLetters.sample(in: CharacterSet(charactersIn: "0123456789½¾")) == nil)
    }

    @Test("Bands draw a Bangla font in Bangla")
    @MainActor
    func bands() async throws {
        let kohinoor = "/System/Library/Fonts/KohinoorBangla.ttc"
        try #require(FileManager.default.fileExists(atPath: kohinoor))
        var fonts: [(name: String, path: String, scripts: [String])] = [
            ("Avenir", Fixtures.baseFonts[0], ["Latin"]),
            ("Kohinoor Bangla", kohinoor, ["Latin", "Bengali"]),
        ]
        // `TEST_RUNNER_FONTWELL_BANGLA_FONT=<file>` adds a font of your own to the picture.
        if let own = ProcessInfo.processInfo.environment["FONTWELL_BANGLA_FONT"] { fonts.append(("Siyam Rupali", own, ["Latin", "Bengali"])) }
        let bangla = try await BandRender.picture(dark: false, name: "bangla", fonts: fonts)
        let digits = try await BandRender.picture(dark: true, name: "bangla-digits", fonts: fonts, sample: PreviewPreset.builtIns[5].text)
        // The same font taken for a Latin one draws something else.
        let latin = try await BandRender.picture(dark: false, name: "bangla-as-latin", fonts: fonts.map { ($0.name, $0.path, ["Latin"]) })
        #expect(bangla.bandCount == fonts.count && digits.bandCount == fonts.count)
        #expect(bangla.rep.tiffRepresentation != latin.rep.tiffRepresentation)
    }
}
