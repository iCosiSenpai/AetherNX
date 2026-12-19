import SwiftUI

// Apple Premium's measures, colours and button styles, as the board (reference 1, class `.a`) sets them at 1440 × 920. The layout files
// read these names, never raw numbers, so a value the board changes is changed once.

/// The board's colours and measures.
enum ApplePremium {
    /// View › Hide Sidebar (⌃⌘S): the sidebar down to its symbols. No dot in the key (`@AppStorage`).
    static let sidebarCollapsedKey = "applePremiumSidebarCollapsed"
    /// View › Show Sidebar in a window narrower than `fullSidebarMinWindow`, which otherwise keeps the sidebar to its symbols: the
    /// person's choice wins over the width (G26). No dot in the key.
    static let sidebarExpandedKey = "applePremiumSidebarExpanded"

    // MARK: Colours

    /// The window behind the content.
    static let window = Color(hex: 0xFBFBFD)
    /// Text.
    static let ink = Color(hex: 0x18191C)
    /// The sidebar's symbols, the brand glyph and the links.
    static let blue = Color(hex: 0x0867DB)
    /// The primary button of the banner.
    static let action = Color(hex: 0x0876EE)
    /// The sidebar's section label. The board's #747984 reads at 3.9:1 on the sidebar; this one reaches 4.6:1 with the same hue.
    static let sectionLabel = Color(hex: 0x686C77)
    static let sectionLabelContrast = Color(hex: 0x4A4E57)
    /// The search field. The board's #73747b reads at 4.0:1 on the field; this one reaches 4.5:1.
    static let searchField = Color(hex: 0xEDEDF1)
    static let searchText = Color(hex: 0x6A6B72)
    static let searchTextContrast = Color(hex: 0x4C4D53)
    static let avatar = Color(hex: 0xB3C9F8)
    static let avatarText = Color(hex: 0x152446)
    /// The sidebar's right edge: black at 1/15 (`#0001`).
    static let separator = Color.black.opacity(1.0 / 15.0)
    /// Behind a banner picture while it loads (the board's `background-color`).
    static let bannerGround = Color(hex: 0x162931)

    /// The sidebar's gradient: 145°, #e1edf5 → #f3f5f8 at 46 % → #e6e9ef.
    static let sidebarStops: [Gradient.Stop] = [
        .init(color: Color(hex: 0xE1EDF5), location: 0),
        .init(color: Color(hex: 0xF3F5F8), location: 0.46),
        .init(color: Color(hex: 0xE6E9EF), location: 1),
    ]

    /// The banner's veil, left to right: #0b2233 at 92 %, #102134 at 65 % at a third, clear from 73 %.
    static let bannerVeil = LinearGradient(stops: [
        .init(color: Color(hex: 0x0B2233, opacity: 0.92), location: 0),
        .init(color: Color(hex: 0x102134, opacity: 0.65), location: 0.33),
        .init(color: Color(hex: 0x102134, opacity: 0), location: 0.73),
    ], startPoint: .leading, endPoint: .trailing)

    // MARK: Measures (points, at 1440 × 920)

    static let sidebarWidth: CGFloat = 249
    /// The sidebar reduced to its symbols: wide enough for the window's own buttons at the board's place.
    static let railWidth: CGFloat = 100
    /// Below this window width the sidebar shows its symbols only, so the content keeps a useful width.
    static let fullSidebarMinWindow: CGFloat = 1180
    /// The window's close button, where the board draws its dots.
    static let trafficLights = CGPoint(x: 28, y: 26)

    static let margin: CGFloat = 38
    static let navHeight: CGFloat = 83
    static let navGap: CGFloat = 26
    static let searchSize = CGSize(width: 210, height: 39)
    static let icon: CGFloat = 21

    static let bannerHeight: CGFloat = 412
    /// On wide windows the banner grows with the content, up to this height, so its picture stays a picture and not a strip.
    static let bannerMaxHeight: CGFloat = 560
    static let bannerRadius: CGFloat = 25
    static let bannerPadding = EdgeInsets(top: 57, leading: 44, bottom: 40, trailing: 44)
    static let titleMaxWidth: CGFloat = 570

    static let cover: CGFloat = 205.4
    static let coverGap: CGFloat = 22
    static let coverRadius: CGFloat = 16
    /// Between two rows of covers in the library pages (the board shows one row).
    static let rowGap: CGFloat = 30

    /// How many covers fit across `width`, at about the board's size: more only when there is room for one more, never one cover
    /// stretched across the page.
    static func columns(for width: CGFloat, minimum: Int = 2) -> Int {
        max(minimum, Int(((width + coverGap) / (cover + coverGap)).rounded()))
    }

    /// The side of a cover when `columns` share `width`.
    static func coverSide(for width: CGFloat, columns: Int) -> CGFloat {
        max(1, (width - coverGap * CGFloat(columns - 1)) / CGFloat(columns))
    }

    /// The Welcome page and the empty pages in the board's type and its blue button.
    static let welcome = WelcomeStyle(titleFont: ThemeFont.system(34, weight: 700), titleTracking: -1.1, accent: action, text: ink)
    static let emptyPage = WelcomeStyle(titleFont: ThemeFont.system(24, weight: 700), titleTracking: -0.6, accent: action, text: ink)

    /// The banner's least height: its padding, the label, two lines of title, the facts and the buttons (a longer title grows it).
    static let bannerMinHeight: CGFloat = 352
    /// What the window keeps under the banner at the board's size: 920 − 412, so the recent row stays in view on shorter windows.
    static let bannerReserve: CGFloat = 508

    /// The banner's height for the content's width and the window's height: the board's 412 at 1440 × 920; taller on wide windows (up
    /// to `bannerMaxHeight`), shorter on short ones (down to `bannerMinHeight`), so the recent row is not pushed out of the window.
    static func bannerHeight(width: CGFloat, windowHeight: CGFloat) -> CGFloat {
        let byWidth = min(bannerMaxHeight, max(bannerHeight, (width * bannerHeight / 1115).rounded()))
        return max(bannerMinHeight, min(byWidth, windowHeight - bannerReserve))
    }
}

// MARK: The sidebar's gradient

/// A CSS `linear-gradient(<angle>deg, …)` over any frame: the gradient line goes through the centre at the angle, and is as long as
/// CSS makes it (the corners touch the 0 % and 100 % lines), so the colours land where the board has them whatever the frame's size.
struct ApplePremiumCSSGradient: View {
    var angle: Double
    var stops: [Gradient.Stop]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let radians = angle * .pi / 180
            let dx = sin(radians), dy = -cos(radians)
            let length = abs(size.width * dx) + abs(size.height * dy)
            let half = CGPoint(x: dx * length / 2, y: dy * length / 2)
            let start = UnitPoint(x: (size.width / 2 - half.x) / max(size.width, 1), y: (size.height / 2 - half.y) / max(size.height, 1))
            let end = UnitPoint(x: (size.width / 2 + half.x) / max(size.width, 1), y: (size.height / 2 + half.y) / max(size.height, 1))
            LinearGradient(stops: stops, startPoint: start, endPoint: end)
        }
    }
}

// MARK: Button styles

/// The banner's capsules: the primary one filled with the board's blue, the others white at 14 % over the picture (blurred behind,
/// see `ApplePremiumBannerGlass`). Hover lightens a little, a press darkens; a focused one gets the system's ring from the button.
struct ApplePremiumCapsuleStyle: ButtonStyle {
    enum Kind { case primary, glass, muted }
    var kind: Kind
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        ApplePremiumHoverable { hovering in
            configuration.label
                .foregroundStyle(.white)
                .background(Capsule(style: .continuous).fill(fill(pressed: configuration.isPressed, hovering: hovering)))
                .contentShape(Capsule(style: .continuous))
                .opacity(isEnabled ? 1 : 0.55)
        }
    }

    private func fill(pressed: Bool, hovering: Bool) -> Color {
        switch kind {
        case .primary:
            return pressed ? Color(hex: 0x0663C8) : hovering ? Color(hex: 0x1A82F2) : ApplePremium.action
        case .glass, .muted:
            // White at 0x23 (13.7 %) as the board; more where the picture must not show through or a stronger edge is asked for
            var alpha = reduceTransparency || contrast == .increased ? 0.30 : 0x23 / 255.0
            if hovering { alpha += 0.08 }
            if pressed { alpha += 0.14 }
            return Color.white.opacity(alpha)
        }
    }
}

/// A sidebar row: white with a soft shadow when it is the current place (the board's Home), a light wash on hover, a deeper one
/// while pressed.
struct ApplePremiumSidebarRowStyle: ButtonStyle {
    var isCurrent: Bool

    func makeBody(configuration: Configuration) -> some View {
        ApplePremiumHoverable { hovering in
            configuration.label
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(background(pressed: configuration.isPressed, hovering: hovering))
                        .shadow(color: isCurrent ? Color(hex: 0x25354B, opacity: 0x14 / 255.0) : .clear, radius: 2.5, x: 0, y: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func background(pressed: Bool, hovering: Bool) -> Color {
        if isCurrent { return pressed ? Color(hex: 0xF2F5F9) : .white }
        if pressed { return Color.white.opacity(0.75) }
        return hovering ? Color.white.opacity(0.5) : .clear
    }
}

/// A plain control of the nav row or the sidebar (a symbol, a link): dims a little on hover and more while pressed, as the board's
/// buttons do (`opacity: .84` on hover).
struct ApplePremiumPlainStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        ApplePremiumHoverable { hovering in
            configuration.label
                .contentShape(Rectangle())
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : hovering ? 0.84 : 1)
        }
    }
}

/// Gives its content whether the pointer is over it. The state lives here, so a hover redraws only the control under the pointer.
struct ApplePremiumHoverable<Content: View>: View {
    @ViewBuilder var content: (_ hovering: Bool) -> Content
    @State private var hovering = false

    var body: some View {
        content(hovering).onHover { hovering = $0 }
    }
}

/// A symbol drawn in the board's 21-point box: SF Symbols at a size that matches the board's stroke icons in extent and weight.
struct ApplePremiumSymbol: View {
    let name: String
    var size: CGFloat = 18
    var weight: Font.Weight = .regular
    var box: CGFloat = ApplePremium.icon

    var body: some View {
        Image(systemName: name)
            .symbolRenderingMode(.monochrome)   // outlines only, as the board's strokes (the default fills some symbols' inside in grey)
            .font(.system(size: size, weight: weight))
            .frame(width: box, height: box)
            .accessibilityHidden(true)
    }
}
