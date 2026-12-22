import SwiftUI

/// The panes of Settings (⌘,), a page of the main window that each theme draws. The open pane is `StudioSelection.settingsPane`, kept in
/// the defaults under `key`, so Settings opens where the person left it; `StudioPresentation.openSettings` opens it at a pane.
enum PreferencesPane: String, CaseIterable, Identifiable {
    case general, appearance, library, building, engines, devices, saves, online, companion, updates, requirements, space

    /// No dot in it: a dotted key read with `@AppStorage` is observed as a key path and reports a change on every update, which redrew
    /// the page without end (100 % of a core). A pane kept under the old name opens at General once.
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
        case .space: "Disk Space"
        }
    }

    /// The same symbols as the places of the window (Engines is a cube there and here).
    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .library: "books.vertical"
        case .building: "hammer"
        case .engines: "cube"
        case .devices: "iphone"
        case .saves: "icloud"
        case .online: "network"
        case .companion: "iphone.radiowaves.left.and.right"
        case .updates: "arrow.down.circle"
        case .requirements: "checklist"
        case .space: "internaldrive"
        }
    }

    /// A count beside a pane that needs a look: an update to install, a missing requirement (a check the Mac and the engine's report
    /// both make is counted once).
    @MainActor func badge(_ model: AppModel) -> Int {
        switch self {
        case .updates:
            return model.updates.hasUpdates ? 1 : 0
        case .requirements:
            return (model.engine == nil ? 1 : 0) + model.missingRequirements.count
        default:
            return 0
        }
    }
}
