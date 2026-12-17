import SwiftUI

/// Which of a game's pictures a view wants: the wide banner (Cinema's backdrop, the Gallery) or the square icon (the row).
enum ArtworkKind: Equatable {
    case wide, square
}

/// A game's picture, decoded at the size it is drawn (`ThumbnailCache`), with a plain placeholder while it loads and when the
/// game has none: a dark two-tone field derived from the title ID and the game's initials. Never a stand-in scene.
struct GameArtwork: View {
    let game: Game
    var kind: ArtworkKind = .wide
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var loadedKey: String?

    var body: some View {
        GeometryReader { proxy in
            let pixels = Int((max(proxy.size.width, proxy.size.height) * displayScale).rounded(.up))
            let path = sourcePath
            ZStack {
                ArtworkPlaceholder(game: game)
                if let image {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .transition(.opacity)
                }
            }
            .task(id: "\(path ?? "")|\(pixels / 64)") {
                await load(path: path, pixels: pixels)
            }
        }
        .accessibilityHidden(true)
        .task(id: model.artwork.lookupKey(for: game)) { model.artwork.request(game) }   // again when artwork is turned on later
    }

    /// The banner for wide frames when a service had one, else the square icon (online, else the game's own).
    private var sourcePath: String? {
        switch kind {
        case .wide: model.artwork.banner(for: game) ?? model.artwork.icon(for: game)
        case .square: model.artwork.icon(for: game)
        }
    }

    private func load(path: String?, pixels: Int) async {
        let key = "\(path ?? "")|\(pixels)"
        guard key != loadedKey else { return }
        guard let path else { image = nil; loadedKey = key; return }
        let decoded = await ThumbnailCache.shared.image(at: path, maxPixels: pixels)
        guard !Task.isCancelled else { return }
        image = decoded
        loadedKey = key
    }
}

/// The field behind a picture: two dark tones and the game's initials, from its ID so it never changes between launches.
struct ArtworkPlaceholder: View {
    let game: Game

    var body: some View {
        let hue = Self.hue(for: game.titleId ?? game.id)
        ZStack {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.30), Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.16)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(Self.initials(game.name))
                .font(.system(size: 40, weight: .heavy))
                .minimumScaleFactor(0.3)
                .foregroundStyle(.white.opacity(0.35))
                .padding(12)
        }
    }

    /// A stable hue from the ID (FNV-1a), so two games next to each other rarely share one.
    static func hue(for id: String) -> Double {
        var hash: UInt32 = 2_166_136_261
        for byte in id.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return Double(hash % 360) / 360
    }

    /// Up to two letters: the first of the first two words that start with a letter or digit.
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0 == ":" || $0 == "-" })
        let letters = words.compactMap { $0.first(where: { $0.isLetter || $0.isNumber }) }.prefix(2)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }
}
