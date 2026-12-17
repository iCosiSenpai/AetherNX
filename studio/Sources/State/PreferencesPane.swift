import SwiftUI

/// The panes of Preferences (⌘,). The open pane is kept in the defaults, so a menu item can open Preferences at a pane
/// (`show`, then the system's openSettings) and Preferences opens where the person left it.
enum PreferencesPane: String, CaseIterable, Identifiable {
    case general, library, building, engines, devices, saves, online, companion, updates, requirements

    static let key = "studio.preferencesPane"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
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
