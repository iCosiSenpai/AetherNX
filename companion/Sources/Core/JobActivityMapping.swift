import Foundation

// The job the phone follows (BuildProgress) as the Live Activity and the shared snapshot keep it. Kept apart from LiveActivity.swift, which the
// widget extension compiles without the link's types.

extension JobActivityState {
    /// The state of a job the phone follows (BuildProgress). `device` is the phone's name for an install, nil for a build; `stageText` gives
    /// the stage in the phone's language.
    static func make(from job: BuildProgress, device: String?, stageText: (ToolLine) -> String) -> JobActivityState {
        let outcome = JobOutcome(rawValue: job.state.rawValue) ?? .running
        let minutes: Int? = job.eta.flatMap { eta in
            guard eta.isFinite, eta >= 60 else { return nil }
            return Int((min(eta, 86_400) / 60).rounded(.up))
        }
        return JobActivityState(
            outcome: outcome,
            kind: job.isInstall ? .install : .build,
            stageIndex: job.stageIndex,
            stageCount: job.stageCount,
            stage: job.stageIndex > 0 ? JobActivityState.short(stageText(job.stage)) : "",
            progress: outcome == .succeeded ? 1 : job.fraction,
            minutesLeft: outcome == .running ? minutes : nil,
            detail: outcome == .failed ? JobActivityState.short(job.failureText ?? "") : "",
            device: job.isInstall ? device : nil,
            updatedAt: job.seen)
    }
}
