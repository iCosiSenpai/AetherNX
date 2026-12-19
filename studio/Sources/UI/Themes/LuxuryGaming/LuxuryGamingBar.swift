import SwiftUI

/// Luxury Gaming's top bar, 84 points: room for the window's own buttons, the mark with a hairline after it, Collection (Home and
/// the library), Favorites and Activity, then search, the destination, Settings and the person's menu. Its empty space moves the
/// window, as a title bar does.
struct LuxuryGamingBar: View {
    /// A narrow window: the utilities sit closer and the destination shows its symbol only.
    var compact = false
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.themeMotion) private var motion
    @Namespace private var ruleSpace
    /// The place the gold rule is under: it follows the route with the theme's unhurried curve and glides from item to item.
    @State private var ruled: StudioRoute?

    var body: some View {
        let route = selection.route
        ZStack(alignment: .bottom) {
            Luxury.ground.windowDragArea()
            Rectangle().fill(Luxury.hairline(0.122, contrast)).frame(height: 1).allowsHitTesting(false)
            // The board's bar; then closer gaps and the destination's symbol only; then the tightest, for long words at 960 points (G30)
            ViewThatFits(in: .horizontal) {
                content(route, compact: compact, gap: compact ? 30 : 38)
                content(route, compact: true, gap: 30)
                content(route, compact: true, gap: 18)
            }
                .padding(.horizontal, 42)
                .frame(height: Luxury.barHeight)
                .offset(y: -0.5)   // the board centres the bar's content above its 1-point bottom border
        }
        .frame(height: Luxury.barHeight)
        .onChange(of: selection.route) { _, route in withAnimation(motion.standard) { ruled = route } }
    }

    private func content(_ route: StudioRoute, compact: Bool, gap: CGFloat) -> some View {
        HStack(spacing: 0) {
            // The window's close, minimize and full-screen buttons are moved here (`themeWindow`): the board's dots, 62 wide
            Color.clear.frame(width: 62, height: 13)
                .padding(.trailing, gap)
            HStack(spacing: 0) {
                BrandMark(glyph: Luxury.gold, text: Luxury.ivory)
                Color.clear.frame(width: min(36, gap), height: 1)
                Rectangle().fill(Luxury.hairline(0.2, contrast)).frame(width: 1, height: 30)
            }
            .padding(.trailing, gap)
            let rule = Rule(route: ruled ?? route, space: ruleSpace, id: "barRule\(Int(gap))")
            HStack(spacing: gap) {
                LuxuryNavItem(title: "Collection", isSelected: [.home, .library, .recents].contains(route),
                              rule: [.home, .library, .recents].contains(rule.route) ? rule : nil) {
                    if route != .home && route != .library { go(.home) }
                }
                LuxuryNavItem(title: "Favorites", isSelected: route == .favorites, rule: rule.route == .favorites ? rule : nil) { go(.favorites) }
                LuxuryNavItem(title: "Activity", isSelected: route == .activity, rule: rule.route == .activity ? rule : nil,
                              warning: ActivityCount(model).failed, count: ActivityCount(model).running) {
                    selection.route = .activity
                }
                .accessibilityValue(ActivityCount(model).accessibilityValue)
            }
            Spacer(minLength: min(24, gap))
            HStack(spacing: compact ? min(22, gap) : 32) {
                SearchButton { LuxuryIcon(name: "magnifyingglass", size: 19.5) }
                    .buttonStyle(LuxuryPlainButtonStyle())
                DestinationMenu { destination in
                    HStack(spacing: 10) {
                        if destination == .mac { LuxuryLineIcon(kind: .monitor) } else { LuxuryIcon(name: destination.systemImage, size: 18) }
                        if !compact {
                            Text(destination.title).font(ThemeFont.system(15, weight: 540)).fixedSize().offset(y: 1)
                        }
                        LuxuryIcon(name: "chevron.down", size: 14, weight: .medium)
                    }
                    .foregroundStyle(Luxury.ivory)
                    .frame(height: 35)
                    .contentShape(Rectangle())
                }
                SettingsButton { isCurrent in
                    LuxuryIcon(name: isCurrent ? "gearshape.fill" : "gearshape", size: 17.5)
                        .foregroundStyle(isCurrent ? Luxury.gold : Luxury.ivory)
                        .frame(maxHeight: .infinity)
                        .overlay(alignment: .bottom) { if isCurrent { Rectangle().fill(Luxury.gold).frame(height: 2) } }
                }
                .buttonStyle(LuxuryPlainButtonStyle())
                LuxuryAccountMenu()
            }
            .foregroundStyle(Luxury.ivory)
        }
    }

    private func go(_ route: StudioRoute) {
        LuxuryCollection.go(to: route, model: model, selection: selection, presentation: presentation)
    }

    /// Where the gold rule is drawn, and its flight's identity (one per width of the bar, so only the bar on screen has one).
    struct Rule {
        var route: StudioRoute
        var space: Namespace.ID
        var id: String
    }
}

/// One of the bar's places: ivory words, champagne with a 2-point rule on the bar's lower edge when it is the current one. The whole
/// height of the bar answers the pointer; only the words are drawn.
private struct LuxuryNavItem: View {
    let title: LocalizedStringKey
    let isSelected: Bool
    /// The gold rule is under this item now (it glides here from the item it was under).
    var rule: LuxuryGamingBar.Rule?
    var warning = false
    /// Jobs running or waiting, shown only while there are some.
    var count = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(ThemeFont.system(16))
                .foregroundStyle(isSelected ? Luxury.gold : Luxury.ivory)
                .fixedSize()
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(count, format: .number).font(ThemeFont.system(11, weight: 650)).monospacedDigit()
                            .foregroundStyle(Luxury.gold).offset(x: 13, y: -4).accessibilityHidden(true)
                    } else if warning {
                        Circle().fill(Luxury.warning).frame(width: 6, height: 6).offset(x: 9, y: 1).accessibilityHidden(true)
                    }
                }
                // The board's words sit a point lower than SwiftUI centres them; the selected one's a point higher, above its rule
                .offset(y: isSelected ? 0 : 1)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if let rule { Rectangle().fill(Luxury.gold).frame(height: 2).matchedGeometryEffect(id: rule.id, in: rule.space) }
                }
        }
        .buttonStyle(LuxuryPlainButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(count > 0 ? Text("\(count) running or waiting") : Text(verbatim: ""))
    }
}

/// The person's initials in the board's blue disc, opening a menu with what the bar has no room for: Add Games, the full library,
/// Recents, Devices, Engines and Settings.
private struct LuxuryAccountMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let person = presentation.person
        Menu {
            Section {
                Button("Add Games…") { model.chooseLibraryFolder(selectsGames: true) }
                    .disabled(model.engine == nil)
            } header: {
                Text(verbatim: person.name)
            }
            Section {
                ForEach([StudioRoute.library, .recents, .devices, .engines]) { route in
                    Button {
                        LuxuryCollection.go(to: route, model: model, selection: selection, presentation: presentation)
                    } label: { Label(route.title, systemImage: route.systemImage) }
                }
            }
            Section {
                Button("Settings…") { presentation.openSettings() }
            }
        } label: {
            Text(verbatim: person.initials)
                .font(ThemeFont.system(13, weight: 680))
                .foregroundStyle(Luxury.avatarText)
                .frame(width: 35, height: 35)
                .background(Circle().fill(Luxury.avatarGround))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(LuxuryPlainButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(verbatim: person.name))
        .help(Text(verbatim: person.name))
    }
}
