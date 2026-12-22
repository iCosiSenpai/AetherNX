import Foundation

/// A build or an install running on the Mac, as the phone shows it: made from the link's `job` line, then kept current by the events of the build
/// and install scripts, read as AetherNX Studio reads them (docs/frontends.md: `stage`, `step`, `progress`, `stage_end`, `say`).
struct BuildProgress: Equatable, Identifiable, Sendable {
    enum State: String, Sendable {
        case running, succeeded, failed, cancelled
    }

    /// A stage that ended: its name as the script gives it, how long it took and what it said.
    struct Stage: Equatable, Identifiable, Sendable {
        var id: Int { index }
        let index: Int
        let name: String
        let ok: Bool
        let summary: String
        let seconds: Double
    }

    let id: String
    var state: State
    /// install or build, and the build's target (device, mac, ios, ios-slim, xcode).
    var kind: String
    var target: String?
    var titleId: String?
    var game: String?
    /// The job's title in the Mac's own words ("Installing on Alessio's iPhone").
    var title: String
    private(set) var stageIndex = 0
    private(set) var stageCount = 0
    private(set) var stageName = ""
    private(set) var stepName = ""
    /// The codes the scripts give the stage, the step and the failure (`name_i18n`, `step_i18n`, `msg_i18n`, the job line's `messageI18n`), so the
    /// phone shows them in its own language (ToolText.swift).
    private(set) var stageMessage: ToolMessage?
    private(set) var stepMessage: ToolMessage?
    private(set) var failureMessage: ToolMessage?
    private(set) var stageFraction: Double?
    private(set) var eta: Double?
    private(set) var lastMessage = ""
    /// Why it stopped: the Mac's own words when the job line has them, else the script's last `[RED] ` message.
    private(set) var failure: String?
    private(set) var finished: [Stage] = []
    /// When the Mac last said anything about this job, on the phone's clock: the job line or the last event (the stale rule: LiveActivity.swift).
    private(set) var seen = Date()

    /// nil for a line that is no job, or one in a state this build does not know.
    init?(_ line: LinkLine) {
        guard line.link == "job", let id = line.id, let state = line.state.flatMap(State.init(rawValue:)) else { return nil }
        self.id = id
        self.state = state
        kind = line.kind ?? "build"
        target = line.target
        titleId = line.titleId?.uppercased()
        game = line.game
        title = line.title ?? ""
        failure = line.message
        failureMessage = line.messageI18n
    }

    var stage: ToolLine { ToolLine(stageName, stageMessage) }
    var step: ToolLine { ToolLine(stepName, stepMessage) }
    /// Why it stopped, in the phone's language when the code renders, else the Mac's words.
    var failureText: String? { failure.map { ToolText.render($0, failureMessage) } }

    var isRunning: Bool { state == .running }
    var isInstall: Bool { kind == "install" }

    /// Overall progress from the stage counter; nil while it is unknown.
    var fraction: Double? {
        guard stageCount > 0, stageIndex > 0 else { return nil }
        let done = Double(stageIndex - 1) + (stageFraction ?? 0)
        return min(max(done / Double(stageCount), 0), 1)
    }

    /// The same job in a later state: what the events built so far is kept.
    mutating func update(_ line: LinkLine) {
        guard line.link == "job", line.id == id, let state = line.state.flatMap(State.init(rawValue:)) else { return }
        self.state = state
        seen = Date()
        if let title = line.title, !title.isEmpty { self.title = title }
        if let message = line.message, !message.isEmpty {
            failure = message
            failureMessage = line.messageI18n
        }
        if state == .succeeded {
            failure = nil
            failureMessage = nil
            stageFraction = 1
        }
    }

    /// One event of the script. One this build does not know changes nothing.
    mutating func apply(_ event: [String: Any]) {
        seen = Date()
        func number(_ key: String) -> Double? { (event[key] as? NSNumber)?.doubleValue }
        switch event["ev"] as? String {
        case "stage":
            stageIndex = event["k"] as? Int ?? stageIndex
            stageCount = event["n"] as? Int ?? stageCount
            stageName = event["name"] as? String ?? ""
            stageMessage = ToolMessage(json: event["name_i18n"])
            stepName = event["step"] as? String ?? ""
            stepMessage = ToolMessage(json: event["step_i18n"])
            stageFraction = 0
            eta = nil
        case "step":
            stepName = event["step"] as? String ?? ""
            stepMessage = ToolMessage(json: event["step_i18n"])
            stageFraction = 0
        case "progress":
            stageFraction = number("frac")
            eta = number("eta")
            if let step = event["step"] as? String {
                stepName = step
                stepMessage = ToolMessage(json: event["step_i18n"])
            }
        case "stage_end":
            stageFraction = 1
            eta = nil
            let index = event["k"] as? Int ?? stageIndex
            finished.removeAll { $0.index == index }
            finished.append(Stage(index: index, name: event["name"] as? String ?? stageName, ok: event["ok"] as? Bool ?? true,
                                  summary: event["summary"] as? String ?? "", seconds: number("elapsed") ?? 0))
        case "say":
            let message = (event["msg"] as? String ?? "").replacingOccurrences(of: #"^\[[0-9:]+\] "#, with: "", options: .regularExpression)
            if message.hasPrefix("[RED] ") {
                failure = String(message.dropFirst(6))
                failureMessage = ToolMessage(json: event["msg_i18n"])
            }
            lastMessage = message
        default:
            break
        }
    }
}
