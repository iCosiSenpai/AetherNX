import ActivityKit

// The fixed part of a job's Live Activity. Compiled into the app (which starts and updates the activity, App/JobActivity.swift) and into the widget
// extension (which draws it, Widgets/JobLiveActivity.swift): the two must agree on it, so it lives here once.

struct JobActivityAttributes: ActivityAttributes {
    typealias ContentState = JobActivityState

    /// The game's title ID, upper case; empty for a job of no game. The cover is read from the shared container by it, when it is there.
    var titleId: String
    /// The game's name as the library has it, or the Mac's words for a job of no game.
    var gameName: String
}
