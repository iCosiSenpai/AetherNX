import AppKit

/// Two colours of a game's picture, for the light a theme draws over it: the dominant one (what most of the picture is) and the vivid one
/// (the most saturated bright part, which a glow takes). Components are 0 … 1, in sRGB.
struct ArtworkTint: Equatable, Sendable {
    struct RGB: Equatable, Sendable {
        var red: Double
        var green: Double
        var blue: Double

        var color: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    }

    var dominant: RGB
    var vivid: RGB
    /// How light the picture is as a whole, 0 … 1: white words over a light one need a darker ground (`ConsoleBackdrop`).
    var lightness = 0.0

    /// The colours of a picture drawn at 32 × 32 pixels. Dominant: the hue most of the picture has, weighted towards its saturated pixels,
    /// averaged over those pixels; a grey picture gives its average. Vivid: the mean of the brightest, most saturated tenth of the pixels
    /// that are not dark. Nil for a picture with no pixels.
    static func sample(_ image: CGImage) -> ArtworkTint? {
        let side = 32
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        var pixels: [(r: Double, g: Double, b: Double, saturation: Double, value: Double)] = []
        pixels.reserveCapacity(side * side)
        for index in 0..<(side * side) {
            let alpha = Double(data[index * 4 + 3]) / 255
            guard alpha > 0.5 else { continue }
            // Premultiplied bytes: divide out the alpha so a translucent edge does not darken the colour
            let r = min(1, Double(data[index * 4]) / 255 / alpha)
            let g = min(1, Double(data[index * 4 + 1]) / 255 / alpha)
            let b = min(1, Double(data[index * 4 + 2]) / 255 / alpha)
            let high = max(r, g, b), low = min(r, g, b)
            let saturation = high > 0 ? (high - low) / high : 0
            pixels.append((r, g, b, saturation, high))
        }
        guard !pixels.isEmpty else { return nil }

        let average = mean(pixels)
        // Dominant: twelve hue buckets, each weighted by its pixels' saturation (a grey picture has no hue to pick: its average)
        var buckets = [(weight: Double, pixels: [(r: Double, g: Double, b: Double, saturation: Double, value: Double)])](repeating: (0, []), count: 12)
        for pixel in pixels where pixel.saturation > 0.12 && pixel.value > 0.15 {
            let hue = hueDegrees(pixel) / 30
            let index = Int(hue) % 12
            buckets[index].weight += pixel.saturation * pixel.value
            buckets[index].pixels.append(pixel)
        }
        let dominant: ArtworkTint.RGB
        if let best = buckets.max(by: { $0.weight < $1.weight }), best.weight > 0.5 {
            dominant = mean(best.pixels)
        } else {
            dominant = average
        }

        // Vivid: the brightest tenth of the saturated, not dark pixels
        let lively = pixels.filter { $0.value > 0.35 && $0.saturation > 0.2 }.sorted { $0.saturation * $0.value > $1.saturation * $1.value }
        let vivid = lively.isEmpty ? dominant : mean(Array(lively.prefix(max(1, lively.count / 10))))
        return ArtworkTint(dominant: dominant, vivid: vivid, lightness: 0.2126 * average.red + 0.7152 * average.green + 0.0722 * average.blue)
    }

    /// The colour of a picture from its file, off the main thread, cached for the life of the app by its path and date (a picture downloaded
    /// again has the same path). A picture that cannot be read has no tint: the theme draws its own colour then.
    @MainActor static func tint(for path: String) async -> ArtworkTint? {
        let modified = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(path)|\(modified)"
        if let known = cache[key] { return known }
        guard let image = await ThumbnailCache.shared.image(at: path, maxPixels: 256) else { return nil }
        let tint = await Task.detached(priority: .utility) { ArtworkTint.sample(image) }.value
        if let tint { cache[key] = tint }
        return tint
    }

    @MainActor private static var cache: [String: ArtworkTint] = [:]

    private static func hueDegrees(_ pixel: (r: Double, g: Double, b: Double, saturation: Double, value: Double)) -> Double {
        let high = max(pixel.r, pixel.g, pixel.b), low = min(pixel.r, pixel.g, pixel.b)
        let span = high - low
        guard span > 0 else { return 0 }
        var hue: Double
        if high == pixel.r {
            hue = (pixel.g - pixel.b) / span
        } else if high == pixel.g {
            hue = 2 + (pixel.b - pixel.r) / span
        } else {
            hue = 4 + (pixel.r - pixel.g) / span
        }
        hue *= 60
        return hue < 0 ? hue + 360 : hue
    }

    private static func mean(_ pixels: [(r: Double, g: Double, b: Double, saturation: Double, value: Double)]) -> RGB {
        let count = Double(max(1, pixels.count))
        return RGB(red: pixels.reduce(0) { $0 + $1.r } / count, green: pixels.reduce(0) { $0 + $1.g } / count,
                   blue: pixels.reduce(0) { $0 + $1.b } / count)
    }
}
