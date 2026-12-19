import SwiftUI

// Luxury Gaming's values (reference/3.png): a near-black ground, the list a step lighter, ivory type, one champagne accent, and
// hairlines in white at low opacity. No metal, no glass: what is not a hairline is a flat fill.

/// The board's colours and the few measures more than one piece of the theme uses.
enum Luxury {
    static let ground = Color(hex: 0x141415)
    static let listGround = Color(hex: 0x19191B)
    static let ivory = Color(hex: 0xF5EFE5)
    static let gold = Color(hex: 0xDDBC87)
    /// The primary button's label: dark on champagne.
    static let onGold = Color(hex: 0x13171B)
    /// A row's second line.
    static let rowDetail = Color(hex: 0xAAA9A5)
    /// The facts' labels, and a fact that is not known.
    static let statLabel = Color(hex: 0xA6A6A8)
    /// The card's footer links.
    static let footerText = Color(hex: 0xB9B8BA)
    /// Under the artwork while it loads, and where a game has none (the board's `background-color`).
    static let artGround = Color(hex: 0x162931)
    static let avatarGround = Color(hex: 0xB3C9F8)
    static let avatarText = Color(hex: 0x152446)
    /// The selected row's tint: champagne at 7%.
    static let selectedRow = Color(.sRGB, red: 226 / 255, green: 187 / 255, blue: 129 / 255, opacity: 0.07)
    /// A failed job, beside Activity.
    static let warning = Color(hex: 0xE5695B)

    /// The bar's height, the list's width, and the list's row at the board's size.
    static let barHeight: CGFloat = 84
    static let listWidth: CGFloat = 381
    /// The panes of Settings in the list's place, on a narrow window.
    static let settingsListWidth: CGFloat = 260
    static let railWidth: CGFloat = 84
    static let rowHeight: CGFloat = 81
    static let railRowHeight: CGFloat = 73

    /// A hairline's white, stronger when the person asks for more contrast.
    static func hairline(_ opacity: Double, _ contrast: ColorSchemeContrast) -> Color {
        .white.opacity(contrast == .increased ? min(opacity * 2.4, 0.5) : opacity)
    }

    /// A muted text colour, lifted when the person asks for more contrast.
    static func muted(_ color: Color, _ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? Color(hex: 0xD2D0CB) : color
    }
}

// MARK: Type

extension Luxury {
    /// The boards' micro label: 12 points, weight 650, tracking 2, in capitals.
    static func micro(_ text: String) -> some View {
        Text(verbatim: text.uppercased(with: Locale.current))
            .font(ThemeFont.system(12, weight: 650))
            .tracking(2)
            .foregroundStyle(gold)
            .lineLimit(1)
    }
}

// MARK: Glyphs

/// Two of the board's line icons that SF Symbols do not draw alike, on the board's 24-point grid: the filter (two rules, each crossed
/// by a short tick) and the Mac (a monitor outline on a stand). Stroked, not filled.
struct LuxuryLineGlyph: Shape {
    enum Kind { case sliders, monitor }
    let kind: Kind

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let dx = rect.minX + (rect.width - 24 * scale) / 2, dy = rect.minY + (rect.height - 24 * scale) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: dx + x * scale, y: dy + y * scale) }
        var path = Path()
        let lines: [((CGFloat, CGFloat), (CGFloat, CGFloat))]
        switch kind {
        case .sliders:
            lines = [((3, 6), (9, 6)), ((13, 6), (21, 6)), ((3, 17), (15, 17)), ((19, 17), (21, 17)), ((9, 3), (9, 9)), ((15, 14), (15, 20))]
        case .monitor:
            path.addRect(CGRect(origin: p(2, 4), size: CGSize(width: 20 * scale, height: 14 * scale)))
            lines = [((12, 18), (12, 21)), ((8, 21), (16, 21))]
        }
        for (from, to) in lines {
            path.move(to: p(from.0, from.1))
            path.addLine(to: p(to.0, to.1))
        }
        return path
    }
}

/// A line icon drawn as the board draws them: a 1.8 stroke on the 24 grid, round caps.
struct LuxuryLineIcon: View {
    let kind: LuxuryLineGlyph.Kind
    var size: CGFloat = 21

    var body: some View {
        LuxuryLineGlyph(kind: kind)
            .stroke(style: StrokeStyle(lineWidth: 1.8 * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// An SF Symbol in a box of the board's icon size, so the rows of icons and words line up as the board's do.
struct LuxuryIcon: View {
    let name: String
    var box: CGFloat = 21
    var size: CGFloat = 18
    var weight: Font.Weight = .regular

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size, weight: weight))
            .frame(width: box, height: box)
            .accessibilityHidden(true)
    }
}

/// The primary action's symbol and words, as `GameActionLabel` decides them, with the board's 21-point icon box: the play triangle sits
/// where the board's does, a little right of the box's centre (its path runs from 6 to 21 on the 24 grid).
struct LuxuryActionLabel: View {
    let action: GameAction

    var body: some View {
        HStack(spacing: 10) {
            if let image = action.systemImage {
                Image(systemName: image)
                    .font(.system(size: image == "play.fill" ? 19 : 16, weight: .bold))
                    .offset(x: image == "play.fill" ? 1.3 : 0)
                    .frame(width: 21, height: 21)
                    .accessibilityHidden(true)
            }
            if case .unavailable(let blocker) = action { Text(verbatim: blocker.status) } else { Text(action.title) }
        }
        .lineLimit(1)
    }
}

// MARK: Shadow

/// A CSS box shadow under a box of `size` (`0 y blur`, black at `opacity`), drawn as two gradients whose product is the Gaussian blur of
/// the box: no layer shadow and no blur filter, so it falls the same way on screen and in an offscreen picture (where a layer shadow is
/// drawn upside down and a blur filter not at all). The box's small corner radius is lost in a blur this wide.
struct LuxuryBoxShadow: View {
    let size: CGSize
    var blur: CGFloat = 28
    var y: CGFloat = 14
    var opacity: Double = 0.4

    var body: some View {
        let sigma = blur / 2, pad = 3 * sigma
        Rectangle()
            .fill(LinearGradient(stops: Self.profile(size.width, pad: pad, sigma: sigma, opacity: opacity), startPoint: .leading, endPoint: .trailing))
            .mask {
                Rectangle().fill(LinearGradient(stops: Self.profile(size.height, pad: pad, sigma: sigma, opacity: 1), startPoint: .top, endPoint: .bottom))
            }
            .frame(width: size.width + 2 * pad, height: size.height + 2 * pad)
            .offset(y: y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The blurred edge of a box `length` long, with `pad` of room on each side: Φ((t − start) / σ) − Φ((t − end) / σ).
    static func profile(_ length: CGFloat, pad: CGFloat, sigma: CGFloat, opacity: Double) -> [Gradient.Stop] {
        let total = length + 2 * pad, count = 28
        func phi(_ z: Double) -> Double { 0.5 * (1 + erf(z / 2.0.squareRoot())) }
        return (0...count).map { index in
            let t = total * CGFloat(index) / CGFloat(count)
            let value = phi(Double((t - pad) / sigma)) - phi(Double((t - pad - length) / sigma))
            return Gradient.Stop(color: Color.black.opacity(opacity * value), location: CGFloat(index) / CGFloat(count))
        }
    }
}

// MARK: Buttons

// Keyboard focus is the system's own ring (with keyboard navigation on), apart from the selection, which is the champagne tint and
// stroke of a row: the two never look alike.

/// Words and icons without a ground (the bar, the footer, the list's header): a little dimmer under the pointer and when pressed,
/// as the board's `button:hover`.
struct LuxuryPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.62 : hovering ? 0.84 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// The champagne button: the game's one primary action. An action that cannot run (Not available) is drawn as a bordered button,
/// so champagne always means something will happen.
struct LuxuryPrimaryButtonStyle: ButtonStyle {
    var isActionable = true
    var height: CGFloat = 52
    var minWidth: CGFloat = 192

    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, style: self) }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        let style: LuxuryPrimaryButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(MotionGate.self) private var gate
        @State private var hovering = false
        /// Raised each time the pointer comes in: one sheen crosses the champagne (never a loop).
        @State private var entries = 0

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            configuration.label
                .font(ThemeFont.system(16, weight: 600))
                .foregroundStyle(style.isActionable ? Luxury.onGold : Luxury.ivory)
                .padding(.horizontal, 25)
                .frame(minWidth: style.minWidth, minHeight: style.height, maxHeight: style.height)
                .background {
                    if style.isActionable {
                        shape.fill(Luxury.gold)
                            .overlay(shape.fill(configuration.isPressed ? Color.black.opacity(0.14) : hovering ? Color.white.opacity(0.1) : .clear))
                    } else {
                        shape.fill(Color.white.opacity(0.043)).overlay(shape.strokeBorder(Luxury.hairline(0.133, contrast), lineWidth: 1))
                    }
                }
                .shimmerOnce(trigger: entries, cornerRadius: 9, color: Color(hex: 0xFFF6DC))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(shape)
                .onHover { inside in
                    hovering = inside
                    if inside, style.isActionable, isEnabled, gate.level == .full { entries += 1 }
                }
        }
    }
}

/// Details and the heart: a faint ground and a hairline border, radius 9 (not a capsule).
struct LuxuryBorderedButtonStyle: ButtonStyle {
    var height: CGFloat = 52
    var width: CGFloat? = nil
    /// The words' side margin: the board's 25, and 26 for Details, whose word SwiftUI sets 2 points narrower than Chrome.
    var padding: CGFloat = 25

    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, style: self) }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        let style: LuxuryBorderedButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            configuration.label
                .font(ThemeFont.system(16, weight: 600))
                .foregroundStyle(Luxury.ivory)
                .padding(.horizontal, style.width == nil ? style.padding : 0)
                .frame(width: style.width, height: style.height)
                .background {
                    shape.fill(Color.white.opacity(configuration.isPressed ? 0.12 : hovering ? 0.08 : 0.043))
                        .overlay(shape.strokeBorder(Luxury.hairline(0.133, contrast), lineWidth: 1))
                }
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// A row of the list: the row draws its own selection; this adds the pointer's hover and the press.
struct LuxuryRowButtonStyle: ButtonStyle {
    var isSelected: Bool

    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, isSelected: isSelected) }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool
        @State private var hovering = false

        var body: some View {
            let shape = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: 10, topTrailingRadius: 10,
                                               style: .continuous)
            configuration.label
                .background {
                    if !isSelected, configuration.isPressed || hovering {
                        shape.fill(Color.white.opacity(configuration.isPressed ? 0.07 : 0.035))
                    }
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}
