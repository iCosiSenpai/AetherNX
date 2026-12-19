import AppKit
import SwiftUI

// Neo Japanese's paper, ink and vermilion, its type and its drawn symbols, and the measures of the board (reference 4) at 1440 × 920.
// The views of the theme read their values here, so a change of rhythm is made in one place.

/// The theme's colours, as the board sets them (sRGB).
enum NeoPalette {
    /// The page: warm paper.
    static let paper = Color(hex: 0xF4F1E9)
    /// Text and the rules.
    static let ink = Color(hex: 0x1D2121)
    /// The disc, the selection outline and the brand glyph.
    static let vermilion = Color(hex: 0xD63221)
    /// Vermilion for text: a shade darker than the disc, so small red words keep 4.5:1 on the paper (the board's red gives 4.29:1).
    static let vermilionText = Color(hex: 0xCF2E1E)
    /// The primary button: near-black, with white words.
    static let button = Color(hex: 0x191D1B)
    static let buttonHover = Color(hex: 0x2D322F)
    /// The thin outline of the secondary buttons.
    static let border = Color(hex: 0xABA9A4)
    /// Secondary words (4.8:1 on the paper).
    static let muted = Color(hex: 0x6B6A66)
    /// A cover with no picture: a deeper paper.
    static let paperDeep = Color(hex: 0xE6E1D4)
    /// The figure's hard offset shadow (`drop-shadow(7px 5px 0 #16101211)`).
    static let figureShadow = Color(red: 22 / 255, green: 16 / 255, blue: 18 / 255, opacity: 17 / 255)
}

/// The board's type: the system font at its CSS weights, a bold monospace for the small lines, Hiragino Mincho for the vertical title.
enum NeoType {
    static let nav = ThemeFont.system(16, weight: 590)
    static let meta = ThemeFont.system(16)
    static let button = ThemeFont.system(16, weight: 600)
    static let heading = ThemeFont.system(23, weight: 700)
    static let seeAll = ThemeFont.system(15, weight: 540)
    static let caption = ThemeFont.system(15, weight: 580)
    static let pageTitle = ThemeFont.system(46, weight: 700)
    static let body = ThemeFont.system(15)

    /// The micro lines: Menlo Bold at 12 points (Chrome's `monospace` on a Mac), tracked 2.
    static let micro: Font = NSFont(name: "Menlo-Bold", size: 12) != nil ? .custom("Menlo-Bold", fixedSize: 12) : .system(size: 12, weight: .bold, design: .monospaced)
    static let microTracking: CGFloat = 2

    /// The featured title's font at a size (74 on the board, smaller for a name that would need more than three lines).
    static func titleFont(_ size: CGFloat) -> NSFont { ThemeFont.nsFont(size, weight: 700) }
    /// −3.3 at 74 points, in proportion at other sizes.
    static func titleTracking(_ size: CGFloat) -> CGFloat { -3.3 * size / 74 }
    /// The line pitch, CSS `line-height: 1.01`.
    static func titlePitch(_ size: CGFloat) -> CGFloat { size * 1.01 }
}

/// The board's measures, in points at 1440 × 920.
enum NeoMetrics {
    /// The page's side margin: the navigation, the rules and the shelf start here, and so do the window's own buttons.
    static let margin: CGFloat = 54
    static let navHeight: CGFloat = 83
    static let rule: CGFloat = 1.5
    /// The window's close button: the board's `div.dots` origin.
    static let trafficLights = CGPoint(x: 54, y: 34.2)
    /// The hero is 510 tall in a 920 window; it follows the window's height between these bounds (the shelf keeps its place under it).
    static let heroHeight: CGFloat = 510
    static func heroHeight(windowHeight: CGFloat) -> CGFloat { min(max(windowHeight - 410, 420), 820) }
    /// Covers: 174.9 with gaps of 18 on the board (seven in 1332 points).
    static let cover: CGFloat = 1332.0 / 7 - 18 * 6 / 7
    static let coverGap: CGFloat = 18
    static let captionGap: CGFloat = 12
    static let captionHeight: CGFloat = 18

    /// How many covers a row of `width` holds and how wide each is: as many as keep each near the board's 175 points, filling the row,
    /// so a wider window shows more covers instead of larger ones (seven at 1332 points).
    static func columns(width: CGFloat) -> (count: Int, size: CGFloat) {
        let count = max(1, Int(((width + coverGap) / (cover + coverGap)).rounded()))
        let size = (width - coverGap * CGFloat(count - 1)) / CGFloat(count)
        return (count, size)
    }
}

/// The board's line icons (its `icons` paths, on a 24-point grid, stroked 1.8 with round ends), so their silhouettes are the board's.
struct NeoIcon: Shape {
    enum Kind { case search, display, phone, tablet, chevronDown, chevronRight, gear, filter, plus }
    let kind: Kind

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * s, oy = rect.midY - 12 * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> CGRect { CGRect(x: ox + (cx - r) * s, y: oy + (cy - r) * s, width: 2 * r * s, height: 2 * r * s) }
        var path = Path()
        switch kind {
        case .search:
            path.addEllipse(in: circle(10, 10, 8))
            path.move(to: p(16, 16)); path.addLine(to: p(22, 22))
        case .display:
            path.addLines([p(2, 4), p(22, 4), p(22, 18), p(2, 18)]); path.closeSubpath()
            path.move(to: p(12, 18)); path.addLine(to: p(12, 21))
            path.move(to: p(8, 21)); path.addLine(to: p(16, 21))
        case .phone:
            path.addRoundedRect(in: CGRect(x: ox + 6 * s, y: oy + 2 * s, width: 12 * s, height: 20 * s), cornerSize: CGSize(width: 1.5 * s, height: 1.5 * s))
            path.move(to: p(11, 19)); path.addLine(to: p(13, 19))
        case .tablet:
            path.addRoundedRect(in: CGRect(x: ox + 4 * s, y: oy + 2 * s, width: 16 * s, height: 20 * s), cornerSize: CGSize(width: 1.5 * s, height: 1.5 * s))
            path.move(to: p(11, 19)); path.addLine(to: p(13, 19))
        case .chevronDown:
            path.addLines([p(6, 9), p(12, 15), p(18, 9)])
        case .chevronRight:
            path.addLines([p(9, 5), p(16, 12), p(9, 19)])
        case .gear:
            path.addEllipse(in: circle(12, 12, 4))
            path.addLines([p(9, 4), p(10, 2), p(14, 2), p(15, 4), p(17, 5), p(19, 4.6), p(21.4, 8.1), p(20, 10), p(20, 14), p(21.4, 16),
                           p(19, 19.5), p(17, 19), p(15, 20), p(14, 22), p(10, 22), p(9, 20), p(7, 19), p(5, 19.5), p(2.6, 16), p(4, 14),
                           p(4, 10), p(2.6, 8), p(5, 4.5), p(7, 5)])
            path.closeSubpath()
        case .filter:
            for (a, b) in [((3, 6), (9, 6)), ((13, 6), (21, 6)), ((3, 17), (15, 17)), ((19, 17), (21, 17)), ((9, 3), (9, 9)), ((15, 14), (15, 20))] {
                path.move(to: p(CGFloat(a.0), CGFloat(a.1))); path.addLine(to: p(CGFloat(b.0), CGFloat(b.1)))
            }
        case .plus:
            path.move(to: p(4, 12)); path.addLine(to: p(20, 12))
            path.move(to: p(12, 4)); path.addLine(to: p(12, 20))
        }
        return path
    }
}

/// A board icon at its drawn size (21 in the navigation), stroked as the board strokes it.
struct NeoGlyph: View {
    let kind: NeoIcon.Kind
    var size: CGFloat = 21
    var width: CGFloat? = nil

    var body: some View {
        NeoIcon(kind: kind)
            .stroke(style: StrokeStyle(lineWidth: 1.8 * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .frame(width: width ?? size)
            .accessibilityHidden(true)
    }
}

extension Destination {
    /// The board draws the Mac as a display; the phone and the tablet in the same line.
    var neoIcon: NeoIcon.Kind {
        switch self {
        case .mac: .display
        case .iPhone: .phone
        case .iPad: .tablet
        }
    }
}

// MARK: Buttons

/// The board's buttons: square-cornered (radius 4), the primary filled near-black, the others outlined in a thin warm grey.
/// Hover darkens the outline to ink; a press dims; a disabled button fades. Not rounded like Apple's.
struct NeoButtonStyle: ButtonStyle {
    enum Kind { case primary, outline }
    var kind: Kind
    var minWidth: CGFloat? = nil
    var square = false

    func makeBody(configuration: Configuration) -> some View {
        NeoButtonBody(configuration: configuration, kind: kind, minWidth: minWidth, square: square)
    }
}

private struct NeoButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: NeoButtonStyle.Kind
    let minWidth: CGFloat?
    let square: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        configuration.label
            .font(NeoType.button)
            .foregroundStyle(kind == .primary ? Color.white : NeoPalette.ink)
            .padding(.horizontal, square ? 0 : 26)   // Chrome sets "Dettagli" 2 pt wider than Core Text: the board's 111.8 pt button
            .frame(minWidth: square ? 52 : minWidth, maxWidth: square ? 52 : nil, minHeight: 52, maxHeight: 52)
            .background {
                if kind == .primary { shape.fill(hovering ? NeoPalette.buttonHover : NeoPalette.button) }
            }
            .overlay {
                if kind == .outline {
                    shape.strokeBorder(hovering || contrast == .increased ? NeoPalette.ink : NeoPalette.border, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
            .onHover { hovering = $0 && isEnabled }
    }
}

/// A word in the navigation: ink, vermilion when it is the place shown; a hover tints it.
struct NeoNavButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        NeoNavLabel(configuration: configuration, selected: selected)
    }
}

private struct NeoNavLabel: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(NeoType.nav)
            .foregroundStyle(selected ? NeoPalette.vermilionText : hovering ? NeoPalette.vermilionText.opacity(0.85) : NeoPalette.ink)
            .contentShape(Rectangle().inset(by: -6))
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
            .onHover { hovering = $0 && isEnabled }
    }
}

// MARK: Small lines

/// The board's micro line: Menlo Bold 12, tracked 2, in capitals — a red figure, then words in ink.
struct NeoMicroLine: View {
    var figure: String?
    var words: String?

    var body: some View {
        HStack(spacing: 0) {
            if let figure {
                Text(verbatim: figure).foregroundStyle(NeoPalette.vermilionText)
            }
            if figure != nil, words != nil {
                Text(verbatim: "\u{3000}\u{3000} ")   // the board's gap: two ideographic spaces and a space
            }
            if let words {
                Text(verbatim: words.uppercased(with: .current)).foregroundStyle(NeoPalette.ink).lineLimit(1).truncationMode(.tail)
            }
        }
        .font(NeoType.micro)
        .tracking(NeoType.microTracking)
    }

    /// "01 / 10": the position and the total, zero-padded to two digits (more when the total has more).
    static func fraction(_ position: Int, of total: Int) -> String {
        let digits = max(2, String(total).count)
        func pad(_ n: Int) -> String { String(repeating: "0", count: max(0, digits - String(n).count)) + String(n) }
        return "\(pad(position))\u{3000}/\u{3000}\(pad(total))"
    }
}

/// The 1.5-point ink rule that orders the page.
struct NeoRule: View {
    @Environment(\.motionEntrance) private var entrance
    /// Nil until the rule appeared: drawn from the left (0.3 s) when its section comes in with full motion.
    @State private var drawn: Bool?

    var body: some View {
        Rectangle().fill(NeoPalette.ink).frame(height: NeoMetrics.rule)
            .scaleEffect(x: drawn ?? (entrance == nil) ? 1 : 0, anchor: .leading)
            .onAppear {
                guard drawn == nil else { return }
                if entrance != nil { withAnimation(.easeOut(duration: 0.3)) { drawn = true } } else { drawn = true }
            }
            .accessibilityHidden(true)
    }
}
