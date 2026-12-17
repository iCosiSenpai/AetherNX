import SwiftUI

extension View {
    /// The launch notice of an update: a small banner at the bottom of the window, once per new finding (`Pref.seenUpdates`),
    /// with Details (Preferences → Updates) and Later. It never blocks the window, never shows while a sheet or an alert of the
    /// window is open, and never in the session of the first-run disclosure.
    func studioUpdateNotice() -> some View {
        modifier(UpdateNoticeModifier())
    }
}

/// What an update check found, in one sentence, for the launch notice and the menu bar item.
enum UpdateFinding {
    @MainActor static func summary(_ updates: UpdateCenter) -> String? {
        switch (updates.appRelease, updates.engineUpdateReady) {
        case (let release?, true): String(localized: "AetherNX \(release.version) and an engine update are available")
        case (let release?, false): String(localized: "AetherNX \(release.version) is available")
        case (nil, true): String(localized: "An engine update is available")
        case (nil, false): nil
        }
    }
}

/// Decides when the notice shows. It speaks of what the check at launch found (`UpdateCenter.findings`), and only while that
/// is still what there is to install and the person has not seen it: Later and Details both mark it seen, as leaving the
/// Updates page did. A check the person starts later shows its result in Preferences → Updates, not here.
private struct UpdateNoticeModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Pref.setupCompleted) private var setupCompleted = false
    @AppStorage(Pref.seenUpdates) private var seen = ""
    @State private var started = false
    /// The launch check was still running when the window appeared: its result is taken when it ends.
    @State private var awaitsLaunchCheck = false
    /// What the launch check found; nil until it ended, or when there was no check at launch.
    @State private var launchFindings: String?
    /// This launch showed the first-run disclosure: the notice waits for the next launch.
    @State private var isFirstRunSession = false

    func body(content: Content) -> some View {
        let updates = model.updates
        let text = notice(updates)
        content
            .overlay(alignment: .bottom) {
                if let text {
                    UpdateNoticeBanner(text: text, details: details, later: later)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 24)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.25), value: text != nil)
            .onAppear { start() }
            .onChange(of: updates.lastChecked) { _, _ in
                guard awaitsLaunchCheck else { return }
                awaitsLaunchCheck = false
                launchFindings = model.updates.findings
            }
    }

    private func start() {
        guard !started else { return }
        started = true
        isFirstRunSession = !setupCompleted
        let updates = model.updates
        if updates.isChecking {
            awaitsLaunchCheck = true
        } else if updates.lastChecked != nil {
            launchFindings = updates.findings   // it ended before the window appeared
        }
    }

    private func notice(_ updates: UpdateCenter) -> String? {
        guard let found = launchFindings, !found.isEmpty, found == updates.findings, found != seen,
              setupCompleted, !isFirstRunSession,
              presentation.sheet == nil, model.gatherRequest == nil, model.companion.request == nil,
              model.confirmation == nil, model.errorMessage == nil,
              !updates.isInstalling, !model.isUpdatingEngine else { return nil }
        return UpdateFinding.summary(updates)
    }

    private func details() {
        model.dismissUpdateNotice()
        PreferencesPane.show(.updates)
        openSettings()
    }

    private func later() {
        model.dismissUpdateNotice()
    }
}

/// The banner itself: what is new, Details and Later. It takes no keyboard shortcut (Return still plays the selected game);
/// with Full Keyboard Access its buttons are reached with Tab. VoiceOver hears it once when it appears.
private struct UpdateNoticeBanner: View {
    let text: String
    let details: () -> Void
    let later: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(StudioStyle.brand)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.system(size: 14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Details", action: details)
                    .buttonStyle(BarButtonStyle())
                    .accessibilityHint(Text("Opens Preferences at Updates"))
                Button("Later", action: later)
                    .buttonStyle(BarButtonStyle())
                    .accessibilityHint(Text("Hides this notice until something newer is out"))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(StudioStyle.dock, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(contrast == .increased ? Color.white.opacity(0.5) : StudioStyle.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
        .foregroundStyle(StudioStyle.cinemaText)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Update notice"))
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}
