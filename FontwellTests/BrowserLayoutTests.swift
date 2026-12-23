import Foundation
import Testing
@testable import Fontwell

@Suite("Browser layout")
@MainActor
struct BrowserLayoutTests {
    @Test("Monograms take two letters from each of the first two words")
    func monogramLines() {
        #expect(Monogram.lines(for: "Space Grotesk") == ["Sp", "Gr"])
        #expect(Monogram.lines(for: "Bricolage Grotesque Condensed") == ["Br", "Gr"])
        #expect(Monogram.lines(for: "Archivo-Expanded") == ["Ar", "Ex"])
        #expect(Monogram.lines(for: "Fraunces") == ["Aa"])
        #expect(Monogram.lines(for: "") == ["Aa"])
        // Words that don't start with a letter are skipped.
        #expect(Monogram.lines(for: "Font 2 Mono") == ["Fo", "Mo"])
    }

    @Test("Monogram size follows the preview size within limits")
    func monogramSize() {
        #expect(Monogram.size(for: 5) == 30)
        #expect(Monogram.size(for: 40) == 64)
        #expect(Monogram.size(for: 400) == 150)
    }

    @Test("The ruled grid splits items into full rows and one shorter last row")
    func gridRows() {
        let items = (0..<7).map { BrowserItemID.family("f\($0)") }
        let rows = FontGridView.rows(items, columns: 3)
        #expect(rows.map(\.items.count) == [3, 3, 1])
        #expect(rows.map(\.id) == [items[0], items[3], items[6]])
        #expect(rows.map(\.isLast) == [false, false, true])
        #expect(FontGridView.rows([], columns: 3).isEmpty)
        #expect(FontGridView.rows(items, columns: 0).count == 7)
    }

    @Test("Overview category segments fill the band and never go below the minimum width")
    func overviewSegmentWidths() {
        let widths = OverviewView.segmentWidths([191, 78, 36, 13, 10, 4, 55], in: 1280, minimum: 84)
        #expect(abs(widths.reduce(0, +) - 1280) < 0.5)
        #expect(widths.allSatisfy { $0 >= 84 - 0.001 })
        // The big categories keep their order of size.
        #expect(widths[0] > widths[1] && widths[1] > widths[6])
        // Too narrow for every minimum: split evenly instead.
        let tight = OverviewView.segmentWidths([10, 1, 1], in: 120, minimum: 84)
        #expect(tight.allSatisfy { abs($0 - 40) < 0.5 })
        #expect(OverviewView.segmentWidths([], in: 500, minimum: 84).isEmpty)
    }
}
