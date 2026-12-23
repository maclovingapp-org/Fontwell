import AppKit
import SwiftUI
import MaclovingAbout
import Testing
@testable import Fontwell

@Suite("About window")
@MainActor
struct AboutWindowTests {
    @Test("Names the operator, and draws in Light and Dark")
    func about() async throws {
        #expect(MaclovingAbout.copyright.contains("Macloving, a Space Cherries LLC product. All rights reserved."))
        let info = try #require(Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String)
        #expect(info.contains("Macloving, a Space Cherries LLC product. All rights reserved."))
        for dark in [false, true] {
            let rep = try await BandRender.bitmap(MaclovingAboutView().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 380, height: 380), dark: dark)
            #expect(rep.pixelsWide > 0)
            if let folder = ProcessInfo.processInfo.environment["FONTWELL_RENDER_DIR"], !folder.isEmpty {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("about-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
