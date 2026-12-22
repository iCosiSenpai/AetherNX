import SwiftUI

/// Settings: the look, following the Mac's (once paired), the motion, and the app's version. It is a place of the iPad's sidebar and a sheet on an
/// iPhone (SettingsSheet in CompanionApp.swift); the look it chooses is the one on screen at once.
struct SettingsPage: View {
    @Environment(LookStore.self) private var look
    @Environment(MacLink.self) private var link
    @Environment(\.palette) private var palette

    var body: some View {
        List {
            Section {
                ForEach(CompanionTheme.allCases) { theme in
                    LookChoice(theme: theme, selected: look.chosen == theme) { look.choose(theme) }
                        .listRowBackground(palette.surface)
                }
            } header: {
                ThemedHeading("Theme")
            } footer: {
                Text("Each theme has one appearance: Next-Gen Console and Luxury Gaming are dark, Apple Premium and Neo Japanese light, as they are in AetherNX Studio.")
            }

            if !link.pairings.isEmpty {
                Section {
                    Toggle("Follow the Mac's Theme", isOn: Binding(get: { look.followsMac }, set: { look.setFollowsMac($0) }))
                        .tint(palette.accent)
                } header: {
                    ThemedHeading("The Mac")
                } footer: {
                    Text(followFooter)
                }
                .listRowBackground(palette.surface)
            }

            Section {
                Picker(selection: Binding(get: { look.motion }, set: { look.setMotion($0) })) {
                    Text("Full").tag(MotionLevel.full)
                    Text("Reduced").tag(MotionLevel.reduced)
                    Text("Off").tag(MotionLevel.off)
                } label: {
                    Text("Motion")   // the section's header says it: the label keeps its VoiceOver name, but shows no row of its own
                }
                .labelsHidden()
                .pickerStyle(.inline)
            } header: {
                ThemedHeading("Motion")
            } footer: {
                Text("Full plays the theme's motion. Reduced only fades, with nothing that travels or springs. Off plays none of the app's own animations; iOS still moves its own pages. Reduce Motion in iOS's Accessibility settings makes Full reduced.")
            }
            .listRowBackground(palette.surface)

            Section {
                LabeledContent("Version") {
                    Text(verbatim: version)
                        .foregroundStyle(palette.secondary)
                }
            } header: {
                ThemedHeading("About")
            }
            .listRowBackground(palette.surface)
        }
        .scrollContentBackground(.hidden)
        .background(palette.window)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// What following says when it is on, and when the Mac shows a look this phone does not know (or an older Studio that shows none).
    private var followFooter: String {
        if look.followsMac && look.macTheme == nil {
            return String(localized: "The Mac of your last connection shows no theme this phone knows: the theme above is used until it does.")
        }
        return String(localized: "When on, this phone takes the theme the Mac shows, and takes it again at each connection. When off, it keeps the theme above.")
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(short) (\(build))"
    }
}

/// One of the four looks to choose: its drawing, its name (a proper name, the same in every language), what it is, and a tick when chosen.
private struct LookChoice: View {
    let theme: CompanionTheme
    let selected: Bool
    let choose: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: choose) {
            HStack(alignment: .center, spacing: 14) {
                LookSample(theme: theme)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: name)
                        .font(.headline)
                        .foregroundStyle(palette.ink)
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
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
