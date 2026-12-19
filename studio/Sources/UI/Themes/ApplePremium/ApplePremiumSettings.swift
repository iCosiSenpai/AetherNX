import SwiftUI

/// Settings in Apple Premium: under the nav row's "Settings", the panes as a column of rows beside the open pane, both on the window's
/// white, the selected pane in the sidebar's blue. The pane scrolls on its own; its scroller is at the window's edge.
struct ApplePremiumSettingsPage: View {
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            SettingsPaneList()
                .frame(width: 222)
                .padding(.leading, ApplePremium.margin - 10)   // the rows' words line up with the nav row's title
            SettingsPaneContent(pane: selection.settingsPane,
                                layout: StudioFormLayout(leading: 26, trailing: ApplePremium.margin, top: 4, bottom: 40, maxWidth: 720))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
