import SwiftUI
import Foundation

/// Every selectable destination in the sidebar.
enum SidebarItem: Hashable, Codable, Sendable {
    /// The dashboard of summary cards; the first tab.
    case overview
    case allFonts
    case systemFonts
    case active
    case starred
    case recents
    case google
    case adobe
    case icons
    case smartFilters
    case smartFilter(UUID)
    case library(UUID)
    case set(UUID)
    case folder(UUID, subpath: String?)
    case tag(UUID)
    case appSets
    case appSet(UUID)

    /// Whether the destination is a regular font browser (as opposed to a special page).
    var isFontBrowser: Bool {
        switch self {
        case .overview, .google, .icons, .smartFilters, .appSets: false
        default: true
        }
    }

    var defaultTitle: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .allFonts: String(localized: "All Fonts")
        case .systemFonts: String(localized: "System Fonts")
        case .active: String(localized: "Active")
        case .starred: String(localized: "Starred")
        case .recents: String(localized: "Recents")
        case .google: "Google Fonts"
        case .adobe: "Adobe Fonts"
        case .icons: String(localized: "Icon Fonts")
        case .smartFilters: String(localized: "Smart Filters")
        case .appSets: String(localized: "App Sets")
        case .smartFilter, .library, .set, .folder, .tag, .appSet: ""
        }
    }

    var symbolName: String {
        switch self {
        case .overview: "square.grid.2x2.home"
        case .allFonts: "textformat"
        case .systemFonts: "desktopcomputer"
        case .active: "checkmark.circle"
        case .starred: "star"
        case .recents: "clock"
        case .google: "globe"
        case .adobe: "cloud"
        case .icons: "square.grid.3x3"
        case .smartFilters: "line.3.horizontal.decrease.circle"
        case .smartFilter: "line.3.horizontal.decrease.circle"
        case .library: "books.vertical"
        case .set: "rectangle.stack"
        case .folder(_, let subpath): subpath == nil ? "folder" : "folder"
        case .tag: "tag"
        case .appSets: "app.badge"
        case .appSet: "app"
        }
    }
}

/// Built-in sidebar sections that can be shown, hidden and reordered in Settings.
enum SidebarSection: String, Codable, CaseIterable, Identifiable, Sendable {
    case overview, cloud, tools, libraries, folders, tags, appSets

    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .cloud: String(localized: "Cloud")
        case .tools: String(localized: "Tools")
        case .libraries: String(localized: "Libraries")
        case .folders: String(localized: "Folders")
        case .tags: String(localized: "Tags")
        case .appSets: String(localized: "App Sets")
        }
    }
}

/// Individually hideable built-in sources.
enum BuiltInSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case allFonts, systemFonts, active, starred, recents, google, adobe, icons, smartFilters

    var id: String { rawValue }
    var item: SidebarItem {
        switch self {
        case .allFonts: .allFonts
        case .systemFonts: .systemFonts
        case .active: .active
        case .starred: .starred
        case .recents: .recents
        case .google: .google
        case .adobe: .adobe
        case .icons: .icons
        case .smartFilters: .smartFilters
        }
    }
    var section: SidebarSection {
        switch self {
        case .allFonts, .systemFonts, .active, .starred, .recents: .overview
        case .google, .adobe: .cloud
        case .icons, .smartFilters: .tools
        }
    }
}
