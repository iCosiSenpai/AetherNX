import AppKit
import SwiftUI

// What the Settings page and the service pages (Devices, Engines) are drawn with, in the clothes of the theme on screen: a scrolling
// column of grouped rows on the theme's surfaces (a `FormStyle`, so the panes stay plain `Form`s of `Section`s), switches on the
// trailing side, labelled values, buttons in the theme's shape, and notes in the theme's state colours. The scroll view fills the page it
// is given; the width cap and the margins are inside it, so its scroller sits at the page's edge.

/// Where a form's content sits in the page that holds it.
struct StudioFormLayout {
    var leading: CGFloat = 24
    var trailing: CGFloat = 24
    var top: CGFloat = 8
    var bottom: CGFloat = 40
    /// The rows' greatest width: a line of text stays readable on a wide window.
    var maxWidth: CGFloat = 760
    /// The pane's name over its first group, in the theme's title type.
    var title: LocalizedStringKey? = nil
}

extension EnvironmentValues {
    @Entry var studioFormLayout = StudioFormLayout()
}

extension View {
    /// The panes' `Form`s, switches, labelled values and buttons drawn by the theme's palette, laid out by `layout`.
    func studioForm(_ layout: StudioFormLayout, palette: StudioPalette) -> some View {
        formStyle(StudioFormStyle())
            .toggleStyle(StudioToggleStyle())
            .labeledContentStyle(StudioLabeledContentStyle())
            .buttonStyle(StudioControlButtonStyle())
            .environment(\.studioFormLayout, layout)
            .foregroundStyle(palette.ink)
            .tint(palette.accent)
    }
}

/// A form as the theme draws it: the sections one under another, each a heading, its rows on one surface with hairlines between them,
/// and its footer. A section with no rows is left out.
struct StudioFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        StudioFormBody(content: configuration.content)
    }
}

private struct StudioFormBody: View {
    let content: FormStyleConfiguration.Content
    @Environment(\.studioPalette) private var palette
    @Environment(\.studioFormLayout) private var layout

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 26) {
                if let title = layout.title {
                    Text(title)
                        .font(palette.titleFont)
                        .foregroundStyle(palette.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(sections: content) { section in
                    StudioFormSection(section: section)
                }
            }
            .frame(maxWidth: layout.maxWidth, alignment: .leading)
            .padding(EdgeInsets(top: layout.top, leading: layout.leading, bottom: layout.bottom, trailing: layout.trailing))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        .scrollContentBackground(.hidden)
    }
}

private struct StudioFormSection: View {
    let section: SectionConfiguration
    @Environment(\.studioPalette) private var palette

    var body: some View {
        if !section.content.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !section.header.isEmpty {
                    section.header
                        .font(palette.headingFont)
                        .textCase(palette.headingCase)
                        .tracking(palette.headingTracking)
                        .foregroundStyle(palette.headingInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .accessibilityAddTraits(.isHeader)
                }
                let shape = RoundedRectangle(cornerRadius: palette.radius, style: .continuous)
                VStack(alignment: .leading, spacing: 0) {
                    let first = section.content.first?.id
                    ForEach(section.content) { row in
                        if row.id != first {
                            Rectangle().fill(palette.separator).frame(height: 1).padding(.leading, 14).accessibilityHidden(true)
                        }
                        row
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .background(palette.surface, in: shape)
                .overlay(shape.strokeBorder(palette.surfaceStroke, lineWidth: 1).allowsHitTesting(false))
                if !section.footer.isEmpty {
                    section.footer
                        .font(.callout)
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            }
        }
    }
}

/// A switch on the trailing side of its row, its words on the leading side: the first line in ink, a second one (a `Text` after the
/// first in the label) under it in the secondary colour. A `Toggle` that asks for a checkbox keeps it.
struct StudioToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        StudioToggleRow(configuration: configuration)
    }
}

private struct StudioToggleRow: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.studioPalette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Group(subviews: configuration.label) { lines in
                VStack(alignment: .leading, spacing: 2) {
                    if let first = lines.first { first.foregroundStyle(palette.ink) }
                    ForEach(lines.dropFirst()) { line in
                        line.font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityHidden(true)   // the switch says the same words
            Spacer(minLength: 12)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }
}

/// A label and its value: the label in ink on the leading side (a second `Text` in it goes under the first, as in a switch), the value in the secondary colour on the
/// trailing side.
struct StudioLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        StudioLabeledRow(configuration: configuration)
    }
}

private struct StudioLabeledRow: View {
    let configuration: LabeledContentStyleConfiguration
    @Environment(\.studioPalette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Group(subviews: configuration.label) { lines in
                VStack(alignment: .leading, spacing: 2) {
                    if let first = lines.first { first.foregroundStyle(palette.ink).fixedSize() }
                    ForEach(lines.dropFirst()) { line in
                        line.font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 8)
            configuration.content
                .foregroundStyle(palette.secondary)
        }
    }
}

/// A row's button in the theme's shape: Apple Premium's grey capsule, Next-Gen Console's translucent one, Luxury Gaming's hairline
/// rectangle, Neo Japanese's ruled square corners. Hover and press darken it a little; a destructive one has its words in the problem
/// colour. `.borderedProminent` and `.borderless` buttons keep their own look.
struct StudioControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StudioControlButton(configuration: configuration)
    }
}

private struct StudioControlButton: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.studioPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    var body: some View {
        let small = controlSize == .small || controlSize == .mini
        let height: CGFloat = small ? 24 : 30
        let shape = RoundedRectangle(cornerRadius: min(palette.controlRadius, height / 2), style: .continuous)
        configuration.label
            .font(small ? .callout.weight(.medium) : .body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(configuration.role == .destructive ? palette.problem : palette.controlInk)
            .padding(.horizontal, small ? 10 : 14)
            .frame(minHeight: height)
            .background {
                shape.fill(palette.control)
                shape.fill(palette.ink.opacity(configuration.isPressed ? 0.14 : hovering ? 0.07 : 0))
            }
            .overlay {
                shape.strokeBorder(contrast == .increased ? palette.ink.opacity(0.6) : palette.controlStroke, lineWidth: 1)
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 && isEnabled }
    }
}

// MARK: - Notes, paths and icon buttons

/// A line of state: a symbol that says what kind of news it is (never the colour alone), and the words, in the theme's state colours.
struct PreferenceNote: View {
    enum Kind { case ok, info, warning, problem, working }

    let kind: Kind
    let text: Text
    @Environment(\.studioPalette) private var palette

    init(_ kind: Kind, _ key: LocalizedStringKey) {
        self.kind = kind
        text = Text(key)
    }

    init(_ kind: Kind, verbatim: String) {
        self.kind = kind
        text = Text(verbatim: verbatim)
    }

    init(_ kind: Kind, text: Text) {
        self.kind = kind
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            icon
            text
                .foregroundStyle(kind == .info ? palette.secondary : palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        switch kind {
        case .working:
            ProgressView().controlSize(.small)
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.ok).accessibilityHidden(true)
        case .info:
            Image(systemName: "info.circle").foregroundStyle(palette.secondary).accessibilityHidden(true)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.warning).accessibilityLabel(Text("Warning"))
        case .problem:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(palette.problem).accessibilityLabel(Text("Problem"))
        }
    }
}

/// A file or folder, with the home folder shown as ~ and the whole path in its help tag.
struct PreferencePath: View {
    let path: String

    init(_ path: String) { self.path = path }

    var body: some View {
        let shown = Redaction.redact(path)
        Text(verbatim: shown)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .help(shown)
    }
}

/// An icon button with its name as the label VoiceOver reads and the help tag shows.
struct PreferenceIconButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var role: ButtonRole? = nil
    let action: () -> Void
    @Environment(\.studioPalette) private var palette

    var body: some View {
        Button(role: role, action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .foregroundStyle(role == .destructive ? palette.problem : palette.accent)
        }
        .buttonStyle(.borderless)
        .help(title)
    }
}
