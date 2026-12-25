import SwiftUI
import UIKit

// The pieces every screen of a look builds on: headings, buttons, surfaces, the game's picture and its chips, the drawn sample of each look
// (original drawings: no picture of a game or of Studio), and the zoom source a cover gives a page. The colours and motion come from the
// environment (Look.swift); nothing here stores a preference.

/// A section's heading in the look's words: caps and tracking where the look has them.
struct ThemedHeading: View {
    let text: LocalizedStringKey
    @Environment(\.palette) private var palette

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(palette.headingFont)
            .textCase(palette.headingCase)
            .tracking(palette.headingTracking)
            .foregroundStyle(palette.headingInk)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The look's buttons: `primary` is the main action (Play, Pair), `plain` the others. At least 44 points high, the words scale with Dynamic Type.
struct ThemedButtonStyle: ButtonStyle {
    enum Role { case primary, plain }

    var role: Role = .plain
    /// Over a picture: a plain button takes a translucent grey ground and white words there, whatever the look's own are.
    var overPicture = false
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let primary = role == .primary
        configuration.label
            .font(.headline)
            .foregroundStyle(primary ? palette.primaryInk : overPicture ? .white : palette.controlInk)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(primary ? palette.primaryFill : overPicture ? Color(white: 0.45, opacity: 0.55) : palette.control, in: .rect(cornerRadius: palette.controlRadius))
            .overlay(RoundedRectangle(cornerRadius: palette.controlRadius, style: .continuous).strokeBorder(palette.controlStroke, lineWidth: 1))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .animation(motion.animation(.press), value: configuration.isPressed)
    }
}

extension View {
    /// A sheet in the look: a sheet takes none of it from the page it opens over, so the look's palette, motion, scheme, ground and ink go in.
    func themed(_ palette: Palette, _ motion: Motion) -> some View {
        environment(\.palette, palette)
            .environment(\.motion, motion)
            .preferredColorScheme(palette.colorScheme)
            .presentationBackground(palette.window)
            .foregroundStyle(palette.ink)
            .tint(palette.accent)
    }

    /// A row or a card on the look's surface: its ground, its line and its corners.
    func themedSurface() -> some View { modifier(ThemedSurface()) }

    /// A cover that a page opens from zooms into it (the page's transition names the same id, RootView's namespace).
    func zoomSource(_ id: String) -> some View { modifier(ZoomSource(id: id)) }
}

struct ThemedSurface: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .background(palette.surface, in: .rect(cornerRadius: palette.radius))
            .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
    }
}

/// A page's content fading in once as it opens, for the reduced motion: nothing travels and nothing repeats. Off, it is shown at once.
struct FadeIn: ViewModifier {
    @Environment(\.motion) private var motion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .onAppear {
                guard !shown else { return }
                withAnimation(motion.animation(.page)) { shown = true }
            }
    }
}

/// A part of a page coming in after the ones before it, once, when its page has arrived (`pageArrived`, set by the page's owner): a fade and a
/// short rise in full motion, a fade alone and all together when reduced, there at once when off.
private struct Arrives: ViewModifier {
    let order: Int
    @Environment(\.motion) private var motion
    @Environment(\.pageArrived) private var arrived

    func body(content: Content) -> some View {
        let isFull = motion.level == .full
        content
            .opacity(arrived ? 1 : 0)
            .offset(y: arrived || !isFull ? 0 : 18)
            .animation(motion.animation(.arrive)?.delay(isFull ? Double(order) * 0.07 : 0), value: arrived)
    }
}

extension View {
    func arrives(_ order: Int) -> some View { modifier(Arrives(order: order)) }
}

struct ZoomSource: ViewModifier {
    let id: String
    @Environment(\.zoomSpace) private var space

    @ViewBuilder
    func body(content: Content) -> some View {
        if let space {
            content.matchedTransitionSource(id: id, in: space)
        } else {
            content
        }
    }
}

/// A number of the look's kind: Neo Japanese's "01 / 12", set in its mono, which reads as a label and not a count.
struct NumberLabel: View {
    let number: Int
    let of: Int
    @Environment(\.palette) private var palette

    var body: some View {
        Text(verbatim: "\(number.formatted(.number.precision(.integerLength(2)))) / \(of.formatted(.number.precision(.integerLength(2))))")
            .font(palette.headingFont)
            .tracking(palette.headingTracking)
            .foregroundStyle(palette.accent)
            .accessibilityLabel(Text("Number \(number) of \(of)"))
    }
}

/// Icon and title close together.
struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

struct Chip: View {
    let text: Text
    let systemImage: String?
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            text
        }
        .font(.caption2.weight(.medium))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .foregroundStyle(palette.ink)
        .background(palette.control, in: .capsule)
        .lineLimit(1)
        .accessibilityElement(children: .combine)   // one element: a label given to the chip would otherwise go to its symbol and its text, and be read twice
    }
}

/// The game's picture from its folder, else its initials on a colour made from its name. The corners follow the look's radius.
struct GameIcon: View {
    let game: GameFolder
    var cornerScale: CGFloat = 0.16
    /// Where the initials of a game with no picture sit, and their size as a share of the width. A hero with its text over the picture's foot puts
    /// them high and small, so the title is never under them.
    var initialsAt: Alignment = .center
    var initialsScale: CGFloat = 0.34
    @Environment(\.displayScale) private var displayScale

    /// The colours of a game with no picture, made from its name.
    static func ground(of game: GameFolder) -> LinearGradient {
        LinearGradient(colors: [hue(game, 0), hue(game, 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        GeometryReader { geo in
            Group {
                if let url = game.iconURL, let image = Artwork.image(url, points: geo.size.width, scale: displayScale) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack(alignment: initialsAt) {
                        Self.ground(of: game)
                        Text(verbatim: initials)
                            .font(.system(size: geo.size.width * initialsScale, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.95))
                            .padding(initialsAt == .center ? 0 : 18)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(.rect(cornerRadius: geo.size.width * cornerScale, style: .continuous))
        }
        .accessibilityHidden(true)   // the name beside it says which game it is
    }

    private var initials: String {
        let words = game.name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }

    private static func hue(_ game: GameFolder, _ shift: Double) -> Color {
        let seed = game.name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Color(hue: (Double(seed % 360) / 360 + shift).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.72)
    }
}

/// The look as a small drawing: its ground, its surface and its accent, for the theme picker. Drawn with shapes; no picture of a game.
struct LookSample: View {
    let theme: CompanionTheme
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 76
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 52

    var body: some View {
        let palette = Palette.of(theme)
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.window)
            // Each page in small: what is where, with the look's own colours
            switch theme {
            case .applePremium:
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.accent.gradient).frame(width: width * 0.72, height: height * 0.46).offset(x: -width * 0.05, y: -height * 0.16)
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.accent.opacity(0.35)).frame(width: width * 0.1, height: height * 0.4).offset(x: width * 0.42, y: -height * 0.16)
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 3, style: .continuous).fill(palette.ink.opacity(0.18)).frame(width: width * 0.2, height: width * 0.2) }
                }
                .offset(y: height * 0.29)
            case .nextGenConsole:
                LinearGradient(colors: [palette.accent, palette.window], startPoint: .top, endPoint: .bottom)
                Capsule().fill(.white).frame(width: width * 0.4, height: 4).offset(x: -width * 0.2, y: height * 0.04)
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.white, lineWidth: 1.5).frame(width: width * 0.2, height: width * 0.2)
                    ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.white.opacity(0.35)).frame(width: width * 0.15, height: width * 0.15) }
                }
                .offset(x: -width * 0.02, y: height * 0.29)
            case .luxuryGaming:
                RadialGradient(colors: [palette.accent.opacity(0.55), .clear], center: .init(x: 0.7, y: 0.1), startRadius: 0, endRadius: width * 0.5)
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(palette.accent).frame(width: width * 0.22, height: width * 0.22).offset(x: -width * 0.3, y: -height * 0.12)
                Capsule().fill(palette.ink).frame(width: width * 0.4, height: 3).offset(x: width * 0.08, y: -height * 0.02)
                ForEach(0..<2, id: \.self) { row in Rectangle().fill(palette.secondary.opacity(0.5)).frame(width: width * 0.76, height: 1).offset(y: height * (0.2 + 0.16 * Double(row))) }
                Rectangle().fill(palette.accent).frame(width: 2.5, height: height * 0.14).offset(x: -width * 0.4, y: height * 0.28)
            case .neoJapanese:
                Circle().fill(palette.accent).frame(width: height * 0.6, height: height * 0.6).offset(x: width * 0.18, y: height * 0.02)
                Rectangle().fill(palette.ink).frame(width: height * 0.46, height: height * 0.46).rotationEffect(.degrees(6)).offset(x: width * 0.21, y: -height * 0.03)
                Rectangle().fill(palette.ink).frame(width: width * 0.3, height: 4).offset(x: -width * 0.25, y: -height * 0.22)
                Rectangle().fill(palette.ink).frame(width: width * 0.8, height: 1).offset(y: height * 0.38)
            }
        }
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .frame(width: width, height: height)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.secondary.opacity(0.35), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// Whether a title is Japanese (kana or kanji) and short enough to be set in a column: Neo Japanese sets such a name vertically, one glyph
/// under the other, and any other name across.
func isJapaneseTitle(_ text: String) -> Bool {
    let japanese = text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
    return japanese && text.count <= 8
}

/// A Japanese title as a column: one glyph under the other, upright, read from the top. VoiceOver reads the whole title.
struct VerticalTitle: View {
    let text: String

    var body: some View {
        VStack(alignment: .center, spacing: 2) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, glyph in
                Text(String(glyph))
            }
        }
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: text))
    }
}
