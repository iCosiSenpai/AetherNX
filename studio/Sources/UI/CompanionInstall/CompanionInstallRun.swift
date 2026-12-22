import Foundation
import Observation

/// The guide's two commands, run as the CLI runs them: `./aethernx companion status --json` (read only: it checks, it signs nothing) and
/// `./aethernx companion install --progress json`, whose events (scripts/device_install.py Report) say what it is doing. The app has one
/// (AppModel.companionInstall), which the guide and Settings › Companion both show: an install goes on when the view that started it closes, is
/// never started twice, and quitting stops it.
@MainActor
@Observable
final class CompanionInstallRun {
    enum Phase: Equatable {
        case idle, running, succeeded, stopped
        case failed(CompanionFailure)
    }

    private(set) var report: CompanionStatusReport?
    private(set) var statusProblem: String?
    private(set) var isChecking = false
    private(set) var phase: Phase = .idle
    private(set) var stage = ""
    private(set) var step = ""
    /// 0 to 1 of the stage in progress (devicectl's own percentage), nil while it is unknown.
    private(set) var fraction: Double?
    /// The messages the install said, in order, each with its code for the person's language.
    private(set) var said: [ToolLine] = []
    @ObservationIgnored private var runner: CommandRunner?
    @ObservationIgnored private var stopping = false
    /// The tool's own error, on its standard error: why it stopped before Xcode ran (no team chosen among several, no device).
    @ObservationIgnored private var toolError: ToolLine?
    @ObservationIgnored private var checksAgain = false

    var isRunning: Bool { phase == .running }

    /// Reads the status once. A check already running is not repeated: the sheet polls gently, and a slow Xcode check must not pile up. `after`
    /// an install, one that was running says how it was before: it is made again.
    func check(engine: URL?, after install: Bool = false) async {
        guard !Library.isReadOnly, let engine else { return }
        guard !isChecking else {
            if install { checksAgain = true }
            return
        }
        isChecking = true
        defer { isChecking = false }
        repeat {
            checksAgain = false
            await readStatus(engine)
        } while checksAgain
    }

    private func readStatus(_ engine: URL) async {
        let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: ["companion", "status", "--json"],
                                                 directory: engine, timeout: 150)
        // status exits 1 while something is missing, and still prints its report
        if let decoded = try? JSONDecoder.snakeCase.decode(CompanionStatusReport.self, from: result.stdout) {
            report = decoded
            statusProblem = nil
        } else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last.map(String.init)
            statusProblem = detail ?? String(localized: "The status could not be read (exit code \(result.status)).")
        }
    }

    /// The command: the device named (its UDID), or the only one connected when none is, and the team that signs, as Settings › iPhone & iPad
    /// has it. With no team named, the tool takes the only one on this Mac, and refuses to choose among several.
    nonisolated static func arguments(device: String?, team: String?) -> [String] {
        ["companion", "install", "--progress", "json"] + (device.flatMap { $0.isEmpty ? nil : ["--device", $0] } ?? [])
            + (team.flatMap { $0.isEmpty ? nil : ["--team", $0] } ?? [])
    }

    /// The install of the Companion; once it ended well, the status is read again. A renewal names no `team`: the tool signs with the one that
    /// signed the app before (another team's would be a second app beside it), and `otherwise` is the one to use when it cannot tell.
    func install(engine: URL?, device: String?, team: String?, otherwise: String? = nil) {
        guard !isRunning, !Library.isReadOnly, let engine else { return }
        let runner = CommandRunner(executable: engine.appending(path: "aethernx"), arguments: Self.arguments(device: device, team: team), directory: engine,
                                   environment: ["AETHERNX_JSON_ERRORS": "1"])
        self.runner = runner
        phase = .running
        stopping = false
        stage = ""; step = ""; fraction = nil; said = []; toolError = nil
        // As a job (AppModel.startJob): no App Nap, and the Mac stays awake unless Settings › Building says no
        let awake = ProcessInfo.processInfo.beginActivity(options: UserDefaults.standard.bool(forKey: Pref.keepsAwake) ? .userInitiated : .userInitiatedAllowingIdleSystemSleep,
                                                          reason: "AetherNX Companion install")
        do {
            try runner.start(onLine: { [weak self] line, isError in
                if isError { self?.erred(line) } else { self?.event(line) }
            }, onExit: { [weak self] status in
                ProcessInfo.processInfo.endActivity(awake)
                guard let self else { return }
                ended(status)
                if case .failed = phase, team == nil, let otherwise, toolError?.message?.code == "install.several_teams" {
                    install(engine: engine, device: device, team: otherwise)
                    return
                }
                if phase == .succeeded { Task { await self.check(engine: engine, after: true) } }
            })
        } catch {
            ProcessInfo.processInfo.endActivity(awake)
            self.runner = nil
            phase = .failed(.other)
            said = [ToolLine(String(localized: "The install could not start: \(error.localizedDescription)"))]
        }
    }

    /// A person's Stop: the install is interrupted as a front end's cancel does (docs/frontends.md), and the phase says so.
    func stop() {
        guard phase == .running else { return }
        stopping = true
        runner?.interrupt()
    }

    /// The guide opened again: how an earlier install ended is not said as if it were this one's.
    func forgetLast() {
        guard !isRunning else { return }
        phase = .idle
        said = []
    }

    /// The pictures of the snapshot tool: a status it is given and, when a failure is shown, its kind; no command runs.
    func preview(_ report: CompanionStatusReport?, failure: CompanionFailure? = nil) {
        self.report = report
        if let failure { phase = .failed(failure) }
    }

    private func event(_ line: String) {
        guard line.hasPrefix("{"), let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let kind = object["ev"] as? String else { return }
        switch kind {
        case "stage":
            stage = ToolLine(object, "name").text
            step = ""; fraction = nil
        case "step":
            step = ToolLine(object, "step").text
        case "progress":
            if let frac = object["frac"] as? Double { fraction = frac }
        case "stage_end":
            fraction = nil
        case "say":
            let text = ToolLine(object, "msg")
            if !text.english.isEmpty { said.append(text) }
        case "failure" where !stopping:
            phase = .failed(CompanionFailure(kind: object["kind"] as? String ?? ""))
        default:
            break
        }
    }

    /// A line of the standard error: the tool's error, with its code when it gives one (docs/frontends.md, Messages in the player's language).
    private func erred(_ line: String) {
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("{"), let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], object["ev"] as? String == "error" {
            toolError = ToolLine(object, "msg")
        } else if text.hasPrefix("aethernx: ") {
            toolError = ToolLine(String(text.dropFirst("aethernx: ".count)))
        }
    }

    private func ended(_ status: Int32) {
        runner = nil
        fraction = nil
        guard phase == .running else { return }
        phase = stopping ? .stopped : (status == 0 ? .succeeded : .failed(.other))
        if case .failed = phase, let toolError { said.append(toolError) }
    }
}
