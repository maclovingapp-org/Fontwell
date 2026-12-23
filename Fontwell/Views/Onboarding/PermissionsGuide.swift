import AppKit
import ServiceManagement
import SwiftUI

/// Explains every macOS permission Fontwell can ask for: why it's needed, what it never does,
/// its live status, and exact steps to allow it (or undo it) in System Settings. Shown during
/// onboarding and from Help › Permissions Guide.
struct PermissionsGuideView: View {
    @Environment(AppModel.self) private var model
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PermissionCard(
                symbol: "wand.and.stars",
                tint: Palette.lime,
                title: "Automation",
                badge: .optional,
                why: "Lets Fontwell ask a design app which fonts the open document uses, so it can activate missing fonts automatically, and set the font of your selection with Apply Font.",
                never: "Fontwell never reads your document's text or images, never saves or changes documents, and only talks to the apps you turn on.",
                steps: [
                    "Click **Allow…** next to an app below. macOS asks once: choose **Allow**.",
                    "Changed your mind, or clicked Don't Allow? Open **System Settings › Privacy & Security › Automation**.",
                    "Find **Fontwell** in the list, and turn on the switch next to the app.",
                ],
                note: "Fontwell only appears in the Automation list after it has asked once. You can't add it with a + button; use Allow… below instead.",
                settingsTitle: "Open Automation Settings",
                openSettings: { AutomationPermissions.openAutomationSettings() }
            ) {
                AutomationAppsList()
            }

            PermissionCard(
                symbol: "folder.badge.person.crop",
                tint: Palette.lime,
                title: "Folders you choose",
                badge: .whenYouChoose,
                why: "Fontwell reads fonts only from folders and libraries you pick in an Open panel. Picking a folder is the permission: there's nothing to change in System Settings.",
                never: "Fontwell never scans your whole disk and never asks for Full Disk Access. It never moves, renames or deletes files in folders you add.",
                steps: [
                    "Choose **Add › Add Folder…** (or drag a folder onto the sidebar).",
                    "If a folder moves or its drive is disconnected, choose **Locate Folder…** from its menu to pick it again.",
                ],
                note: nil,
                settingsTitle: nil,
                openSettings: nil
            ) { EmptyView() }

            PermissionCard(
                symbol: "power",
                tint: Palette.lime,
                title: "Open at login",
                badge: .optional,
                why: "Keeps App Sets and auto-activation working from the moment you log in. macOS shows a Background Items Added notification when you turn this on.",
                never: "Fontwell doesn't install helpers, launch agents or anything that keeps running after you quit it.",
                steps: [
                    "Turn on **Open Fontwell at login** below.",
                    "If macOS says it needs approval, open **System Settings › General › Login Items & Extensions**.",
                    "Under **Open at Login** (or **Allow in the Background**), turn on **Fontwell**.",
                ],
                note: loginStatus == .notFound ? "Move Fontwell to the Applications folder first; macOS doesn't allow login items for apps in other locations." : nil,
                settingsTitle: "Open Login Items Settings",
                openSettings: { SMAppService.openSystemSettingsLoginItems() }
            ) {
                loginControl
            }

            PermissionCard(
                symbol: "network",
                tint: Palette.lime,
                title: "Internet access",
                badge: .noPrompt,
                why: "Used only to browse and download Google Fonts, download icon collections you choose, and check for Fontwell updates. macOS doesn't ask about this.",
                never: "No account, analytics, ads or tracking. Nothing about your fonts or documents is ever sent anywhere.",
                steps: [],
                note: "Updates install themselves when you quit Fontwell, verified with Fontwell's signing key. They never ask for your password.",
                settingsTitle: nil,
                openSettings: nil
            ) { EmptyView() }

            NeverRequestedCard()

            GatekeeperCard()
        }
        .onAppear { loginStatus = SMAppService.mainApp.status }
    }

    private var loginControl: some View {
        HStack(spacing: 10) {
            Toggle("Open Fontwell at login", isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: { value in
                do {
                    try LaunchAtLogin.set(value)
                    loginError = nil
                } catch {
                    loginError = error.localizedDescription
                }
                loginStatus = SMAppService.mainApp.status
            }))
            .toggleStyle(IndexSwitchStyle())
            .disabled(loginStatus == .notFound)
            Spacer()
            PermissionStatusChip(state: loginChipState, text: loginError ?? loginStatusText)
        }
    }

    private var loginChipState: PermissionStatusChip.State {
        switch loginStatus {
        case .enabled: .granted
        case .requiresApproval: .attention
        case .notFound: .unavailable
        default: .off
        }
    }

    private var loginStatusText: String {
        switch loginStatus {
        case .enabled: String(localized: "On")
        case .requiresApproval: String(localized: "Needs approval")
        case .notFound: String(localized: "Unavailable here")
        default: String(localized: "Off")
        }
    }
}

// MARK: - Automation apps

/// The supported design apps installed on this Mac, each with its live Automation status and
/// a one-click way to ask for (or fix) permission.
struct AutomationAppsList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let integrations = model.integrations
        let apps = integrations.descriptors.filter { $0.permission == .automation && integrations.installed[$0.id] != nil }
        VStack(alignment: .leading, spacing: 0) {
            if apps.isEmpty {
                Label("None of the apps Fontwell can automate are installed. You can skip this; Check Document for Missing Fonts works with saved files from any app.", glyph: "info.circle")
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
            } else {
                ForEach(Array(apps.enumerated()), id: \.element.id) { index, descriptor in
                    if index > 0 { Hairline().padding(.leading, 44) }
                    AutomationAppRow(descriptor: descriptor)
                }
            }
        }
        .indexBox(outline: Palette.border, fill: Palette.softFill)
        .onAppear { integrations.refreshInstalled() }
        .accessibilityIdentifier("automation-apps")
    }
}

struct AutomationAppRow: View {
    var descriptor: IntegrationDescriptor
    @Environment(AppModel.self) private var model

    var body: some View {
        let integrations = model.integrations
        let app = integrations.installed[descriptor.id]
        let status = integrations.permissions[descriptor.id] ?? .unknown
        HStack(spacing: 10) {
            if let app {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable()
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(descriptor.name).font(.fw(.body, .medium))
                Text(capabilities).font(.fwMono(.caption, .medium)).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            Spacer(minLength: 8)
            switch status {
            case .granted:
                PermissionStatusChip(state: .granted, text: String(localized: "Allowed"))
            case .denied:
                PermissionStatusChip(state: .attention, text: String(localized: "Not allowed"))
                Button("Fix in Settings…") { AutomationPermissions.openAutomationSettings() }
                    .buttonStyle(IndexButtonStyle(height: 24))
            case .appNotRunning:
                Button("Open & Allow…") { integrations.requestPermissionLaunchingIfNeeded(descriptor.id) }
                    .buttonStyle(IndexButtonStyle(height: 24))
                    .fwHelp("macOS can only ask while \(descriptor.name) is open. Fontwell opens it in the background, then asks.")
            default:
                Button("Allow…") { integrations.requestPermissionLaunchingIfNeeded(descriptor.id) }
                    .buttonStyle(IndexButtonStyle(height: 24))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var capabilities: String {
        var parts: [String] = []
        if descriptor.capabilities.contains(.missingFonts) { parts.append(String(localized: "Missing fonts")) }
        if descriptor.capabilities.contains(.applyFont) { parts.append(String(localized: "Apply Font")) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Cards

struct PermissionCard<Extra: View>: View {
    enum Badge {
        case optional, whenYouChoose, noPrompt

        var title: String {
            switch self {
            case .optional: String(localized: "Optional")
            case .whenYouChoose: String(localized: "Only what you pick")
            case .noPrompt: String(localized: "No prompt")
            }
        }
    }

    var symbol: String
    var tint: Color
    var title: LocalizedStringKey
    var badge: Badge
    var why: LocalizedStringKey
    var never: LocalizedStringKey
    var steps: [LocalizedStringKey]
    var note: String?
    var settingsTitle: LocalizedStringKey?
    var openSettings: (() -> Void)?
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                // The symbol on a lime tile with an ink outline: lime is only ever a fill.
                IndexGlyph(symbol)
                    .glyphSize(16)
                    .foregroundStyle(Palette.onLime)
                    .frame(width: 36, height: 36)
                    .indexBox(fill: tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(title).font(.fw(.title3, .semibold))
                        TileChip(text: badge.title)
                    }
                    Text(why).font(.fw(.body)).fixedSize(horizontal: false, vertical: true)
                    Label { Text(never) } icon: { IndexGlyph("hand.raised.fill").foregroundStyle(Palette.ink) }
                        .font(.fw(.caption))
                        .foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1)")
                                .font(.fwMono(.caption, .semibold))
                                .frame(width: 18, height: 18)
                                .indexBox(radius: 2)
                            Text(step).font(.fw(.body)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.leading, 48)
            }
            if let note {
                Label(note, glyph: "lightbulb")
                    .font(.fw(.caption))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 48)
            }
            if Extra.self != EmptyView.self || openSettings != nil {
                VStack(alignment: .leading, spacing: 8) {
                    extra
                    if let settingsTitle, let openSettings {
                        Button(action: openSettings) {
                            Label(settingsTitle, glyph: "gear")
                        }
                        .buttonStyle(IndexButtonStyle(height: 24))
                    }
                }
                .padding(.leading, 48)
            }
        }
        .padding(16)
        .indexBox(radius: Theme.cardCornerRadius)
        .accessibilityElement(children: .contain)
    }
}

struct PermissionStatusChip: View {
    enum State { case granted, attention, off, unavailable }
    var state: State
    var text: String

    var body: some View {
        // State by symbol and words.
        Label {
            Text(text)
                .font(.fwMono(.caption, .medium))
                .foregroundStyle(Palette.ink)
        } icon: {
            IndexGlyph(symbol)
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(Palette.chipLine, lineWidth: 1))
    }

    private var symbol: String {
        switch state {
        case .granted: "checkmark.circle.fill"
        case .attention: "exclamationmark.triangle.fill"
        case .off: "circle"
        case .unavailable: "minus.circle"
        }
    }

    /// Ink only: in the Bands design colour means a font category, so the state is carried by
    /// the symbol's shape and the word beside it.
    private var color: Color {
        switch state {
        case .granted, .attention: Palette.ink
        case .off, .unavailable: Palette.ink2
        }
    }
}

/// The sensitive permissions Fontwell never requests, so users can recognize an impostor.
struct NeverRequestedCard: View {
    private let items: [(String, LocalizedStringKey)] = [
        ("externaldrive", "Full Disk Access"),
        ("accessibility", "Accessibility"),
        ("rectangle.dashed.badge.record", "Screen Recording"),
        ("keyboard", "Input Monitoring"),
        ("person.crop.circle", "Contacts, Photos & Calendars"),
        ("lock", "Your administrator password"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("Fontwell never asks for").font(.fw(.title3, .semibold))
            } icon: {
                IndexGlyph("checkmark.shield.fill").foregroundStyle(Palette.ink)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(items, id: \.0) { symbol, title in
                    Label(title, glyph: symbol).font(.fw(.body)).foregroundStyle(Palette.ink2)
                }
            }
            Text("If a prompt for any of these mentions Fontwell, don't allow it. It didn't come from Fontwell.")
                .font(.fw(.caption))
                .foregroundStyle(Palette.ink2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .indexBox(radius: Theme.cardCornerRadius, outline: Palette.border, fill: Palette.softFill)
        .accessibilityElement(children: .combine)
    }
}

/// What to do if macOS blocks Fontwell the first time it's opened (copies shared outside the
/// Mac App Store without notarization).
struct GatekeeperCard: View {
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A Fontwell chevron that opens the steps below.
            Button {
                Motion.withGated(Motion.reveal) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    IndexGlyph(expanded ? "chevron.down" : "chevron.right", size: 10)
                        .frame(width: 12)
                    Label("If macOS says Fontwell “can't be opened”", glyph: "questionmark.circle")
                        .font(.fw(.body, .medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Palette.ink)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1)").font(.fwMono(.caption, .semibold))
                                .frame(width: 18, height: 18)
                                .indexBox(radius: 2)
                            Text(step).font(.fw(.body)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { NSWorkspace.shared.open(url) }
                    } label: {
                        Label("Open Privacy & Security", glyph: "gear")
                    }
                    .buttonStyle(IndexButtonStyle(height: 24))
                    .padding(.top, 4)
                }
                .padding(.top, 10)
                .padding(.leading, 20)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .indexBox(radius: Theme.cardCornerRadius, outline: Palette.border, fill: Palette.softFill)
    }

    private var steps: [LocalizedStringKey] {
        [
            "This can happen the first time you open a copy of Fontwell someone shared with you.",
            "Open **System Settings › Privacy & Security** and scroll down to **Security**.",
            "Next to “Fontwell was blocked to protect your Mac”, click **Open Anyway**, then confirm.",
            "macOS remembers this. Updates Fontwell installs itself don't need it again.",
        ]
    }
}

/// Help › Permissions Guide: the same guide in its own window.
struct PermissionsGuideWindow: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    IndexLabel("Help")
                    Text("Permissions").font(.fw(.title, .semibold))
                    Text("What Fontwell can ask macOS for, why, and how to change it.")
                        .foregroundStyle(Palette.ink2)
                }
                PermissionsGuideView()
            }
            .padding(24)
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 480, idealHeight: 720)
        .paperWindowBackground()
    }
}
