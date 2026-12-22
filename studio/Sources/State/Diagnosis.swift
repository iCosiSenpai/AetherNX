import Foundation
import Observation

/// Why a job or a run failed and what to do, as `aethernx diagnose --json` answers (docs/frontends.md, Why it failed). The rules are the
/// tool's; the app shows its sentences and gives a remedy a button when it can do it (UI/System/DiagnosisCard.swift).
struct Diagnosis: Decodable, Equatable {
    enum Certainty: String { case certain, likely, unknown }

    /// What a remedy's button does; nil for one only the person can do, or one a newer engine added.
    enum Action: String {
        case keys, addFiles = "add_files", library, unpack, showFiles = "show_files", diskSpace = "disk_space", buildsFolder = "builds_folder", privacy,
             softwareUpdate = "software_update", requirements, xcode, appleAgreement = "apple_agreement", retry, prepare, buildOptions = "build_options", chooseEngine = "choose_engine", engines,
             rollbackEngine = "rollback_engine", devices, play, playOptions = "play_options", mods, saves, report
    }

    struct Remedy: Decodable, Equatable, Identifiable {
        var remedy: String
        var action: Action?
        var text: String
        var engine: String?
        var id: String { remedy }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            remedy = try c.decode(String.self, forKey: .remedy)
            action = c.lossyString(.action).flatMap(Action.init)
            text = try c.toolText(.text, message: .textI18N)
            engine = c.lossyString(.engine)
        }

        private enum CodingKeys: String, CodingKey { case remedy, action, text, textI18N, engine }
    }

    struct Other: Decodable, Equatable, Identifiable {
        var rule: String
        var cause: String
        var id: String { rule }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            rule = try c.decode(String.self, forKey: .rule)
            cause = try c.toolText(.cause, message: .causeI18N)
        }

        private enum CodingKeys: String, CodingKey { case rule, cause, causeI18N }
    }

    /// "problem", "fine" or "nothing".
    var state: String
    var ended: String?
    var what: String
    var rule: String?
    var certainty: Certainty
    var cause: String?
    /// The tool's own message, when it is not the cause itself.
    var said: String?
    var remedies: [Remedy]
    var others: [Other]
    var lines: [String]
    var guide: String?

    var isProblem: Bool { state == "problem" && cause != nil }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = try c.decode(String.self, forKey: .state)
        ended = c.lossyString(.ended)
        what = try c.toolText(.what, message: .whatI18N)
        rule = c.lossyString(.rule)
        certainty = c.lossyString(.certainty).flatMap(Certainty.init) ?? .unknown
        cause = c.coded(.cause, .causeI18N)
        said = c.coded(.said, .saidI18N)
        remedies = ((try? c.decodeIfPresent([GameCompatibility.Lossy<Remedy>].self, forKey: .remedies)) ?? []).compactMap(\.value)
        others = ((try? c.decodeIfPresent([GameCompatibility.Lossy<Other>].self, forKey: .others)) ?? []).compactMap(\.value)
        lines = (try? c.decodeIfPresent([String].self, forKey: .lines)) ?? []
        guide = c.lossyString(.guide)
    }

    private enum CodingKeys: String, CodingKey { case state, ended, what, whatI18N, rule, certainty, cause, causeI18N, said, saidI18N, remedies, others, lines, guide }

    /// All of it as text, for the pasteboard: what the card shows, which names nobody, and the versions.
    func text(game: Game?, appVersion: String) -> String {
        var out: [String] = []
        if let game { out.append("\(game.name)\(game.titleId.map { " [\($0)]" } ?? "")\(game.displayVersion.map { " \($0)" } ?? "")") }
        out.append(what)
        if let cause { out.append(certainty == .likely ? String(localized: "Most likely: \(cause)") : cause) }
        if let said { out.append(said) }
        if !lines.isEmpty { out += ["", lines.joined(separator: "\n")] }
        out += ["", "AetherNX \(appVersion), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"]
        return Redaction.redact(out.joined(separator: "\n"))
    }
}

/// What a job was, as the diagnosis names it: told from the command it runs.
enum JobKind: String {
    case build, install, engine, unpack, move, gather, setup, aethernx, other

    /// The kind, and the engine it installs or builds with when that is not the built-in one.
    static func of(executable: URL, arguments: [String], engineID: String?) -> (JobKind, String?) {
        let named = arguments.firstIndex(of: "--engine").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let engine = engineID ?? (named == EngineResolver.followRecommendation || named == EngineRecord.builtIn ? nil : named)
        guard executable.lastPathComponent == "aethernx" else {
            if executable.lastPathComponent == "git" || arguments.contains(where: { $0.contains("git fsck") }) { return (.aethernx, engine) }
            return (executable.lastPathComponent == "zsh" ? .setup : .other, engine)
        }
        switch arguments.first {
        case "build": return (.build, engine)
        case "install": return (.install, engine)
        case "engines": return (.engine, engine)
        case "unpack": return (.unpack, engine)
        case "move-build": return (.move, engine)
        case "gather": return (.gather, engine)
        default: return (.other, engine)
        }
    }
}

/// Asks the tool why, after a job that failed and after a game that closed, and keeps the answers for the views. Nothing leaves the Mac: the
/// job's evidence goes to the tool in a file of the temporary folder, removed once read.
@MainActor
@Observable
final class DiagnosisCenter {
    /// The last job that failed, by the job, and by its game (the job's card goes; the game's page still says it).
    private(set) var jobs: [UUID: Diagnosis] = [:]
    private(set) var gameJobs: [Game.ID: Diagnosis] = [:]
    /// The last run of a game, when something went wrong in it.
    private(set) var runs: [Game.ID: Diagnosis] = [:]
    /// The card read again since the scan: how the last run ended is newer than the library's reading.
    private(set) var cards: [Game.ID: GameCompatibility] = [:]
    /// The game whose bad end is told over the window, once, until it is dismissed, looked at, or the game starts again.
    private(set) var notice: Game.ID?
    @ObservationIgnored private weak var model: AppModel?

    func attach(_ model: AppModel) {
        self.model = model
        model.playLog.onEnd = { [weak self] key in self?.runEnded(key: key) }
        // What an earlier AetherNX that quit while it asked left
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? [] where name.hasPrefix(Self.jobFile) {
            try? fm.removeItem(at: fm.temporaryDirectory.appending(path: name))
        }
    }

    private static let jobFile = "aethernx-job-"

    func card(for game: Game) -> GameCompatibility? { cards[game.id] ?? game.compatibility }

    func dismissNotice() { notice = nil }

    // MARK: Jobs

    func jobFailed(_ job: Job) {
        let game = job.gameID.flatMap { id in model?.games.first { $0.id == id } }
        if let game { gameJobs[game.id] = nil }
        guard let evidence = try? JSONSerialization.data(withJSONObject: Self.evidence(job)) else { return }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(Self.jobFile)\(job.id.uuidString).json")
        guard FileManager.default.createFile(atPath: file.path, contents: evidence, attributes: [.posixPermissions: 0o600]) else { return }
        Task {
            let answer = await ask((game.map { [$0.folder] } ?? []) + ["--job", file.path])
            try? FileManager.default.removeItem(at: file)
            guard let answer, answer.isProblem else { return }
            jobs = [job.id: answer]
            if let game { gameJobs[game.id] = answer }
        }
    }

    /// What the app saw of a job, as `diagnose --job` takes it.
    nonisolated static func evidence(kind: JobKind, status: Int32?, failure: ToolLine?, lines: [String], engine: String?) -> [String: Any] {
        var out: [String: Any] = ["what": kind.rawValue, "lines": lines]
        if let status { out["status"] = Int(status) }
        if let failure {
            var said: [String: Any] = ["msg": failure.english]
            if let message = failure.message, let data = try? JSONEncoder().encode(message), let object = try? JSONSerialization.jsonObject(with: data) { said["msg_i18n"] = object }
            out["failure"] = said
        }
        if let engine { out["engine"] = engine }
        return out
    }

    private static func evidence(_ job: Job) -> [String: Any] {
        evidence(kind: job.kind, status: job.status, failure: job.failure, lines: job.lastLines, engine: job.usesEngine)
    }

    // MARK: Runs

    /// A game closed: how its run ended is read from its log. While its launcher still sends the save to the cloud there is no ending yet, so
    /// it is asked again a few times.
    private func runEnded(key: String) {
        guard let model, let game = model.games.first(where: { PlayLog.key(for: $0) == key }), !model.snapshotMode else { return }
        if notice == game.id { notice = nil }
        runs[game.id] = nil
        let closed = Date.now
        Task {
            for wait in [1, 4, 15, 40] {
                try? await Task.sleep(for: .seconds(wait))
                guard !model.playLog.isRunning(game) else { return }   // started again
                guard let answer = await ask([game.folder, "--run"]) else { return }
                if answer.state == "nothing" { continue }
                await readCard(game)
                guard answer.isProblem, Self.isOf(answer, runClosed: closed) else { return }
                runs[game.id] = answer
                if Self.isWorthANotice(answer) { notice = game.id }
                return
            }
        }
    }

    /// Whether an answer is about the run that just closed: the log it read ends then. The app of another engine writes its log elsewhere, and
    /// the last run of HorizonNative's app of the same game, days ago, is not told as this one.
    nonisolated static func isOf(_ answer: Diagnosis, runClosed closed: Date) -> Bool {
        CompatibilityText.moment(answer.ended).map { $0 > closed.addingTimeInterval(-180) } ?? false
    }

    /// A game the player closed by force is not told back to them; its Details still says it.
    nonisolated static func isWorthANotice(_ answer: Diagnosis) -> Bool { answer.isProblem && answer.rule != "run_forced" }

    /// Details opened: the card as it is now, and why the last run ended badly when it did.
    func refresh(_ game: Game) async {
        guard let model, !model.snapshotMode, game.isBuildable else { return }
        await readCard(game)
        guard let last = card(for: game)?.here?.lastRun, !model.playLog.isRunning(game) else { return }
        if last.outcome == "quit" { if runs[game.id]?.ended != last.ended { runs[game.id] = nil } }
        else if runs[game.id]?.ended != last.ended, let answer = await ask([game.folder, "--run"]) { runs[game.id] = answer.isProblem ? answer : nil }
    }

    private func readCard(_ game: Game) async {
        guard let model, let engine = model.engine else { return }
        let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: ["compatibility", game.folder, "--json"], directory: engine,
                                                 environment: model.toolEnvironment, timeout: 120)
        guard result.status == 0, let card = try? JSONDecoder.snakeCase.decode(GameCompatibility.self, from: result.stdout) else { return }
        cards[game.id] = card
    }

    /// Nil when the tool gave no answer: an engine folder older than `diagnose`. The failure's own message then stays, as before.
    private func ask(_ arguments: [String]) async -> Diagnosis? {
        guard let model, let engine = model.engine else { return nil }
        let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: ["diagnose", "--json"] + arguments, directory: engine,
                                                 environment: model.toolEnvironment, timeout: 120)
        guard result.status == 0 else { return nil }
        return try? JSONDecoder.snakeCase.decode(Diagnosis.self, from: result.stdout)
    }

    /// studio/tools/snapshots.swift: answers read from a file.
    func loadSnapshot(job: Job?, game: Game, jobAnswer: Diagnosis?, runAnswer: Diagnosis?, notice shown: Bool) {
        if let job, let jobAnswer { jobs[job.id] = jobAnswer }
        gameJobs[game.id] = jobAnswer
        runs[game.id] = runAnswer
        notice = shown && runAnswer != nil ? game.id : nil
    }
}
