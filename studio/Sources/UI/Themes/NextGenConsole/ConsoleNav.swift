import SwiftUI

/// What the nav holds, in the order the controller moves along it.
enum ConsoleNavItem: Hashable {
    case route(StudioRoute)
    /// Shown only while a job runs or waits: it opens Activity.
    case activity
    case search
    case destination
    case preferences

    /// The board's three tabs (Play = Home, Library, Favorites), the page's own tab when the window is on another place (Recents,
    /// Activity, Devices, Engines: from the View menu), the Activity entry while jobs run, then search, destination and Settings.
    @MainActor static func items(route: StudioRoute, model: AppModel) -> [ConsoleNavItem] {
        var items: [ConsoleNavItem] = ConsoleNav.tabs(for: route).map { .route($0) }
        if route != .activity, ActivityCount(model).running > 0 { items.append(.activity) }
        if !model.games.isEmpty { items.append(.search) }
        items += [.destination, .preferences]
        return items
    }
}

/// The window's head, over the picture with nothing behind it: room for the window's own buttons, the brand, the tabs (Play, the
/// Home, underlined when it is the page), and on the right search, the destination, Settings and the person's initials. It spans
/// x 48 to the width − 48 and is 85 points tall; its empty space moves the window. On a narrow window the gaps close up, then the
/// destination keeps only its symbol.
struct ConsoleNav: View {
    let width: CGFloat
    /// The item the keyboard or a controller is on, when the focus is in the nav.
    let focused: ConsoleNavItem?
    var activate: (ConsoleNavItem) -> Void
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.themeMotion) private var motion
    @Namespace private var underlineSpace
    /// The tab the underline is under: it follows the page with the theme's spring and slides between tabs.
    @State private var underlined: StudioRoute?

    /// The tabs: the board's three, and the page's own when it is another place (Settings has the gear instead).
    static func tabs(for route: StudioRoute) -> [StudioRoute] {
        var tabs: [StudioRoute] = [.home, .library, .favorites]
        if !tabs.contains(route), route != .settings { tabs.append(route) }
        return tabs
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(gap: 42, brandMargin: 38, compact: false)
            row(gap: 28, brandMargin: 16, compact: false)
            row(gap: 20, brandMargin: 8, compact: true)
            row(gap: 14, brandMargin: 0, compact: true, tabSize: 16)   // long words at 960 points (G30)
        }
        .padding(.horizontal, ConsoleStyle.navMargin)
        .frame(width: width, height: ConsoleStyle.navHeight)
        .background { Color.clear.contentShape(Rectangle()).windowDragArea() }
        .accessibilityElement(children: .contain)
        .onChange(of: selection.route) { _, route in withAnimation(motion.standard) { underlined = route } }
    }

    private func row(gap: CGFloat, brandMargin: CGFloat, compact: Bool, tabSize: CGFloat = 18) -> some View {
        let running = ActivityCount(model)
        return HStack(spacing: gap) {
            // The window's close, minimize and full-screen buttons are moved here (themeWindow): their room, 62 × 13
            Color.clear.frame(width: 62, height: 13).accessibilityHidden(true)
            BrandMark(glyph: .white, text: .white).padding(.trailing, brandMargin)
            ForEach(Self.tabs(for: selection.route)) { route in tab(route, size: tabSize) }
            Spacer(minLength: 0)
            if selection.route != .activity, running.running > 0 { activityEntry(running) }
            SearchButton {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .regular)).frame(width: 21, height: 21)
            }
            .buttonStyle(ConsoleButtonStyle(kind: .bare))
            .opacity(ConsoleStyle.navOpacity)
            .consoleFocusRing(focused == .search, cornerRadius: 10)
            DestinationMenu { destination in
                HStack(spacing: 10) {
                    ConsoleStyle.symbol(for: destination)
                    if !compact { Text(destination.title).font(ThemeFont.system(18, weight: 560)) }
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .medium)).frame(width: 21, height: 21)
                }
                .foregroundStyle(Color.white)
                .contentShape(Rectangle())
            }
            .opacity(ConsoleStyle.navOpacity)
            .consoleFocusRing(focused == .destination, cornerRadius: 10)
            SettingsButton { isCurrent in
                Image(systemName: isCurrent ? "gearshape.fill" : "gearshape").font(.system(size: 18, weight: .regular)).frame(width: 21, height: 21)
                    .padding(.vertical, isCurrent ? 13 : 0)
                    .overlay(alignment: .bottom) { if isCurrent { Rectangle().fill(Color.white).frame(height: 3) } }
                    .opacity(isCurrent ? 1 : ConsoleStyle.navOpacity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ConsoleButtonStyle(kind: .bare))
            .consoleFocusRing(focused == .preferences, cornerRadius: 10)
            avatar
        }
        .foregroundStyle(Color.white)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A tab: 18 points at weight 560, at 77% unless it is the page; the page's has a 3-point white rule 13 points under its words.
    private func tab(_ route: StudioRoute, size: CGFloat) -> some View {
        let isCurrent = selection.route == route
        return Button { activate(.route(route)) } label: {
            // Every tab has the underline's room (the current one's words sit 1.5 points higher, as on the board), so the underline
            // slides along one line from tab to tab
            Text(ConsoleNav.tabTitle(route))
                .font(ThemeFont.system(size, weight: 560))
                .fixedSize()
                .offset(y: isCurrent ? 0 : 1.5)
                .padding(.top, 13)
                .padding(.bottom, 16)
                .overlay(alignment: .bottom) {
                    if (underlined ?? selection.route) == route {
                        Rectangle().fill(Color.white).frame(height: 3).matchedGeometryEffect(id: "tabUnderline", in: underlineSpace)
                    }
                }
                .opacity(isCurrent ? 1 : ConsoleStyle.navOpacity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ConsoleButtonStyle(kind: .bare))
        .consoleFocusRing(focused == .route(route), cornerRadius: 8)
        .accessibilityLabel(route.title)
        .accessibilityInputLabels(route == .home ? [Text("Play"), Text("Home")] : [Text(route.title)])
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
        .help(route == .home ? Text("Home") : Text(route.title))
    }

    /// The tab's words: the board names the Home tab "Play" (Gioca), the place to play from; its accessible name stays "Home", apart
    /// from the Play button's.
    static func tabTitle(_ route: StudioRoute) -> LocalizedStringKey {
        route == .home ? "Play" : route.title
    }

    private func activityEntry(_ count: ActivityCount) -> some View {
        Button { activate(.activity) } label: {
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg").font(.system(size: 17, weight: .regular)).frame(width: 21, height: 21)
                Text(verbatim: "\(count.running)").font(ThemeFont.system(18, weight: 560)).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ConsoleButtonStyle(kind: .bare))
        .opacity(ConsoleStyle.navOpacity)
        .consoleFocusRing(focused == .activity, cornerRadius: 10)
        .accessibilityLabel(Text("Activity"))
        .accessibilityValue(count.accessibilityValue)
        .help(Text("Activity"))
    }

    /// The person at this Mac: initials on the board's pale blue disc. Not a control.
    private var avatar: some View {
        let person = presentation.person
        return Text(verbatim: person.initials)
            .font(ThemeFont.system(13, weight: 680))
            .foregroundStyle(ConsoleStyle.avatarText)
            .frame(width: 35, height: 35)
            .background(Circle().fill(ConsoleStyle.avatarFill))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: person.name))
            .help(Text(verbatim: person.name))
    }
}
