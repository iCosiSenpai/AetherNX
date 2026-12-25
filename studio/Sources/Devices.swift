import AppKit
import Foundation
import Observation
import SwiftUI

/// An iPhone or iPad paired with this Mac, as `./aethernx devices --json` lists it.
struct AppleDevice: Decodable, Identifiable, Hashable {
    var udid: String
    var identifier: String
    var name: String
    var model: String
    var kind: String
    var os: String
    /// cable, network, or none (paired once, not reachable now).
    var connection: String
    var paired: Bool
    var developerMode: Bool?

    var id: String { udid }
    var isReachable: Bool { connection != "none" }

    var systemImage: String { kind == "iPad" ? "ipad" : "iphone" }

    /// "iPhone 17 Pro Max · iOS 27.2 · by cable"
    var summary: String {
        var parts: [String] = []
        if !model.isEmpty, model != name { parts.append(model) }
        if !os.isEmpty { parts.append(os) }
        switch connection {
        case "cable": parts.append(String(localized: "by cable"))
        case "network": parts.append(String(localized: "on the network"))
        default: parts.append(String(localized: "not connected"))
        }
        if developerMode == false { parts.append(String(localized: "Developer Mode off")) }
        return parts.joined(separator: " · ")
    }
}

/// An Apple team this Mac has a development certificate for.
struct SigningTeam: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var identity: String
}

struct DeviceList: Decodable {
    var devices: [AppleDevice]
    var teams: [SigningTeam]
}

/// What an install on a device needs beyond a build: where, signed by whom, and how the game files travel.
struct InstallOptions: Equatable {
    var device: String
    var team: String
    /// auto, bundle or separate (`./aethernx install --files`).
    var files = "auto"
    /// auto (inside AetherNX Companion when it is on the device) or app (`./aethernx install --place`).
    var place = "auto"
    var launch = false
    var iCloudContainer = ""
}

/// The paired devices and the signing teams, read when the app needs them (a device comes and goes).
@MainActor
@Observable
final class DeviceCenter {
    private(set) var devices: [AppleDevice] = []
    private(set) var teams: [SigningTeam] = []
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var error: String?
    @ObservationIgnored private var onRefresh: [@MainActor () -> Void] = []

    func refresh(engine: URL?, then done: (@MainActor () -> Void)? = nil) {
        // A read-only run (the snapshot tool) lists no device and no signing team: they are this Mac's own, and no tool runs
        if Library.isReadOnly { hasLoaded = true; done?(); return }
        guard let engine else { return }
        if let done { onRefresh.append(done) }
        guard !isLoading else { return }
        isLoading = true
        Task {
            let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: ["devices", "--json"], directory: engine, timeout: 90)
            isLoading = false
            hasLoaded = true
            if result.status == 0, let list = try? JSONDecoder.snakeCase.decode(DeviceList.self, from: result.stdout) {
                devices = list.devices
                teams = list.teams
                error = nil
            } else {
                let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last.map(String.init)
                error = detail ?? String(localized: "The device list could not be read (exit code \(result.status)).")
            }
            let callbacks = onRefresh
            onRefresh.removeAll()
            for callback in callbacks { callback() }
        }
    }

    /// The device an install goes to: the one chosen in Settings while this Mac still knows it, else the only one reachable.
    nonisolated static func device(chosen: String, among devices: [AppleDevice]) -> AppleDevice? {
        if let saved = devices.first(where: { $0.udid == chosen }) { return saved }
        let reachable = devices.filter(\.isReachable)
        return chosen.isEmpty && reachable.count == 1 ? reachable[0] : nil
    }

    /// The team that signs: the one chosen (a team ID typed in counts too: Xcode may know a team this Mac has no certificate for yet), else the only one.
    /// A team ID typed wrong signs with none: the build is refused with Settings › iPhone & iPad, where the mistake shows, instead of quietly
    /// signing with another team.
    nonisolated static func team(chosen: String, among teams: [SigningTeam]) -> String? {
        let typed = chosen.trimmingCharacters(in: .whitespaces).uppercased()
        if typed.count == 10, typed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) { return typed }
        guard typed.isEmpty else { return nil }
        return teams.count == 1 ? teams[0].id : nil
    }

    var selectedDevice: AppleDevice? {
        Self.device(chosen: UserDefaults.standard.string(forKey: Pref.installDevice) ?? "", among: devices)
    }

    var selectedTeam: String? {
        Self.team(chosen: UserDefaults.standard.string(forKey: Pref.signingTeam) ?? "", among: teams)
    }
}
