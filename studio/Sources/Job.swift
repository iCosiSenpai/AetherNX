import Foundation
import Observation

/// One running command: a build, an unpack, a download. Builds report their progress as JSON lines (docs/frontends.md).
@MainActor
@Observable
final class Job: Identifiable {
    enum State: Equatable {
        case running, succeeded, failed, cancelled

        func summary(for title: String) -> String {
            switch self {
            case .running: String(localized: "\(title)…")
            case .succeeded: String(localized: "\(title): done.")
            case .failed: String(localized: "\(title): stopped with an error.")
            case .cancelled: String(localized: "\(title): stopped.")
            }
        }
    }

    /// A stage that ended: its name and what it said, as the build script gives them with their codes, and how long it took.
    struct FinishedStage: Identifiable, Equatable {
        var id: Int { index }
        let index: Int
        let name: ToolLine
        let seconds: Double
        let ok: Bool
        let summary: ToolLine
        /// The stage finished without what it makes (`stage_end` with `warn`: a pipeline archive that failed, so the app has none).
        var warn = false

        /// The stage in the player's words.
        var title: String { StageGuide.title(for: name) }
    }

    let id = UUID()
    let title: String
    let gameID: Game.ID?
    let target: BuildTarget?
    /// The engine this job installs, checks or removes (Settings › Engines shows its progress on that engine's row), or installs first for a build.
    var engineID: String?
    /// One line said before anything is downloaded: the engine a build installs first, where from and how large (Activity shows it under the title).
    var notice: String?
    /// How many runs of stages the job's events give: 2 for a build that installs its engine first (the install's stages, then the build's, whose
    /// counter starts again), else 1. The overall progress spans them.
    var phaseCount = 1
    /// The command prints one JSON document (`engines verify`, `engines uninstall`): its lines are kept for the caller, not written to the log.
    @ObservationIgnored var keepsOutput = false
    @ObservationIgnored private(set) var output: [String] = []
    let started = Date()
    var state: State = .running
    private(set) var stageIndex = 0
    private(set) var stageCount = 0
    /// Which run of stages the events are in (0 first): a stage whose number goes back after the last one ended starts the next.
    private(set) var phase = 0
    /// The finished stages of the earlier runs, so each finished stage keeps its own number.
    private var phaseOffset = 0
    private var stageEnded = false
    /// The current stage and step as the script names them, with their codes (`name_i18n`, `step_i18n`).
    private(set) var stage = ToolLine("")
    private(set) var step = ToolLine("")
    var stageName: String { stage.english }
    var stepName: String { step.english }
    private(set) var stageFraction: Double?
    private(set) var eta: Double?
    /// The current count, when the step counts something (`progress`: done of total, in `unit`; `est`: the total is an estimate).
    private(set) var count: (done: Double, total: Double?, unit: String, estimated: Bool)?
    /// The script's last message, with its code when it gave one.
    private(set) var last = ToolLine("")
    var lastMessage: String { last.text }
    /// When the current stage started, for its own timer.
    private(set) var stageStarted = Date()
    private(set) var finishedStages: [FinishedStage] = []
    private(set) var ended: Date?
    /// Starts the same job again (a build, an install), for the card of one that failed.
    @ObservationIgnored var retry: (@MainActor () -> Void)?
    /// Why the job stopped: the script's last `[RED] ` message (with its code), else what the app says.
    var failure: ToolLine?
    var failureMessage: String? {
        get { failure?.text }
        set { failure = newValue.map { ToolLine($0) } }
    }
    /// Stages that ended well but without their result (the build still works, with less): shown with the finished job.
    private(set) var warnings: [String] = []
    private var cancelRequested = false
    @ObservationIgnored var runner: CommandRunner?
    /// What the job was, for the diagnosis of one that fails (State/Diagnosis.swift): set when it starts, with the engine it runs.
    @ObservationIgnored var kind = JobKind.other
    @ObservationIgnored var usesEngine: String?
    /// The exit status, once it ended.
    @ObservationIgnored private(set) var status: Int32?
    /// The last lines it wrote for the log, for the same diagnosis.
    @ObservationIgnored private(set) var lastLines: [String] = []
    @ObservationIgnored private var lastErrorLines: [String] = []

    init(title: String, gameID: Game.ID?, target: BuildTarget?) {
        self.title = title
        self.gameID = gameID
        self.target = target
    }

    var isRunning: Bool { state == .running }

    /// Overall progress from the stage counter, over every run of stages the job expects; nil while it is unknown.
    var fraction: Double? {
        guard stageCount > 0, stageIndex > 0 else { return nil }
        let done = Double(stageIndex - 1) + (stageFraction ?? 0)
        let inPhase = min(max(done / Double(stageCount), 0), 1)
        let phases = Double(max(phaseCount, phase + 1))
        return min((Double(phase) + inPhase) / phases, 1)
    }

    func cancel() {
        guard isRunning else { return }
        cancelRequested = true
        runner?.interrupt()
    }

    /// Keeps a text of the activity log among the job's last lines (a message can hold several: a tool's own last lines).
    func keep(_ text: String) {
        lastLines += text.split(separator: "\n").map(String.init)
        if lastLines.count > 200 { lastLines.removeFirst(lastLines.count - 200) }
    }

    /// Reads one output line; returns the text for the activity log, or nil for a progress event.
    func handle(line: String, isError: Bool) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if isError {
            // The tool's error with its code (AETHERNX_JSON_ERRORS=1: {"ev": "error", "msg", "msg_i18n"}), after its `aethernx: …` line
            if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
               let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], event["ev"] as? String == "error" {
                failure = ToolLine(event, "msg")
                return nil
            }
            lastErrorLines.append(trimmed)
            if lastErrorLines.count > 20 { lastErrorLines.removeFirst() }
            return trimmed
        }
        if keepsOutput {
            output.append(line)
            return nil
        }
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let kind = event["ev"] as? String else {
            last = ToolLine(trimmed)
            return trimmed
        }
        switch kind {
        case "stage":
            // The engine's install ended and the build's stages start again from 1 (`build --engine auto`, docs/engines.md)
            if let k = event["k"] as? Int, stageIndex > 0, stageEnded, k <= stageIndex {
                phaseOffset += stageCount
                phase += 1
            }
            stageEnded = false
            stageIndex = event["k"] as? Int ?? stageIndex
            stageCount = event["n"] as? Int ?? stageCount
            stage = ToolLine(event, "name")
            step = ToolLine(event, "step")
            stageFraction = 0
            eta = nil
            count = nil
            stageStarted = Date()
            return String(localized: "Step \(stageIndex) of \(stageCount): \(StageGuide.title(for: stage))")
        case "step":
            step = ToolLine(event, "step")
            stageFraction = 0
            return nil
        case "progress":
            stageFraction = event["frac"] as? Double   // null: the work cannot be counted, drawn as indeterminate
            eta = event["eta"] as? Double
            if event["step"] is String { step = ToolLine(event, "step") }
            if let done = Self.number(event["done"]) {
                count = (done, Self.number(event["total"]), event["unit"] as? String ?? "", event["est"] as? Bool ?? false)
            } else {
                count = nil
            }
            return nil
        case "stage_end":
            stageFraction = 1
            stageEnded = true
            let name = event["name"] is String ? ToolLine(event, "name") : stage
            let seconds = (event["elapsed"] as? Double) ?? (event["elapsed"] as? Int).map(Double.init) ?? Date().timeIntervalSince(stageStarted)
            let index = (event["k"] as? Int ?? stageIndex) + phaseOffset
            finishedStages.removeAll { $0.index == index }
            let warn = event["warn"] as? Bool ?? false
            let summary = ToolLine(event, "summary")
            finishedStages.append(FinishedStage(index: index, name: name, seconds: seconds, ok: event["ok"] as? Bool ?? true,
                                                summary: summary, warn: warn))
            if warn { warnings.append(String(localized: "\(StageGuide.title(for: name)) finished without what it makes: \(summary.text)")) }
            // The log is a transcript of what the tools wrote: their English
            if !summary.english.isEmpty { return "  \(name.english): \(summary.english)" }
            return nil
        case "say":
            let message = event["msg"] as? String ?? ""
            let clean = message.replacingOccurrences(of: #"^\[[0-9:]+\] "#, with: "", options: .regularExpression)
            // The code says the text after the time and the [RED] prefix
            let coded = ToolMessage(json: event["msg_i18n"])
            if clean.hasPrefix("[RED] ") { failure = ToolLine(String(clean.dropFirst(6)), coded) }
            // An engine that marks its errors with a severity in place of the [RED] prefix (nxkit's nxb: `severity: "error"`)
            else if event["severity"] as? String == "error" { failure = ToolLine(clean, coded) }
            last = ToolLine(clean.hasPrefix("[RED] ") ? String(clean.dropFirst(6)) : clean, coded)
            return clean
        case "shaders_stale":
            return String(localized: "Shaders changed since the last build: rebuilding them.")
        default:
            return nil   // an event this app does not show (game: what was packed, for a front end that lists it); every message comes as say
        }
    }

    /// A JSON number as Double, whether it came as an integer or not.
    private static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        return nil
    }

    func finish(status: Int32) {
        runner = nil
        self.status = status
        ended = Date()
        if cancelRequested || status == 130 {
            state = .cancelled
        } else if status == 0 {
            state = .succeeded
            failure = nil
        } else {
            state = .failed
            if failure == nil {
                failure = ToolLine(lastErrorLines.last { !$0.hasPrefix("Traceback") && !$0.hasPrefix("File ") }
                                   ?? String(localized: "Exit code \(status)"))
            }
        }
    }
}
