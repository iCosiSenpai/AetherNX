import SwiftUI

/// The panes of Preferences (⌘,). The open pane is kept in the defaults, so a menu item can open Preferences at a pane
/// (`show`, then the system's openSettings) and Preferences opens where the person left it.
enum PreferencesPane: String, CaseIterable, Identifiable {
    case general, appearance, library, building, engines, devices, saves, online, companion, updates, requirements

    /// No dot in it: Preferences reads it with `@AppStorage`, whose key-value observing reads a dot as a key path and then reports a change on
    /// every update, which redrew the open Preferences window without end (100 % of a core). A pane kept under the old name opens at General once.
    static let key = "studioPreferencesPane"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .library: "Library"
        case .building: "Building"
        case .engines: "Engines"
        case .devices: "iPhone & iPad"
        case .saves: "Saves, Mods & Cheats"
        case .online: "Online"
        case .companion: "Companion"
        case .updates: "Updates"
        case .requirements: "Requirements"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .library: "books.vertical"
        case .building: "hammer"
        case .engines: "engine.combustion"
        case .devices: "iphone"
        case .saves: "icloud"
        case .online: "network"
        case .companion: "iphone.radiowaves.left.and.right"
        case .updates: "arrow.down.circle"
        case .requirements: "checklist"
        }
    }

    @MainActor static func show(_ pane: PreferencesPane) {
        UserDefaults.standard.set(pane.rawValue, forKey: key)
    }
}
