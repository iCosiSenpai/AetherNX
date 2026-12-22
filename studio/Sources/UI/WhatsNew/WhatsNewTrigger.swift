import SwiftUI

extension View {
    /// Shows What's New when this launch has a release due (AppModel.whatsNewDue) and the window is free for it: no setup, sheet, popover,
    /// alert, request of the companion, job, file work, engine update, install or running game. It waits until then, and is shown once.
    func studioWhatsNew() -> some View {
        modifier(WhatsNewTrigger())
    }
}

private struct WhatsNewTrigger: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation

    func body(content: Content) -> some View {
        content.onChange(of: isFree, initial: true) { _, free in
            guard free, let releases = model.takeWhatsNewDue() else { return }
            presentation.open(.whatsNew(releases))
        }
    }

    /// Nothing due, or the window busy, means not free: the due release waits for the window.
    private var isFree: Bool {
        model.whatsNewDue != nil && model.setup == nil && presentation.sheet == nil && presentation.popover == nil
            && model.gatherRequest == nil && model.companion.request == nil && model.confirmation == nil && model.errorMessage == nil
            && !model.isJobBusy && !model.isFileWorkBusy && !model.playLog.isPlaying && !model.updates.isInstalling && !model.isUpdatingEngine && !model.companionInstall.isRunning
    }
}
