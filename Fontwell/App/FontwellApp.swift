import AppKit
import SwiftUI

@main
struct FontwellApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Fontwell", id: "main") {
            WorkspaceView()
                .fwOverlayHost()
                .fontwellDesign()
                .environment(delegate.model)
                .defaultAppStorage(.fontwell)
                .background(WindowConfigurator())
                .task { if !AppEnvironment.isRunningUnitTests { await delegate.model.start() } }
                // Links and files are handled by the app delegate; reuse this window for them
                // instead of letting SwiftUI open a new one.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(width: 1280, height: 800)
        // No title bar or system toolbar: the window draws its own top bar inside the card.
        .windowStyle(.hiddenTitleBar)
        // The window can't shrink below what its content needs (the top bar would clip).
        .windowResizability(.contentMinSize)
        .commands { FontwellCommands(model: delegate.model) }

        WindowGroup("Font Details", id: "detail", for: UUID.self) { $faceID in
            FontDetailWindow(faceID: faceID)
                // Liquid Glass window profile (owner, 21 Nov 2026).
                .glassWindowContainer()
                .fwOverlayHost()
                .fontwellDesign()
                .environment(delegate.model)
                .defaultAppStorage(.fontwell)
        }
        .defaultSize(width: 1180, height: 820)
        // Bands: the window draws its own strip beside the window buttons.
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])

        Window("Permissions", id: "permissions") {
            PermissionsGuideWindow()
                .fwOverlayHost()
                .fontwellDesign()
                .paperWindowBackground()
                .environment(delegate.model)
                .defaultAppStorage(.fontwell)
        }
        .defaultSize(width: 640, height: 720)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])

        Settings {
            SettingsView()
                .fwOverlayHost()
                .fontwellDesign()
                .environment(delegate.model)
                .defaultAppStorage(.fontwell)
        }

        MenuBarExtra("Fontwell", image: "MenuBarIcon", isInserted: delegate.chrome.menuBarBinding) {
            MenuBarContent()
                .environment(delegate.model)
                .defaultAppStorage(.fontwell)
        }
    }
}

/// App lifecycle: opening files/links from Finder, the Dock and connectors; releasing temporary
/// activations before quitting; background behaviour.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let chrome = AppChrome()

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The main window has no title bar, so tabs make no sense: no Show Tab Bar or Merge All Windows items.
        NSWindow.allowsAutomaticWindowTabbing = false
        // Native scroll bars (owner, 21 Nov 2026): macOS draws them, following System Settings.
        // `ThinScroller` stays in the project but is no longer installed.
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The "Family name" sample is gone: empty preview text means the Sentence sample.
        if (UserDefaults.fontwell.string(forKey: SettingsKey.previewText) ?? "").isEmpty {
            UserDefaults.fontwell.set(PreviewPreset.defaultText, forKey: SettingsKey.previewText)
        }
        applyAppearance()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyAppearance() }
        }
        #if DEBUG
        DebugAutomation.install(model: model)
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        model.open(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.activation.shutdownSynchronously()
        return .terminateNow
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let item = NSMenuItem(title: String(localized: "Check Front App for Missing Fonts"), action: #selector(checkFrontApp), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func checkFrontApp() {
        Task { await model.integrations.checkFrontmostApp() }
    }

    private var lastAppearance: String?

    private func applyAppearance() {
        chrome.syncFromDefaults()
        let appearance = UserDefaults.fontwell.string(forKey: SettingsKey.appearance) ?? "system"
        guard appearance != lastAppearance else { return }
        lastAppearance = appearance
        switch appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}

/// Applies window-level preferences (Float on Top, state restoration) to the hosting NSWindow.
/// Only touches the window when a value actually changes, so it never feeds back into layout.
struct WindowConfigurator: NSViewRepresentable {
    @AppStorage(SettingsKey.floatOnTop) private var floatOnTop = false
    @AppStorage(SettingsKey.restoreWindows) private var restoreWindows = true

    final class Coordinator {
        var configuredWindow: NSWindow?
        var level: NSWindow.Level?
        var restorable: Bool?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        let float = floatOnTop
        let restore = restoreWindows
        DispatchQueue.main.async { Self.configure(view.window, coordinator: coordinator, floatOnTop: float, restore: restore) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        let float = floatOnTop
        let restore = restoreWindows
        DispatchQueue.main.async { Self.configure(view.window, coordinator: coordinator, floatOnTop: float, restore: restore) }
    }

    @MainActor
    private static func configure(_ window: NSWindow?, coordinator: Coordinator, floatOnTop: Bool, restore: Bool) {
        guard let window else { return }
        if coordinator.configuredWindow !== window {
            coordinator.configuredWindow = window
            coordinator.level = nil
            coordinator.restorable = nil
            if window.identifier == nil { window.identifier = NSUserInterfaceItemIdentifier("main") }
        }
        let level: NSWindow.Level = floatOnTop ? .floating : .normal
        if coordinator.level != level {
            coordinator.level = level
            window.level = level
        }
        if coordinator.restorable != restore {
            coordinator.restorable = restore
            window.isRestorable = restore
        }
    }
}

/// Scene-level preferences that must not be bound directly to `@AppStorage`: SwiftUI's
/// MenuBarExtra writes its `isInserted` binding on every update, which would re-post defaults
/// notifications forever. This only writes when the value really changes.
@MainActor
@Observable
final class AppChrome {
    private(set) var showMenuBar = UserDefaults.fontwell.bool(forKey: SettingsKey.showMenuBarItem)

    var menuBarBinding: Binding<Bool> {
        Binding(get: { self.showMenuBar }, set: { newValue in
            guard newValue != self.showMenuBar else { return }
            self.showMenuBar = newValue
            UserDefaults.fontwell.set(newValue, forKey: SettingsKey.showMenuBarItem)
        })
    }

    func syncFromDefaults() {
        let stored = UserDefaults.fontwell.bool(forKey: SettingsKey.showMenuBarItem)
        if stored != showMenuBar { showMenuBar = stored }
    }
}
