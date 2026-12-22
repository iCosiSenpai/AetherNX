import AppKit
import QuartzCore
import SwiftUI

// Next-Gen Console's own pieces: its palette and measures (board 2, the `.b` rules of the boards' page, at 1440 × 920), the picture
// across the window, the footer with its controller legend, the buttons' looks, the focus ring and the covers.

/// The board's colours and the measures every page of the theme shares.
enum ConsoleStyle {
    /// The window behind everything (`main.b`).
    static let background = Color(hex: 0x06131D)
    /// Under the picture while it loads, and the whole backdrop of a game without one (`.b .back`'s background colour).
    static let artBase = Color(hex: 0x162931)
    static let footerText = Color(hex: 0xE3E9EE)
    /// The primary button's words, on white.
    static let ink = Color(hex: 0x13171B)
    static let avatarFill = Color(hex: 0xB3C9F8)
    static let avatarText = Color(hex: 0x152446)
    static let hairline = Color.white.opacity(0.2)
    /// The translucent buttons (`#ffffff23`).
    static let translucent = Color.white.opacity(Double(0x23) / 255)
    /// The panels of the service pages.
    static let panel = Color(hex: 0x0A1924)
    /// A link-like accent for the rare system button the theme tints (Clear Filters).
    static let accent = Color(hex: 0x2F7AF0)
    static let navOpacity = 0.77

    static let margin: CGFloat = 75
    static let navMargin: CGFloat = 48
    static let navHeight: CGFloat = 85
    /// The window's own buttons, where the board's dots are.
    static let trafficLights = CGPoint(x: 48, y: 36)
    /// Where the pages under the nav start (Library, Favorites, the service pages).
    static let pageTop: CGFloat = 118
    static let coverRadius: CGFloat = 19
    static let coverGap: CGFloat = 19
    /// The selected cover's outline: 3 points, 5 points out from a 20-point corner.
    static let ringWidth: CGFloat = 3
    static let ringOffset: CGFloat = 5

    /// The stage's text shadow (`0 2px 22px #06141d50`).
    static let textShadow = Color(hex: 0x06141D, opacity: Double(0x50) / 255)

    /// The symbol of a destination, 21 points: the board's display for the Mac, the device's symbol for an iPhone or an iPad.
    @ViewBuilder static func symbol(for destination: Destination) -> some View {
        if destination == .mac {
            ConsoleMonitorGlyph().stroke(style: StrokeStyle(lineWidth: 1.8 * 21 / 24, lineCap: .round, lineJoin: .round))
                .frame(width: 21, height: 21)
        } else {
            Image(systemName: destination.systemImage).font(.system(size: 17, weight: .regular)).frame(width: 21, height: 21)
        }
    }

    /// The empty pages in white, with the white capsule and dark words.
    static let emptyPage = WelcomeStyle(titleFont: ThemeFont.system(30, weight: 700), titleTracking: -1, accent: .white, accentLabel: ink, text: .white)

    /// "01", "10", "120": a place or a count with at least two digits, as the board's counter.
    static func counter(_ value: Int) -> String { String(format: "%02d", value) }
}

/// The stage's and the strip's measures for a window: the board's at 920 points of height and more, tighter on a shorter window down
/// to the smallest one (640), so the title, the buttons, the covers and the footer never overlap. The width changes only how many
/// covers show and how wide a title may set.
struct ConsoleMetrics {
    let size: CGSize
    /// 0 at the smallest height, 1 at the board's height and above.
    let k: CGFloat

    init(size: CGSize) {
        self.size = size
        k = min(1, max(0, (size.height - 640) / 280))
    }

    private func lerp(_ small: CGFloat, _ board: CGFloat) -> CGFloat { small + (board - small) * k }

    var stageTop: CGFloat { lerp(118, 182) }
    var microGap: CGFloat { lerp(12, 21) }
    var titleSize: CGFloat { lerp(54, 77) }
    var taglineGap: CGFloat { lerp(10, 18) }
    var actionsGap: CGFloat { lerp(20, 35) }
    var buttonHeight: CGFloat { lerp(48, 59) }
    var playWidth: CGFloat { lerp(168, 192) }
    var playFont: CGFloat { lerp(17, 19) }
    /// The title's column: wide enough that a name wraps where its words fall ("Tears of the / Kingdom"), never over the picture's
    /// middle on a narrow window.
    var titleWidth: CGFloat { max(280, min(600, size.width - 2 * ConsoleStyle.margin - 160)) }

    var cover: CGFloat { lerp(104, 140) }
    var selectedCover: CGFloat { (lerp(104, 140) * 171 / 140).rounded() }
    var stripHeader: CGFloat { 26 }
    var stripHeaderGap: CGFloat { lerp(14, 21) }
    var stripBottomGap: CGFloat { lerp(16, 29) }
    var footerHeight: CGFloat { lerp(58, 70) }

    var stripHeight: CGFloat { stripHeader + stripHeaderGap + selectedCover }
    var footerTop: CGFloat { size.height - footerHeight }
    var stripTop: CGFloat { footerTop - stripBottomGap - stripHeight }
}

// MARK: The picture across the window

/// The featured game's wide picture across the whole window (CSS cover at 50% 1%), under the board's two gradients: the sky darkened
/// at the top for the nav, fading into the window's colour at the bottom for the strip and the footer, and dark on the left for the title.
/// A game without a picture keeps the dark base under the same gradients. `veil` darkens it further for the pages full of covers.
struct ConsoleBackdrop: View {
    let game: Game?
    var veil: Double = 0
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate
    /// The picture's colours, which the light takes (AmbientBackdrop).
    @State private var tint: ArtworkTint?

    var body: some View {
        let path = game.flatMap { GameArtwork.widePath($0, model: model) }
        ZStack {
            ConsoleStyle.background
            ConsoleStyle.artBase
            if let game {
                ConsoleFadingArtwork(path: GameArtwork.widePath(game, model: model), position: .css(50, 1))
                    .task(id: model.artwork.lookupKey(for: game)) { model.artwork.request(game) }
            }
            LinearGradient(stops: [.init(color: Color(hex: 0x00121E, opacity: 0.6), location: 0),
                                   .init(color: Color(hex: 0x00121E, opacity: 0), location: 0.30),
                                   .init(color: Color(hex: 0x06131D, opacity: 0.03), location: 0.48),
                                   .init(color: Color(hex: 0x06131D), location: 0.96)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: Color(hex: 0x031322, opacity: 0.66), location: 0),
                                   .init(color: Color(hex: 0x031322, opacity: 0), location: 0.77)],
                           startPoint: .leading, endPoint: .trailing)
            // A light picture (a snowfield, a morning sky) takes a deeper shade under the title and its buttons: the board's is for dark ones
            if let lightness = tint?.lightness, lightness > 0.4 {
                LinearGradient(stops: [.init(color: Color(hex: 0x031322, opacity: min(0.55, (lightness - 0.4) * 2)), location: 0),
                                       .init(color: Color(hex: 0x031322, opacity: min(0.4, (lightness - 0.4) * 1.5)), location: 0.42),
                                       .init(color: Color(hex: 0x031322, opacity: 0), location: 0.72)],
                               startPoint: .leading, endPoint: .trailing)
            }
            // The light in the air, over the gradients and under the words: the Home's, and fainter behind the covers of the other pages
            if motion.ambient == .kenBurns, !reduceTransparency {
                AmbientBackdrop(kind: .kenBurns, gain: motion.ambientGain, tint: tint, running: gate.themeAmbientRuns)
                    .allowsHitTesting(false)
            }
            let darker = veil + (reduceTransparency ? 0.25 : 0)
            if darker > 0 { ConsoleStyle.background.opacity(min(darker, 0.85)) }
        }
        .task(id: path) {
            guard let path else { return tint = nil }
            tint = await ArtworkTint.tint(for: path)
        }
        .accessibilityHidden(true)
    }
}

/// A picture placed as CSS `background-size: cover` with a position, that dissolves into the next one when the game changes
/// (220 ms; at once with Reduce Motion). It decodes at the drawn size off the main thread (`ThumbnailCache`); a result for a game
/// that is no longer the one shown is dropped, and the previous picture stays until the next one is ready, so nothing flashes.
struct ConsoleFadingArtwork: View {
    let path: String?
    var position: UnitPoint = .center
    @Environment(\.displayScale) private var displayScale
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate
    @State private var shown: Loaded?
    @State private var below: Loaded?

    private struct Loaded {
        let key: String
        let path: String
        let image: CGImage
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let pixels = Int((max(size.width, size.height) * displayScale).rounded(.up))
            ZStack(alignment: .topLeading) {
                if let below { placed(below, in: size) }
                if let shown { placed(shown, in: size).id(shown.key).transition(.opacity) }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .task(id: "\(path ?? "")|\(pixels / 64)") { await load(pixels: pixels) }
        }
    }

    /// The picture where CSS `cover` puts it, in a layer the window server moves: a pan and a slow zoom, a glow in the picture's colour and a
    /// band of light now and then, while the gate lets the theme's ambient motion run (AmbientLight decides whether it moves at all).
    private func placed(_ loaded: Loaded, in size: CGSize) -> some View {
        let image = loaded.image
        let frame = ArtworkImage(path: nil, mode: .cover, position: position).place(CGSize(width: image.width, height: image.height), in: size)
        return ConsoleKenBurns(image: image, frame: frame, moves: motion.ambient == .kenBurns, running: gate.themeAmbientRuns)
            .frame(width: size.width, height: size.height)
    }

    private func load(pixels: Int) async {
        guard let path, pixels > 0 else {
            shown = nil
            below = nil
            return
        }
        let key = "\(path)|\(pixels)"
        if shown?.key == key { return }
        let decoded = await ThumbnailCache.shared.image(at: path, maxPixels: max(pixels, 64))
        guard !Task.isCancelled else { return }
        guard let decoded else {
            shown = nil
            below = nil
            return
        }
        let next = Loaded(key: key, path: path, image: decoded)
        // The same picture at another size (a resize), the first picture, or no motion: no dissolve
        guard let current = shown, current.path != path, motion.quick != nil else {
            below = nil
            shown = next
            return
        }
        below = current
        withAnimation(.easeOut(duration: 0.22)) { shown = next } completion: { below = nil }
    }
}

// MARK: Buttons

/// The looks of the theme's buttons: the white primary capsule, the translucent capsules, and the bare nav items. Pressed: a little
/// smaller and dimmer (no movement with Reduce Motion); hover: a little brighter, as the board's `button:hover`.
struct ConsoleButtonStyle: ButtonStyle {
    enum Kind { case primary, translucent, bare }
    var kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        ConsoleButtonBody(kind: kind, configuration: configuration)
    }
}

private struct ConsoleButtonBody: View {
    let kind: ConsoleButtonStyle.Kind
    let configuration: ButtonStyle.Configuration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    var body: some View {
        configuration.label
            .background {
                switch kind {
                case .primary: Capsule(style: .circular).fill(Color.white)
                case .translucent:
                    Capsule(style: .circular).fill(reduceTransparency || contrast == .increased ? Color.white.opacity(0.28) : ConsoleStyle.translucent)
                        .overlay { if contrast == .increased { Capsule(style: .circular).strokeBorder(Color.white.opacity(0.7), lineWidth: 1) } }
                case .bare: EmptyView()
                }
            }
            .contentShape(kind == .bare ? AnyShape(Rectangle()) : AnyShape(Capsule(style: .circular)))
            .brightness(hovering && isEnabled ? 0.06 : 0)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && gate.level == .full && kind != .bare ? 0.97 : 1)
            .animation(motion.quick, value: configuration.isPressed)
            .sensoryFeedback(.alignment, trigger: configuration.isPressed) { _, pressed in pressed && kind != .bare }
            .onHover { inside in withAnimation(motion.quick) { hovering = inside } }
    }
}

/// The keyboard and controller focus: a white ring 5 points out from the shape, 3 points wide, as the selected cover's outline.
/// Selection (which game) and focus (where A goes) are told apart by where the ring is: on a button or a tab, the selected cover keeps
/// its size and a faint outline.
struct ConsoleFocusRing: ViewModifier {
    var isFocused: Bool
    /// The shape's corner radius; nil: a capsule.
    var cornerRadius: CGFloat?
    var inset: CGFloat = ConsoleStyle.ringOffset + ConsoleStyle.ringWidth
    @Environment(\.consoleFocusSpace) private var space

    func body(content: Content) -> some View {
        content.overlay {
            if isFocused {
                Group {
                    if let cornerRadius {
                        RoundedRectangle(cornerRadius: cornerRadius + inset, style: .circular).strokeBorder(Color.white, lineWidth: ConsoleStyle.ringWidth)
                    } else {
                        Capsule(style: .circular).strokeBorder(Color.white, lineWidth: ConsoleStyle.ringWidth)
                    }
                }
                .padding(-inset)
                .consoleTravellingRing(space)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

extension EnvironmentValues {
    /// Next-Gen Console's focus ring is one ring: it travels from the item it left to the one it reaches (covers, tabs, stage buttons).
    @Entry var consoleFocusSpace: Namespace.ID?
}

extension View {
    /// The focus ring's flight between items, in the root's space (the root animates focus changes with the theme's standard spring).
    @ViewBuilder func consoleTravellingRing(_ space: Namespace.ID?) -> some View {
        if let space { matchedGeometryEffect(id: "consoleFocus", in: space) } else { self }
    }
}

extension View {
    func consoleFocusRing(_ isFocused: Bool, cornerRadius: CGFloat? = nil) -> some View {
        modifier(ConsoleFocusRing(isFocused: isFocused, cornerRadius: cornerRadius))
    }
}

/// The board's display (`M2 4H22V18H2Z M12 18v3M8 21h8` on a 24-point grid): the Mac as a destination.
struct ConsoleMonitorGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        path.addLines([p(2, 4), p(22, 4), p(22, 18), p(2, 18)])
        path.closeSubpath()
        path.move(to: p(12, 18)); path.addLine(to: p(12, 21))
        path.move(to: p(8, 21)); path.addLine(to: p(16, 21))
        return path
    }
}

/// The board's play triangle (`M6 3L21 12 6 21Z` on a 24-point grid), drawn in a 21-point box as the board's icons are.
struct ConsolePlayGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 6 * s, y: rect.minY + 3 * s))
        path.addLine(to: CGPoint(x: rect.minX + 21 * s, y: rect.minY + 12 * s))
        path.addLine(to: CGPoint(x: rect.minX + 6 * s, y: rect.minY + 21 * s))
        path.closeSubpath()
        return path
    }
}

/// The primary action's symbol and words in the white capsule: the board's triangle for Play, the action's own symbol otherwise, and an
/// unavailable game's reason in place of a verb.
struct ConsoleActionLabel: View {
    let action: GameAction
    var fontSize: CGFloat = 19

    var body: some View {
        HStack(spacing: 10) {
            if action == .play {
                // Filled and stroked 1.8 on the 24-point grid with round joins, as the board's icon
                ZStack {
                    ConsolePlayGlyph().fill()
                    ConsolePlayGlyph().stroke(style: StrokeStyle(lineWidth: 1.8 * 21 / 24, lineJoin: .round))
                }
                .frame(width: 21, height: 21)
            } else if let image = action.systemImage {
                Image(systemName: image).font(.system(size: fontSize - 2, weight: .semibold)).frame(width: 21, height: 21)
            }
            Group {
                if case .unavailable(let blocker) = action { Text(verbatim: blocker.status) } else { Text(action.title) }
            }
            .font(ThemeFont.system(fontSize, weight: 600))
        }
        .lineLimit(1)
        .accessibilityHidden(true)
    }
}

// MARK: Covers

/// A game's square picture as the strip and the grid draw it: rounded 19, with the board's soft shadow; a game without one gets a dark
/// tile with its name, in the theme's colours.
struct ConsoleCover: View {
    let game: Game
    let side: CGFloat

    var body: some View {
        ThemeArtwork(game: game, kind: .square) { ConsoleCoverPlaceholder(game: game) }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: ConsoleStyle.coverRadius, style: .circular))
            .shadow(color: .black.opacity(0.267), radius: 12.5, x: 0, y: 10)
    }
}

/// A cover for a game without a picture: the window's deep blue with a tint from its ID, its initials large and its name small.
struct ConsoleCoverPlaceholder: View {
    let game: Game

    var body: some View {
        let hue = ArtworkPlaceholder.hue(for: game.titleId ?? game.id)
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.35, brightness: 0.34), ConsoleStyle.artBase],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
            Text(verbatim: ArtworkPlaceholder.initials(game.name))
                .font(ThemeFont.system(44, weight: 800))
                .foregroundStyle(Color.white.opacity(0.22))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            Text(verbatim: game.name)
                .font(ThemeFont.system(12, weight: 650))
                .foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(3)
                .padding(12)
        }
    }
}

/// The selected cover's outline (3 points, 5 out, round with the cover); full while the focus is on the covers, faint while it is
/// elsewhere, so the selection still shows.
struct ConsoleSelectionRing: View {
    var focused: Bool
    @Environment(\.consoleFocusSpace) private var space

    var body: some View {
        let inset = ConsoleStyle.ringOffset + ConsoleStyle.ringWidth
        let shape = RoundedRectangle(cornerRadius: 20 + inset, style: .circular)
        ZStack {
            if focused {
                // The focus ring itself, travelling here from where the focus was
                shape.strokeBorder(Color.white, lineWidth: ConsoleStyle.ringWidth)
                    .padding(-inset)
                    .consoleTravellingRing(space)
            } else {
                shape.strokeBorder(Color.white.opacity(0.4), lineWidth: ConsoleStyle.ringWidth)
                    .padding(-inset)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: Footer

/// What a legend entry does, so the footer can draw the right key and run it on a click.
enum ConsoleLegendRole { case primary, details, favorite, select, back, reveal }

/// The footer: a hairline, the destination and the selected game's state on the left, and on the right what the buttons do here, in the
/// glyphs of the controller that is connected, or the keyboard's keys when none is. Each entry is also a button.
struct ConsoleFooter: View {
    let game: Game?
    let roles: [ConsoleLegendRole]
    let height: CGFloat
    var perform: (ConsoleLegendRole) -> Void
    var legendAccessible = true
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        HStack(spacing: 32) {
            HStack(spacing: 0) {
                ConsoleStyle.symbol(for: selection.destination)
                    .accessibilityHidden(true)
                // The board's text sits on the line's baseline beside the middle-aligned icon: 1.5 points above the box's centre
                Group {
                    Text(selection.destination.title).padding(.leading, 17.4)
                    if let status = statusText {
                        Text(verbatim: "·").padding(.horizontal, 17.1).accessibilityHidden(true)
                        Text(verbatim: status).lineLimit(1).help(Text(verbatim: status))
                    }
                }
                .offset(y: -1.5)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            // The keys keep their words whole: on a narrow window they stand closer, and the game's state ends in an ellipsis
            ViewThatFits(in: .horizontal) {
                legend(spacing: 32)
                legend(spacing: 18)
            }
            .layoutPriority(1)
            .accessibilityHidden(!legendAccessible)
        }
        .font(ThemeFont.system(14))
        .foregroundStyle(ConsoleStyle.footerText)
        .frame(height: height)
        .overlay(alignment: .top) { ConsoleStyle.hairline.frame(height: 1) }
    }

    private func legend(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(roles, id: \.self) { role in
                ConsoleLegendEntry(role: role, game: game) { perform(role) }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var statusText: String? {
        guard let game else { return nil }
        var text = presentation.status(for: game)
        if let outcome = model.outcomes[game.id], !outcome.succeeded { text += " · " + String(localized: "\(outcome.title) stopped with an error") }
        return text
    }
}

private struct ConsoleLegendEntry: View {
    let role: ConsoleLegendRole
    let game: Game?
    var run: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        Button(action: run) {
            HStack(spacing: 0) {
                key.padding(.trailing, 9.9)
                label
            }
        }
        .buttonStyle(ConsoleButtonStyle(kind: .bare))
        .accessibilityLabel(spokenLabel)
        .accessibilityHint(model.gamepad.isConnected ? Text("Controller button") : Text("Keyboard"))
    }

    /// What the entry does, said whole: the favorite toggle says which way it goes (the legend shows "Favorites") (G29).
    private var spokenLabel: Text {
        guard role == .favorite, let game else { return label }
        return selection.isFavorite(game.id) ? Text("Remove from Favorites") : Text("Add to Favorites")
    }

    private var label: Text {
        switch role {
        case .primary:
            guard let game else { return Text("Play") }
            let action = presentation.action(for: game)
            if case .unavailable(let blocker) = action { return Text(verbatim: blocker.status) }
            return Text(action.title)
        case .details: return Text("Details")
        case .favorite: return Text("Favorites")
        case .select: return Text("Select")
        case .back: return Text("Back")
        case .reveal: return Text("Show in Finder")
        }
    }

    @ViewBuilder private var key: some View {
        if model.gamepad.isConnected {
            let glyphs = model.gamepad.glyphs
            let name = switch role {
            case .primary, .select, .reveal: glyphs.primary
            case .details: glyphs.secondary
            case .favorite: glyphs.favorite
            case .back: glyphs.back
            }
            Image(systemName: name)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 23, weight: .semibold))
                .frame(width: 23, height: 23)
                .accessibilityHidden(true)
        } else {
            let (text, size): (String, CGFloat) = switch role {
            case .primary, .select, .reveal: ("↵", 12)
            case .details: (String(localized: "Space"), 10)
            case .favorite: (".", 12)
            case .back: ("esc", 10)
            }
            Text(verbatim: text)
                .font(ThemeFont.system(size, weight: 700))
                .lineLimit(1)
                .fixedSize()   // "Leertaste": the key is as wide as its word
                .padding(.horizontal, text.count > 1 ? 7 : 0)
                .frame(minWidth: 23, minHeight: 23)
                .overlay { Capsule(style: .circular).strokeBorder(Color.white.opacity(0.6), lineWidth: 1.5) }
                .accessibilityHidden(true)
        }
    }
}

// MARK: Ken Burns

/// The backdrop's picture in a Core Animation layer: placed as `frame` says, scaled 1 ↔ 1.05 over 30 s with a faint band of light across it
/// every 12 s, all played by the window server at 15–30 frames a second (no app CPU). `running` false holds it where it is; `moves` false
/// (reduced or no motion) draws it still.
struct ConsoleKenBurns: NSViewRepresentable {
    let image: CGImage
    let frame: CGRect
    let moves: Bool
    let running: Bool

    func makeNSView(context: Context) -> KenBurnsView { KenBurnsView() }

    func updateNSView(_ view: KenBurnsView, context: Context) {
        view.scene = KenBurnsView.Scene(image: image, frame: frame, moves: moves)
        view.running = running && moves
    }
}

final class KenBurnsView: AmbientLayerView {
    struct Scene: Equatable {
        var image: CGImage
        var frame: CGRect
        var moves: Bool

        static func == (lhs: Scene, rhs: Scene) -> Bool { lhs.image === rhs.image && lhs.frame == rhs.frame && lhs.moves == rhs.moves }
    }

    var scene: Scene? {
        didSet { if scene != oldValue { rebuild() } }
    }

    override func build(in root: CALayer, size: CGSize, now: CFTimeInterval) {
        guard let scene else { return }
        let picture = CALayer()
        picture.contents = scene.image
        picture.contentsGravity = .resize
        picture.minificationFilter = .trilinear
        picture.frame = scene.frame
        root.addSublayer(picture)
        guard scene.moves else { return }
        // A slow zoom and a pan, 24 s each way: the picture is alive, not a slide. It starts at 1.06, so the pan never shows an edge
        let zoom = CABasicAnimation(keyPath: "transform.scale")
        zoom.fromValue = 1.06
        zoom.toValue = 1.15
        zoom.duration = 24
        zoom.autoreverses = true
        zoom.repeatCount = .infinity
        zoom.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        zoom.beginTime = now
        zoom.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        picture.add(zoom, forKey: "kenBurns")
        picture.add(Self.wave("position.x", around: scene.frame.midX, by: scene.frame.width * 0.025, period: 34, phase: 0, from: now), forKey: "pan")
    }
}
