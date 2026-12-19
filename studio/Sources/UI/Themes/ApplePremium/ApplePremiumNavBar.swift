import SwiftUI

/// The row above the content, 83 points high: the place's title on the left; on the right the library's filters (on its pages), the
/// destination, the search field and Add Games. When the row has no room for all of them, search becomes its symbol and the destination
/// and Add Games go into a More menu, so nothing leaves the window. Its empty space moves the window.
struct ApplePremiumNavBar: View {
    let route: StudioRoute
    @Environment(AppModel.self) private var model

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(compact: false)
            row(compact: true)
        }
        .frame(height: ApplePremium.navHeight)
        .background(Color.clear.contentShape(Rectangle()).windowDragArea())
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: ApplePremium.navGap) {
            // The place's title cross-fades with a small rise when the place changes
            MotionStack(key: route, alignment: .leading) { route in
                Text(route.title)
                    .font(ThemeFont.system(27, weight: 700))
                    .tracking(-0.8)
                    .foregroundStyle(ApplePremium.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            // The filters where they apply: the library and the favorites, once there are games to filter (G36)
            if route == .library || route == .favorites, !model.games.isEmpty {
                LibraryFilterMenu(offersFavoritesOnly: route != .favorites) { isFiltering in
                    ApplePremiumSymbol(name: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease", size: 18)
                        .foregroundStyle(isFiltering ? ApplePremium.blue : ApplePremium.ink)
                        .frame(height: 39)
                        .contentShape(Rectangle())
                }
            }
            if compact {
                SearchButton {
                    ApplePremiumSymbol(name: "magnifyingglass", size: 18)
                        .foregroundStyle(ApplePremium.ink)
                        .frame(width: 39, height: 39)
                        .background(Circle().fill(ApplePremium.searchField))
                }
                .buttonStyle(ApplePremiumPlainStyle())
                ApplePremiumMoreMenu()
            } else {
                ApplePremiumDestination()
                ApplePremiumSearchField()
                ApplePremiumAddButton()
            }
        }
    }
}

/// The destination as the board draws it: a monitor for the Mac (the device's own symbol otherwise), the name, a chevron.
private struct ApplePremiumDestination: View {
    var body: some View {
        DestinationMenu { destination in
            HStack(spacing: 10) {
                ApplePremiumSymbol(name: destination == .mac ? "display" : destination.systemImage, size: 16.5)
                Text(destination.title)
                    .font(ThemeFont.system(16))
                    .lineLimit(1)
                ApplePremiumSymbol(name: "chevron.down", size: 14)
            }
            .foregroundStyle(ApplePremium.ink)
            .frame(height: 39)
            .contentShape(Rectangle())
        }
    }
}

/// The board's search field (210 × 39, a capsule): it opens the search palette (⌘K). Once a search shows its matches in the library
/// it holds the words searched, with a button that clears them.
private struct ApplePremiumSearchField: View {
    @Environment(StudioSelection.self) private var selection
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let query = selection.query.trimmingCharacters(in: .whitespacesAndNewlines)
        ZStack(alignment: .trailing) {
            SearchButton {
                HStack(spacing: 10) {
                    ApplePremiumSymbol(name: "magnifyingglass", size: 20)
                    Group {
                        if query.isEmpty { Text("Search") } else { Text(verbatim: query).foregroundStyle(ApplePremium.ink) }
                    }
                    .font(ThemeFont.system(15))
                    .lineLimit(1)
                    Spacer(minLength: query.isEmpty ? 0 : 24)
                }
                .foregroundStyle(contrast == .increased ? ApplePremium.searchTextContrast : ApplePremium.searchText)
                .padding(.horizontal, 14)
                .frame(width: ApplePremium.searchSize.width, height: ApplePremium.searchSize.height)
                .background(Capsule(style: .continuous).fill(ApplePremium.searchField))
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(ApplePremiumPlainStyle())
            .accessibilityValue(Text(verbatim: query))
            if !query.isEmpty {
                Button { selection.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(ApplePremium.searchText)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ApplePremiumPlainStyle())
                .padding(.trailing, 6)
                .accessibilityLabel(Text("Clear"))
                .help(Text("Clear"))
            }
        }
    }
}

private struct ApplePremiumAddButton: View {
    var body: some View {
        AddGamesButton {
            ApplePremiumSymbol(name: "plus", size: 19.5)
                .foregroundStyle(ApplePremium.ink)
                .frame(height: 39)
        }
        .buttonStyle(ApplePremiumPlainStyle())
    }
}

/// The nav row's controls that do not fit a narrow window: the destination and Add Games.
private struct ApplePremiumMoreMenu: View {
    var body: some View {
        Menu {
            DestinationMenu { destination in Label(destination.title, systemImage: destination.systemImage) }
            AddGamesButton { Label("Add Games…", systemImage: "plus") }
        } label: {
            ApplePremiumSymbol(name: "ellipsis.circle", size: 19)
                .foregroundStyle(ApplePremium.ink)
                .frame(height: 39)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text("More"))
        .help(Text("More"))
    }
}
