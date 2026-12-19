import SwiftUI

/// A game as Apple Premium draws it in a row or a grid: the square cover (radius 16, a soft shadow), the title, and under it the time
/// played, or the game's state when there is something to say about it (preparing, to resolve) or it was never played. A click
/// selects it (on Home it becomes the banner), a double click runs its one primary action, a secondary click shows its commands.
/// The selection is a blue ring around the cover; keyboard focus keeps the system's own ring, so the two never look alike.
struct ApplePremiumTile: View {
    let game: Game
    let side: CGFloat
    var isSelected = false
    /// The folder's name, when another game has the same name.
    var homonym: String?
    /// Where the selection ring is drawn: it follows the selection in a short animation and moves from cover to cover (`ring`'s space).
    var showsRing = false
    var ringSpace: Namespace.ID?
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate
    @State private var hovering = false

    var body: some View {
        let facts = presentation.facts(for: game)
        let action = presentation.action(for: game)
        let detail = Self.detail(facts: facts, action: action, status: presentation.status(for: game), homonym: homonym)
        Button { selection.selectedID = game.id } label: {
            VStack(alignment: .leading, spacing: 0) {
                cover
                Text(verbatim: facts.title)
                    .font(ThemeFont.system(16, weight: 580))
                    .tracking(-0.24)
                    .foregroundStyle(ApplePremium.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.top, 12)
                if let detail {
                    Text(verbatim: detail)
                        .font(ThemeFont.system(14, weight: 420))
                        .tracking(-0.24)
                        .foregroundStyle(ApplePremium.ink.opacity(contrast == .increased ? 0.85 : 0.65))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.top, 5)
                }
            }
            .frame(width: side, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(ApplePremiumTileStyle())
        .onHover { inside in withAnimation(motion.quick) { hovering = inside } }
        .gameItem(game, presentation: presentation)
        .accessibilityElement(children: .ignore)
        .accessibilityAction { selection.selectedID = game.id }   // the button's own press, which a replaced element loses
        .accessibilityLabel(Text(verbatim: facts.title))
        .accessibilityValue(Text(verbatim: detail ?? ""))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(Text("Selects the game"))
        .accessibilityAction(named: Text(action.title)) { presentation.perform(presentation.action(for: game), for: game) }
        .help(Text(verbatim: facts.title))
    }

    /// The cover lifts two points under the pointer with a deeper shadow (no colour change), and swells once when its game starts.
    private var cover: some View {
        let shape = RoundedRectangle(cornerRadius: ApplePremium.coverRadius, style: .circular)
        let lifts = hovering && gate.level == .full
        return ThemeArtwork(game: game, kind: .square) { ApplePremiumCoverPlaceholder(game: game) }
            .frame(width: side, height: side)
            .clipShape(shape)
            .background {
                shape.fill(Color.white)
                    .shadow(color: Color(hex: 0x101E37, opacity: hovering ? 0.16 : 0x18 / 255.0), radius: hovering ? 14 : 5, x: 0, y: hovering ? 7 : 3)
            }
            .scaleEffect(lifts ? 1.015 : 1)
            .offset(y: lifts ? -2 : 0)
            .overlay {
                if showsRing || (ringSpace == nil && isSelected) {
                    let ring = RoundedRectangle(cornerRadius: ApplePremium.coverRadius + 6, style: .circular)
                        .strokeBorder(ApplePremium.blue, lineWidth: 3)
                        .padding(-6)
                    if let ringSpace { ring.matchedGeometryEffect(id: "selectionRing", in: ringSpace) } else { ring }
                }
            }
            .launchSwell(game)
    }

    /// The line under the title: what the game is doing when it is doing something, else the time played, else its state.
    static func detail(facts: GameFacts, action: GameAction, status: String, homonym: String?) -> String? {
        let state: String?
        switch action {
        case .showProgress, .resolve, .unavailable, .playing: state = status
        default: state = facts.playTime ?? status
        }
        return [homonym, state].compactMap { $0 }.joined(separator: " · ").nilIfEmpty
    }
}

/// A press pushes the tile in a little; nothing moves with Reduce Motion beyond the press itself.
private struct ApplePremiumTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}

/// A cover with no picture: a pale field in a tone of the game's own (from its ID, so it never changes) and its initials, in the
/// sidebar's light key rather than a dark block.
struct ApplePremiumCoverPlaceholder: View {
    let game: Game

    var body: some View {
        let hue = ArtworkPlaceholder.hue(for: game.titleId ?? game.id)
        ZStack {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.16, brightness: 0.97), Color(hue: (hue + 0.06).truncatingRemainder(dividingBy: 1), saturation: 0.28, brightness: 0.86)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(verbatim: ArtworkPlaceholder.initials(game.name))
                .font(ThemeFont.system(44, weight: 700))
                .tracking(-1)
                .minimumScaleFactor(0.3)
                .foregroundStyle(Color(hue: hue, saturation: 0.55, brightness: 0.38).opacity(0.55))
                .padding(14)
        }
    }
}

/// A banner with no wide picture: a deep field in the game's tone, under the same veil as a picture, so the white text reads.
struct ApplePremiumBannerPlaceholder: View {
    let game: Game

    var body: some View {
        let hue = ArtworkPlaceholder.hue(for: game.titleId ?? game.id)
        LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.32), Color(hue: (hue + 0.07).truncatingRemainder(dividingBy: 1), saturation: 0.35, brightness: 0.62)],
                       startPoint: .leading, endPoint: .trailing)
    }
}

extension String {
    /// nil for an empty string, so an optional chain can leave out a line that would say nothing.
    fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}
