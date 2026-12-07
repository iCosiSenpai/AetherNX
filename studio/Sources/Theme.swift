import AppKit
import SwiftUI

// Studio's looks (Settings → Appearance): a theme gives the app its accent colour, the lights behind its pages and a motif that moves in them
// (stars, a neon grid, petals, bubbles, sparks, fireflies). Effects and animations are settings of their own, and Reduce Motion in System Settings
// stops every animation whatever the setting says. The game apps' launcher keeps its own rules (DESIGN.md): this is Studio's window only.

/// A theme of Studio's window.
enum Theme: String, CaseIterable, Identifiable {
    case aether, arcade, sakura, lagoon, ember, grove, classic

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .aether: "Aether"
        case .arcade: "Arcade"
        case .sakura: "Sakura"
        case .lagoon: "Lagoon"
        case .ember: "Ember"
        case .grove: "Grove"
        case .classic: "Classic"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .aether: "Night sky and starlight"
        case .arcade: "Neon grid at midnight"
        case .sakura: "Cherry blossom in the wind"
        case .lagoon: "Deep water and bubbles"
        case .ember: "Embers rising from a forge"
        case .grove: "Fireflies in a forest"
        case .classic: "The system's colours, nothing moving"
        }
    }

    /// The accent of buttons, switches, links and highlights; nil keeps the system's.
    var accent: Color? {
        switch self {
        case .aether: Color(light: 0x4B57E8, dark: 0x7480FF)
        case .arcade: Color(light: 0xC8177C, dark: 0xFF3EA5)
        case .sakura: Color(light: 0xC23A68, dark: 0xF27BA1)
        case .lagoon: Color(light: 0x0A7C93, dark: 0x2CC6D9)
        case .ember: Color(light: 0xC2410C, dark: 0xFF8A3D)
        case .grove: Color(light: 0x2F7D4A, dark: 0x6CCB7F)
        case .classic: nil
        }
    }

    /// The type of the page titles: rounded for the playful themes.
    var titleDesign: Font.Design {
        switch self {
        case .arcade, .sakura: .rounded
        default: .default
        }
    }

    var motif: Motif {
        switch self {
        case .aether: .stars
        case .arcade: .grid
        case .sakura: .petals
        case .lagoon: .bubbles
        case .ember: .sparks
        case .grove: .fireflies
        case .classic: .none
        }
    }

    enum Motif { case stars, grid, petals, bubbles, sparks, fireflies, none }

    /// The ground (top to bottom), three lights that drift over it, and the motif's colour.
    struct Palette {
        var ground: [Color]
        var lights: [Color]
        var motif: Color
    }

    func palette(dark: Bool) -> Palette {
        switch (self, dark) {
        case (.aether, true):
            Palette(ground: [.hex(0x0A0F24), .hex(0x0B1A2E), .hex(0x061922)], lights: [.hex(0x3D4BFF, 0.42), .hex(0x00B7D4, 0.26), .hex(0x8B5CFF, 0.30)], motif: .hex(0xDCE4FF))
        case (.aether, false):
            Palette(ground: [.hex(0xF3F4FF), .hex(0xEDF3FF), .hex(0xE9F8F8)], lights: [.hex(0x8D97FF, 0.30), .hex(0x5FD8E6, 0.24), .hex(0xC2A4FF, 0.26)], motif: .hex(0x5B66E0))
        case (.arcade, true):
            Palette(ground: [.hex(0x0E0220), .hex(0x1A0333), .hex(0x07010F)], lights: [.hex(0xFF2E9A, 0.34), .hex(0x00E1FF, 0.22), .hex(0x7B2CFF, 0.34)], motif: .hex(0xFF4FB8))
        case (.arcade, false):
            Palette(ground: [.hex(0xFFF2FA), .hex(0xF6F0FF), .hex(0xECFAFF)], lights: [.hex(0xFF7CC4, 0.28), .hex(0x5CE8FF, 0.22), .hex(0xB28CFF, 0.26)], motif: .hex(0xD0258A))
        case (.sakura, true):
            Palette(ground: [.hex(0x1D0E19), .hex(0x26111F), .hex(0x180B15)], lights: [.hex(0xFF7FA8, 0.30), .hex(0xFFC3D3, 0.14), .hex(0xA35CFF, 0.18)], motif: .hex(0xFFB8CC))
        case (.sakura, false):
            Palette(ground: [.hex(0xFFF7F9), .hex(0xFFEFF3), .hex(0xFCF2F7)], lights: [.hex(0xFFA9C2, 0.34), .hex(0xFFD6E1, 0.30), .hex(0xE3C2FF, 0.22)], motif: .hex(0xF07A9E))
        case (.lagoon, true):
            Palette(ground: [.hex(0x021620), .hex(0x032430), .hex(0x011219)], lights: [.hex(0x00B8C9, 0.30), .hex(0x1F6BFF, 0.24), .hex(0x2EE0A0, 0.16)], motif: .hex(0xA8F3FF))
        case (.lagoon, false):
            Palette(ground: [.hex(0xEEFBFF), .hex(0xE6F7FA), .hex(0xF1FFF8)], lights: [.hex(0x6ADCEB, 0.30), .hex(0x7FA8FF, 0.22), .hex(0x7CEBC0, 0.22)], motif: .hex(0x1590AA))
        case (.ember, true):
            Palette(ground: [.hex(0x150806), .hex(0x1E0B06), .hex(0x0E0504)], lights: [.hex(0xFF5A1F, 0.30), .hex(0xFFB020, 0.18), .hex(0xB3261E, 0.30)], motif: .hex(0xFFB357))
        case (.ember, false):
            Palette(ground: [.hex(0xFFF7F0), .hex(0xFFF1E6), .hex(0xFFF5EC)], lights: [.hex(0xFF9A5C, 0.30), .hex(0xFFD066, 0.26), .hex(0xFF7B6B, 0.20)], motif: .hex(0xE0601A))
        case (.grove, true):
            Palette(ground: [.hex(0x06130D), .hex(0x0B1F15), .hex(0x050F0A)], lights: [.hex(0x34B868, 0.26), .hex(0xC4E25F, 0.14), .hex(0x1B8F7C, 0.26)], motif: .hex(0xE7FF8A))
        case (.grove, false):
            Palette(ground: [.hex(0xF2FAF2), .hex(0xF4F9EA), .hex(0xEEF8F1)], lights: [.hex(0x7FD69C, 0.28), .hex(0xD8EE85, 0.30), .hex(0x6FC9B8, 0.22)], motif: .hex(0x4C9A2A))
        case (.classic, _):
            Palette(ground: [], lights: [], motif: .clear)
        }
    }
}

/// System, light or dark, whatever the Mac uses.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// What Settings → Appearance chose, as every view of a window sees it.
struct StudioLook: Equatable {
    var theme = Theme.aether
    /// The theme's lights and motif behind the pages, frosted cards: off with the setting off or the Classic theme.
    var effects = true
    /// Animations: the setting on and Reduce Motion off.
    var motion = true

    /// An animation only when animations are on.
    func animation(_ animation: Animation) -> Animation? { motion ? animation : nil }
}

extension EnvironmentValues {
    @Entry var studioLook = StudioLook()
}

extension View {
    /// The look Settings → Appearance chose, for a window's root view: the environment value, the accent, the appearance and the group boxes.
    /// Console Mode stays dark (its pictures are dark), with the theme's accent.
    func studioLook(forcesDark: Bool = false) -> some View { modifier(StudioLookModifier(forcesDark: forcesDark)) }

    /// A card of a page: frosted over the theme's lights when the effects are on, the window's secondary background when they are off.
    func studioCard(cornerRadius: CGFloat = StudioMetrics.cardRadius) -> some View { modifier(StudioCard(cornerRadius: cornerRadius)) }

    /// A Form of a page (Settings, Devices): grouped, its sections over the theme's lights when the effects are on.
    func studioForm() -> some View { modifier(StudioForm()) }

    /// A page's title: the largest title, bold, in the theme's type.
    func pageTitle() -> some View { modifier(PageTitle()) }
}

/// The corner radii the pages use (cards, tiles, chips and the large pictures of the library).
enum StudioMetrics {
    static let cardRadius: CGFloat = 14
    static let tileRadius: CGFloat = 12
    static let chipRadius: CGFloat = 10
    static let heroRadius: CGFloat = 18
}

private struct StudioLookModifier: ViewModifier {
    let forcesDark: Bool
    @AppStorage(Pref.theme) private var themeName = Theme.aether.rawValue
    @AppStorage(Pref.appearance) private var appearanceName = Appearance.system.rawValue
    @AppStorage(Pref.animations) private var animations = true
    @AppStorage(Pref.themeEffects) private var effects = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let theme = Theme(rawValue: themeName) ?? .aether
        content
            .environment(\.studioLook, StudioLook(theme: theme, effects: effects && theme != .classic, motion: animations && !reduceMotion))
            .tint(theme.accent)
            .groupBoxStyle(StudioGroupBoxStyle())
            .preferredColorScheme(forcesDark ? .dark : (Appearance(rawValue: appearanceName) ?? .system).colorScheme)
    }
}

private struct StudioCard: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.studioLook) private var look
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(look.effects ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.background.secondary), in: shape)
            .overlay {
                if look.effects {
                    // A glass edge: lighter on top, as if lit from above
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(colorScheme == .dark ? 0.16 : 0.7), .white.opacity(colorScheme == .dark ? 0.04 : 0.25)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
                }
            }
    }
}

private struct StudioForm: ViewModifier {
    @Environment(\.studioLook) private var look

    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            .scrollContentBackground(look.effects ? .hidden : .automatic)
    }
}

private struct PageTitle: ViewModifier {
    @Environment(\.studioLook) private var look

    func body(content: Content) -> some View {
        content
            .font(.largeTitle.weight(.bold))
            .fontDesign(look.theme.titleDesign)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A group box as a card of the page when the effects are on; the system's own when they are off.
struct StudioGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        StudioGroupBox(configuration: configuration)
    }
}

private struct StudioGroupBox: View {
    let configuration: GroupBoxStyleConfiguration
    @Environment(\.studioLook) private var look

    var body: some View {
        if look.effects {
            VStack(alignment: .leading, spacing: 8) {
                configuration.label
                    .font(.headline)
                VStack(alignment: .leading, spacing: 8) { configuration.content }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studioCard(cornerRadius: StudioMetrics.tileRadius)
            }
        } else {
            GroupBox(configuration)
                .groupBoxStyle(.automatic)
        }
    }
}

// MARK: - The backdrop

/// The theme behind a window's pages: its ground, three lights drifting slowly over it and its motif. Held where it is while the window is not
/// in front (a game playing, another app), a still picture with animations off, nothing at all with the effects off.
struct ThemeBackdrop: View {
    @Environment(\.studioLook) private var look
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        if look.effects {
            let dark = colorScheme == .dark
            let palette = look.theme.palette(dark: dark)
            ZStack {
                LinearGradient(colors: palette.ground, startPoint: .top, endPoint: .bottom)
                if look.motion {
                    MovingBackdrop(theme: look.theme, dark: dark, running: appearsActive)
                } else {
                    Canvas { canvas, size in
                        BackdropPainter(palette: palette, motif: look.theme.motif, dark: dark, time: 40, size: size).paint(in: &canvas)
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Draws a backdrop's lights and motif at a moment: the still picture (animations off, the swatches in Settings). Every particle's place comes
/// from its number (a hash), so a frame needs no state. MovingBackdrop (BackdropLayers.swift) plays the same scene with Core Animation.
struct BackdropPainter {
    let palette: Theme.Palette
    let motif: Theme.Motif
    let dark: Bool
    let time: Double
    let size: CGSize

    /// A number in 0..<1 that always comes out the same for the same particle and channel.
    static func random(_ index: Int, _ channel: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: index &* 0x9E37_79B9 &+ channel &* 0x85EB_CA6B) &+ 0x632B_E59B_D9B4_E019
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x >> 11) / Double(1 << 53)
    }

    func paint(in canvas: inout GraphicsContext) {
        lights(in: &canvas)
        switch motif {
        case .stars: stars(in: &canvas); shootingStar(in: &canvas)
        case .grid: grid(in: &canvas)
        case .petals: petals(in: &canvas)
        case .bubbles: rays(in: &canvas); bubbles(in: &canvas)
        case .sparks: sparks(in: &canvas)
        case .fireflies: fireflies(in: &canvas)
        case .none: break
        }
    }

    private func lights(in canvas: inout GraphicsContext) {
        let w = size.width, h = size.height, reach = max(w, h)
        // Where each light rests, how far it wanders and how big it is (fractions of the window)
        let rests: [(x: Double, y: Double, dx: Double, dy: Double, r: Double, period: Double)] = [
            (0.18, 0.12, 0.16, 0.11, 0.62, 36), (0.86, 0.30, 0.12, 0.16, 0.55, 45), (0.48, 0.95, 0.22, 0.08, 0.70, 53),
        ]
        for (i, color) in palette.lights.enumerated() where i < rests.count {
            let rest = rests[i]
            let phase = time * 2 * .pi / rest.period
            let center = CGPoint(x: w * (rest.x + rest.dx * sin(phase + Double(i))), y: h * (rest.y + rest.dy * cos(phase * 0.8 + Double(i) * 2)))
            let radius = reach * rest.r
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            canvas.fill(Path(ellipseIn: rect), with: .radialGradient(Gradient(colors: [color, color.opacity(0)]), center: center, startRadius: 0, endRadius: radius))
        }
    }

    private func stars(in canvas: inout GraphicsContext) {
        let count = dark ? 140 : 46
        for i in 0..<count {
            let x = Self.random(i, 1) * size.width, y = Self.random(i, 2) * size.height * (dark ? 1 : 0.8)
            let twinkle = 0.5 + 0.5 * sin(time * (0.6 + Self.random(i, 3) * 1.6) + Self.random(i, 4) * 6.28)
            let radius = 0.5 + Self.random(i, 5) * (dark ? 1.3 : 1.0)
            let alpha = (dark ? 0.25 + 0.6 * twinkle : 0.12 + 0.3 * twinkle) * (0.4 + 0.6 * Self.random(i, 6))
            canvas.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(palette.motif.opacity(alpha)))
            if i % 23 == 0 {   // a few bright ones with a cross of light
                let arm = radius * 5 * twinkle
                var cross = Path()
                cross.move(to: CGPoint(x: x - arm, y: y)); cross.addLine(to: CGPoint(x: x + arm, y: y))
                cross.move(to: CGPoint(x: x, y: y - arm)); cross.addLine(to: CGPoint(x: x, y: y + arm))
                canvas.stroke(cross, with: .color(palette.motif.opacity(alpha * 0.6)), lineWidth: 0.6)
            }
        }
    }

    /// Now and then a star crosses the top of the sky: one every few seconds, somewhere else each time.
    private func shootingStar(in canvas: inout GraphicsContext) {
        let period = 7.0, visible = 0.16
        let cycle = Int((time / period).rounded(.down))
        let phase = time / period - Double(cycle)
        guard phase < visible else { return }
        let progress = phase / visible
        let start = CGPoint(x: size.width * (0.05 + 0.6 * Self.random(cycle, 11)), y: size.height * (0.04 + 0.3 * Self.random(cycle, 12)))
        let angle = 0.35 + 0.25 * Self.random(cycle, 13)
        let distance = size.width * 0.4
        let head = CGPoint(x: start.x + cos(angle) * distance * progress, y: start.y + sin(angle) * distance * progress)
        let tailLength = 150.0 * min(1, progress * 3)
        let tail = CGPoint(x: head.x - cos(angle) * tailLength, y: head.y - sin(angle) * tailLength)
        let alpha = sin(.pi * progress) * (dark ? 0.9 : 0.5)
        var streak = Path()
        streak.move(to: tail); streak.addLine(to: head)
        canvas.stroke(streak, with: .linearGradient(Gradient(colors: [palette.motif.opacity(0), palette.motif.opacity(alpha)]), startPoint: tail, endPoint: head),
                      style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        canvas.fill(Path(ellipseIn: CGRect(x: head.x - 1.8, y: head.y - 1.8, width: 3.6, height: 3.6)), with: .color(palette.motif.opacity(alpha)))
    }

    /// Light coming down through the water, swaying slowly.
    private func rays(in canvas: inout GraphicsContext) {
        let w = size.width, h = size.height
        // Blurred, so a ray has no edge
        canvas.drawLayer { canvas in
            canvas.addFilter(.blur(radius: 16))
            for i in 0..<5 {
                let x = w * (0.1 + 0.2 * Double(i) + 0.05 * Self.random(i, 21))
                let sway = sin(time * 0.18 + Double(i) * 1.3) * w * 0.05
                let top = 14 + 26 * Self.random(i, 22), bottom = 70 + 90 * Self.random(i, 23)
                var ray = Path()
                ray.move(to: CGPoint(x: x - top, y: 0)); ray.addLine(to: CGPoint(x: x + top, y: 0))
                ray.addLine(to: CGPoint(x: x + sway + bottom, y: h * 0.85)); ray.addLine(to: CGPoint(x: x + sway - bottom, y: h * 0.85))
                ray.closeSubpath()
                let strength = (dark ? 0.22 : 0.26) * (0.6 + 0.4 * sin(time * 0.4 + Double(i) * 2.1))
                canvas.fill(ray, with: .linearGradient(Gradient(colors: [palette.motif.opacity(strength), palette.motif.opacity(0)]),
                                                       startPoint: CGPoint(x: x, y: 0), endPoint: CGPoint(x: x + sway, y: h * 0.85)))
            }
        }
    }

    private func grid(in canvas: inout GraphicsContext) {
        let w = size.width, h = size.height
        let horizon = h * 0.64
        // The glow of the horizon
        let band = CGRect(x: 0, y: horizon - h * 0.12, width: w, height: h * 0.24)
        canvas.fill(Path(band), with: .linearGradient(Gradient(colors: [palette.motif.opacity(0), palette.motif.opacity(dark ? 0.22 : 0.12), palette.motif.opacity(0)]),
                                                      startPoint: CGPoint(x: 0, y: band.minY), endPoint: CGPoint(x: 0, y: band.maxY)))
        let strength = dark ? 0.55 : 0.32
        // Lines across, coming towards the viewer
        let rows = 16, travel = (time * 0.18).truncatingRemainder(dividingBy: 1)
        for k in 0..<rows {
            let z = (Double(k) + travel) / Double(rows)
            let y = horizon + (h - horizon) * pow(z, 2.4)
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: w, y: y))
            canvas.stroke(line, with: .color(palette.motif.opacity(strength * z)), lineWidth: 0.6 + z)
        }
        // Lines into the distance, meeting at the middle of the horizon
        let columns = 24
        for c in 0...columns {
            let spread = (Double(c) / Double(columns) - 0.5) * w * 3.2
            var line = Path()
            line.move(to: CGPoint(x: w / 2, y: horizon)); line.addLine(to: CGPoint(x: w / 2 + spread, y: h))
            canvas.stroke(line, with: .linearGradient(Gradient(colors: [palette.motif.opacity(0), palette.motif.opacity(strength * 0.8)]),
                                                      startPoint: CGPoint(x: w / 2, y: horizon), endPoint: CGPoint(x: w / 2, y: h)), lineWidth: 0.8)
        }
    }

    private func petals(in canvas: inout GraphicsContext) {
        let count = 30
        for i in 0..<count {
            let speed = 14 + Self.random(i, 1) * 22
            let span = size.height + 60
            let y = (Self.random(i, 2) * span + time * speed).truncatingRemainder(dividingBy: span) - 30
            let x = Self.random(i, 3) * size.width + sin(time * 0.5 + Self.random(i, 4) * 6.28) * 36 + y * 0.12
            let scale = 0.7 + Self.random(i, 5) * 0.8
            var petal = canvas
            petal.translateBy(x: x.truncatingRemainder(dividingBy: size.width + 40), y: y)
            petal.rotate(by: .radians(time * (0.4 + Self.random(i, 6)) + Self.random(i, 7) * 6.28))
            petal.scaleBy(x: 1, y: 0.55 + 0.45 * abs(sin(time * 0.9 + Double(i))))   // turning over as it falls
            let shape = Path(ellipseIn: CGRect(x: -6 * scale, y: -3.6 * scale, width: 12 * scale, height: 7.2 * scale))
            petal.fill(shape, with: .color(palette.motif.opacity(dark ? 0.55 : 0.5)))
        }
    }

    private func bubbles(in canvas: inout GraphicsContext) {
        let count = 34
        for i in 0..<count {
            let speed = 10 + Self.random(i, 1) * 26
            let span = size.height + 40
            let rise = (Self.random(i, 2) * span + time * speed).truncatingRemainder(dividingBy: span)
            let y = size.height + 20 - rise
            let x = Self.random(i, 3) * size.width + sin(time * 1.1 + Self.random(i, 4) * 6.28) * 10
            let radius = 1.5 + Self.random(i, 5) * 6
            let fade = min(1, rise / (size.height * 0.5))   // clearer near the bottom
            let alpha = (dark ? 0.42 : 0.34) * (1 - fade * 0.7)
            let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            canvas.stroke(Path(ellipseIn: rect), with: .color(palette.motif.opacity(alpha)), lineWidth: 0.8)
            let shine = CGRect(x: x - radius * 0.45, y: y - radius * 0.55, width: radius * 0.4, height: radius * 0.4)
            canvas.fill(Path(ellipseIn: shine), with: .color(palette.motif.opacity(alpha * 0.9)))
        }
    }

    private func sparks(in canvas: inout GraphicsContext) {
        let count = 46
        for i in 0..<count {
            let speed = 18 + Self.random(i, 1) * 40
            let span = size.height * 0.75
            let rise = (Self.random(i, 2) * span + time * speed).truncatingRemainder(dividingBy: span)
            let y = size.height - rise
            let x = Self.random(i, 3) * size.width + sin(time * 1.7 + Self.random(i, 4) * 6.28) * 14
            let life = 1 - rise / span
            let flicker = 0.6 + 0.4 * sin(time * 9 + Double(i) * 1.7)
            let alpha = (dark ? 0.9 : 0.6) * life * flicker
            let radius = 0.7 + Self.random(i, 5) * 1.4
            var trail = Path()
            trail.move(to: CGPoint(x: x, y: y)); trail.addLine(to: CGPoint(x: x - sin(time * 1.7 + Self.random(i, 4) * 6.28) * 3, y: y + radius * 7))
            canvas.stroke(trail, with: .color(palette.motif.opacity(alpha * 0.35)), lineWidth: radius)
            canvas.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(palette.motif.opacity(alpha)))
        }
    }

    private func fireflies(in canvas: inout GraphicsContext) {
        let count = 26
        for i in 0..<count {
            let speed = 0.05 + Self.random(i, 1) * 0.08
            let x = size.width * (Self.random(i, 2) + 0.08 * sin(time * speed * 6.28 + Self.random(i, 3) * 6.28))
            let y = size.height * (0.3 + 0.7 * Self.random(i, 4) + 0.06 * cos(time * speed * 5 + Self.random(i, 5) * 6.28))
            let pulse = max(0, sin(time * (0.5 + Self.random(i, 6) * 0.7) + Self.random(i, 7) * 6.28))
            let glow = 10 + Self.random(i, 8) * 8
            let rect = CGRect(x: x - glow, y: y - glow, width: glow * 2, height: glow * 2)
            canvas.fill(Path(ellipseIn: rect), with: .radialGradient(Gradient(colors: [palette.motif.opacity((dark ? 0.45 : 0.3) * pulse), palette.motif.opacity(0)]),
                                                                       center: CGPoint(x: x, y: y), startRadius: 0, endRadius: glow))
            canvas.fill(Path(ellipseIn: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)), with: .color(palette.motif.opacity((dark ? 0.95 : 0.7) * pulse)))
        }
    }
}

// MARK: - Colours

extension Color {
    /// A colour from its 0xRRGGBB value.
    static func hex(_ value: UInt32, _ opacity: Double = 1) -> Color {
        Color(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: opacity)
    }

    /// One colour in light appearance and another in dark.
    init(light: UInt32, dark: UInt32) {
        func ns(_ value: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light)
        })
    }
}

// MARK: - Settings → Appearance

/// A theme to choose: a small picture of its backdrop (still), its name and what it is.
struct ThemeSwatch: View {
    let theme: Theme
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                picture
                    .frame(height: 86)
                    .clipShape(.rect(cornerRadius: StudioMetrics.tileRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: StudioMetrics.tileRadius, style: .continuous)
                            .strokeBorder(isSelected ? AnyShapeStyle(theme.accent ?? .accentColor) : AnyShapeStyle(.separator), lineWidth: isSelected ? 2.5 : 0.5)
                    }
                    .overlay(alignment: .topTrailing) {
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, theme.accent ?? .accentColor)
                                .padding(6)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(theme.title)
                        .font(.headline)
                        .fontDesign(theme.titleDesign)
                    Text(theme.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)
                }
            }
            .contentShape(.rect)
            .scaleEffect(hovering ? 1.03 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityLabel(Text(theme.title))
        .accessibilityValue(Text(theme.summary))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var picture: some View {
        if theme == .classic {
            ZStack {
                Rectangle().fill(.background.secondary)
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 34)
                    VStack(alignment: .leading, spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).fill(.tertiary).frame(width: 60, height: 8)
                        RoundedRectangle(cornerRadius: 3).fill(.quaternary).frame(height: 22)
                        Capsule().fill(Color.accentColor).frame(width: 34, height: 9)
                    }
                }
                .padding(10)
            }
        } else {
            let palette = theme.palette(dark: colorScheme == .dark)
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: palette.ground, startPoint: .top, endPoint: .bottom)
                Canvas { canvas, size in
                    BackdropPainter(palette: palette, motif: theme.motif, dark: colorScheme == .dark, time: 40, size: size).paint(in: &canvas)
                }
                Capsule()
                    .fill(theme.accent ?? .accentColor)
                    .frame(width: 34, height: 10)
                    .padding(10)
            }
        }
    }
}
