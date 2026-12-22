import AppKit
import CoreImage
import ImageIO
import Observation
import UniformTypeIdentifiers

/// The picture of the person's profile: a square copy of the image they chose, in AetherNX's own folder on this Mac; never sent anywhere.
/// The image they chose is only read.
@MainActor
@Observable
final class ProfilePicture {
    private(set) var image: CGImage?
    enum Problem { case notAPicture, notKept }

    /// Why the last file chosen did not become the picture.
    private(set) var problem: Problem?
    @ObservationIgnored private let file: URL

    nonisolated static let side = 512

    nonisolated static var standardFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "AetherNX/profile.png")
    }

    init(file: URL = ProfilePicture.standardFile) {
        self.file = file
        image = Self.square(from: file)
    }

    /// The centre of the image at `url`, kept; false when it is not an image this Mac can read, or it cannot be written.
    @discardableResult
    func choose(_ url: URL) -> Bool {
        guard let square = Self.square(from: url) else { problem = .notAPicture; return false }
        problem = .notKept
        guard !Library.isReadOnly else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = NSMutableData()
            guard let out = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return false }
            CGImageDestinationAddImage(out, square, nil)
            guard CGImageDestinationFinalize(out) else { return false }
            try (data as Data).write(to: file, options: .atomic)
        } catch {
            return false
        }
        image = square
        problem = nil
        return true
    }

    func remove() {
        guard !Library.isReadOnly else { return }
        try? FileManager.default.removeItem(at: file)
        image = nil
        problem = nil
    }

    /// The largest centred square of an image file, turned the way it was taken, at most `side` pixels wide.
    nonisolated static func square(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        // The thumbnail's longer side, so that its shorter one is `side` when the image is large enough
        let longer = Double(max(width, height)) / Double(min(width, height)) * Double(side)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(Int(longer.rounded(.up)), 8192)]
        guard let whole = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let edge = min(whole.width, whole.height)
        return whole.cropping(to: CGRect(x: (whole.width - edge) / 2, y: (whole.height - edge) / 2, width: edge, height: edge))
    }
}
