import Foundation
import Observation

/// The guide's two commands, run as the CLI runs them: `./aethernx companion status --json` (read only: it checks, it signs nothing) and
/// `./aethernx companion install --progress json`, whose events (scripts/device_install.py Report) say what it is doing. One per sheet or pane.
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

    /// Reads the status once. A check already running is not repeated: the sheet polls gently, and a slow Xcode check must not pile up.
    func check(engine: URL?) async {
        guard !isChecking, !Library.isReadOnly, let engine else { return }
        isChecking = true
        defer { isChecking = false }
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

    /// The install of the Companion on the device named (its UDID), or on the only one connected when none is named.
    func install(engine: URL?, device: String?) {
        guard phase != .running, !Library.isReadOnly, let engine else { return }
        var arguments = ["companion", "install", "--progress", "json"]
        if let device, !device.isEmpty { arguments += ["--device", device] }
        let runner = CommandRunner(executable: engine.appending(path: "aethernx"), arguments: arguments, directory: engine)
        self.runner = runner
        phase = .running
        stopping = false
        stage = ""; step = ""; fraction = nil; said = []
        do {
            try runner.start(onLine: { [weak self] line, _ in self?.event(line) }, onExit: { [weak self] status in self?.ended(status) })
        } catch {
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
            stage = object["name"] as? String ?? ""
            step = ""; fraction = nil
        case "step":
            step = object["step"] as? String ?? ""
        case "progress":
            if let frac = object["frac"] as? Double { fraction = frac }
        case "stage_end":
            fraction = nil
        case "say":
            let text = ToolLine(object, "msg")
            if !text.english.isEmpty { said.append(text) }
        case "failure":
            phase = .failed(CompanionFailure(kind: object["kind"] as? String ?? ""))
        default:
            break
        }
    }

    private func ended(_ status: Int32) {
        runner = nil
        fraction = nil
        if phase == .running { phase = stopping ? .stopped : (status == 0 ? .succeeded : .failed(.other)) }
    }
}
