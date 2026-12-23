import AppKit
import SwiftUI

/// Settings: Fontwell's own pill navigation on the left (a black pill marks the open page, each
/// category with its pastel dot) and the page's white cards on the light grey window. No system
/// tab bar, grouped forms or glass.
struct SettingsView: View {
    @AppStorage("settings.selectedTab") private var selectedTab = "general"

    // Native Settings (owner, 21 Nov 2026): tabs in the window's toolbar and grouped forms,
    // drawn by macOS in its Tahoe look.
    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(SettingsCategory.allCases) { category in
                page(for: category)
                    .tabItem { Label(category.title, systemImage: category.symbolName) }
                    .tag(category.rawValue)
            }
        }
        .frame(width: 640, height: 560)
        .navigationTitle(SettingsCategory(rawValue: selectedTab)?.title ?? String(localized: "Settings"))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings")
    }

    @ViewBuilder
    private func page(for category: SettingsCategory) -> some View {
        switch category {
        case .general: GeneralSettings()
        case .sidebar: SidebarSettings()
        case .import: ImportSettings()
        case .activation: ActivationSettings()
        case .auto: AutoActivationSettings()
        case .sources: SourcesSettings()
        case .advanced: AdvancedSettings()
        case .about: AboutSettings()
        }
    }
}

/// The Settings pages, in navigation order.
enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, sidebar, `import`, activation, auto, sources, advanced, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .sidebar: String(localized: "Go To")
        case .import: String(localized: "Import")
        case .activation: String(localized: "Activation")
        case .auto: String(localized: "Auto Activation")
        case .sources: String(localized: "Sources")
        case .advanced: String(localized: "Advanced")
        case .about: String(localized: "About")
        }
    }

    /// The dot beside the category in the navigation. Neutral: in the Bands design colour means
    /// a font category and nothing else.
    var dot: Color { Palette.ink3 }

    var symbolName: String {
        switch self {
        case .general: "gearshape"
        case .sidebar: "sidebar.left"
        case .import: "square.and.arrow.down"
        case .activation: "checkmark.circle"
        case .auto: "wand.and.stars"
        case .sources: "externaldrive.connected.to.line.below"
        case .advanced: "wrench.and.screwdriver"
        case .about: "info.circle"
        }
    }
}

/// The category list: one pill per page, the open page drawn as a black pill. Up and Down arrows
/// move between pages when the list has keyboard focus.
private struct SettingsNavigation: View {
    @Binding var selection: String
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            IndexLabel("Settings")
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            ForEach(SettingsCategory.allCases) { category in
                SettingsNavigationRow(category: category, isSelected: selection == category.rawValue) {
                    selection = category.rawValue
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.paper)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onMoveCommand { direction in
            let all = SettingsCategory.allCases
            guard let index = all.firstIndex(where: { $0.rawValue == selection }) else { return }
            switch direction {
            case .up: selection = all[max(0, index - 1)].rawValue
            case .down: selection = all[min(all.count - 1, index + 1)].rawValue
            default: break
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings categories")
    }
}

private struct SettingsNavigationRow: View {
    var category: SettingsCategory
    var isSelected: Bool
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle()
                    .fill(isSelected ? Palette.onCoral : category.dot)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(category.title)
                    .font(.fw(.body, .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Palette.onCoral : Palette.ink)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Capsule().fill(isSelected ? Palette.coral : (isHovered ? Palette.hover : Color.clear)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(category.title)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("settings-tab-\(category.rawValue)")
    }
}

// MARK: - Page building blocks

/// A Settings page: a large mixed-weight title ("General settings": the category light, "settings"
/// semibold), then its sections as white cards.
private struct SettingsPage<Content: View>: View {
    var title: String
    var emphasis: String = String(localized: "settings")
    @ViewBuilder var content: Content

    // A native grouped form; the tab's name is the window's title.
    var body: some View {
        Form { content }
            .formStyle(.grouped)
    }
}

/// A section of a grouped form, with its title as the header.
private struct SettingsSection<Content: View>: View {
    var title: LocalizedStringKey?
    var content: Content

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        if let title {
            Section { content } header: { Text(title) }
        } else {
            Section { content }
        }
    }
}

/// Explanatory text under a setting, in the secondary colour.
private struct SettingsNote: View {
    var text: Text

    init(_ key: LocalizedStringKey) { text = Text(key) }
    init(verbatim string: String) { text = Text(verbatim: string) }

    var body: some View {
        text
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A settings row: the label leading, the value or control trailing.
private struct SettingsRow<Content: View>: View {
    var label: Text
    var content: Content

    init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        label = Text(key)
        self.content = content()
    }

    var body: some View {
        LabeledContent { content } label: { label }
    }
}

// MARK: - General

/// Automatic updates (Sparkle): version, the automation switches, the beta channel and Check Now.
struct UpdateSettingsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var updates = model.updates
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Fontwell").font(.fw(.small, .medium)).foregroundStyle(Palette.ink2)
                (Text("Version ").font(.fw(.headline, .light))
                    + Text(verbatim: updates.currentVersion).font(.fw(size: 22, .semibold))
                    + Text(verbatim: updates.lastChecked.map { " · " + String(localized: "checked \($0.formatted(.relative(presentation: .named)))") } ?? "").font(.fw(.headline, .light)).foregroundStyle(Palette.ink2))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if updates.isConfigured {
                Button("Check Now") { updates.check() }
                    .buttonStyle(IndexButtonStyle(kind: .primary, height: 38))
                    .disabled(!updates.canCheck)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .background(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous).fill(Palette.surface))
        .accessibilityElement(children: .contain)
        SettingsSection("Updates") {
            if updates.isConfigured {
                Toggle("Check for updates automatically", isOn: $updates.automaticallyChecks)
                Toggle("Download and install updates automatically", isOn: $updates.automaticallyDownloads)
                    .disabled(!updates.automaticallyChecks)
                Toggle("Get beta updates", isOn: $updates.betaUpdates)
                SettingsNote("Updates come from macloving.app and are verified with Fontwell's release signature before they install. They never ask for your password or any new permission.")
            } else {
                SettingsNote("Updates aren't set up for this build.")
            }
        }
    }
}

struct GeneralSettings: View {
    @AppStorage(SettingsKey.appearance) private var appearance = "system"
    @AppStorage(SettingsKey.showMenuBarItem) private var showMenuBar = false
    @AppStorage(SettingsKey.keepRunningInBackground) private var keepRunning = false
    @AppStorage(SettingsKey.restoreWindows) private var restoreWindows = true
    @AppStorage(SettingsKey.floatOnTop) private var floatOnTop = false
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var loginError: String?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        SettingsPage(title: String(localized: "General")) {
            SettingsSection {
                VStack(alignment: .leading, spacing: 6) {
                Toggle("Open Fontwell at login", isOn: Binding(get: { launchAtLogin }, set: { value in
                    do {
                        try LaunchAtLogin.set(value)
                        loginError = nil
                    } catch {
                        loginError = error.localizedDescription
                    }
                    launchAtLogin = LaunchAtLogin.isEnabled
                }))
                SettingsNote(verbatim: loginError ?? LaunchAtLogin.statusDescription)
                if loginError != nil {
                    Button("Open Login Items Settings") { LaunchAtLogin.openLoginItemsSettings() }
                        .buttonStyle(IndexButtonStyle(kind: .quiet))
                }
                }
                Toggle("Keep running in the background when the window is closed", isOn: $keepRunning)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Show Fontwell in the menu bar", isOn: $showMenuBar)
                    SettingsNote("The menu bar item gives quick access to recent sets, activation and auto-activation. Fontwell still appears in the Dock as a normal app.")
                }
            }
            SettingsSection {
                SettingsRow("Show Fontwell") {
                    ShortcutRecorder(action: .showFontwell)
                }
                SettingsRow("Appearance") {
                    IndexSegmented(selection: $appearance, options: [("system", "System"), ("light", "Light"), ("dark", "Dark")])
                        .accessibilityLabel("Appearance")
                }
                Toggle("Restore windows when reopening", isOn: $restoreWindows)
                Toggle("Keep the main window above other apps (Float on Top)", isOn: $floatOnTop)
            }
            UpdateSettingsSection()
            SettingsSection {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow("Permissions") {
                        Button("Permissions Guide…") { openWindow(id: "permissions") }
                    }
                    SettingsNote("What macOS may ask about on Fontwell's behalf, why, and how to change it.")
                }
            }
        }
    }
}

// MARK: - Sidebar

struct SidebarSettings: View {
    @AppStorage(SettingsKey.hiddenBuiltInSources) private var hiddenSourcesRaw = ""
    @AppStorage(SettingsKey.hiddenSections) private var hiddenSectionsRaw = ""
    @AppStorage(SettingsKey.sectionOrder) private var sectionOrderRaw = ""

    private var order: [SidebarSection] {
        let stored = sectionOrderRaw.split(separator: ",").compactMap { SidebarSection(rawValue: String($0)) }
        return stored + SidebarSection.allCases.filter { !stored.contains($0) }
    }

    var body: some View {
        SettingsPage(title: String(localized: "Go To")) {
            VStack(alignment: .leading, spacing: 8) {
                IndexLabel("Sections (drag to reorder)").padding(.leading, 6)
                // Fontwell rows with hairlines; drag a row onto another to move it there.
                VStack(spacing: 0) {
                    ForEach(Array(order.enumerated()), id: \.element) { index, section in
                        SectionOrderRow(section: section,
                                        isShown: toggle(section.rawValue, in: $hiddenSectionsRaw),
                                        canMoveUp: index > 0,
                                        canMoveDown: index < order.count - 1,
                                        showsRule: index < order.count - 1,
                                        move: { moved, target in move(moved, to: target) },
                                        step: { offset in step(section, by: offset) })
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .indexBox(radius: Ink.cardRadius)
            }
            SettingsSection("Built-in Sources") {
                ForEach(BuiltInSource.allCases) { source in
                    Toggle(source.item.defaultTitle, isOn: toggle(source.rawValue, in: $hiddenSourcesRaw))
                        .toggleStyle(IndexCheckboxStyle())
                }
            }
            Button("Restore Defaults") {
                hiddenSourcesRaw = ""
                hiddenSectionsRaw = ""
                sectionOrderRaw = ""
            }
        }
    }

    /// Moves `moved` to where `target` is (after it when moving down, before it when moving up).
    private func move(_ moved: SidebarSection, to target: SidebarSection) {
        var sections = order
        guard moved != target, let from = sections.firstIndex(of: moved), let to = sections.firstIndex(of: target) else { return }
        sections.remove(at: from)
        sections.insert(moved, at: to)
        sectionOrderRaw = sections.map(\.rawValue).joined(separator: ",")
    }

    /// Moves a section one place up (-1) or down (+1), for VoiceOver and the keyboard.
    private func step(_ section: SidebarSection, by offset: Int) {
        let sections = order
        guard let index = sections.firstIndex(of: section), sections.indices.contains(index + offset) else { return }
        move(section, to: sections[index + offset])
    }

    /// A "shown" toggle backed by a comma-separated hidden list.
    private func toggle(_ key: String, in storage: Binding<String>) -> Binding<Bool> {
        Binding(get: { !storage.wrappedValue.split(separator: ",").map(String.init).contains(key) }, set: { shown in
            var set = Set(storage.wrappedValue.split(separator: ",").map(String.init))
            if shown { set.remove(key) } else { set.insert(key) }
            storage.wrappedValue = set.sorted().joined(separator: ",")
        })
    }
}

/// One section in Settings › Go To: a drag handle, its check box, and a hairline below. Dragging
/// it onto another row moves it there; VoiceOver has Move Up and Move Down.
private struct SectionOrderRow: View {
    var section: SidebarSection
    var isShown: Binding<Bool>
    var canMoveUp: Bool
    var canMoveDown: Bool
    var showsRule: Bool
    var move: (SidebarSection, SidebarSection) -> Void
    var step: (Int) -> Void
    @State private var isTargeted = false

    var body: some View {
        HStack(spacing: 10) {
            IndexGlyph("line.3.horizontal")
                .glyphSize(11)
                .foregroundStyle(Palette.ink3)
                .accessibilityHidden(true)
            Toggle(section.title, isOn: isShown)
                .toggleStyle(IndexCheckboxStyle())
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isTargeted ? Palette.hover : Color.clear))
        .overlay(alignment: .bottom) {
            if showsRule { Rectangle().fill(Palette.ink.opacity(0.1)).frame(height: 1).padding(.horizontal, 10) }
        }
        .contentShape(Rectangle())
        .draggable("goto-section:" + section.rawValue)
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, raw.hasPrefix("goto-section:"),
                  let moved = SidebarSection(rawValue: String(raw.dropFirst("goto-section:".count))) else { return false }
            move(moved, section)
            return true
        } isTargeted: { isTargeted = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            if canMoveUp { Button("Move Up") { step(-1) } }
            if canMoveDown { Button("Move Down") { step(1) } }
        }
    }
}

// MARK: - Import

struct ImportSettings: View {
    @AppStorage(SettingsKey.importSkipDuplicates) private var skipDuplicates = true
    @AppStorage(SettingsKey.importCollisionPolicy) private var collisionRaw = CollisionPolicy.keepBoth.rawValue
    @AppStorage(SettingsKey.importActivate) private var activate = false
    @AppStorage(SettingsKey.importCreateSets) private var createSets = true

    var body: some View {
        SettingsPage(title: String(localized: "Import")) {
            SettingsSection {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Skip exact duplicates", isOn: $skipDuplicates)
                    SettingsNote("An exact duplicate has the same file contents as a font already in the destination library.")
                }
                VStack(alignment: .leading, spacing: 8) {
                    SettingsRow("When a font has the same name but a different file") {
                        FWPicker(selection: $collisionRaw,
                                 options: CollisionPolicy.allCases.map { ($0.rawValue, $0.title) },
                                 accessibilityLabel: String(localized: "When a font has the same name but a different file"))
                            .fixedSize()
                    }
                    SettingsNote("Fontwell never silently discards a different version. “Replace older versions” moves the older copy to the library trash.")
                }
                Toggle("Activate fonts after importing", isOn: $activate)
                Toggle("Create nested sets from folder structure", isOn: $createSets)
            }
        }
    }
}

// MARK: - Activation

struct ActivationSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.fwOverlays) private var overlays
    @AppStorage(SettingsKey.activateEntireFamily) private var entireFamily = false
    @AppStorage(SettingsKey.restoreManualActivations) private var restoreManual = true
    @AppStorage(SettingsKey.deactivateManualOnQuit) private var deactivateManual = false
    @AppStorage(SettingsKey.deactivateAutoOnQuit) private var deactivateAuto = true
    @State private var counts: [String: Int] = [:]

    var body: some View {
        SettingsPage(title: String(localized: "Activation")) {
            SettingsSection {
                Toggle("Activate the entire family when activating a style", isOn: $entireFamily)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Restore my activations when Fontwell opens", isOn: $restoreManual)
                        .disabled(deactivateManual)
                    SettingsNote("Activations last for your login session. When this is on, Fontwell re-activates your manual activations after a restart.")
                }
            }
            SettingsSection("When Fontwell Quits") {
                SettingsRow("Temporary activations") { Text("Always removed") }
                Toggle("Deactivate fonts I activated manually", isOn: $deactivateManual)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Deactivate fonts activated automatically for missing fonts", isOn: $deactivateAuto)
                    SettingsNote("App Set fonts stay active while their app is running and are released when it quits. Fontwell never deactivates system fonts, installed fonts or fonts activated by other apps.")
                }
            }
            SettingsSection("Current Activations") {
                SettingsRow("Files activated by Fontwell") { count("files") }
                SettingsRow("Manual") { count("manual") }
                SettingsRow("Temporary") { count("temporary") }
                SettingsRow("App Sets") { count("appSet") }
                SettingsRow("Auto-activated") { count("missing") }
                Button("Deactivate Everything Fontwell Activated…") {
                    overlays?.alert(
                        title: String(localized: "Deactivate every font Fontwell activated?"),
                        message: String(localized: "Apps that are using these fonts may show substitutes until you activate them again. Installed and system fonts aren't affected."),
                        actions: [
                            .cancel(),
                            .destructive(String(localized: "Deactivate All")) {
                                Task {
                                    _ = await model.activation.deactivateAllFontwellActivations()
                                    await loadCounts()
                                }
                            },
                        ])
                }
                .buttonStyle(IndexButtonStyle(kind: .destructive))
            }
        }
        .task { await loadCounts() }
    }

    private func count(_ key: String) -> some View {
        Text((counts[key] ?? 0).formatted())
            .font(.fw(size: 16, .semibold))
            .foregroundStyle(Palette.ink)
            .monospacedDigit()
    }

    private func loadCounts() async {
        let records = await model.activation.service.records()
        var result: [String: Int] = ["files": records.count]
        for record in records.values {
            for owner in record.owners {
                switch owner {
                case .manual: result["manual", default: 0] += 1
                case .temporary: result["temporary", default: 0] += 1
                case .appSet: result["appSet", default: 0] += 1
                case .missingFont: result["missing", default: 0] += 1
                }
            }
        }
        counts = result
    }
}

// MARK: - Auto Activation

struct AutoActivationSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.autoActivationEnabled) private var enabled = false
    @AppStorage(SettingsKey.autoActivationSilent) private var silent = false
    @AppStorage(SettingsKey.autoActivationPaused) private var paused = false
    @AppStorage(SettingsKey.autoActivationEntireFamily) private var entireFamily = false
    @State private var expanded: String?

    var body: some View {
        SettingsPage(title: String(localized: "Auto Activation")) {
            SettingsSection {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Auto-activate missing fonts", isOn: $enabled)
                        .accessibilityIdentifier("auto-activation-toggle")
                    SettingsNote("When you switch to an enabled app, Fontwell checks its front document for fonts that aren't active and offers to activate exact matches. It never substitutes a different font on its own.")
                }
                Toggle("Silent Mode: activate unique exact matches without asking", isOn: $silent).disabled(!enabled)
                Toggle("Activate the entire family", isOn: $entireFamily).disabled(!enabled)
                Toggle("Pause auto-activation", isOn: $paused).disabled(!enabled)
                SettingsRow("Check the front app now") { ShortcutRecorder(action: .checkMissingFonts) }
            }
            SettingsSection("Apps") {
                ForEach(model.integrations.descriptors) { descriptor in
                    IntegrationRow(descriptor: descriptor, isExpanded: expanded == descriptor.id) {
                        expanded = expanded == descriptor.id ? nil : descriptor.id
                    }
                }
            }
            HStack(spacing: 10) {
                Button("Open Privacy & Security › Automation") { AutomationPermissions.openAutomationSettings() }
                Button("Refresh App List") { model.integrations.refreshInstalled() }
            }
        }
        .onAppear { model.integrations.refreshInstalled() }
    }
}

struct IntegrationRow: View {
    var descriptor: IntegrationDescriptor
    var isExpanded: Bool
    var toggleExpanded: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let installed = model.integrations.installed[descriptor.id]
        let permission = model.integrations.permissions[descriptor.id]
        let canEnable = installed != nil && !descriptor.capabilities.isEmpty && descriptor.permission == .automation
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Group {
                    if let installed {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: installed.url.path)).resizable()
                    } else {
                        IndexGlyph(descriptor.id == "documents" ? "doc.text.magnifyingglass" : "app.dashed").foregroundStyle(Palette.ink3)
                    }
                }
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(descriptor.name)
                        ForEach(Array(descriptor.capabilities).sorted { $0.rawValue < $1.rawValue }, id: \.self) { capability in
                            TileChip(text: capability.title)
                        }
                    }
                    Text(statusLine(installed: installed, permission: permission)).font(.fw(.caption)).foregroundStyle(Palette.ink2)
                }
                Spacer()
                if canEnable {
                    Toggle("Enabled", isOn: Binding(get: { model.integrations.isEnabled(descriptor.id) }, set: { model.integrations.setEnabled(descriptor.id, $0) }))
                        .labelsHidden()
                        .toggleStyle(IndexSwitchStyle())
                        .fixedSize()
                        .accessibilityLabel("Enable \(descriptor.name)")
                }
                Button(isExpanded ? "Less" : "Details", action: toggleExpanded)
                    .buttonStyle(IndexButtonStyle(kind: .quiet))
            }
            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    detail("Status", descriptor.verification.title)
                    detail("How it works", descriptor.mechanism)
                    detail("Permission", descriptor.permission.title)
                    detail("Versions", descriptor.supportedVersions)
                    detail("Limitations", descriptor.limitations)
                    if let output = model.integrations.diagnostics[descriptor.id] {
                        Text(output).font(.fwCode(.caption, .regular)).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading).indexBox(radius: Ink.radius, fill: Palette.field)
                    }
                    HStack {
                        if installed != nil, descriptor.permission == .automation {
                            Button("Run Diagnostics") { Task { await model.integrations.runDiagnostics(descriptor.id) } }
                            if permission == .notDetermined || permission == .appNotRunning {
                                Button("Request Permission") { model.integrations.requestPermission(descriptor.id) }
                            }
                            if permission == .denied {
                                Button("Open Automation Settings") { AutomationPermissions.openAutomationSettings() }
                            }
                        }
                        if descriptor.id == "figma" {
                            Button("Show Plug-in Folder") { revealFigmaPlugin() }
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(.leading, 34)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    private func statusLine(installed: InstalledApp?, permission: AutomationPermission?) -> String {
        if descriptor.id == "documents" { return String(localized: "Always available · \(descriptor.verification.title)") }
        guard let installed else { return String(localized: "Not installed · \(descriptor.verification.title)") }
        var parts = [String(localized: "Installed \(installed.version ?? "")")]
        switch descriptor.verification {
        case .connectorRequired, .manualCheckOnly: parts.append(descriptor.verification.title)
        default:
            if descriptor.permission == .automation { parts.append(String(localized: "Automation: \((permission ?? .unknown).title)")) }
            parts.append(descriptor.verification.title)
        }
        return parts.joined(separator: " · ")
    }

    private func detail(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.fwMono(.caption, .medium)).foregroundStyle(Palette.ink2).frame(width: 110, alignment: .leading)
            Text(value).font(.fw(.caption)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func revealFigmaPlugin() {
        if let url = Bundle.main.url(forResource: "FigmaPlugin", withExtension: nil) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

// MARK: - Sources

struct SourcesSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.googleAutoRefresh) private var autoRefresh = false
    @AppStorage(SettingsKey.googleLoadPreviews) private var loadPreviews = true
    @State private var googleSize: Int64 = 0

    var body: some View {
        SettingsPage(title: String(localized: "Sources")) {
            SettingsSection("Google Fonts") {
                Toggle("Refresh the catalog automatically (weekly)", isOn: $autoRefresh)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Load small preview files while browsing", isOn: $loadPreviews)
                    SettingsNote("Previews download a few kilobytes per family from fonts.googleapis.com as you scroll. Full families download only when you choose Download.")
                }
                SettingsRow("Catalog") {
                    Text(model.google.fetchedAt.map { "\(model.google.families.count) families, synced \($0.formatted(date: .abbreviated, time: .shortened))" } ?? String(localized: "Not synced"))
                }
                SettingsRow("Storage used") { Text(googleSize.formattedBytes).font(.fwMono(.caption, .medium)) }
                HStack {
                    Button("Sync Catalog") { model.google.refresh() }.disabled(model.google.isRefreshing)
                    Button("Clear Preview Files") {
                        Task {
                            await model.google.service.clearPreviews()
                            googleSize = await model.google.service.cacheSize()
                        }
                    }
                }
            }
            SettingsSection("Adobe Fonts") {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow("Status") { Text(model.adobe.status.title) }
                    SettingsNote(verbatim: model.adobe.status.explanation)
                }
                Button("Check Again") { Task { await model.adobe.refresh() } }
            }
            SettingsSection("Referenced Folders") {
                if model.folders.folders.isEmpty {
                    Text("No folders. Use + › Add Folder in the main window.").foregroundStyle(Palette.ink2)
                }
                ForEach(model.folders.folders) { folder in
                    HStack {
                        IndexGlyph(folder.status.symbolName)
                        VStack(alignment: .leading) {
                            Text(folder.name)
                            Text(folder.path).font(.fw(.caption)).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text(folder.status.title).font(.fwMono(.caption, .medium)).foregroundStyle(Palette.ink2)
                        if folder.status == .permissionDenied || folder.status == .missing {
                            Button("Locate…") {
                                if let url = FilePanels.chooseFolder(message: String(localized: "Choose the folder again."), prompt: String(localized: "Choose")) {
                                    Task { await model.folders.reauthorize(folder.id, url: url) }
                                }
                            }
                        }
                    }
                }
            }
            SettingsSection("Libraries") {
                if model.libraries.libraries.isEmpty {
                    Text("No libraries open.").foregroundStyle(Palette.ink2)
                }
                ForEach(model.libraries.libraries) { library in
                    HStack {
                        IndexGlyph(library.status.symbolName)
                        VStack(alignment: .leading) {
                            Text(library.name)
                            Text(library.url.path).font(.fw(.caption)).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text(library.syncProvider ?? library.status.title).font(.fwMono(.caption, .medium)).foregroundStyle(Palette.ink2)
                        Button("Reveal") { model.libraries.reveal(library.id) }
                    }
                }
            }
        }
        .task { googleSize = await model.google.service.cacheSize() }
    }
}

// MARK: - Advanced

struct AdvancedSettings: View {
    @Environment(AppModel.self) private var model
    @State private var cacheSize: Int64 = 0
    @State private var includePaths = false
    @State private var rebuilding = false
    @State private var confirmRebuild = false

    var body: some View {
        SettingsPage(title: String(localized: "Advanced")) {
            SettingsSection("Index & Cache") {
                SettingsRow("Indexed") { Text("\(model.catalog.faceCount) styles in \(model.catalog.files.count) files") }
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRow("Fontwell cache size") { Text(cacheSize.formattedBytes).font(.fwMono(.caption, .medium)) }
                    SettingsNote("Only Fontwell's own index and preview cache are cleared. macOS font caches and other apps' caches are never touched.")
                }
                HStack {
                    Button("Clear Preview Cache") {
                        Task {
                            await model.clearPreviewCaches()
                            cacheSize = await model.cacheSize()
                        }
                    }
                    Button("Rebuild Index…") { confirmRebuild = true }
                        .disabled(rebuilding)
                    if rebuilding { FWSpinner() }
                }
            }
            SettingsSection("Diagnostics") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Include full file paths", isOn: $includePaths)
                    SettingsNote("Diagnostics include versions, counts, settings, integration states and recent events. Paths are shortened unless you include them. Nothing is sent anywhere; you choose where to save the file.")
                }
                Button("Export Diagnostics…") { exportDiagnostics() }
            }
            SettingsSection("Warnings & Memory") {
                Button("Reset All Warnings") { UserDefaults.fontwell.removeObject(forKey: SettingsKey.suppressedWarnings) }
                Button("Forget Remembered Missing-Font Choices (\(model.organization.rememberedMappings.count))") { model.organization.forgetMappings() }
                    .disabled(model.organization.rememberedMappings.isEmpty)
                Button("Show Welcome Screen Again") { FontwellOnboarding.show(model: model) }
            }
        }
        .task { cacheSize = await model.cacheSize() }
        .fwDialog(String(localized: "Rebuild the font index?"), isPresented: $confirmRebuild,
                  message: String(localized: "Fontwell re-reads every font. Tags, favorites, sets and activations are kept."),
                  actions: [
                      .cancel(),
                      .primary(String(localized: "Rebuild Index")) {
                          rebuilding = true
                          Task {
                              await model.rebuildIndex()
                              rebuilding = false
                              cacheSize = await model.cacheSize()
                          }
                      },
                  ])
    }

    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Fontwell Diagnostics.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let include = includePaths
        Task {
            do {
                try await DiagnosticsExporter.export(model: model, includePaths: include, to: url)
                model.jobs.showToast(String(localized: "Diagnostics saved"))
            } catch {
                model.jobs.presentedResult = BatchResult(title: String(localized: "Export Diagnostics"), failed: [.init(name: url.lastPathComponent, reason: error.localizedDescription)])
            }
        }
    }
}

// MARK: - About

struct AboutSettings: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        let info = Bundle.main.infoDictionary ?? [:]
        // The same page and section layout as the other pages, so insets and headings line up.
        SettingsPage(title: String(localized: "About"), emphasis: "Fontwell") {
            SettingsSection {
                HStack(spacing: 14) {
                    Image(nsImage: Theme.appIcon).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fontwell").font(.fw(.title3, .semibold))
                        (Text("Version ").font(.fw(.body)) + Text(verbatim: info["CFBundleShortVersionString"] as? String ?? "?").font(.fw(size: 16, .semibold))).foregroundStyle(Palette.ink2)
                        Text("Every font, ready when needed.").foregroundStyle(Palette.ink2)
                    }
                }
            }
            SettingsSection("Privacy") {
                Text("Fontwell is local-first. There's no account, analytics, advertising or tracking. It contacts the network only to sync the Google Fonts catalog, download Google previews and families, download icon collections, and check for Fontwell updates, each at your request or per the preferences you set. Diagnostics are exported only when you ask, to a file you choose.")
            }
            SettingsSection("Acknowledgements") {
                Text("Fontwell uses Apple frameworks, Sparkle for updates (© the Sparkle Project, MIT License) and Macloving's shared About and welcome windows. Its interface is set in Inter Tight and Geist Mono, with Fraunces, Bricolage Grotesque, Caveat, Zilla Slab and UnifrakturMaguntia as category examples (© their project authors), all under the SIL Open Font License 1.1. No other third-party code is bundled.")
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(DownloadableIconCollection.all) { collection in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(collection.name).font(.fw(.body, .semibold))
                        Text(collection.attribution).font(.fw(.caption)).foregroundStyle(Palette.ink2)
                        Button(collection.homepage.absoluteString) { openURL(collection.homepage) }
                            .buttonStyle(IndexButtonStyle(kind: .quiet))
                            .accessibilityAddTraits(.isLink)
                    }
                }
                SettingsNote("Google Fonts families are distributed under the SIL Open Font License or Apache License; each download includes its license file.")
            }
        }
    }
}

// MARK: - Shortcut recorder

struct ShortcutRecorder: View {
    var action: GlobalHotKeyCenter.Action
    @State private var shortcut: KeyShortcut?
    @State private var recording = false

    var body: some View {
        HStack(spacing: 6) {
            ShortcutCaptureField(isRecording: $recording) { captured in
                shortcut = captured
                KeyShortcut.save(captured, action.settingsKey)
                GlobalHotKeyCenter.shared.register(action, captured)
                recording = false
            }
            .frame(width: 0, height: 0)
            Button(recording ? String(localized: "Type shortcut…") : (shortcut?.displayString ?? String(localized: "Record Shortcut"))) {
                recording.toggle()
            }
            .frame(minWidth: 120)
            if shortcut != nil {
                Button {
                    shortcut = nil
                    KeyShortcut.save(nil, action.settingsKey)
                    GlobalHotKeyCenter.shared.register(action, nil)
                } label: {
                    IndexGlyph("xmark")
                }
                .buttonStyle(IndexIconButtonStyle(size: 26))
                .accessibilityLabel("Clear shortcut")
            }
            if GlobalHotKeyCenter.shared.failures.contains(action) {
                IndexGlyph("exclamationmark.triangle").foregroundStyle(Palette.ink).fwHelp("This shortcut is used by another app.").accessibilityLabel("This shortcut is used by another app.")
            }
        }
        .onAppear { shortcut = KeyShortcut.load(action.settingsKey) }
    }
}

/// Captures the next key combination while recording.
struct ShortcutCaptureField: NSViewRepresentable {
    @Binding var isRecording: Bool
    var onCapture: (KeyShortcut) -> Void

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.onCapture = onCapture
        return view
    }

    func updateNSView(_ view: CaptureView, context: Context) {
        view.onCapture = onCapture
        view.onCancel = { isRecording = false }
        if isRecording, view.window?.firstResponder !== view {
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
    }

    final class CaptureView: NSView {
        var onCapture: ((KeyShortcut) -> Void)?
        var onCancel: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { onCancel?(); return } // Escape
            if let shortcut = KeyShortcut(event: event) { onCapture?(shortcut) } else { NSSound.beep() }
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, event.type == .keyDown, let shortcut = KeyShortcut(event: event) else { return false }
            onCapture?(shortcut)
            return true
        }
    }
}
