import ActivityKit
import UIKit

// The job's Live Activity (docs/companion.md, Live Activities and widgets): started when a job starts while the link is up, updated with each word
// of the Mac, and ended when the job ends. Updates come from the app while it runs, and during the short grace time iOS gives an app that leaves
// the front; there is no push server, so nothing updates it after that, and the stale date tells the Lock Screen so.

@MainActor
final class JobActivityController {
    private var activity: Activity<JobActivityAttributes>?
    private var jobID: String?
    private var waiting: JobActivityState?
    private var isSending = false
    /// Whether the app is at the front, as the scene says (LinkLifecycle): an activity starts only from there. UIApplication's own state lags
    /// behind the scene when the app launches, so it is not asked.
    var inForeground = false

    /// An activity of an earlier run of the app (iOS quit it while the job ran) is not followed by this one: it goes, and the job gets a new one
    /// once the Mac speaks. One that ended by itself keeps its time on the Lock Screen.
    init() {
        let left = Activity<JobActivityAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        guard !left.isEmpty else { return }
        Task { for activity in left { await activity.end(nil, dismissalPolicy: .immediate) } }
    }

    /// The link's job changed (nil: it was dropped). A person with Live Activities off gets none, and no word about it.
    func jobChanged(_ job: BuildProgress?, device: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard let job else {
            end(dismissal: .immediate, state: nil)
            return
        }
        let state = JobActivityState.make(from: job, device: job.isInstall ? device : nil, stageText: LinkText.stage)
        if activity != nil, jobID != job.id {
            end(dismissal: .immediate, state: nil)   // another job: the old one goes before the new one starts
        }
        if activity == nil {
            // An activity starts only from the front (ActivityKit's rule); a job that starts behind the app waits for the next word while it runs
            guard state.outcome == .running, inForeground else { return }
            start(job, state: state)
        } else if state.outcome.isEnded {
            end(dismissal: .after(Date().addingTimeInterval(JobFreshness.lingerAfterEnd)), state: state)
        } else {
            update(state)
        }
    }

    private func start(_ job: BuildProgress, state: JobActivityState) {
        let attributes = JobActivityAttributes(titleId: job.titleId ?? "", gameName: job.game ?? LinkText.jobTitle(job))
        do {
            activity = try Activity.request(attributes: attributes, content: content(state), pushType: nil)
            jobID = job.id
        } catch {
            activity = nil   // iOS refused (the limit of activities, or them being off): the app shows nothing more of it
        }
    }

    private func update(_ state: JobActivityState) {
        waiting = state
        guard !isSending else { return }   // one update at a time and in order, the last word only: a late one would show an older percentage
        isSending = true
        Task {
            while let next = waiting, let activity {
                waiting = nil
                await activity.update(content(next))
                try? await Task.sleep(for: .seconds(1))
            }
            isSending = false
        }
    }

    private func end(dismissal: ActivityUIDismissalPolicy, state: JobActivityState?) {
        guard let activity else { return }
        self.activity = nil
        jobID = nil
        waiting = nil
        let content = state.map(content)
        Task { await activity.end(content, dismissalPolicy: dismissal) }
    }

    /// A running job's content goes stale after the stale window from its last word; an ended one never does.
    private func content(_ state: JobActivityState) -> ActivityContent<JobActivityState> {
        ActivityContent(state: state, staleDate: state.outcome.isEnded ? nil : JobFreshness.staleDate(after: state.updatedAt),
                        relevanceScore: state.outcome.isEnded ? 0 : 1)
    }
}
