import AppKit
import SwiftUI

// Ambient light and motion: one setting for the four themes (Settings › Appearance). Each theme draws its own light on the picture of
// the game featured: Apple Premium a band of light across the banner, Next-Gen Console the game's colours and beams, Luxury Gaming a warm
// spotlight with gold dust, Neo Japanese the sun through leaves with a few petals. It is on by default. Motion (MotionGate) still
// decides whether anything moves: Reduce Motion, Low Power Mode, a hot Mac, a window not seen, a game running, and the Motion setting.

/// How much ambient light a theme draws: off, subtle (half the strength), or full. Stored under `preferenceKey`, with no dot in it:
/// `@AppStorage` observes a key by key-value observing, which reads a dot as a key path.
enum AmbientLight: String, CaseIterable, Identifiable, Sendable {
    case off, subtle, full

    var id: String { rawValue }

    static let preferenceKey = "studioAmbientLight"
    /// The default for everyone: the light is on, so it is seen in the first seconds of the Home.
    static let standard: AmbientLight = .full
    /// The switches of the first Ambient Motion (2.1.0 and earlier, theme by theme). Read once, migrated, then removed.
    static let retiredKeys = ["studioBannerLight", "studioGoldDust"]

    /// An unknown or missing value is the default.
    init(stored: String?) {
        self = stored.flatMap(AmbientLight.init(rawValue:)) ?? Self.standard
    }

    /// The strength of the light: a factor on its opacity and on the number of specks.
    var gain: CGFloat {
        switch self {
        case .off: 0
        case .subtle: 0.5
        case .full: 1
        }
    }

    /// The value to store for someone who had the retired switches: on if one was on, off if they turned them off, and nothing (the
    /// default) when they never touched them. `stored` set: already migrated, nothing to store.
    static func migrated(stored: String?, bannerLight: Bool?, goldDust: Bool?) -> AmbientLight? {
        guard stored == nil else { return nil }
        if bannerLight == true || goldDust == true { return .full }
        if bannerLight != nil || goldDust != nil { return .off }
        return nil
    }

    /// Moves the retired switches into the setting once, and removes them. Called at each start; after the first, it does nothing.
    @discardableResult
    static func migrate(in defaults: UserDefaults = .standard) -> AmbientLight? {
        let retired = retiredKeys.map { defaults.object(forKey: $0) as? Bool }
        let value = migrated(stored: defaults.string(forKey: preferenceKey), bannerLight: retired[0], goldDust: retired[1])
        if let value { defaults.set(value.rawValue, forKey: preferenceKey) }
        retiredKeys.forEach { defaults.removeObject(forKey: $0) }
        return value
    }
}

/// The Settings › Appearance control for the ambient light, the same wherever it is shown (the What's New window shows this view too).
/// Its preview is the light of the theme on screen, drawn over a picture of the featured game, and runs only while the control is shown.
struct AmbientLightControl: View {
    @AppStorage(AmbientLight.preferenceKey) private var stored = AmbientLight.standard.rawValue
    @Environment(\.studioPalette) private var palette
    @Environment(MotionGate.self) private var gate

    private var light: Binding<AmbientLight> {
        Binding(get: { AmbientLight(stored: stored) }, set: { stored = $0.rawValue })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(selection: light) {
                Text("Light off").tag(AmbientLight.off)
                Text("Subtle").tag(AmbientLight.subtle)
                Text("Bright").tag(AmbientLight.full)
            } label: {
                Text("Light and motion")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            AmbientStage(theme: palette.theme, gain: light.wrappedValue.gain, running: gate.ambientRuns && light.wrappedValue != .off)
                .frame(height: 110)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// A theme's light on its own ground, with no game's picture: the setting's preview and the opening of What's New. Paper in Neo Japanese, a
/// dusk elsewhere.
struct AmbientStage: View {
    let theme: StudioTheme
    let gain: CGFloat
    let running: Bool

    var body: some View {
        ZStack {
            if theme == .neoJapanese {
                NeoPalette.paper
            } else {
                LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.26), Color(red: 0.03, green: 0.05, blue: 0.09)], startPoint: .top, endPoint: .bottom)
            }
            AmbientBackdrop(kind: theme.ambientKind, gain: gain, tint: nil, running: running)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Words over it.
    static func ink(_ theme: StudioTheme) -> Color { theme == .neoJapanese ? NeoPalette.ink : .white }
}

extension StudioTheme {
    /// The ambient light this theme draws when the setting asks for it.
    var ambientKind: ThemeMotion.Ambient {
        switch self {
        case .applePremium: .bannerLight
        case .nextGenConsole: .kenBurns
        case .luxuryGaming: .goldDust
        case .neoJapanese: .dappledLight
        }
    }
}
