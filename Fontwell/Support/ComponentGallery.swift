#if DEBUG
import AppKit
import SwiftUI

/// Every Fontwell control on one page, for design review (Debug only). The `componentSnapshots`
/// debug command writes it in Light and Dark.
struct ComponentGallery: View {
    @State private var switchOff = false
    @State private var switchOn = true
    @State private var checkOff = false
    @State private var checkOn = true
    @State private var radio = 1
    @State private var size = 72.0
    @State private var text = "Handgloves"
    @State private var empty = ""
    @State private var picker = 0
    @State private var segment = 0
    @State private var date = Date.now
    @State private var color = Palette.ink
    @State private var menu = FWMenuModel(entries: [])

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 22) {
                section("Buttons") {
                    HStack(spacing: 8) {
                        Button("Activate") {}.buttonStyle(IndexButtonStyle(kind: .primary))
                        Button("Cancel") {}.buttonStyle(IndexButtonStyle(kind: .secondary))
                        Button("Delete") {}.buttonStyle(FWDestructiveButtonStyle())
                        Button("Learn more") {}.buttonStyle(IndexButtonStyle(kind: .quiet))
                    }
                    HStack(spacing: 6) {
                        Button("Pill") {}.buttonStyle(StripPillStyle())
                        Button("Pill on") {}.buttonStyle(StripPillStyle(isOn: true))
                        FWPicker(selection: $picker, options: [(0, "A to Z"), (1, "Recently added")])
                    }
                }
                section("Switch") {
                    Toggle("Activate fonts automatically", isOn: $switchOff).frame(width: 300)
                    Toggle("Show every style", isOn: $switchOn).frame(width: 300)
                }
                section("Check box and choices") {
                    Toggle("Include system fonts", isOn: $checkOff).toggleStyle(IndexCheckboxStyle())
                    Toggle("Include Google Fonts", isOn: $checkOn).toggleStyle(IndexCheckboxStyle())
                    FWRadioGroup(selection: $radio, options: [(0, "Copy into the library"), (1, "Index in place")])
                    IndexSegmented(selection: $segment, options: [(0, "Bands"), (1, "Cards")])
                }
                section("Slider") {
                    IndexSlider(value: $size, range: 8...200, width: 240) { "\(Int($0)) pt" }
                }
                section("Text fields") {
                    TextField("Search fonts", text: $empty).textFieldStyle(.plain).fwField().frame(width: 300)
                    TextField("Your text", text: $text).textFieldStyle(.plain).fwField(isFocused: true).frame(width: 300)
                }
                section("Date and colour") {
                    HStack(spacing: 8) {
                        FWDatePicker(selection: $date)
                        FWColorWell(selection: $color)
                    }
                }
                section("Progress") {
                    HStack(spacing: 16) {
                        ProgressView(value: 0.62).frame(width: 220)
                        ProgressView()
                    }
                    ProgressView("Indexing 1,204 fonts", value: 0.3).frame(width: 260)
                }
                section("Tooltip") {
                    FWTooltipBubble(text: "Go to a place or collection (⌘L)")
                }
            }
            .frame(width: 420, alignment: .leading)

            VStack(alignment: .leading, spacing: 22) {
                section("Menu") {
                    FWMenuPanel(model: menu)
                }
                section("Dialog") {
                    FWDialogCard(title: "Delete \u{201C}Posters\u{201D}?", message: "The collection is removed. Its fonts stay in your library.",
                                 actions: [.cancel(), .destructive("Delete") {}])
                }
                section("List rows") {
                    VStack(spacing: 0) {
                        Text("Inter Tight").fwRow()
                        Text("Fraunces").fwRow(isSelected: true)
                        Text("Geist Mono").fwRow()
                    }
                    .frame(width: 300)
                    .fwCard(radius: 14)
                }
            }
            .frame(width: 380, alignment: .leading)

            VStack(alignment: .leading, spacing: 22) {
                section("Calendar") { FWCalendarPanel(selection: $date) }
                section("Colours") { FWSwatchPanel(selection: $color) }
                section("Sheet") {
                    FWSheetCard(title: "New Library", width: 320) {
                        VStack(alignment: .leading, spacing: 12) {
                            TextField("Name", text: $text).textFieldStyle(.plain).fwField()
                            HStack {
                                Spacer()
                                Button("Cancel") {}.buttonStyle(IndexButtonStyle(kind: .secondary))
                                Button("Create") {}.buttonStyle(IndexButtonStyle(kind: .primary))
                            }
                        }
                        .padding(24)
                    }
                }
            }
            .frame(width: 340, alignment: .leading)
        }
        .padding(32)
        .background(Palette.paper)
        .onAppear {
            let model = FWMenuModel(entries: [
                FWMenuHeader("Sort"),
                FWMenuItem("A to Z", shortcut: "⌘1", checked: true) {},
                FWMenuItem("Recently added", shortcut: "⌘2") {},
                FWMenuItem("Most used") {},
                FWMenuDivider(),
                FWMenuSubmenu("Group by") { FWMenuItem("Category") {} },
                FWMenuItem("Remove from Collection", destructive: true) {},
            ])
            model.highlighted = model.entries[2].id
            menu = model
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.fw(.small, .semibold)).foregroundStyle(Palette.ink3)
            content()
        }
    }

    /// Writes the gallery as PNGs in Light and Dark.
    @MainActor static func writeSnapshots(to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written: [URL] = []
        for (label, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let hosting = NSHostingView(rootView: ComponentGallery().fontwellDesign())
            let size = hosting.fittingSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: name)
            window.contentView = hosting
            window.alphaValue = 0.01
            window.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            hosting.layoutSubtreeIfNeeded()
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { continue }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let url = directory.appendingPathComponent("components-\(label).png")
            try rep.representation(using: .png, properties: [:])?.write(to: url)
            written.append(url)
            window.orderOut(nil)
        }
        return written
    }
}
#endif
