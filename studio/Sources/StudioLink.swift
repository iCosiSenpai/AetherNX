import Foundation

/// A link that opens AetherNX Studio from outside it: `aethernx-studio://game/<title ID>` shows the game's page, and
/// `aethernx-studio://play/<title ID>` starts the game, after the person has been asked (`StudioLinks.handle`). Anything else is refused:
/// another host, a path with more or fewer parts, a title ID that is not 16 hex digits, a user, a port, a query or a fragment, and a link
/// longer than `maxLength`. The title ID is the only thing read from the link.
enum StudioLink: Equatable {
    case game(titleID: String)
    case play(titleID: String)

    static let scheme = "aethernx-studio"
    /// No link this app opens is longer than this: a longer one is refused before anything is read.
    static let maxLength = 128

    /// The link's title ID and what it asks, or nil when the link is not one of the two.
    static func parse(_ url: URL) -> StudioLink? {
        let text = url.absoluteString
        guard text.utf8.count <= maxLength, url.scheme?.lowercased() == scheme else { return nil }
        // The parts a URL carries besides its path would change what it asks: none is allowed
        guard url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil, !text.contains("?"), !text.contains("#") else {
            return nil
        }
        guard let action = url.host(percentEncoded: false)?.lowercased() else { return nil }
        // The path is exactly "/<title ID>": no empty part, no trailing slash, no second part
        let path = url.path(percentEncoded: false)
        guard path.hasPrefix("/"), !path.hasPrefix("//") else { return nil }
        let id = String(path.dropFirst())
        guard !id.contains("/"), Game.isTitleID(id) else { return nil }
        let titleID = id.uppercased()
        switch action {
        case "game": return .game(titleID: titleID)
        case "play": return .play(titleID: titleID)
        default: return nil
        }
    }

    /// The link that opens a game's page, for the copy a person can share or put in a shortcut.
    static func game(_ titleID: String) -> URL? {
        guard Game.isTitleID(titleID) else { return nil }
        return URL(string: "\(scheme)://game/\(titleID.uppercased())")
    }
}
