import AppKit
import Foundation
import ImageIO
import Network
import Observation
import UniformTypeIdentifiers

/// What the internet knows about one game: which pictures were saved, and a few facts for the game's page.
struct OnlineArt: Codable, Equatable {
    /// nil when no service had the game.
    var source: String?
    var publisher: String?
    var releaseDate: String?
    var hasIcon = false
    var hasBanner = false
    var hasCover = false
    var fetched = Date()
    /// The pictures' file names (icon.jpg or icon.png, after what the picture holds). nil in an entry of format 1, whose pictures were saved
    /// as the services sent them, all named .jpg.
    var iconFile: String?
    var bannerFile: String?
    var coverFile: String?
    /// 2: pictures re-encoded as JPEG or PNG, at most `ArtworkStore.maxPixels` on a side, named after their kind. nil: format 1.
    var format: Int?

    static let currentFormat = 2
    var isCurrent: Bool { (format ?? 1) >= Self.currentFormat }
}

/// Game pictures from the internet, kept on disk. A Switch game's square icon and wide banner come from nlib.cc by its
/// title ID; a game nlib does not list (Switch 2 games among them) gets its box art from Wikipedia, looked up by name.
/// The icon in the game's own files, which a build extracts, is the fallback. Only the title ID or the name is sent.
@MainActor
@Observable
final class ArtworkStore {
    private(set) var art: [String: OnlineArt] = [:]
    /// Each Download Again: the views ask for their games again (lookupKey).
    private(set) var resets = 0
    @ObservationIgnored private var queue: [(titleId: String, name: String)] = []
    @ObservationIgnored private var queued: Set<String> = []
    @ObservationIgnored private var isWorking = false
    /// Counts the times the store was cleared: a lookup that started before the last clear is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var fetchingTitle: String?
    @ObservationIgnored private var discardFetch = false
    @ObservationIgnored let directory: URL
    /// The games whose last lookup found no service reachable, and when: asked again once `retryUnreachableAfter` has passed, or at once
    /// when the network comes back.
    @ObservationIgnored private var unreachable: [String: Date] = [:]
    /// Each time the network came back after a lookup found it gone: the views ask for their games again (lookupKey).
    private(set) var reconnections = 0
    @ObservationIgnored private var monitor: NWPathMonitor?
    /// How the pictures and facts are fetched: the services, or a check's own answers.
    @ObservationIgnored var fetcher: @Sendable (_ titleId: String, _ name: String, _ folder: URL) async -> OnlineArt? = { await ArtworkStore.fetch(titleId: $0, name: $1, into: $2) }
    @ObservationIgnored var retryUnreachableAfter: TimeInterval = 120

    /// A game no service had is asked again after this long.
    private static let retryAfter: TimeInterval = 7 * 24 * 3600
    /// The largest side a saved picture has: the views draw them at most this large.
    nonisolated static let maxPixels = 1024
    /// The most a service's answer may be: a picture, and a JSON answer.
    nonisolated static let maxPictureBytes = 16 << 20
    nonisolated static let maxAnswerBytes = 1 << 20

    /// The app's own Caches folder for the pictures (Caches/<bundle ID>/Artwork); Settings › Disk Space measures it.
    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "io.github.icosisenpai.aethernx").appending(path: "Artwork")
    }

    /// `folder` and `monitorsNetwork` are a check's: the app keeps its pictures in its own Caches folder and follows the network.
    init(folder: URL? = nil, monitorsNetwork: Bool = true) {
        directory = folder ?? Self.defaultDirectory
        let decoder = JSONDecoder()
        for folder in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            if let data = try? Data(contentsOf: folder.appending(path: "art.json")), let entry = try? decoder.decode(OnlineArt.self, from: data) {
                art[folder.lastPathComponent] = entry
            }
        }
        if monitorsNetwork {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                guard path.status == .satisfied else { return }
                Task { @MainActor [weak self] in self?.networkReturned() }
            }
            monitor.start(queue: .global(qos: .utility))
            self.monitor = monitor
        }
    }

    /// The network is there again: the games a lookup could not reach are asked for again (their views' lookupKey changes).
    private func networkReturned() {
        guard !unreachable.isEmpty else { return }
        unreachable.removeAll()
        reconnections += 1
    }

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: Pref.downloadArtwork) }

    // MARK: Pictures for the views

    /// The square picture: the online icon, else the online box art, else the icon from the game's files.
    func icon(for game: Game) -> String? {
        if Self.isEnabled, let id = game.titleId, let entry = art[id] {
            if entry.hasIcon { return file(id, entry.iconFile ?? "icon.jpg") }
            if entry.hasCover { return file(id, entry.coverFile ?? "cover.jpg") }
        }
        return game.icon
    }

    /// A wide picture for backgrounds, when a service has one.
    func banner(for game: Game) -> String? {
        guard Self.isEnabled, let id = game.titleId, let entry = art[id], entry.hasBanner else { return nil }
        return file(id, entry.bannerFile ?? "banner.jpg")
    }

    /// A picture for a wide frame (Cinema's backdrop, the Gallery's tiles): the banner, else the icon.
    func backdrop(for game: Game) -> String? { banner(for: game) ?? icon(for: game) }

    func info(for game: Game) -> OnlineArt? {
        guard Self.isEnabled, let id = game.titleId, let entry = art[id], entry.source != nil else { return nil }
        return entry
    }

    private func file(_ id: String, _ name: String) -> String { directory.appending(path: id).appending(path: name).path }

    // MARK: Fetching

    /// Looks the game up once (again a week after a miss, and once more for pictures saved by a version that kept them as sent); the views ask
    /// for every game they show. A lookup that reached no service is asked again after `retryUnreachableAfter`, or when the network comes back.
    /// Nothing is asked before the Setup Assistant is done (or skipped): its Settings step is where the player first sees that the title ID or
    /// the name goes to nlib.cc and Wikipedia.
    func request(_ game: Game) {
        guard !Library.isReadOnly, Self.isEnabled, Self.setupIsDone, game.isBuildable, let id = game.titleId, !queued.contains(id) else { return }
        if let entry = art[id], entry.isCurrent, entry.source != nil || Date().timeIntervalSince(entry.fetched) < Self.retryAfter { return }
        if let failed = unreachable[id], Date().timeIntervalSince(failed) < retryUnreachableAfter { return }
        queued.insert(id)
        queue.append((id, game.name))
        guard !isWorking else { return }
        isWorking = true
        Task {
            while !queue.isEmpty {
                guard Self.isEnabled else {   // turned off meanwhile: the games still waiting are not asked for, and are again when it is back on
                    for waiting in queue { queued.remove(waiting.titleId) }
                    queue.removeAll()
                    break
                }
                let next = queue.removeFirst(), generation = self.generation
                let folder = directory.appending(path: next.titleId)
                let staging = directory.appending(path: ".fetch-\(UUID().uuidString)")
                let fm = FileManager.default
                defer { try? fm.removeItem(at: staging) }
                fetchingTitle = next.titleId
                discardFetch = false
                let entry = await fetcher(next.titleId, next.name, staging)
                fetchingTitle = nil
                guard generation == self.generation, !discardFetch else { continue }
                guard let entry else {
                    // No service could be reached (offline at launch, say): nothing is recorded, and the game can be asked for again
                    queued.remove(next.titleId)
                    unreachable[next.titleId] = Date()
                    continue
                }
                unreachable[next.titleId] = nil
                do {
                    do {
                        let data = try JSONEncoder().encode(entry)
                        try data.write(to: staging.appending(path: "art.json"))
                        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
                        try fm.moveItem(at: staging, to: folder)
                        art[next.titleId] = entry
                    } catch {
                        queued.remove(next.titleId)
                    }
                }
            }
            isWorking = false
        }
    }

    /// Invalidate the one title before its cache folder is removed with the game.
    func forget(_ id: String) {
        if fetchingTitle == id { discardFetch = true }
        queue.removeAll { $0.titleId == id }
        queued.remove(id)
        art[id] = nil
    }

    func clear() {
        generation += 1; resets += 1
        try? FileManager.default.removeItem(at: directory)
        ThumbnailCache.shared.removeAll()   // pictures replaced on disk are decoded again anyway: the cache keys hold their dates
        art = [:]
        queued = []
        unreachable = [:]
        queue.removeAll()
    }

    static var setupIsDone: Bool { UserDefaults.standard.bool(forKey: Pref.setupCompleted) }

    /// What a view's lookup task is keyed by: the game, and whatever lets a lookup through that did not before (the setup done, the setting on, the store cleared).
    func lookupKey(for game: Game) -> String { "\(game.titleId ?? game.id)|\(resets)|\(reconnections)|\(Self.setupIsDone)|\(Self.isEnabled)" }

    /// nil when the services could not be reached: nothing is recorded and the game is asked again next time.
    nonisolated static func fetch(titleId: String, name: String, into folder: URL) async -> OnlineArt? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var entry = OnlineArt()
        entry.format = OnlineArt.currentFormat
        var reached = false
        // nlib lists Switch games, whose base title IDs start with 01
        if titleId.hasPrefix("01"), let base = URL(string: "https://api.nlib.cc/nx/\(titleId)") {
            switch await json(base) {
            case .found(let info):
                reached = true
                entry.source = "nlib.cc"
                entry.publisher = (info["publisher"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                entry.releaseDate = info["releaseDate"] as? String
                entry.iconFile = await download(base.appending(path: "icon/512/512"), to: folder, as: "icon")
                entry.bannerFile = await download(base.appending(path: "banner/720p"), to: folder, as: "banner")
                entry.hasIcon = entry.iconFile != nil
                entry.hasBanner = entry.bannerFile != nil
            case .missing: reached = true
            case .unreachable: break
            }
        }
        if !entry.hasIcon {
            switch await wikipediaCover(for: name) {
            case .found(let url):
                reached = true
                if let name = await download(url, to: folder, as: "cover") {
                    entry.coverFile = name
                    entry.hasCover = true
                    entry.source = entry.source ?? "Wikipedia"
                }
            case .missing: reached = true
            case .unreachable: break
            }
        }
        return reached ? entry : nil
    }

    private enum Lookup<T> { case found(T), missing, unreachable }

    private nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60   // a service that trickles its answer does not hold the queue
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        configuration.httpAdditionalHeaders = ["User-Agent": "AetherNXStudio/\(version) (+\(Links.repository.absoluteString))"]
        return URLSession(configuration: configuration)
    }()

    private nonisolated static func json(_ url: URL) async -> Lookup<[String: Any]> {
        guard let (data, status) = await bounded(url, limit: maxAnswerBytes) else { return .unreachable }
        guard status == 200 else { return status == 404 ? .missing : .unreachable }
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .missing }
        return .found(object)
    }

    /// An answer read up to `limit` bytes: its status, and its body unless it was longer (then nil, and the rest is not read). nil when the
    /// service could not be reached.
    private nonisolated static func bounded(_ url: URL, limit: Int) async -> (body: Data?, status: Int)? {
        guard let (bytes, response) = try? await session.bytes(from: url), let http = response as? HTTPURLResponse else { return nil }
        guard http.statusCode == 200 else {
            bytes.task.cancel()
            return (nil, http.statusCode)
        }
        if http.expectedContentLength > Int64(limit) {
            bytes.task.cancel()
            return (nil, http.statusCode)
        }
        var data = Data()
        data.reserveCapacity(http.expectedContentLength > 0 ? Int(http.expectedContentLength) : 1 << 16)
        do {
            for try await byte in bytes {
                guard data.count < limit else {
                    bytes.task.cancel()
                    return (nil, http.statusCode)
                }
                data.append(byte)
            }
        } catch {
            return nil
        }
        return (data, http.statusCode)
    }

    /// Saves a picture when the answer is one, as `<name>.jpg` or `<name>.png` (`picture(from:)`); returns the file's name. The file is
    /// written whole or not at all.
    private nonisolated static func download(_ url: URL, to folder: URL, as name: String) async -> String? {
        guard let (data, status) = await bounded(url, limit: maxPictureBytes), status == 200, let data, data.count > 512,
              let picture = picture(from: data) else { return nil }
        let file = "\(name).\(picture.fileExtension)"
        return (try? picture.data.write(to: folder.appending(path: file), options: .atomic)) != nil ? file : nil
    }

    /// The kinds of picture a service's answer may be: raster images ImageIO reads. A PDF, a vector or anything else is no picture here.
    private nonisolated static let pictureKinds: [UTType] = [.jpeg, .png, .gif, .webP, .heic, .heif, .tiff, .bmp]

    /// A picture as AetherNX keeps it: decoded with ImageIO, at most `maxPixels` on its longer side, turned as its orientation says, and
    /// written again as PNG when it has transparency, else as JPEG. Whatever the service sent (another format, a picture a viewer elsewhere
    /// cannot read, metadata) does not reach the cache or the game's folder in iCloud Drive. nil when it is no picture of those kinds.
    nonisolated static func picture(from data: Data, maxPixels: Int = ArtworkStore.maxPixels) -> (data: Data, fileExtension: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let kind = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), pictureKinds.contains(where: { kind.conforms(to: $0) }),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels, kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), image.width > 0, image.height > 0 else { return nil }
        let alpha = image.alphaInfo
        let transparent = !(alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast)
        let type: UTType = transparent ? .png : .jpeg
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, (transparent ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.9]) as CFDictionary)
        guard CGImageDestinationFinalize(destination), out.length > 0 else { return nil }
        return (out as Data, transparent ? "png" : "jpg")
    }

    /// The image on the game's English Wikipedia article (the box art). The page is the one named as the game, or the first
    /// search result whose title is the game's name once punctuation and case are set aside, so a series' other game never stands in.
    private nonisolated static func wikipediaCover(for name: String) async -> Lookup<URL> {
        let title = name.replacingOccurrences(of: #"[™®©]"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let wanted = normalized(title)
        guard !wanted.isEmpty else { return .missing }
        var exact = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        exact.queryItems = [
            .init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "redirects", value: "1"),
            .init(name: "titles", value: "\(title)|\(title) (video game)"),
            .init(name: "prop", value: "pageimages"), .init(name: "piprop", value: "thumbnail"), .init(name: "pithumbsize", value: "\(maxPixels)"),
            .init(name: "pilicense", value: "any"),
        ]
        var search = exact
        search.queryItems = [
            .init(name: "action", value: "query"), .init(name: "format", value: "json"),
            .init(name: "generator", value: "search"), .init(name: "gsrsearch", value: "\(title) video game"), .init(name: "gsrlimit", value: "5"),
            .init(name: "prop", value: "pageimages"), .init(name: "piprop", value: "thumbnail"), .init(name: "pithumbsize", value: "\(maxPixels)"),
            .init(name: "pilicense", value: "any"),
        ]
        var reached = false
        for components in [exact, search] {
            guard let url = components.url else { continue }
            switch await json(url) {
            case .found(let object):
                reached = true
                let pages = ((object["query"] as? [String: Any])?["pages"] as? [String: Any])?.values.compactMap { $0 as? [String: Any] } ?? []
                let sorted = pages.sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
                for page in sorted {
                    guard let pageTitle = page["title"] as? String else { continue }
                    let candidate = normalized(pageTitle.replacingOccurrences(of: " (video game)", with: ""))
                    // The article's image scaled by Wikipedia to at most maxPixels, not the original upload, which can be any size
                    guard candidate == wanted, let source = (page["thumbnail"] as? [String: Any])?["source"] as? String,
                          let image = URL(string: source), image.scheme == "https" else { continue }
                    return .found(image)
                }
            case .missing: reached = true
            case .unreachable: break
            }
        }
        return reached ? .missing : .unreachable
    }

    private nonisolated static func normalized(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }
}
