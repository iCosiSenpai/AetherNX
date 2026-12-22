import SwiftUI

/// The places of the app: on an iPad the sidebar's rows, on an iPhone the library and the sheets that open from it.
enum Place: Hashable, CaseIterable {
    case library, mac, settings
}

/// A game's page as a value of a path. `source` names the cover or the feature the page opens from, so the zoom starts there.
struct GameRoute: Hashable {
    enum Source: String, Hashable {
        case cover, feature
    }

    let id: GameFolder.ID
    var source: Source = .cover

    var sourceID: String { "\(source.rawValue)-\(id)" }
}

/// Where the app is: the place on an iPad, the sheets on an iPhone, and the game pages open in the stack the place shows.
@MainActor
@Observable
final class Navigator {
    var place: Place = .library {
        didSet { if place != oldValue { path = [] } }
    }
    var path: [GameRoute] = []
    var showsMac = false
    var showsSettings = false
    /// The iPad's split view is shown (a regular width): the places are its sidebar, not sheets.
    var split = false

    func openMac() {
        if split { place = .mac } else { showsMac = true }
    }

    func openSettings() {
        if split { place = .settings } else { showsSettings = true }
    }
}
