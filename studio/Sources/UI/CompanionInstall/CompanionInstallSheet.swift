import AppKit
import SwiftUI

/// The guided install of AetherNX Companion on an iPhone or iPad, for a person with a free Apple Account and no developer program. One step
/// per screen, animated between them. Each step checks itself from `./aethernx companion status --json` (read only), so a step a person has
/// done is skipped and a step that waits says what is missing. The install itself runs the CLI's `companion install`, with its real progress.
struct CompanionInstallSheet: View {
    /// The pictures of the snapshot tool: a status it is given and the step it shows (nothing runs). Nil for the app.
    var preview: CompanionStatusReport?
    var previewStep: CompanionStep?
    var previewFailure: CompanionFailure?
    @Environment(AppModel.self) private var model
    @Environment(MotionGate.self) private var gate
    @Environment(\.studioPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.companionLink) private var linkOn = false
    /// The team that signs, the one setting of Settings › iPhone & iPad: asked here when this Mac has several and none is chosen.
    @AppStorage(Pref.signingTeam) private var signingTeam = ""
    /// The pictures' own; the app's is AppModel's, which goes on when this sheet closes.
    @State private var previewRun = CompanionInstallRun()
    /// This sheet showed a pairing code: it ends with the sheet.
    @State private var showedCode = false
    /// The step the person looks at when it is not the one the guide is on (Back), nil for the current one.
    @State private var viewing: CompanionStep?
    /// Whether the person said they trusted the developer on the device: no status item can read that.
    @State private var trustConfirmed = false
    /// The steps of this walk (CompanionGuide.walk): what the first look found to do, and stays listed when it is done.
    @State private var walk: [CompanionStep] = []

    private var run: CompanionInstallRun { preview == nil ? model.companionInstall : previewRun }

    private var plan: CompanionGuidePlan {
        CompanionGuide.plan(run.report, pairedPhone: !model.companion.phones.isEmpty, trustConfirmed: trustConfirmed)
    }

    private var steps: [CompanionStep] { walk.isEmpty ? plan.steps : walk }

    private var shown: CompanionStep { viewing ?? previewStep ?? plan.current }

    var body: some View {
        let plan = plan
        VStack(spacing: 0) {
            header(plan)
            MotionStack(key: shown, alignment: .top) { step in
                ScrollView {
                    VStack(spacing: 0) {
                        if run.report != nil || preview != nil { CompanionScene(step: step, progress: run.fraction, installing: run.isRunning) }
                        VStack(alignment: .leading, spacing: 18) {
                            statusNote
                            if run.report != nil || preview != nil { page(step, plan: plan) }
                        }
                        .padding(.horizontal, 32)
                        .padding(.vertical, 22)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .scrollIndicators(.automatic)
            }
            footer(plan)
        }
        .frame(width: 680, height: 680)
        .background(palette.window)
        .task {
            if let preview {
                run.preview(preview, failure: previewFailure)
                return
            }
            run.forgetLast()
            if !model.devices.hasLoaded { model.devices.refresh(engine: model.engine) }   // the teams, for the install's choice
            if !run.isRunning { await run.check(engine: model.engine) }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                // a gentle poll: only while the sheet is seen, the install is not running, and a step the status reads still waits. The plan as
                // it is now (self's): the body's own is the one of the moment the sheet opened, which never finishes
                guard gate.windowShows, CompanionGuide.keepsChecking(self.plan, installing: run.isRunning) else { continue }
                await run.check(engine: model.engine)
            }
        }
        .onDisappear { if showedCode { model.companion.endPairing() } }
        .onChange(of: plan.current) { _, _ in viewing = nil }
        .onChange(of: run.report != nil, initial: true) { _, known in if known { walk = CompanionGuide.walk(walk, plan: self.plan) } }
        .onChange(of: plan.steps) { _, _ in if run.report != nil { walk = CompanionGuide.walk(walk, plan: self.plan) } }
        .onAppear { viewing = previewStep }
    }

    // MARK: The header: the title and the steps, a tick for each one done

    private func header(_ plan: CompanionGuidePlan) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(palette.accent)
                    .frame(width: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Install AetherNX Companion").font(palette.titleFont).foregroundStyle(palette.ink).accessibilityAddTraits(.isHeader)
                    Text(verbatim: progressLine(plan)).font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 14)
            HStack(spacing: 6) {
                ForEach(steps) { step in
                    Capsule()
                        .fill(step == shown ? palette.accent : plan.skipped.contains(step) ? palette.ok : palette.separator)
                        .frame(height: 5)
                        .animation(gate.animation(.smooth(duration: 0.35)), value: shown)
                }
            }
            .padding(.horizontal, 32)
            .accessibilityHidden(true)
            Rectangle().fill(palette.separator).frame(height: 1).padding(.top, 14).accessibilityHidden(true)
        }
    }

    private func progressLine(_ plan: CompanionGuidePlan) -> String {
        if run.report == nil { return " " }   // not known yet: the line keeps its height
        if plan.isFinished { return String(localized: "All done") }
        let number = (steps.firstIndex(of: shown) ?? 0) + 1
        let total = steps.count
        return String(localized: "Step \(number) of \(total)")
    }

    // MARK: The footer: Back, Stop while an install runs, and the one action of the step

    private func footer(_ plan: CompanionGuidePlan) -> some View {
        SheetFooter {
            if let index = steps.firstIndex(of: shown), index > 0, shown != .done, !run.isRunning {
                Button("Back") { viewing = steps[index - 1] }
            }
            if run.isRunning {
                Button("Stop", role: .destructive) { run.stop() }
                    .help(Text("Stops the install. What was signed stays on this Mac; nothing is left on the device."))
            }
            Spacer()
            if shown != .done {
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            primary(plan)
        }
    }

    @ViewBuilder
    private func primary(_ plan: CompanionGuidePlan) -> some View {
        if shown == .done {
            Button("Done") { dismiss() }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        } else if run.isRunning {
            EmptyView()   // Stop, beside: nothing else goes on meanwhile
        } else if shown == .install, plan.current == .install {
            Button(isFailure ? "Try Again" : "Install") { run.install(engine: model.engine, device: run.report?.device?.udid, team: model.devices.selectedTeam) }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!CompanionGuide.canInstall(plan, hasReport: run.report != nil) || needsTeam)
        } else if shown == .trust, plan.current == .trust {
            Button("I Trusted the Developer") { trustConfirmed = true }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        } else if shown == plan.current {
            if !shown.checkKeys.isEmpty {   // the pairing is seen as it happens: there is nothing to check
                Button("Check Again") { Task { await run.check(engine: model.engine) } }
                    .buttonStyle(StudioProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(run.isChecking || model.engine == nil)
            }
        } else if let index = steps.firstIndex(of: shown), index + 1 < steps.count {
            Button("Continue") { viewing = steps[index + 1] == plan.current ? nil : steps[index + 1] }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }

    private var isFailure: Bool {
        if case .failed = run.phase { return true }
        return false
    }

    /// Several teams on this Mac and none chosen: the install cannot tell which signs.
    private var needsTeam: Bool { model.devices.teams.count > 1 && model.devices.selectedTeam == nil }

    // MARK: The pages

    /// What the status itself has to say: that it is being read the first time, or why it could not be.
    @ViewBuilder
    private var statusNote: some View {
        if preview == nil {
            if model.engine == nil {
                PreferenceNote(.warning, "The engine folder is not set: choose or download it in Settings › Library.")
            } else if let problem = run.statusProblem {
                PreferenceNote(.warning, verbatim: Redaction.redact(problem))
            } else if run.report == nil {
                PreferenceNote(.working, "Checking this Mac…")
            }
        }
    }

    @ViewBuilder
    private func page(_ step: CompanionStep, plan: CompanionGuidePlan) -> some View {
        switch step {
        case .xcode: xcodePage(plan)
        case .account: accountPage(plan)
        case .connect: connectPage(plan)
        case .developerMode: developerModePage(plan)
        case .install: installPage(plan)
        case .trust: trustPage()
        case .pair: pairPage(plan)
        case .done: donePage()
        }
    }

    private func xcodePage(_ plan: CompanionGuidePlan) -> some View {
        StepPage(title: "Install Xcode and its iOS platform", text: "Xcode is free from the Mac App Store. Open it once: it finishes its first setup and asks you to accept its license. If the iOS platform is missing, choose Xcode › Settings › Components and press Get next to iOS.", palette: palette) {
            BlockerList(blockers: plan.blockers, palette: palette)
            Button("Open Xcode") { openXcode() }.buttonStyle(StudioControlButtonStyle())
        }
    }

    private func accountPage(_ plan: CompanionGuidePlan) -> some View {
        StepPage(title: "Sign in to Xcode with your Apple Account", text: "In Xcode, choose Xcode › Settings › Apple Accounts. Press Sign In… (or +) and sign in with your Apple Account. Apple may ask for the code shown on your other devices (two-factor). Xcode then lists your name as a Personal Team: that is the free account this guide uses.", palette: palette) {
            BlockerList(blockers: plan.blockers, palette: palette)
            Button("Open Xcode") { openXcode() }.buttonStyle(StudioControlButtonStyle())
            FreeAccountNote(palette: palette)
            IPANote(palette: palette)
        }
    }

    private func connectPage(_ plan: CompanionGuidePlan) -> some View {
        StepPage(title: "Connect the iPhone or iPad with a cable", text: "Plug it into this Mac, unlock it, and when it asks Trust This Computer, tap Trust and enter its passcode.", palette: palette) {
            if let device = run.report?.device {
                Text(verbatim: device.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
            }
            BlockerList(blockers: plan.blockers, palette: palette)
        }
    }

    private func developerModePage(_ plan: CompanionGuidePlan) -> some View {
        StepPage(title: "Turn on Developer Mode", text: "On the iPhone or iPad, open Settings › Privacy & Security, scroll to the bottom to Security, tap Developer Mode and turn it on. The device restarts. After the restart, unlock it, confirm that you want Developer Mode on and enter its passcode. The row appears only after the device has been connected to this Mac.", palette: palette) {
            BlockerList(blockers: plan.blockers, palette: palette)
        }
    }

    private func installPage(_ plan: CompanionGuidePlan) -> some View {
        StepPage(title: "Install it on the device", text: "This Mac builds AetherNX Companion for your iPhone or iPad and signs it with your Apple Account, then installs it. The first time it takes a few minutes. Keep the device unlocked.", palette: palette) {
            if model.devices.teams.count > 1 {
                LabeledContent {
                    Picker("Team", selection: $signingTeam) {
                        Text("Choose a team").tag("")
                        ForEach(model.devices.teams) { team in Text(verbatim: "\(team.name) (\(team.id))").tag(team.id) }
                        if !signingTeam.isEmpty, !model.devices.teams.contains(where: { $0.id == signingTeam }) { Text(verbatim: signingTeam).tag(signingTeam) }
                    }
                    .labelsHidden()
                    .fixedSize()
                } label: {
                    Text("Team").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
                }
                .disabled(run.isRunning)
                if needsTeam { PreferenceNote(.warning, "Choose the team that signs the apps.") }
            }
            if run.isRunning || !run.said.isEmpty {
                InstallProgressView(run: run, palette: palette)
            }
            if case .failed(let kind) = run.phase {
                FailureView(kind: kind, palette: palette)
                IPANote(palette: palette)
            }
            if case .stopped = run.phase {
                Text("The install was stopped. Press Install to start it again.").font(.system(size: 13)).foregroundStyle(palette.secondary)
            }
        }
    }

    private func trustPage() -> some View {
        StepPage(title: "Trust the developer on the iPhone or iPad", text: "The first time, the iPhone stops at Untrusted Developer. That is expected. Open Settings › General › VPN & Device Management, tap your name under Developer App, tap Trust and confirm. The iPhone checks the developer over the internet, so it must be online. It keeps trusting you as long as an app you signed is on it.", palette: palette) { EmptyView() }
    }

    private func pairPage(_ plan: CompanionGuidePlan) -> some View {
        let host = model.companion
        return StepPage(title: "Open it and pair it with this Mac", text: "Open AetherNX Companion on the iPhone or iPad. Allow Local Network when it asks, then pair with this Mac: the code shown here is read by its camera, or you can type it.", palette: palette) {
            Toggle(isOn: Binding(get: { linkOn }, set: { on in linkOn = on; host.setOn(on) })) {
                Text("Live link with AetherNX Companion").font(.system(size: 13, weight: .semibold))
            }
            .toggleStyle(.switch)
            if linkOn, host.state == .listening {
                if let code = host.pairingCode {
                    CompanionPairingCode(code: code, link: host.pairingLink, framed: false)
                } else {
                    Button("Show a Code") { showedCode = true; host.beginPairing() }.buttonStyle(StudioControlButtonStyle())
                }
            }
            if !host.phones.isEmpty {
                Text("\(host.phones.count) paired").font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
        }
    }

    private func donePage() -> some View {
        let installed = run.report?.companion
        let free = installed?.teamKind != "paid"
        return StepPage(title: "AetherNX Companion is on your iPhone or iPad",
                        text: free ? "It is signed with your free Apple Account, so it works for 7 days. Renew it from Settings › Companion: the same install again, with no steps."
                            : "It is signed with your developer team, so it works for a year. Install it again from Settings › Companion after an update.", palette: palette) {
            if let until = installed?.expires, let date = ISO8601DateFormatter().date(from: until) {
                Label { Text("Works until \(date.formatted(date: .long, time: .omitted)).") } icon: { Image(systemName: "calendar.badge.clock") }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.ink)
            }
            if free { FreeAccountNote(palette: palette) }
        }
    }

    private func openXcode() {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") ?? URL(filePath: "/Applications/Xcode.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }
}

// MARK: The parts of a page

/// A step's title, its words, and its picture and controls: one column, large, calm.
private struct StepPage<Content: View>: View {
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    let palette: StudioPalette
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(palette.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 14)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What is missing on the step, from the status: each reason with its fix, in the person's language.
private struct BlockerList: View {
    let blockers: [CompanionCheck]
    let palette: StudioPalette

    var body: some View {
        if !blockers.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(blockers, id: \.key) { check in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: check.state == "unknown" ? "questionmark.circle" : "exclamationmark.circle")
                            .foregroundStyle(check.state == "unknown" ? palette.secondary : palette.warning)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: check.reasonLine.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
                            if let fix = check.fixLine {
                                Text(verbatim: fix.text).font(.system(size: 12)).foregroundStyle(palette.secondary)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).fill(palette.surface))
        }
    }
}

/// The install's live part: the stage, its step, devicectl's bar, and the last things the install said.
private struct InstallProgressView: View {
    let run: CompanionInstallRun
    let palette: StudioPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !run.stage.isEmpty {
                Text(verbatim: run.stage).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
            }
            if !run.step.isEmpty {
                Text(verbatim: run.step).font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
            if let fraction = run.fraction {
                ProgressView(value: fraction).tint(palette.accent)
            } else if run.isRunning {
                ProgressView().controlSize(.small)
            }
            ForEach(Array(run.said.suffix(4).enumerated()), id: \.offset) { _, line in
                Text(verbatim: line.text).font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What a failed install means and the action that fixes it (the failure kinds of device_install.FAILURES).
private struct FailureView: View {
    let kind: CompanionFailure
    let palette: StudioPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: kind.why).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.problem)
            Text(verbatim: kind.fix).font(.system(size: 13)).foregroundStyle(palette.ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).fill(palette.surface))
    }
}

/// "What a free account means": the limits Apple sets on a free Apple Account, and the official page.
private struct FreeAccountNote: View {
    let palette: StudioPalette

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text("A free Apple Account signs an app for 7 days. Up to 3 apps can be installed on each device, and 10 App IDs can be registered in 7 days. After 7 days the app stops opening until it is signed again: renew it from Settings › Companion.")
                    .font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                Link("Apple: compare membership options", destination: URL(string: "https://developer.apple.com/support/compare-memberships/")!)
                    .font(.system(size: 12))
            }
            .padding(.top, 6)
        } label: {
            Text("What a free account means").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
        }
    }
}

/// "No signing on this Mac? Use the IPA": the sideloading tools sign an unsigned IPA with the person's own account. Only their official pages.
private struct IPANote: View {
    let palette: StudioPalette

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text("Without Xcode, an unsigned IPA of the Companion can be installed with a sideloading tool that signs it with your own Apple Account: SideStore or AltStore. Their own guides explain each step.")
                    .font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Link("SideStore", destination: URL(string: "https://docs.sidestore.io/")!)
                    Link("AltStore", destination: URL(string: "https://altstore.io/")!)
                }
                .font(.system(size: 12))
            }
            .padding(.top, 6)
        } label: {
            Text("No signing on this Mac? Use the IPA").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
        }
    }
}
