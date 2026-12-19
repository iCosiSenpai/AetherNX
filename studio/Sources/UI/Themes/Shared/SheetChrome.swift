import SwiftUI

/// A sheet's head in the theme's clothes: its title in the theme's title type, a line under it, and its buttons (Done, Cancel) on the
/// trailing side in the theme's button shape. The same for every sheet of every theme.
struct SheetHeader<Trailing: View>: View {
    let title: Text
    var subtitle: Text? = nil
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    title
                        .font(palette.titleFont)
                        .foregroundStyle(palette.ink)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        subtitle
                            .foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                trailing()
                    .buttonStyle(StudioControlButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            Rectangle().fill(palette.separator).frame(height: 1).accessibilityHidden(true)
        }
    }
}

/// A sheet's foot: a line over its buttons, in the theme's button shape.
struct SheetFooter<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(palette.separator).frame(height: 1).accessibilityHidden(true)
            HStack(spacing: 10) { content() }
                .buttonStyle(StudioControlButtonStyle())
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
    }
}

/// The default button of a sheet's foot or a page (Add, Download Engine): the theme's accent, its words in `onAccent`.
struct StudioProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StudioProminentButton(configuration: configuration)
    }
}

private struct StudioProminentButton: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.studioPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @State private var hovering = false

    var body: some View {
        let small = controlSize == .small || controlSize == .mini
        let height: CGFloat = small ? 24 : 30
        let shape = RoundedRectangle(cornerRadius: min(palette.controlRadius, height / 2), style: .continuous)
        configuration.label
            .font(small ? .callout.weight(.semibold) : .body.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(palette.onAccent)
            .padding(.horizontal, small ? 10 : 16)
            .frame(minHeight: height)
            .background {
                shape.fill(palette.accent)
                shape.fill(Color.black.opacity(configuration.isPressed ? 0.16 : 0)).overlay(shape.fill(Color.white.opacity(hovering ? 0.1 : 0)))
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 && isEnabled }
    }
}
