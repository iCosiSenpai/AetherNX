import SwiftUI

extension View {
    /// The launch notice of an update: a small banner at the bottom of the window, once per new finding (`Pref.seenUpdates`),
    /// with Details (Settings › Updates) and Later. It never blocks the window, never shows while a sheet or an alert of the
    /// window is open, and never in the session of the first run. Above it, after an update that added steps to the setup, the
    /// offer to go through them (Set Up Now, or Later for good): never forced.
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
/// Updates page did. A check the person starts later shows its result in Settings › Updates, not here.
private struct UpdateNoticeModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(MotionGate.self) private var gate
    @AppStorage(Pref.setupCompleted) private var setupCompleted = false
    @AppStorage(Pref.setupVersion) private var setupVersion = 0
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
        let offer = offersNewSteps
        content
            .overlay(alignment: .bottom) {
                VStack(spacing: RunNotice.spacing) {
                    if offer {
                        UpdateNoticeBanner(text: String(localized: "New in setup: engines, a keys file, a builds folder and themes."),
                                           symbol: "sparkles", primary: Text("Set Up Now"),
                                           primaryHint: Text("Opens the setup at its first new step"), details: setUpNow,
                                           laterHint: Text("Hides this offer; Help › Setup Assistant… still opens the setup"), later: model.declineNewSetupSteps)
                            .transition(bannerTransition)
                    }
                    if let text {
                        UpdateNoticeBanner(text: text, details: details, later: later)
                            .transition(bannerTransition)
                    }
                    RunNotice()   // a game that closed because of an error (UI/Trust/DiagnosisCard.swift)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .animation(gate.animation(.easeOut(duration: 0.25), reduced: .easeInOut(duration: 0.15)), value: text != nil)
            .animation(gate.animation(.easeOut(duration: 0.25), reduced: .easeInOut(duration: 0.15)), value: offer)
            .onAppear { start() }
            .onChange(of: updates.lastChecked) { _, _ in
                guard awaitsLaunchCheck else { return }
                awaitsLaunchCheck = false
                launchFindings = model.updates.findings
            }
    }

    /// The app's Motion setting, Reduce Motion and the rest (MotionGate): a slide at full motion, a fade when reduced, nothing when off.
    private var bannerTransition: AnyTransition {
        gate.level == .full ? .move(edge: .bottom).combined(with: .opacity) : .opacity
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
              setupCompleted, !isFirstRunSession, model.setup == nil,
              presentation.sheet == nil, model.gatherRequest == nil, model.companion.request == nil,
              model.confirmation == nil, model.errorMessage == nil,
              !updates.isInstalling, !model.isUpdatingEngine else { return nil }
        return UpdateFinding.summary(updates)
    }

    /// Set up with the steps this version added: an install that went through an earlier setup, at a launch after it, with the window free.
    private var offersNewSteps: Bool {
        setupCompleted && !isFirstRunSession && setupVersion < SetupFlow.version && model.setup == nil && presentation.sheet == nil
            && model.gatherRequest == nil && model.companion.request == nil && model.confirmation == nil && model.errorMessage == nil
    }

    private func setUpNow() {
        withAnimation(gate.animation(.smooth(duration: 0.4))) { model.runNewSetupSteps() }
    }

    private func details() {
        model.dismissUpdateNotice()
        presentation.openSettings(.updates)
    }

    private func later() {
        model.dismissUpdateNotice()
    }
}

/// The banner itself: what is new, Details and Later. It takes no keyboard shortcut (Return still plays the selected game);
/// with Full Keyboard Access its buttons are reached with Tab. VoiceOver hears it once when it appears.
private struct UpdateNoticeBanner: View {
    let text: String
    var symbol = "arrow.down.circle.fill"
    var primary = Text("Details")
    var primaryHint = Text("Opens Settings at Updates")
    let details: () -> Void
    var laterHint = Text("Hides this notice until something newer is out")
    let later: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.paletteAccent)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.system(size: 14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(action: details) { primary }
                    .buttonStyle(StudioControlButtonStyle())
                    .accessibilityHint(primaryHint)
                Button("Later", action: later)
                    .buttonStyle(StudioControlButtonStyle())
                    .accessibilityHint(laterHint)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .foregroundStyle(.paletteInk)
        .background(.paletteSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.6 : 0.15), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Update notice"))
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}
