// The look of the game's own screens on the iPhone and iPad: the settings screen before the game (Launcher.swift) and the menu over it (InGameMenu.swift). AetherNX Companion says
// which of its four looks is on screen when it starts a game (DM_LOOK, companion/Sources/App/Player/GamePlayer.swift); a game's own app, which has nobody to ask, shows the
// dark one, as the game starts on black. The Mac app's settings window shares the rows (LauncherRow.swift) and keeps the system's colours: `GameLook.plain`.
// Everything here holds still: colours, shapes and one blurred picture made once, so the screens cost the game nothing.
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

private func rgb(_ hex: UInt32, _ opacity: Double = 1) -> Color {
    Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: opacity)
}

/// The colours, shapes and type of one look. A colour that is read as text stands at least 4.5:1 from what it is on
struct GameLook {
    /// As the Companion and AetherNX Studio name them; nil for the Mac window's plain look
    enum Name: String { case applePremium, nextGenConsole, luxuryGaming, neoJapanese }

    var name: Name?
    var ground = Surface.ground
    var box = Surface.box
    var boxLine = Color.clear
    var radius: CGFloat = 14
    var ink = Color.primary
    var dim = Color.secondary
    /// A switch that is on, a slider's travel, the chosen part of a choice, and the words on it
    var accent = Color.accentColor
    var onAccent = Color.white
    /// Words that can be pressed, a symbol that marks a change
    var link = Color.accentColor
    var play = Color.accentColor
    var onPlay = Color.white
    var playRadius: CGFloat = 999
    var ring = Color.accentColor
    var warning = Color.orange
    var danger = Color.red
    var isDark = false

    static let plain = GameLook()

    static func of(_ name: Name) -> GameLook {
        switch name {
        case .applePremium:
            GameLook(name: name, ground: rgb(0xFBFBFD), box: .white, boxLine: .black.opacity(0.07), radius: 16, ink: rgb(0x18191C), dim: rgb(0x5B5F69),
                     accent: rgb(0x0867DB), link: rgb(0x0867DB), play: rgb(0x0867DB), ring: rgb(0x0867DB), warning: rgb(0xA8570A), danger: rgb(0xC0271D))
        case .nextGenConsole:
            GameLook(name: name, ground: rgb(0x06131D), box: rgb(0x0F2331, 0.88), boxLine: .white.opacity(0.12), radius: 20, ink: .white, dim: .white.opacity(0.72),
                     accent: rgb(0x2A6FE0), link: rgb(0x9CC2FF), play: .white, onPlay: rgb(0x13171B), ring: .white, warning: rgb(0xFFB648), danger: rgb(0xFF8A80), isDark: true)
        case .luxuryGaming:
            GameLook(name: name, ground: rgb(0x141415), box: rgb(0x1B1B1D), boxLine: rgb(0xDDBC87, 0.22), radius: 9, ink: rgb(0xF5EFE5), dim: rgb(0xB9B8BA),
                     accent: rgb(0xDDBC87), onAccent: rgb(0x13171B), link: rgb(0xDDBC87), play: rgb(0xDDBC87), onPlay: rgb(0x13171B), playRadius: 9, ring: rgb(0xDDBC87),
                     warning: rgb(0xE9B871), danger: rgb(0xEE8074), isDark: true)
        case .neoJapanese:
            GameLook(name: name, ground: rgb(0xF4F1E9), box: rgb(0xFBF9F3), boxLine: rgb(0xABA9A4), radius: 4, ink: rgb(0x1D2121), dim: rgb(0x62615D),
                     accent: rgb(0xCF2E1E), onAccent: rgb(0xFBF9F3), link: rgb(0xC02A1B), play: rgb(0x1D2121), onPlay: rgb(0xFBF9F3), playRadius: 4, ring: rgb(0xCF2E1E),
                     warning: rgb(0x9A5200), danger: rgb(0xB3261E))
        }
    }

    /// The look for this run of the game
    static var current: GameLook {   // read each time: the Companion may have changed it since the last visit to the settings
        #if os(macOS)
        return plain
        #else
        return of(getenv("DM_LOOK").flatMap { Name(rawValue: String(cString: $0)) } ?? .nextGenConsole)
        #endif
    }

    /// The focus ring and the marks of a change take the look's colour where the Mac window takes the game's (GameTint)
    var tint: GameTint { GameTint(fill: accent, mark: ring) }
    var scheme: ColorScheme { isDark ? .dark : .light }

    func title(_ size: CGFloat) -> Font {
        switch name {
        case .luxuryGaming: .custom("Georgia", size: size, relativeTo: .title)
        case .neoJapanese: .system(size: size, weight: .black)
        default: .system(size: size, weight: .bold)
        }
    }
}

extension EnvironmentValues {
    @Entry var look = GameLook.plain
}

/// The second level of the text: the look's dimmed ink, the system's on the Mac
struct DimInk: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color { environment.look.dim }
}
extension ShapeStyle where Self == DimInk { static var dim: DimInk { DimInk() } }

extension View {
    /// The look for everything inside, a popover too: its colours in the environment, its ink on the text (DimInk is the second level)
    func wearing(_ look: GameLook) -> some View {
        environment(\.look, look).environment(\.colorScheme, look.scheme).foregroundStyle(look.ink).tint(look.link)
    }
    /// The accent of a switch, a slider or a choice; the Mac window keeps the system's
    @ViewBuilder func accented(_ look: GameLook) -> some View {
        if look.name == nil { self } else { tint(look.accent) }
    }
}

/// A heading over a box, in the look's own hand
struct LookHeading: View {
    let text: String
    @Environment(\.look) private var look

    var body: some View {
        switch look.name {
        case nil: Text(text).font(.headline)
        case .applePremium: Text(text).font(.title3.weight(.bold))
        case .nextGenConsole: Text(text).font(.footnote.weight(.bold)).textCase(.uppercase).kerning(1.4).foregroundStyle(look.dim)
        case .luxuryGaming: Text(text).font(.footnote.weight(.semibold)).textCase(.uppercase).kerning(2).foregroundStyle(look.accent)
        case .neoJapanese:
            HStack(spacing: 10) {
                Text(text).font(.footnote.monospaced().weight(.bold)).textCase(.uppercase).foregroundStyle(look.link).layoutPriority(1)
                Rectangle().fill(look.ink).frame(height: 1).accessibilityHidden(true)
            }
        }
    }
}

/// A surface of the look: a box, a row of the in-game menu
struct LookSurface: ViewModifier {
    @Environment(\.look) private var look
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: look.radius, style: .continuous)
        content.background(look.box, in: shape).overlay { if look.name != nil { shape.strokeBorder(look.boxLine, lineWidth: 1).allowsHitTesting(false) } }
    }
}

/// The button of a page that matters most: Play, Resume
struct LookPlayStyle: ButtonStyle {
    var compact = false
    @Environment(\.look) private var look
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(look.name == .luxuryGaming ? .custom("Georgia", size: compact ? 16 : 19, relativeTo: .body) : (compact ? Font.callout : Font.title3).weight(.semibold))
            .padding(.horizontal, compact ? 16 : 28).padding(.vertical, compact ? 10 : 13).frame(minHeight: 44)
            .foregroundStyle(look.onPlay)
            .background(look.play, in: RoundedRectangle(cornerRadius: look.playRadius, style: .continuous))
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(.rect)
    }
}

/// One group of settings as a button that opens its page: its symbol, its name, the first settings in it, and how many differ from the tested defaults
struct GroupRow: View {
    let icon, title, detail: String
    var changed = 0
    var focused = false
    let open: () -> Void
    @Environment(\.look) private var look

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                RowSymbol(name: icon).font(.body.weight(.medium)).foregroundStyle(look.link).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.dim).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if changed > 0 { Group { if changed == 1 { Text("1 changed") } else { Text("\(changed) changed") } }.font(.footnote).foregroundStyle(look.link) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.dim).accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 9).frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(PressRow())
        .focusRing(focused, look.tint, radius: look.radius)
        .accessibilityElement(children: .combine)
    }
}

/// A name and its control: on one line, the control at the far end, when both fit; else the control under the name, `indent` points in. One layout and not a ViewThatFits, which
/// makes each row once for every arrangement it tries: the info button's popover then opened from a copy nobody sees
struct NameAndControl: Layout {
    var indent: CGFloat = 0
    /// The control takes the width there is (a slider)
    var stretches = false
    private let gap: CGFloat = 12, line: CGFloat = 8

    private func sizes(_ width: CGFloat?, _ v: Subviews) -> (name: CGSize, control: CGSize, beside: Bool) {
        let name = v[0].sizeThatFits(.unspecified), control = v[1].sizeThatFits(.unspecified)
        guard let width, width.isFinite else { return (name, control, true) }
        if name.width + gap + control.width <= width { return (name, control, true) }
        let room = max(0, width - indent)
        return (v[0].sizeThatFits(.init(width: width, height: nil)), v[1].sizeThatFits(.init(width: stretches ? room : min(room, control.width), height: nil)), false)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let s = sizes(proposal.width, subviews)
        if s.beside { return CGSize(width: max(proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0, s.name.width + gap + s.control.width), height: max(s.name.height, s.control.height)) }
        return CGSize(width: proposal.width ?? max(s.name.width, indent + s.control.width), height: s.name.height + line + s.control.height)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let s = sizes(b.width, subviews)
        if s.beside {
            subviews[0].place(at: CGPoint(x: b.minX, y: b.midY), anchor: .leading, proposal: .init(s.name))
            subviews[1].place(at: CGPoint(x: b.maxX, y: b.midY), anchor: .trailing, proposal: .init(s.control))
        } else {
            subviews[0].place(at: CGPoint(x: b.minX, y: b.minY), anchor: .topLeading, proposal: .init(width: b.width, height: s.name.height))
            subviews[1].place(at: CGPoint(x: b.minX + indent, y: b.maxY), anchor: .bottomLeading, proposal: .init(s.control))
        }
    }
}

#if canImport(UIKit)
/// What stands behind the page: the game's own picture for the console, a warm light for the showroom, a red sun on the paper
struct LookBackdrop: View {
    let art: UIImage?
    @Environment(\.look) private var look

    var body: some View {
        GeometryReader { room in
            let side = max(room.size.width, room.size.height)
            ZStack {
                look.ground
                switch look.name {
                case .nextGenConsole:
                    if let art { Image(uiImage: art).resizable().scaledToFill().frame(width: room.size.width, height: room.size.height).blur(radius: 44, opaque: true).opacity(0.5) }
                    LinearGradient(colors: [look.ground.opacity(0.35), look.ground.opacity(0.92)], startPoint: .top, endPoint: .bottom)
                case .luxuryGaming:
                    RadialGradient(colors: [look.accent.opacity(0.2), .clear], center: .topLeading, startRadius: 0, endRadius: side * 0.7)
                case .neoJapanese:
                    Circle().fill(look.accent.opacity(0.1)).frame(width: side * 0.42).position(x: room.size.width * 0.04, y: room.size.height * 0.9)
                case .applePremium:
                    LinearGradient(colors: [look.accent.opacity(0.08), .clear], startPoint: .top, endPoint: .center)
                case nil: EmptyView()
                }
            }
            .frame(width: room.size.width, height: room.size.height).clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// The game's picture as the look frames it
struct LookTile: View {
    let art: UIImage?
    let side: CGFloat
    @Environment(\.look) private var look

    private func picture(_ radius: CGFloat) -> some View {
        Group {
            if let art { Image(uiImage: art).resizable().interpolation(.high).scaledToFill() } else {
                ZStack { Rectangle().fill(.quaternary); Image(systemName: "gamecontroller.fill").font(.system(size: side * 0.42)).foregroundStyle(.dim) }
            }
        }
        .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    var body: some View {
        Group {
            switch look.name {
            case .nextGenConsole:
                picture(side * 0.12).overlay(RoundedRectangle(cornerRadius: side * 0.16, style: .continuous).strokeBorder(.white, lineWidth: 2.5).padding(-5))
            case .luxuryGaming:
                picture(3).padding(6).overlay(Rectangle().strokeBorder(look.accent, lineWidth: 1))
            case .neoJapanese:
                ZStack {
                    Circle().fill(look.accent).frame(width: side * 1.12, height: side * 1.12)
                    picture(2).rotationEffect(.degrees(-5)).shadow(color: .black.opacity(0.25), radius: 0, x: 3, y: 3)
                }
            default:
                picture(side * 0.22).shadow(color: .black.opacity(0.18), radius: side / 9, y: side / 16)
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
