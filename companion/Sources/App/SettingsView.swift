import SwiftUI

/// Settings: a page of buttons, each opening a page of its own (Appearance, Library, Mac, Help, Support), under the app's name in the light of the look on
/// screen. It is a place of the iPad's sidebar and a sheet on an iPhone (SettingsSheet in CompanionApp.swift).
struct SettingsPage: View {
    @Environment(LookStore.self) private var look
    @Environment(LibraryStore.self) private var store
    @Environment(MacLink.self) private var link
    @Environment(\.palette) private var palette
    /// The page open now. A value of this page's own, so the pages of the library's path (an iPad's) do not mix with it.
    @State private var open: SettingsPlace?

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                SettingsMasthead()
                VStack(spacing: 0) {
                    ForEach(SettingsPlace.allCases) { place in
                        if place != SettingsPlace.allCases.first { Rectangle().fill(palette.separator).frame(height: 1).padding(.leading, 62) }
                        SettingsRow(place: place, value: value(place)) { open = place }
                    }
                }
                .themedSurface()
                .clipShape(.rect(cornerRadius: palette.radius))
                MadeWithLove()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(palette.window.ignoresSafeArea())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $open) { place in
            switch place {
            case .appearance: AppearanceSettings()
            case .library: LibrarySettings()
            case .mac: MacPage()
            case .help: HelpSettings()
            case .support: SupportSettings()
            }
        }
        .task {
            // `-settings appearance|library|mac|help|support` opens that page (screenshots, and checking a page in the Simulator)
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-settings"), i + 1 < args.count { open = SettingsPlace(rawValue: args[i + 1]) }
        }
    }

    /// What the page holds now, on its button.
    private func value(_ place: SettingsPlace) -> Text? {
        switch place {
        case .appearance: Text(verbatim: look.effective(paired: !link.pairings.isEmpty).name)
        case .library: Text(store.games.count, format: .number)
        case .mac: link.isConnected ? Text("Connected") : link.pairings.isEmpty ? Text("Not paired") : Text("Not connected")
        case .help, .support: nil
        }
    }
}

/// The pages of Settings, in the order of their buttons.
enum SettingsPlace: String, CaseIterable, Identifiable, Hashable {
    case appearance, library, mac, help, support

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .appearance: "Appearance"
        case .library: "Library"
        case .mac: "Mac"
        case .help: "Help"
        case .support: "Support AetherNX"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .appearance: "Theme and motion"
        case .library: "The folder with your games"
        case .mac: "Pairing and the job in progress"
        case .help: "What's New, the introduction, a problem"
        case .support: "Buy a coffee, or leave a star"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintpalette"
        case .library: "square.grid.2x2"
        case .mac: "macbook.and.iphone"
        case .help: "questionmark.circle"
        case .support: "heart"
        }
    }
}

/// The addresses the app opens (Studio's Links, App.swift).
enum AppLinks {
    static let repository = URL(string: "https://github.com/iCosiSenpai/AetherNX")!
    static let issues = URL(string: "https://github.com/iCosiSenpai/AetherNX/issues")!
    static let coffee = URL(string: "https://buymeacoffee.com/icosisenpai")!
    static let payPal = URL(string: "https://paypal.me/AlessioCosi")!
}

/// The app's mark, name and version on the look's own ground, with its light.
private struct SettingsMasthead: View {
    @Environment(\.palette) private var palette

    var body: some View {
        let onPaper = palette.theme == .neoJapanese
        VStack(spacing: 6) {
            Image("Mark").resizable().scaledToFit().frame(height: 56).clipShape(.rect(cornerRadius: palette.theme == .neoJapanese ? 4 : 13, style: .continuous))
                .accessibilityHidden(true)
            Text(verbatim: "AetherNX Companion")
                .font(palette.titleFont)
            Text("Version \(Self.version)")
                .font(.footnote)
                .opacity(0.8)
        }
        .foregroundStyle(onPaper ? palette.ink : .white)
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 168)
        .background {
            ZStack {
                switch palette.theme {
                case .applePremium: LinearGradient(colors: [Color(hex: 0x1F6FD0), Color(hex: 0x0B2C5E)], startPoint: .topLeading, endPoint: .bottomTrailing)
                case .nextGenConsole: LinearGradient(colors: [Color(hex: 0x14395C), Color(hex: 0x06131D)], startPoint: .top, endPoint: .bottom)
                case .luxuryGaming: LinearGradient(colors: [Color(hex: 0x2B2620), Color(hex: 0x141415)], startPoint: .top, endPoint: .bottom)
                case .neoJapanese: palette.surface
                }
                AmbientLight()
            }
        }
        .clipShape(.rect(cornerRadius: max(palette.radius, 4), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: max(palette.radius, 4), style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}

/// One button of the page: its symbol, its name, what is in it, and its value now.
private struct SettingsRow: View {
    let place: SettingsPlace
    let value: Text?
    let action: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 32

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: place.symbol)
                    .font(.system(size: tile * 0.5, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: tile, height: tile)
                    .background(palette.accent.opacity(0.13), in: .rect(cornerRadius: min(palette.radius, 9), style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.title).font(.body.weight(.semibold)).foregroundStyle(palette.ink)
                    Text(place.detail).font(.footnote).foregroundStyle(palette.secondary)
                    if textSize.isAccessibilitySize { value?.font(.footnote).foregroundStyle(palette.accent) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if !textSize.isAccessibilitySize { value?.font(.subheadline).foregroundStyle(palette.secondary).lineLimit(1).layoutPriority(1) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(CoverPress())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Who makes AetherNX: a tap opens its page on GitHub.
struct MadeWithLove: View {
    @Environment(\.palette) private var palette

    var body: some View {
        Link(destination: AppLinks.repository) {
            HStack(spacing: 6) {
                Image(systemName: "heart.fill").foregroundStyle(palette.problem).accessibilityHidden(true)
                Text("Made with love by iCosiSenpai")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(palette.secondary)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityHint(Text("Opens AetherNX on GitHub"))
    }
}

/// A page of Settings: a list on the look's ground.
private struct SettingsList<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    @Environment(\.palette) private var palette

    var body: some View {
        List { content.listRowBackground(palette.row) }
            .scrollContentBackground(.hidden)
            .background(palette.window)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Appearance: the theme, whether it follows the Mac's (once paired), and the motion.
struct AppearanceSettings: View {
    @Environment(LookStore.self) private var look
    @Environment(\.palette) private var palette
    @Environment(MacLink.self) private var link

    var body: some View {
        SettingsList(title: "Appearance") {
            Section {
                LookChoices()
            } header: {
                ThemedHeading("Theme")
            } footer: {
                Text("Each theme has one appearance: Next-Gen Console and Luxury Gaming are dark, Apple Premium and Neo Japanese light, as they are in AetherNX Studio.")
                    .foregroundStyle(palette.secondary)
            }
            if !link.pairings.isEmpty {
                Section {
                    FollowMacToggle()
                } header: {
                    ThemedHeading("The Mac")
                } footer: {
                    Text(FollowMacToggle.footer(look))
                        .foregroundStyle(palette.secondary)
                }
            }
            Section {
                MotionPicker(inList: true)
            } header: {
                ThemedHeading("Motion")
            } footer: {
                Text("Full plays the theme's light and motion. Reduced only fades, with nothing that travels or springs. Off plays none of the app's own animations; iOS still moves its own pages. The light rests by itself in Low Power Mode, when the device is hot, while a game runs and when nobody touches the screen. Reduce Motion in iOS's Accessibility settings makes Full reduced.")
                    .foregroundStyle(palette.secondary)
            }
        }
    }
}

/// Library: which folder it is, and the ways to change it.
private struct LibrarySettings: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.palette) private var palette
    @State private var picking = false
    @State private var forgetting = false

    var body: some View {
        SettingsList(title: "Library") {
            Section {
                LibrarySummary()
            }
            Section {
                Button { Task { await store.reload() } } label: { Label("Read Again", systemImage: "arrow.clockwise") }
                Button { picking = true } label: { Label("Choose Another Folder…", systemImage: "folder") }
                if !store.isDemo {
                    Button { store.useDemo() } label: { Label("Look at the Demo Library", systemImage: "sparkles") }
                }
            } footer: {
                Text("Choose the AetherNX folder of iCloud Drive, the one that holds a folder for each game.")
                    .foregroundStyle(palette.secondary)
            }
            .foregroundStyle(palette.accent)
            if store.source != .none {
                Section {
                    Button(role: .destructive) { forgetting = true } label: { Label("Forget This Library", systemImage: "xmark.circle").foregroundStyle(palette.problem) }
                } footer: {
                    Text("The folder, its saves and the games on this device stay as they are.")
                        .foregroundStyle(palette.secondary)
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { store.choose(url) }
        }
        .confirmationDialog("Forget This Library", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Forget This Library", role: .destructive) { store.forget() }
        } message: {
            Text("The folder, its saves and the games on this device stay as they are.")
        }
    }
}

/// Help: what the release brought, the first pages again, and where to report a problem.
private struct HelpSettings: View {
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @State private var showsIntro = false
    @State private var showsWhatsNew = false

    var body: some View {
        SettingsList(title: "Help") {
            Section {
                Button { showsWhatsNew = true } label: { Label("What's New", systemImage: "sparkles") }
                Button { showsIntro = true } label: { Label("Introduction", systemImage: "book.pages") }
            } footer: {
                Text("The introduction is shown again without changing the library or the pairing.")
                    .foregroundStyle(palette.secondary)
            }
            Section {
                Link(destination: AppLinks.issues) { Label("Report a Problem", systemImage: "exclamationmark.bubble") }
            } footer: {
                Text("Opens the reports of AetherNX on GitHub.")
                    .foregroundStyle(palette.secondary)
            }
        }
        .foregroundStyle(palette.accent)
        .sheet(isPresented: $showsWhatsNew) {
            WhatsNewSheet(releases: CompanionWhatsNewCatalog.releases(for: WhatsNewPolicy.reopen(
                current: ReleaseVersion.current ?? WhatsNewPolicy.unrecordedBaseline, catalogue: CompanionWhatsNewCatalog.versions)))
                .themed(palette, motion)
        }
        .fullScreenCover(isPresented: $showsIntro) {
            NavigationStack {
                IntroPages(mode: .replay)
                    .navigationTitle("Introduction")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showsIntro = false }
                        }
                    }
            }
            .themed(palette, motion)
        }
    }
}

/// Support AetherNX: the maintainer's donation pages, and what costs nothing.
private struct SupportSettings: View {
    @Environment(\.palette) private var palette

    var body: some View {
        SettingsList(title: "Support AetherNX") {
            Section {
                Link(destination: AppLinks.coffee) { Label { Text(verbatim: "Buy Me a Coffee") } icon: { Image(systemName: "cup.and.saucer") } }
                Link(destination: AppLinks.payPal) { Label { Text(verbatim: "PayPal") } icon: { Image(systemName: "creditcard") } }
            } header: {
                ThemedHeading("Donate")
            } footer: {
                Text("AetherNX is free, made by iCosiSenpai, and every function stays free. A donation keeps it going; each button opens its page in your browser.")
                    .foregroundStyle(palette.secondary)
            }
            Section {
                Link(destination: AppLinks.repository) { Label("Star on GitHub", systemImage: "star") }
            } header: {
                ThemedHeading("Without spending")
            }
            Section {
                MadeWithLove().frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(palette.accent)
    }
}
