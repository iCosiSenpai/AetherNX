import SwiftUI

/// Apple Premium's sidebar: the window's buttons at the top, the brand, the places (Home, Library, Favorites, Recents), Manage
/// (Activity, Devices, Engines), and the person with Settings at the bottom. The rows are places, never a list of games.
/// `compact` draws the same rows as symbols only, for a narrow window; every row keeps its name for VoiceOver and as a tooltip.
struct ApplePremiumSidebar: View {
    var compact: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(StudioSelection.self) private var selection
    @Environment(\.themeMotion) private var motion
    @Namespace private var space
    /// The row the white highlight is under: it follows the place with the theme's standard timing and slides between rows, as in Finder.
    @State private var highlighted: StudioRoute?

    private static let places: [StudioRoute] = [.home, .library, .favorites, .recents]
    private static let manage: [StudioRoute] = [.activity, .devices, .engines]

    var body: some View {
        VStack(alignment: compact ? .center : .leading, spacing: 0) {
            // The window's own buttons sit here (26 points down, 13 high), then the brand 43 points below them
            Color.clear.frame(height: 82)
            brand
                .padding(.leading, compact ? 0 : 9)
                .padding(.bottom, 29)
            VStack(alignment: compact ? .center : .leading, spacing: 3) {
                ForEach(Self.places) { ApplePremiumSidebarRow(route: $0, compact: compact, highlighted: (highlighted ?? selection.route) == $0, space: space) }
            }
            sectionLabel
                .padding(.top, 34)
                .padding(.bottom, 10)
            VStack(alignment: compact ? .center : .leading, spacing: 3) {
                ForEach(Self.manage) { ApplePremiumSidebarRow(route: $0, compact: compact, highlighted: (highlighted ?? selection.route) == $0, space: space) }
            }
            Spacer(minLength: 16)
            ApplePremiumProfile(compact: compact)
                .padding(.bottom, 26)
        }
        .padding(.horizontal, compact ? 0 : 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .top : .topLeading)
        .background {
            ApplePremiumCSSGradient(angle: 145, stops: ApplePremium.sidebarStops)
                .overlay(alignment: .top) {
                    // The top band moves the window, as a title bar does (the rows below stay buttons)
                    Color.clear.frame(height: 70).contentShape(Rectangle()).windowDragArea()
                }
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(contrast == .increased ? Color.black.opacity(0.25) : ApplePremium.separator)
                .frame(width: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Sidebar"))
        .onChange(of: selection.route) { _, route in withAnimation(motion.standard) { highlighted = route } }
    }

    @ViewBuilder private var brand: some View {
        if compact {
            BrandGlyph()
                .fill(ApplePremium.blue)
                .frame(width: 31, height: 30)
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: "AetherNX"))
                .accessibilityAddTraits(.isHeader)
        } else {
            BrandMark(glyph: ApplePremium.blue, text: ApplePremium.ink)
        }
    }

    /// "Manage" over Activity, Devices and Engines; a short rule in its place when the sidebar shows symbols only.
    @ViewBuilder private var sectionLabel: some View {
        if compact {
            Rectangle()
                .fill(ApplePremium.sectionLabel.opacity(0.35))
                .frame(width: 32, height: 1)
                .frame(height: 15)
                .accessibilityHidden(true)
        } else {
            Text("Manage")
                .font(ThemeFont.system(13, weight: 600))
                .foregroundStyle(contrast == .increased ? ApplePremium.sectionLabelContrast : ApplePremium.sectionLabel)
                .lineLimit(1)
                .frame(height: 15, alignment: .leading)
                .padding(.leading, 14)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// One place of the sidebar: its blue symbol and its name; white with a shadow when it is the current place.
private struct ApplePremiumSidebarRow: View {
    let route: StudioRoute
    var compact: Bool
    /// The sliding highlight is under this row now (it follows the current place in a short animation).
    var highlighted: Bool
    let space: Namespace.ID
    @Environment(StudioSelection.self) private var selection
    @Environment(AppModel.self) private var model

    var body: some View {
        let isCurrent = selection.route == route
        Button { selection.route = route } label: {
            HStack(spacing: 13) {
                ApplePremiumSymbol(name: Self.symbol(route), size: Self.symbolSize(route))
                    .foregroundStyle(ApplePremium.blue)
                if !compact {
                    Text(route.title)
                        .font(ThemeFont.system(16, weight: isCurrent ? 610 : 400))
                        .foregroundStyle(ApplePremium.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)   // a long word (German, French) shrinks a little before it is cut
                    // How many jobs run or wait, only while there are some (the board shows none)
                    if route == .activity, case let count = ActivityCount(model), count.running > 0 {
                        Spacer(minLength: 4)
                        Text(count.running, format: .number)
                            .font(ThemeFont.system(13, weight: 600)).monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7).frame(minWidth: 22, minHeight: 20)
                            .background(Capsule(style: .circular).fill(ApplePremium.blue))
                    }
                }
            }
            .padding(.horizontal, compact ? 0 : 14)
            .frame(width: compact ? 52 : 212, height: 45, alignment: compact ? .center : .leading)
            .background {
                if highlighted {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.white)
                        .shadow(color: Color(hex: 0x25354B, opacity: 0x14 / 255.0), radius: 2.5, x: 0, y: 1)
                        .matchedGeometryEffect(id: "sidebarCurrent", in: space)
                }
            }
        }
        .buttonStyle(ApplePremiumSidebarRowStyle(isCurrent: highlighted))
        .accessibilityLabel(Text(route.title))
        .accessibilityValue(route == .activity ? ActivityCount(model).accessibilityValue : Text(verbatim: ""))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .help(Text(route.title))   // the whole name, also where a long one is cut
    }

    /// The board's symbols: a house, four squares, a heart, a clock, a pulse, a phone with a home bar, a box.
    static func symbol(_ route: StudioRoute) -> String {
        route == .devices ? "iphone.gen1" : route.systemImage
    }

    /// Each symbol at the size whose drawing covers what the board's 21-point stroke icon covers (about 18 to 19 points).
    static func symbolSize(_ route: StudioRoute) -> CGFloat {
        switch route {
        case .home: 16.5
        case .library: 19.5
        case .favorites: 19.5
        case .recents: 19
        case .activity: 18.5
        case .devices: 18.5
        case .engines: 17.5
        case .settings: 18
        }
    }
}

/// The person at this Mac (`StudioPresentation.person`) and Settings, anchored to the sidebar's foot.
private struct ApplePremiumProfile: View {
    var compact: Bool
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let person = presentation.person
        if compact {
            VStack(spacing: 8) {
                avatar(person.initials)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: person.name))
                    .help(Text(verbatim: person.name))
                preferences
            }
        } else {
            HStack(spacing: 0) {
                HStack(spacing: 9) {
                    avatar(person.initials)
                    Text(verbatim: person.name)
                        .font(ThemeFont.system(15, weight: 700))
                        .foregroundStyle(ApplePremium.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(Text(verbatim: person.name))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: person.name))
                preferences
            }
            .padding(.leading, 11)          // 18 + 11 = 29, the avatar's left edge
            .padding(.trailing, 19.4)       // the gear's box ends at 211.6, its symbol at 176.6 … 197.6
            .frame(height: 51)
        }
    }

    private func avatar(_ initials: String) -> some View {
        Text(verbatim: initials)
            .font(ThemeFont.system(13, weight: 680))
            .foregroundStyle(ApplePremium.avatarText)
            .frame(width: 35, height: 35)
            .background(Circle().fill(ApplePremium.avatar))
            .accessibilityHidden(true)
    }

    /// Settings: the gear, on white with the sidebar row's shadow while Settings is the page on screen.
    private var preferences: some View {
        SettingsButton { isCurrent in
            ApplePremiumSymbol(name: isCurrent ? "gearshape.fill" : "gearshape", size: 18)
                .foregroundStyle(ApplePremium.blue)
                .frame(width: 45, height: 45)
                .background {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white)
                            .shadow(color: Color(hex: 0x25354B, opacity: 0x14 / 255.0), radius: 2.5, x: 0, y: 1)
                    }
                }
                .frame(width: 49, height: 45)
        }
        .buttonStyle(ApplePremiumPlainStyle())
    }
}
