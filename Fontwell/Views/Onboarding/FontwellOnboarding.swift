import AppKit
import SwiftUI

/// Fontwell's first-run onboarding (owner, 13 Nov 2026): Fontwell's own window in the Bands look,
/// not the shared Macloving template. Three pages (welcome, the optional Automation permission,
/// how to start) with the app's bottom bar: Skip on the left, page dots, Back and Continue on the
/// right. Return continues, Escape skips. It shows once, and Help › Welcome to Fontwell or
/// Settings › About opens it again.
@MainActor
enum FontwellOnboarding {
    static let pageCount = 3
    static let size = NSSize(width: 860, height: 620)

    private static var window: NSWindow?

    /// Shows the onboarding now. Finishing or skipping it marks it as seen.
    static func show(model: AppModel) {
        model.integrations.refreshPermissions()
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = makeWindow(model: model, page: 0) {
            UserDefaults.fontwell.set(true, forKey: SettingsKey.onboardingComplete)
            Self.window?.close()
            Self.window = nil
        }
        window.center()
        Self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    static func makeWindow(model: AppModel, page: Int, finish: @escaping @MainActor () -> Void) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = String(localized: "Welcome to Fontwell")
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.contentView = NSHostingView(rootView: OnboardingView(startPage: page, finish: finish)
            .fontwellDesign()
            .environment(model)
            .defaultAppStorage(.fontwell))
        return window
    }

    /// Writes every page in Light and Dark (Debug review).
    static func writeSnapshots(model: AppModel, to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written: [URL] = []
        let names = ["welcome", "permission", "ready"]
        for page in 0..<pageCount {
            for (label, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let window = makeWindow(model: model, page: page) {}
                window.appearance = NSAppearance(named: appearance)
                window.alphaValue = 0.01
                window.center()
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                guard let frame = window.contentView?.superview else { continue }
                frame.layoutSubtreeIfNeeded()
                guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { continue }
                frame.cacheDisplay(in: frame.bounds, to: rep)
                let url = directory.appendingPathComponent(String(format: "%02d-%@-%@.png", page + 1, names[page], label))
                try rep.representation(using: .png, properties: [:])?.write(to: url)
                written.append(url)
                window.orderOut(nil)
            }
        }
        return written
    }
}

// MARK: - The window's content

private struct OnboardingView: View {
    @State var page: Int
    var finish: @MainActor () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(startPage: Int, finish: @escaping @MainActor () -> Void) {
        _page = State(initialValue: startPage)
        self.finish = finish
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0: WelcomePage()
                case 1: PermissionPage()
                default: ReadyPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .transition(.opacity)
            .id(page)
            bottomBar
        }
        .frame(width: FontwellOnboarding.size.width, height: FontwellOnboarding.size.height)
        .background(Palette.paper)
        .animation(Motion.gated(Motion.sheet, reduceMotion: reduceMotion), value: page)
        .accessibilityIdentifier("onboarding")
    }

    private var isLast: Bool { page == FontwellOnboarding.pageCount - 1 }

    private var bottomBar: some View {
        HStack(spacing: 14) {
            if !isLast {
                Button("Skip") { finish() }
                    .buttonStyle(IndexButtonStyle(kind: .quiet))
                    .keyboardShortcut(.cancelAction)
                    .fwHelp("Skip the welcome (Esc)")
            } else {
                // Escape still closes the window on the last page.
                Button("Close") { finish() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
            Spacer()
            if page > 0 {
                Button("Back") { page -= 1 }
                    .buttonStyle(IndexButtonStyle(kind: .quiet))
            }
            Button(isLast ? String(localized: "Open Fontwell") : String(localized: "Continue")) {
                if isLast { finish() } else { page += 1 }
            }
            .buttonStyle(IndexButtonStyle(kind: .primary, height: Ink.barControlHeight))
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding-continue")
        }
        .padding(.horizontal, 28)
        .frame(height: 76)
        // The page dots stay centred whichever buttons are showing.
        .overlay {
            HStack(spacing: 7) {
                ForEach(0..<FontwellOnboarding.pageCount, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? Palette.ink : Palette.ink.opacity(0.18))
                        .frame(width: index == page ? 22 : 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Page \(page + 1) of \(FontwellOnboarding.pageCount)")
        }
        .background(Palette.paper)
        .overlay(alignment: .top) { Rectangle().fill(Palette.ink.opacity(0.1)).frame(height: 1) }
    }
}

/// The title block every page shares: a large Inter Tight title and one short sentence.
private struct PageHeading: View {
    var title: LocalizedStringKey
    var message: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.fw(size: 40, .semibold))
                .tracking(-0.8)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.fw(size: 16))
                .foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 560, alignment: .leading)
        }
    }
}

// MARK: Welcome

/// The app icon and the title, then five kinds of type as bands, each in one of the band colours
/// and set in an example of itself: what the library looks like in Fontwell. The colours are
/// only colours: a band's colour doesn't say what kind of font it is (owner, 14 Nov 2026).
private struct WelcomePage: View {
    private static let kinds: [(FontCategory, String)] = [
        (.sansSerif, String(localized: "Sans serif")),
        (.serif, String(localized: "Serif")),
        (.display, String(localized: "Display")),
        (.script, String(localized: "Script")),
        (.monospace, String(localized: "Monospace")),
    ]
    /// Five of the ten band colours, far apart: blue, yellow, pink, mint, coral.
    private static let tones = [0, 5, 8, 3, 7].map { Palette.BandTone(index: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                PageHeading(title: "Welcome to Fontwell",
                            message: "Preview and organize every font on your Mac, and turn fonts on only when you need them. Your files stay where they are.")
            }
            .padding(.horizontal, 36)
            .padding(.top, 52)
            .padding(.bottom, 28)
            VStack(spacing: 0) {
                ForEach(Array(Self.kinds.enumerated()), id: \.offset) { index, kind in
                    HStack(alignment: .firstTextBaseline) {
                        Text(kind.1)
                            .font(.category(kind.0, size: 30))
                            .foregroundStyle(Palette.ink)
                        Spacer()
                        Text(index == 0 ? String(localized: "One band per family, each in its own colour") : "")
                            .font(.fw(.small, .medium))
                            .foregroundStyle(Palette.ink.opacity(0.7))
                    }
                    .padding(.horizontal, 36)
                    .frame(height: 58)
                    .frame(maxWidth: .infinity)
                    .background(Palette.band(Self.tones[index]))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Fonts appear as bands: sans serif, serif, display, script and monospace.")
            Spacer(minLength: 0)
        }
    }
}

// MARK: Permission

/// The one optional permission: Automation for design apps, with each installed app's live status
/// and the button that asks for it or opens the right System Settings pane.
private struct PermissionPage: View {
    @Environment(AppModel.self) private var model

    private var apps: [(descriptor: IntegrationDescriptor, app: InstalledApp)] {
        model.integrations.descriptors
            .filter { $0.permission == .automation }
            .compactMap { descriptor in model.integrations.installed[descriptor.id].map { (descriptor, $0) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .top, spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                PageHeading(title: "Find missing fonts in documents",
                            message: "Fontwell can ask a design app which fonts your open document uses, so it can turn on the missing ones. This is optional.")
            }
            if apps.isEmpty {
                HStack(spacing: 12) {
                    IndexGlyph("info.circle", size: 15)
                    Text("No supported design app is installed. You can allow this later in Settings › Auto Activation.")
                        .font(.fw(.body))
                        .foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .indexBox(radius: 18)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(apps.enumerated()), id: \.element.descriptor.id) { index, item in
                        AppPermissionRow(descriptor: item.descriptor, app: item.app, status: model.integrations.permissions[item.descriptor.id] ?? .unknown)
                        if index < apps.count - 1 {
                            Rectangle().fill(Palette.ink.opacity(0.1)).frame(height: 1).padding(.leading, 64)
                        }
                    }
                }
                .indexBox(radius: 18)
                Text("macOS asks once per app. You can change it any time in System Settings › Privacy & Security › Automation.")
                    .font(.fw(.small))
                    .foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
        .padding(.top, 52)
        // Live status: macOS doesn't announce changes, so check while the page is open.
        .task {
            while !Task.isCancelled {
                model.integrations.refreshPermissions()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private struct AppPermissionRow: View {
    var descriptor: IntegrationDescriptor
    var app: InstalledApp
    var status: AutomationPermission
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path(percentEncoded: false)))
                .resizable()
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: descriptor.name)
                    .font(.fw(.body, .semibold))
                HStack(spacing: 6) {
                    IndexGlyph(status == .granted ? "checkmark.circle" : status.symbolName, size: 12)
                    Text(status == .notDetermined ? String(localized: "Not allowed yet") : status.title)
                        .font(.fw(.small))
                }
                .foregroundStyle(status == .granted ? Palette.ink : Palette.ink2)
            }
            Spacer()
            switch status {
            case .granted:
                EmptyView()
            case .denied:
                Button("Open System Settings") { AutomationPermissions.openAutomationSettings() }
                    .buttonStyle(IndexButtonStyle(kind: .secondary))
            default:
                Button("Allow") { model.integrations.requestPermissionLaunchingIfNeeded(descriptor.id) }
                    .buttonStyle(IndexButtonStyle(kind: .secondary))
                    .fwHelp("macOS asks whether Fontwell may control \(descriptor.name). The app opens in the background if it isn't running.")
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 62)
        .accessibilityElement(children: .combine)
        .accessibilityValue(status.title)
    }
}

// MARK: Ready

/// How to start: the few keys that get you around, as rows.
private struct ReadyPage: View {
    private static let rows: [(keys: String, title: String, detail: String)] = [
        ("+", String(localized: "Add a folder"), String(localized: "The plus at the top right, then Add Folder. Fontwell indexes it in place.")),
        ("⌘R", String(localized: "Turn a font on"), String(localized: "Select a band and press ⌘R. ⇧⌘R turns it off again.")),
        ("Return", String(localized: "See a font’s details"), String(localized: "Styles, specimen, glyphs, features and file info.")),
        ("⌘L", String(localized: "Go anywhere"), String(localized: "Places, libraries, folders, tags and smart filters.")),
        ("⌘F", String(localized: "Search"), String(localized: "By name, style, category or a word in your own text.")),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            PageHeading(title: "You’re ready",
                        message: "Browse the fonts already on this Mac, or add your own. Help › Welcome to Fontwell shows this again.")
            VStack(spacing: 0) {
                ForEach(Array(Self.rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 16) {
                        Text(verbatim: row.keys)
                            .font(.fwCode(.body, .semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: 78, height: 30)
                            .background(Capsule().fill(Palette.ink.opacity(0.08)))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title).font(.fw(.body, .semibold))
                            Text(row.detail).font(.fw(.small)).foregroundStyle(Palette.ink2)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 58)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(Text(verbatim: row.keys))
                    if index < Self.rows.count - 1 {
                        Rectangle().fill(Palette.ink.opacity(0.1)).frame(height: 1).padding(.leading, 110)
                    }
                }
            }
            .indexBox(radius: 18)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
        .padding(.top, 52)
    }
}
