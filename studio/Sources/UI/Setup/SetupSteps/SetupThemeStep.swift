import SwiftUI

/// Step 7, the peak of the walk: the four themes. Choosing one writes it at once (the window behind changes, as in Preferences); its
/// preview grows into the stage and fades into the window it became, the selection ring travels to it, and the stage takes its colours.
/// The arrow keys and a controller's directions choose too.
struct SetupThemeStep: View {
    let space: Namespace.ID
    let choose: (StudioTheme) -> Void
    @AppStorage(StudioTheme.key) private var storedTheme: String?

    var body: some View {
        let current = StudioTheme.effective(storedTheme)
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(title: Text("Choose a look"),
                         text: Text("Four ways to move through the same library. You can change it any time in Preferences → Appearance or View → Theme."))
            Grid(horizontalSpacing: 16, verticalSpacing: 16) {
                ForEach([0, 2], id: \.self) { row in
                    GridRow {
                        ForEach(StudioTheme.allCases[row..<row + 2]) { theme in
                            ThemeCard(theme: theme, current: theme == current, space: space) { choose(theme) }
                                .entrance(2 + row + (theme == StudioTheme.allCases[row] ? 0 : 1))
                        }
                    }
                }
            }
        }
    }
}

private struct ThemeCard: View {
    let theme: StudioTheme
    let current: Bool
    let space: Namespace.ID
    let action: () -> Void
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ThemePreview(theme: theme)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .matchedGeometryEffect(id: "preview-\(theme.rawValue)", in: space, properties: .frame, isSource: true)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(skin.line, lineWidth: 1)
                        if current {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(skin.accent, lineWidth: 3)
                                .padding(-4)
                                .matchedGeometryEffect(id: "themeRing", in: space)
                        }
                    }
                    .shadow(color: .black.opacity(hovering ? 0.28 : 0.12), radius: hovering ? 14 : 5, y: hovering ? 8 : 3)
                HStack(spacing: 6) {
                    Image(systemName: current ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(current ? skin.accent : skin.secondaryText)
                        .contentTransition(gate.level == .full ? .symbolEffect(.replace) : .opacity)
                    Text(verbatim: theme.displayName).font(.system(size: 13, weight: .semibold))
                }
                Text(theme.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(skin.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
            .scaleEffect(hovering && gate.level == .full ? 1.02 : 1)
            .offset(y: hovering && gate.level == .full ? -3 : 0)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(gate.animation(.smooth(duration: 0.2), reduced: .easeInOut(duration: 0.12))) { hovering = inside }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAction { action() }
        .accessibilityLabel(Text(verbatim: theme.displayName))
        .accessibilityHint(Text(theme.summary))
        .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(current ? Text("In use") : Text(""))
    }
}
