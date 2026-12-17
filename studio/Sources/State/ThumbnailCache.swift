import AppKit
import ImageIO

/// Game pictures decoded at the size they are drawn, off the main thread, in a cache with a cost limit: a library of
/// hundreds of games never holds hundreds of full-size pictures in memory. Keys are the file path, its modification date
/// and the pixel size, so a picture replaced on disk (a new download) is decoded again.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache = NSCache<NSString, CGImage>()

    init(costLimit: Int = 192 * 1024 * 1024) {
        cache.totalCostLimit = costLimit   // bytes of decoded pixels (width × height × 4)
    }

    /// The picture at `path`, scaled so its longer side is at most `maxPixels`; nil when the file is missing or unreadable.
    func image(at path: String, maxPixels: Int) async -> CGImage? {
        let pixels = max(16, min(maxPixels, 4096))
        let modified = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(path)|\(modified)|\(pixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let image = await Task.detached(priority: .utility) { Self.decode(path: path, maxPixels: pixels) }.value
        if let image { cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height) }
        return image
    }

    func removeAll() { cache.removeAllObjects() }

    /// ImageIO's thumbnail path: reads only what the size needs, applies the EXIF orientation, decodes once.
    nonisolated static func decode(path: String, maxPixels: Int) -> CGImage? {
        let url = URL(filePath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
