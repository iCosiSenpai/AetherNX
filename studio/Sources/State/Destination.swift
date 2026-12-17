import Foundation
import SwiftUI

/// Where the person wants to play: the Mac itself, or an iPhone or iPad (an IPA, or an install from this Mac).
/// One choice for the whole window (the top bar's picker); every game's primary action is derived for it.
enum Destination: String, CaseIterable, Identifiable, Codable, Sendable {
    case mac, iPhone, iPad

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .mac: "Mac"
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        }
    }

    /// The same name as plain text, for tags and spoken labels.
    var name: String {
        switch self {
        case .mac: "Mac"
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        }
    }

    var systemImage: String {
        switch self {
        case .mac: "macbook"
        case .iPhone: "iphone"
        case .iPad: "ipad"
        }
    }

    var isMobile: Bool { self != .mac }

    /// The kind of Apple device an install goes to (`aethernx devices --json` reports `iPhone` or `iPad`).
    var deviceKind: String? {
        switch self {
        case .mac: nil
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        }
    }

    /// The build that makes something playable here: a Mac app, or an IPA (iPhone and iPad share one).
    var buildTarget: BuildTarget { self == .mac ? .mac : .ios }

    /// The builds that count as this destination's: a running or queued one of these shows its progress here.
    func owns(_ target: BuildTarget?) -> Bool {
        guard let target else { return false }
        switch self {
        case .mac: return target == .mac
        case .iPhone, .iPad: return [.ios, .iosSlim, .device, .xcode].contains(target)
        }
    }
}
