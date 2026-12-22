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
    @AppStorage(Pref.seenUpdates) private var seen = ""
    @State private var started = false
    /// The launch check was still running when the window appeared: its result is taken when it ends.
    @State private var awaitsLaunchCheck = false
    /// What the launch check found; nil until it ended, or when there was no check at launch.
    @State private var launchFindings: String?
    /// This launch showed the first-run disclosure: the notice waits for the next launch.
    @State private var isFirstRunSession = false
    /// The Companion installed from this Mac whose signature ends soon, or has ended (CompanionExpiry).
    @State private var expiry: CompanionExpiry?
    @AppStorage(CompanionExpiry.dismissedKey) private var expiryDismissed = ""
    /// The notices lie outside the theme's palette (StudioRootView): the theme on screen gives them its colours, as RunNotice takes them.
    @AppStorage(StudioTheme.key) private var storedTheme: String?

    func body(content: Content) -> some View {
        let updates = model.updates
        let text = notice(updates), expiring = windowIsFree && expiry?.ends != expiryDismissed ? expiry : nil
        content
            .overlay(alignment: .bottom) {
                VStack(spacing: RunNotice.spacing) {
                    if let expiring {
                        UpdateNoticeBanner(text: expiring.text(now: Date()), symbol: "iphone.gen3.badge.exclamationmark", primary: Text("Renew"),
                                           primaryHint: Text("Opens Settings at Companion"),
                                           details: { expiryDismissed = expiring.ends; presentation.openSettings(.companion) },
                                           laterHint: Text("Hides this notice until the next install"), later: { expiryDismissed = expiring.ends })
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
                .studioPalette(StudioPalette.of(StudioTheme.effective(storedTheme)))
            }
            .animation(gate.animation(.easeOut(duration: 0.25), reduced: .easeInOut(duration: 0.15)), value: text != nil)
            .animation(gate.animation(.easeOut(duration: 0.25), reduced: .easeInOut(duration: 0.15)), value: expiring)
            .onAppear { start() }
            // Read again once an install ended (a renewal), and when AetherNX comes to the front: it can stay open for days
            .task(id: model.companionInstall.isRunning) { if !model.companionInstall.isRunning { expiry = await CompanionExpiry.look(engine: model.engine) } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { expiry = await CompanionExpiry.look(engine: model.engine) }
            }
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

    /// Nothing else speaks to the person now: no setup, no sheet, no question.
    private var windowIsFree: Bool {
        setupCompleted && !isFirstRunSession && model.setup == nil && presentation.sheet == nil && model.gatherRequest == nil
            && model.companion.request == nil && model.confirmation == nil && model.errorMessage == nil
    }

    private func notice(_ updates: UpdateCenter) -> String? {
        guard let found = launchFindings, !found.isEmpty, found == updates.findings, found != seen,
              windowIsFree, !updates.isInstalling, !model.isUpdatingEngine else { return nil }
        return UpdateFinding.summary(updates)
    }

    private func details() {
        model.dismissUpdateNotice()
        presentation.openSettings(.updates)
    }

    private func later() {
        model.dismissUpdateNotice()
    }
}

/// The Companion this Mac installed with a free Apple Account, when its signature ends within two days or has ended (a free account's lasts
/// seven). Read from the record of its last install (scripts/companion_install.py, RECORD), without running any tool.
struct CompanionExpiry: Equatable, Sendable {
    /// The device it is on, and the end of its signature as the record writes it: also what says which install a Later was for.
    let device: String
    let ends: String
    let date: Date

    /// The notice put away: the end of the signature it was about (no dot: @AppStorage reads one as a key path).
    static let dismissedKey = "companionExpirySeen"
    static let warning: TimeInterval = 2 * 24 * 3600
    /// An install long gone is not worth a notice: the person has stopped using it.
    static let forgotten: TimeInterval = 14 * 24 * 3600

    static func look(engine: URL?) async -> CompanionExpiry? {
        guard let engine, !Library.isReadOnly else { return nil }
        let file = engine.appending(path: "build/companion-device/install.json")
        return await Task.detached(priority: .utility) { (try? Data(contentsOf: file)).flatMap { read($0, now: Date()) } }.value
    }

    /// The record's install when it is time to say so, else nil: a paid team's (a year), one with days left, one long ended, or no date.
    static func read(_ data: Data, now: Date) -> CompanionExpiry? {
        struct Record: Decodable { var deviceName: String?; var expires: String?; var teamKind: String? }
        guard let record = try? JSONDecoder.snakeCase.decode(Record.self, from: data), record.teamKind != "paid", let ends = record.expires,
              let date = ISO8601DateFormatter().date(from: ends) else { return nil }
        let left = date.timeIntervalSince(now)
        guard left <= warning, left > -forgotten else { return nil }
        return CompanionExpiry(device: record.deviceName ?? "iPhone", ends: ends, date: date)
    }

    func text(now: Date) -> String {
        date > now ? String(localized: "AetherNX Companion on \(device) stops opening on \(date.formatted(date: .long, time: .shortened)): renew it before then.")
            : String(localized: "AetherNX Companion on \(device) no longer opens: its free signature has ended. Renew it.")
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
    @Environment(\.studioPalette) private var palette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(palette.radius, 4), style: .continuous)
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
        .background {   // a theme's surface can let the page through: its window's colour under it keeps the words readable
            shape.fill(palette.window)
            shape.fill(palette.surface)
        }
        .overlay(shape.strokeBorder(contrast == .increased ? palette.ink.opacity(0.6) : palette.surfaceStroke, lineWidth: 1))
        .compositingGroup()   // one shadow, of the whole notice
        .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Update notice"))
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}
