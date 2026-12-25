import AppKit
import SwiftUI

// The panels that hang from the themes' bars: where to play, and the person's own. Both are lists of rows on the theme's ground: the
// pointer, the arrow keys with Return, and a controller choose one; Esc or B closes.

/// The keys of a panel: up and down move along its rows, Return chooses.
private struct PanelKeys: ViewModifier {
    @Environment(StudioPresentation.self) private var presentation
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onAppear { focused = true }
            .onMoveCommand { direction in
                switch direction {
                case .up: presentation.movePopover(-1)
                case .down: presentation.movePopover(1)
                default: break
                }
            }
            .onKeyPress(.return) { choose() }
            .onKeyPress(.space) { choose() }
            .onExitCommand { presentation.popover = nil }
    }

    /// The row the keys are on; while the name is being typed, Return and Space are the field's.
    private func choose() -> KeyPress.Result {
        guard !((NSApp.currentEvent?.window ?? NSApp.keyWindow)?.firstResponder is NSTextView) else { return .ignored }
        presentation.choosePopover()
        return .handled
    }
}

/// A row of a panel: the whole width answers the pointer. `isOn` fills it with the theme's selection; `isHighlighted` draws the ring of
/// the keys and the controller.
/// A row is never focused itself: the panel is, so Return always chooses the highlighted row, not the row a focus happened to land on.
private struct PanelRowStyle: ButtonStyle {
    var isOn = false
    var isHighlighted = false

    func makeBody(configuration: Configuration) -> some View {
        PanelRow(configuration: configuration, isOn: isOn, isHighlighted: isHighlighted)
    }
}

private struct PanelRow: View {
    let configuration: ButtonStyleConfiguration
    let isOn: Bool
    let isHighlighted: Bool
    @Environment(\.studioPalette) private var palette
    @Environment(\.themeMotion) private var motion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(palette.radius, 12), style: .continuous)
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isOn { shape.fill(palette.selection) }
                shape.fill(palette.ink.opacity(configuration.isPressed ? 0.12 : hovering && !isOn ? 0.07 : 0))
            }
            .overlay { if isHighlighted { shape.strokeBorder(palette.focus, lineWidth: 2).padding(-2) } }
            .contentShape(shape)
            .onHover { hovering = $0 }
            .animation(motion.quick, value: hovering)
    }
}

/// A symbol on the theme's control ground, at the head of a row.
private struct PanelIcon: View {
    let systemImage: String
    var isOn = false
    @Environment(\.studioPalette) private var palette

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(isOn ? palette.selectionInk : palette.ink)
            .frame(width: 38, height: 38)
            .background((isOn ? palette.selectionInk : palette.ink).opacity(0.08), in: RoundedRectangle(cornerRadius: min(palette.radius, 10), style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A panel's small heading, as the theme writes the headings of its groups.
private struct PanelHeading: View {
    let title: LocalizedStringKey
    @Environment(\.studioPalette) private var palette

    var body: some View {
        Text(title)
            .font(palette.headingFont)
            .textCase(palette.headingCase)
            .tracking(palette.headingTracking)
            .foregroundStyle(palette.headingInk)
            .padding(.horizontal, 10)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Where to play

/// Mac, iPhone or iPad: what each one means for the games' buttons, and how many of the library's games are ready there.
struct DestinationPanel: View {
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelHeading(title: "Where you play").padding(.bottom, 2)
            ForEach(Destination.allCases) { destination in
                let isOn = selection.destination == destination
                let count = presentation.readyCount(at: destination)
                Button {
                    selection.destination = destination
                    presentation.popover = nil
                } label: {
                    HStack(spacing: 12) {
                        PanelIcon(systemImage: destination.systemImage, isOn: isOn)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(destination.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(isOn ? palette.selectionInk : palette.ink)
                            Text(destination.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(isOn ? palette.selectionInk : palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if count.all > 0 {
                                Text("Ready here: \(count.ready) of \(count.all)")
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .foregroundStyle(isOn ? palette.selectionInk : palette.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        if isOn {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(palette.selectionInk).accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(PanelRowStyle(isOn: isOn, isHighlighted: presentation.destinationHighlight == destination))
                .focusable(false)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(12)
        .frame(width: 390)
        .modifier(PanelKeys())
    }
}

extension Destination {
    /// What a game's button does for this destination.
    var detail: LocalizedStringKey {
        switch self {
        case .mac: "Games become Mac apps and open here"
        case .iPhone: "Games become apps to install on your iPhone"
        case .iPad: "Games become apps to install on your iPad"
        }
    }
}

// MARK: - The person

/// The person's picture, or their initials when they chose none, on a disc. Its name is said by what holds it.
struct ProfileAvatar: View {
    var size: CGFloat = 35
    var ground: Color
    var ink: Color
    var font: Font
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        ZStack {
            Circle().fill(ground)
            if let image = presentation.picture.image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                Text(verbatim: presentation.person.initials).font(font).foregroundStyle(ink)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .contentShape(Circle())
        .accessibilityHidden(true)
    }
}

/// The person's own panel: their name and picture, the time played, the last games, and how the saves, Nextendo and the Companion stand.
struct ProfilePanel: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette
    @AppStorage(Pref.cloudSavesFolder) private var cloudFolder = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ProfileHead()
            numbers
            let games = presentation.lastPlayed
            if !games.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    PanelHeading(title: "Keep playing").padding(.bottom, 2)
                    ForEach(games) { game in gameRow(game) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                PanelHeading(title: "Saves and accounts").padding(.bottom, 2)
                service(.saves, title: "Cloud saves", image: "icloud", isOn: !cloudFolder.isEmpty, value: cloudState)
                service(.online, title: "Nextendo", image: "network", isOn: model.nextendo.isOn && model.nextendo.isSignedIn, value: onlineState)
                service(.companion, title: "Companion", image: "iphone.radiowaves.left.and.right", isOn: companionIsOn, value: companionState)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                place(.statistics, title: "Play Statistics", image: "chart.bar")
                place(.captures, title: "Captures", image: "photo.on.rectangle")
                ForEach(ProfileItem.places) { route in place(.place(route), title: route.title, image: route.systemImage) }
                place(.addGames, title: "Add Games…", image: "plus").disabled(model.engine == nil)
            }
        }
        .padding(EdgeInsets(top: 18, leading: 10, bottom: 14, trailing: 10))
        .frame(width: 380)
        .modifier(PanelKeys())
    }

    // MARK: Play time

    private var numbers: some View {
        let facts = ProfileFacts(model.playLog.records)
        // The three numbers lead to the play statistics: a day log, streaks and the last four weeks
        return Button { presentation.activate(.statistics) } label: {
            HStack(spacing: 8) {
                number(Text(verbatim: facts.time), "Played").fixedSize(horizontal: true, vertical: false)   // as wide as its time; the counts share the rest
                number(Text(facts.gamesPlayed, format: .number), "Games")
                number(Text(facts.sessions, format: .number), "Sessions")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .accessibilityHint(Text("Opens your play statistics"))
    }

    private func number(_ value: Text, _ label: LocalizedStringKey) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(palette.radius, 12), style: .continuous)
        return VStack(alignment: .leading, spacing: 2) {
            value.font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(palette.ink).lineLimit(1).minimumScaleFactor(0.7)
                .frame(height: 21)
            Text(label).font(.system(size: 12)).foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: shape)
        .overlay(shape.strokeBorder(palette.surfaceStroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    // MARK: The last games

    private func gameRow(_ game: Game) -> some View {
        let action = presentation.action(for: game)
        return Button { presentation.activate(.game(game.id)) } label: {
            HStack(spacing: 12) {
                ThemeArtwork(game: game)
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: min(palette.radius, 8), style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: game.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink).lineLimit(1)
                    if let played = model.playLog.record(for: game)?.lastPlayed {
                        Text(verbatim: played.formatted(.relative(presentation: .named))).font(.system(size: 12)).foregroundStyle(palette.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                GameActionLabel(action: action, iconSize: 11, spacing: 5)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.theme == .nextGenConsole ? palette.ink : palette.accent)
            }
        }
        .buttonStyle(PanelRowStyle(isHighlighted: presentation.profileHighlight == .game(game.id)))
        .focusable(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Places

    private func place(_ item: ProfileItem, title: LocalizedStringKey, image: String) -> some View {
        Button { presentation.activate(item) } label: {
            VStack(spacing: 5) {
                Image(systemName: image).font(.system(size: 15, weight: .medium)).frame(height: 18).accessibilityHidden(true)
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(palette.ink)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PanelRowStyle(isHighlighted: presentation.profileHighlight == item))
        .focusable(false)
    }

    // MARK: Saves and accounts

    private func service(_ item: ProfileItem, title: LocalizedStringKey, image: String, isOn: Bool, value: String) -> some View {
        Button { presentation.activate(item) } label: {
            HStack(spacing: 12) {
                PanelIcon(systemImage: image)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
                    Text(verbatim: value).font(.system(size: 12)).foregroundStyle(palette.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(isOn ? palette.ok : palette.secondary).accessibilityHidden(true)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.secondary).accessibilityHidden(true)
            }
        }
        .buttonStyle(PanelRowStyle(isHighlighted: presentation.profileHighlight == item))
        .focusable(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Opens its settings"))
    }

    private var cloudState: String {
        cloudFolder.isEmpty ? String(localized: "Off: saves stay on this Mac") : String(localized: "Through \(CloudSaves.displayName(cloudFolder))")
    }

    private var onlineState: String {
        let account = model.nextendo
        guard account.isOn else { return String(localized: "Off: games start offline") }
        guard account.isSignedIn else { return String(localized: "Not signed in") }
        guard let name = account.profile?.name, !name.isEmpty else { return String(localized: "Signed in") }
        return String(localized: "Signed in as \(name)")
    }

    private var companionIsOn: Bool { model.companion.state == .listening && !model.companion.phones.isEmpty }

    private var companionState: String {
        let companion = model.companion
        switch companion.state {
        case .off: return String(localized: "The live link is off")
        case .starting: return String(localized: "Starting…")
        case .failed: return String(localized: "Could not start: open its settings")
        case .listening:
            if companion.phones.isEmpty { return String(localized: "On, no device paired yet") }
            return String(localized: "Paired: \(companion.phones.count) · Connected now: \(companion.connected.count)")
        }
    }
}

/// The picture and the name, both changed here: a click on the picture chooses another, the name is a field.
private struct ProfileHead: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette

    var body: some View {
        @Bindable var presentation = presentation
        HStack(spacing: 14) {
            Button(action: choose) {
                ProfileAvatar(size: 62, ground: palette.accent, ink: palette.onAccent, font: .system(size: 22, weight: .bold))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.window)
                            .frame(width: 21, height: 21)
                            .background(palette.ink, in: Circle())
                            .overlay(Circle().strokeBorder(palette.window, lineWidth: 2))
                            .accessibilityHidden(true)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Choose a picture"))
            .help(Text("Choose a picture; it stays on this Mac"))
            .contextMenu {
                Button("Choose Picture…", action: choose)
                Button("Remove Picture", role: .destructive) { presentation.picture.remove() }.disabled(presentation.picture.image == nil)
            }
            VStack(alignment: .leading, spacing: 4) {
                TextField(text: $presentation.profileName, prompt: Text(verbatim: NSFullUserName()).foregroundStyle(palette.ink)) { Text("Name on the profile") }
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(palette.theme == .luxuryGaming ? .custom("Georgia", size: 22, relativeTo: .title2) : palette.titleFont)
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem = presentation.picture.problem {
                    PreferenceNote(.problem, problem == .notAPicture ? "That file is not a picture this Mac can read." : "The picture could not be saved on this Mac.")
                } else if let playing = model.games.first(where: model.playLog.isRunning) {
                    Label { Text("Playing \(playing.name)").lineLimit(1) } icon: { Image(systemName: "gamecontroller.fill") }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.ok)
                } else {
                    Text("\(model.games.count) games").font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
            }
            Spacer(minLength: 0)
            if presentation.picture.image != nil {
                PreferenceIconButton(title: "Remove Picture", systemImage: "trash", role: .destructive) { presentation.picture.remove() }
            }
        }
        .padding(.horizontal, 10)
    }

    /// This panel closes for the file panel, and opens again with the new picture.
    private func choose() {
        let presentation = presentation
        presentation.popover = nil
        let panel = StudioPanel.open(message: String(localized: "Choose a picture for your profile."), detail: String(localized: "AetherNX keeps a square copy on this Mac and never sends it."))
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.prompt = String(localized: "Choose")
        StudioPanel.present(panel) { urls in
            if let url = urls.first { presentation.picture.choose(url) }
            presentation.popover = .profile
        }
    }
}
