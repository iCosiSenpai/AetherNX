import ImageIO
import os
import SwiftUI
import UIKit

/// The games' pictures, read small: a picture file is decoded once at the size a view shows (never whole for a thumbnail), and the decoded ones share
/// a limit of memory that iOS also empties when it needs to. The key has the file's date, so a picture the Mac sends again is read again.
enum Artwork {
    nonisolated(unsafe) private static let images: NSCache<NSString, UIImage> = {   // NSCache takes its own lock
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 40 << 20
        return cache
    }()
    private static let tints = OSAllocatedUnfairLock(initialState: [String: ArtworkTint]())

    /// Decodes the pictures the library shows first, before a view asks for one.
    static func warm(_ games: [GameFolder]) {
        for (index, url) in games.compactMap(\.iconURL).prefix(16).enumerated() {
            _ = image(url, pixels: 512)
            if index < 5 { _ = image(url, pixels: 1024) }
            _ = tint(url)
        }
    }

    /// The picture at `points` wide on this screen, from the sizes kept: 128, 256, 512 and 1024 pixels.
    static func image(_ url: URL, points: CGFloat, scale: CGFloat) -> UIImage? {
        let wanted = points * scale
        return image(url, pixels: [128, 256, 512].first { CGFloat($0) >= wanted } ?? 1024)
    }

    static func image(_ url: URL, pixels: Int) -> UIImage? {
        let key = "\(stamp(url))|\(pixels)" as NSString
        if let known = images.object(forKey: key) { return known }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                                                            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary)
        else { return nil }
        let image = UIImage(cgImage: decoded)
        images.setObject(image, forKey: key, cost: decoded.bytesPerRow * decoded.height)
        return image
    }

    /// The picture's two colours for the light over it; nil without a picture.
    static func tint(_ url: URL?) -> ArtworkTint? {
        guard let url else { return nil }
        let key = stamp(url)
        if let known = tints.withLock({ $0[key] }) { return known }
        guard let image = image(url, pixels: 128)?.cgImage, let tint = ArtworkTint.sample(image) else { return nil }
        tints.withLock { $0[key] = tint }
        return tint
    }

    private static func stamp(_ url: URL) -> String {
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(date)"
    }
}

/// The picture of a game filling its space, square corners: the large pictures of the looks. A game with no picture has the colours of its name.
struct GamePicture: View {
    let game: GameFolder
    var pixels = 1024

    var body: some View {
        // The picture is an overlay of a clear ground, so a picture that fills never makes its place larger
        Color.clear
            .overlay {
                if let url = game.iconURL, let image = Artwork.image(url, pixels: pixels) {
                    Image(uiImage: image).resizable().interpolation(.high).scaledToFill()
                } else {
                    GameIcon.ground(of: game)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}
