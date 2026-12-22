import SwiftUI
import WidgetKit

/// The widget extension of AetherNX Companion (docs/companion.md, Live Activities and widgets): three widgets that read the shared snapshot, and the
/// job's Live Activity. Nothing is signed here: with no App Group in the build, every widget shows its neutral state.
@main
struct AetherNXCompanionWidgets: WidgetBundle {
    var body: some Widget {
        RecentGamesWidget()
        MacStateWidget()
        GameWidget()
        JobLiveActivity()
    }
}
