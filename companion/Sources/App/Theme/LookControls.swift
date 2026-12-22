import SwiftUI

// The look's controls as one piece each, shared by Settings and by the sheets that review a setting (What's New, the introduction): the
// same bindings to LookStore, so a control shows the same value and does the same in every place it appears.

/// One of the four looks to choose: its drawing, its name (a proper name, the same in every language), what it is, and a tick when chosen.
struct LookChoice: View {
    let theme: CompanionTheme
    let selected: Bool
    let choose: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // At accessibility sizes the drawing goes above the words, as a game's picture does (GameRow): beside them it would leave a few letters a line
        let isLarge = textSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        Button(action: choose) {
            layout {
                LookSample(theme: theme)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: name)
                        .font(.headline)
                        .foregroundStyle(palette.ink)
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !isLarge {
                    Spacer(minLength: 8)
                    tick
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .overlay(alignment: .topTrailing) { if isLarge { tick } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var tick: some View {
        Image(systemName: "checkmark")
            .font(.body.weight(.semibold))
            .foregroundStyle(palette.accent)
            .opacity(selected ? 1 : 0)
            .accessibilityHidden(true)
    }

    private var name: String {
        switch theme {
        case .applePremium: "Apple Premium"
        case .nextGenConsole: "Next-Gen Console"
        case .luxuryGaming: "Luxury Gaming"
        case .neoJapanese: "Neo Japanese"
        }
    }

    private var summary: String {
        switch theme {
        case .applePremium: String(localized: "Light: white cards on grey, a blue accent")
        case .nextGenConsole: String(localized: "Dark: a large picture for the game, and a row of covers")
        case .luxuryGaming: String(localized: "Dark: gold and a serif, a list with a gold bar")
        case .neoJapanese: String(localized: "Light paper: vermilion, numbered rules")
        }
    }
}

/// The four looks as rows, the chosen one ticked: the theme's own choice, in Settings and where a setting is reviewed.
struct LookChoices: View {
    @Environment(LookStore.self) private var look

    var body: some View {
        ForEach(CompanionTheme.allCases) { theme in
            LookChoice(theme: theme, selected: look.chosen == theme) { look.choose(theme) }
        }
    }
}

/// Follow the Mac's theme. Shown only once a Mac is paired (the caller decides), with its footer from `footer(_:)`.
struct FollowMacToggle: View {
    @Environment(LookStore.self) private var look
    @Environment(\.palette) private var palette

    var body: some View {
        Toggle("Follow the Mac's Theme", isOn: Binding(get: { look.followsMac }, set: { look.setFollowsMac($0) }))
            .tint(palette.accent)
    }

    /// What following says when it is on, and when the Mac shows a look this phone does not know (or an older Studio that shows none).
    static func footer(_ look: LookStore) -> String {
        if look.followsMac && look.macTheme == nil {
            return String(localized: "The Mac of your last connection shows no theme this phone knows: the theme above is used until it does.")
        }
        return String(localized: "When on, this phone takes the theme the Mac shows, and takes it again at each connection. When off, it keeps the theme above.")
    }
}

/// The motion the look plays: full, reduced (fades only) or off. Its header and footer belong to the caller. In a list (Settings) it is three rows; on
/// a page or a card (the introduction, What's New), where the same style would be a wheel, it is one row of three.
struct MotionPicker: View {
    var inList = false
    @Environment(LookStore.self) private var look

    var body: some View {
        if inList {
            picker.pickerStyle(.inline)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var picker: some View {
        Picker(selection: Binding(get: { look.motion }, set: { look.setMotion($0) })) {
            Text("Full").tag(MotionLevel.full)
            Text("Reduced").tag(MotionLevel.reduced)
            Text("Off").tag(MotionLevel.off)
        } label: {
            Text("Motion")   // the section's header says it: the label keeps its VoiceOver name, but shows no row of its own
        }
        .labelsHidden()
    }
}
