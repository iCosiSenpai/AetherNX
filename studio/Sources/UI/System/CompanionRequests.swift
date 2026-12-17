import SwiftUI

extension View {
    /// Shows the install a paired phone asked for (`CompanionHost.request`) as an alert: Install, Always Allow <phone>, or
    /// Don't Install. Apply it to the window's root view and to the content of each sheet presented over it: the alert shows
    /// on the innermost of them on screen, never on a view behind an open sheet.
    /// Dock attention and the notification while AetherNX is in the background come from `CompanionHost` itself.
    func studioCompanionRequests() -> some View {
        modifier(InstallRequestAlert())
    }
}

/// The places that can show the request's alert, in the order they appeared: the window's root view first, then each sheet
/// over it. The last one shows it, so the alert moves into a sheet that opens and back to the window when the sheet closes.
@MainActor
@Observable
final class CompanionRequestPlaces {
    static let shared = CompanionRequestPlaces()

    private var places: [UUID] = []

    /// The place that shows the alert now.
    var front: UUID? { places.last }

    /// A place appeared. One already listed keeps its position (a view that appears again does not move above a sheet).
    func enter(_ id: UUID) {
        if !places.contains(id) { places.append(id) }
    }

    func leave(_ id: UUID) {
        places.removeAll { $0 == id }
    }
}

/// The request's alert. Each button records its own answer, and only a button does: dismissing the alert answers nothing by
/// itself (D-L2: the old alert also declined on dismissal, so an Install could be recorded as declined). Esc and ⌘. press
/// the cancel button, Don't Install. A request still unanswered when the alert goes (its window closed, a sheet took over)
/// shows again where the alert can show next.
private struct InstallRequestAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var place = UUID()

    func body(content: Content) -> some View {
        let host = model.companion
        let request = host.request
        let shows = request != nil && CompanionRequestPlaces.shared.front == place
        content
            .alert(request?.title ?? "", isPresented: Binding(get: { shows }, set: { _ in }), presenting: request) { asked in
                Button("Install") { host.approve(asked, always: false) }
                Button("Always Allow \(asked.phone.name)") { host.approve(asked, always: true) }
                Button("Don't Install", role: .cancel) { host.decline(asked) }
            } message: { asked in
                Text(verbatim: asked.message)
            }
            .onAppear { CompanionRequestPlaces.shared.enter(place) }
            .onDisappear { CompanionRequestPlaces.shared.leave(place) }
    }
}
