import Foundation

/// What one build is made with: the choices of Prepare's sheet (PrepareSheet), kept for the game so its next build starts from them, else the
/// ones of Settings (Settings › General, Building and iPhone & iPad), which every game without choices of its own follows.
struct BuildOptions: Codable, Equatable, Hashable, Sendable {
    /// The game's language (`--language`); empty: the one the game picks from the device.
    var language = ""
    /// The frame rate on an iPhone or iPad.
    var showFPS = false
    /// The pipelines made in advance (`--gpu none` when off).
    var pipelineArchive = true
    /// The extracted game files stay for the next build.
    var keepExtracted = true
    /// The Mac app opens as soon as it is ready.
    var playWhenReady = false

    /// The choices of Settings.
    static func settings(_ defaults: UserDefaults = .standard) -> BuildOptions {
        BuildOptions(language: defaults.string(forKey: Pref.language) ?? "", showFPS: defaults.bool(forKey: Pref.showFPS),
                     pipelineArchive: defaults.bool(forKey: Pref.pipelineArchive), keepExtracted: defaults.bool(forKey: Pref.keepExtracted))
    }

    /// What a build of `game` starts with: the choices kept for it, else Settings'.
    static func of(_ game: Game, _ defaults: UserDefaults = .standard) -> BuildOptions {
        kept(defaults)[PlayLog.key(for: game)] ?? settings(defaults)
    }

    /// Keeps these choices for `game`; the same as Settings' are not kept, so the game goes on following Settings.
    func keep(for game: Game, _ defaults: UserDefaults = .standard) {
        var all = Self.kept(defaults)
        all[PlayLog.key(for: game)] = self == Self.settings(defaults) ? nil : self
        if all.isEmpty { defaults.removeObject(forKey: Pref.gameBuildOptions) } else if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: Pref.gameBuildOptions)
        }
    }

    private static func kept(_ defaults: UserDefaults) -> [String: BuildOptions] {
        defaults.data(forKey: Pref.gameBuildOptions).flatMap { try? JSONDecoder().decode([String: BuildOptions].self, from: $0) } ?? [:]
    }
}

extension BuildOptions {
    /// Choices written by a version that knew fewer of them: a missing one is its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(language: try c.decodeIfPresent(String.self, forKey: .language) ?? "",
                  showFPS: try c.decodeIfPresent(Bool.self, forKey: .showFPS) ?? false,
                  pipelineArchive: try c.decodeIfPresent(Bool.self, forKey: .pipelineArchive) ?? true,
                  keepExtracted: try c.decodeIfPresent(Bool.self, forKey: .keepExtracted) ?? true,
                  playWhenReady: try c.decodeIfPresent(Bool.self, forKey: .playWhenReady) ?? false)
    }
}
