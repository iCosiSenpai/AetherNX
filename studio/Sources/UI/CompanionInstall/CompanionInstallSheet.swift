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
    @State private var run = CompanionInstallRun()
    /// The step the person looks at when it is not the one the guide is on (Back), nil for the current one.
    @State private var viewing: CompanionStep?
    /// Whether the person said they trusted the developer on the device: no status item can read that.
    @State private var trustConfirmed = false

    private var plan: CompanionGuidePlan {
        CompanionGuide.plan(run.report, pairedPhone: !model.companion.phones.isEmpty, trustConfirmed: trustConfirmed)
    }

    private var shown: CompanionStep { viewing ?? plan.current }

    var body: some View {
        let plan = plan
        VStack(spacing: 0) {
            header(plan)
            MotionStack(key: shown, alignment: .top) { step in
                ScrollView {
                    page(step, plan: plan)
                        .padding(.horizontal, 32)
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .scrollIndicators(.automatic)
            }
            footer(plan)
        }
        .frame(width: 640, height: 620)
        .background(palette.window)
        .task {
            if let preview {
                run.preview(preview, failure: previewFailure)
                return
            }
            await run.check(engine: model.engine)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                // a gentle poll: only while the sheet is seen, the install is not running, and a step still waits
                guard gate.windowShows, run.phase != .running, !plan.isFinished else { continue }
                await run.check(engine: model.engine)
            }
        }
        .onChange(of: run.phase) { _, phase in
            if phase == .succeeded { Task { await run.check(engine: model.engine) } }
        }
        .onChange(of: plan.current) { _, _ in viewing = nil }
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
                ForEach(Array(plan.steps.enumerated()), id: \.element) { index, step in
                    Capsule()
                        .fill(step == shown ? palette.accent : (index < (plan.steps.firstIndex(of: plan.current) ?? 0) ? palette.accent.opacity(0.45) : palette.separator))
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
        if plan.isFinished { return String(localized: "All done") }
        let number = (plan.steps.firstIndex(of: shown) ?? 0) + 1
        let total = plan.steps.count
        return String(localized: "Step \(number) of \(total)")
    }

    // MARK: The footer: Back, Stop while an install runs, and the one action of the step

    private func footer(_ plan: CompanionGuidePlan) -> some View {
        SheetFooter {
            if let index = plan.steps.firstIndex(of: shown), index > 0, !plan.isFinished {
                Button("Back") { viewing = plan.steps[index - 1] }
            }
            if run.phase == .running {
                Button("Stop", role: .destructive) { run.stop() }
                    .help(Text("Stops the install. What was signed stays on this Mac; nothing is left on the device."))
            }
            Spacer()
            Button(plan.isFinished ? "Close" : "Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            primary(plan)
        }
    }

    @ViewBuilder
    private func primary(_ plan: CompanionGuidePlan) -> some View {
        if plan.isFinished {
            Button("Done") { dismiss() }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        } else if shown == .install, plan.current == .install, run.phase != .running {
            Button(isFailure ? "Try Again" : "Install") { run.install(engine: model.engine, device: run.report?.device?.udid) }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!canInstall(plan))
        } else if shown == .trust, plan.current == .trust {
            Button("I Trusted the Developer") { trustConfirmed = true }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        } else if shown == plan.current {
            Button("Check Again") { Task { await run.check(engine: model.engine) } }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(run.isChecking)
        } else if let index = plan.steps.firstIndex(of: shown), index + 1 < plan.steps.count {
            Button("Continue") { viewing = plan.steps[index + 1] == plan.current ? nil : plan.steps[index + 1] }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }

    private var isFailure: Bool {
        if case .failed = run.phase { return true }
        return false
    }

    private func canInstall(_ plan: CompanionGuidePlan) -> Bool {
        // the install needs a device connected (and Developer Mode, and iOS 26): the steps before it say so when they wait
        plan.blockers.isEmpty && run.report != nil
    }

    // MARK: The pages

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
            XcodeWindowArt(highlight: .none).frame(height: 190)
            BlockerList(blockers: plan.blockers, palette: palette)
            Button("Open Xcode") { openXcode() }.buttonStyle(StudioControlButtonStyle())
        }
    }

    private func accountPage(_ plan: CompanionGuidePlan) -> some View {
        StepPage(title: "Sign in to Xcode with your Apple Account", text: "In Xcode, choose Xcode › Settings, then Accounts. Press + and sign in with your Apple Account. Apple may ask for the code shown on your other devices (two-factor). Xcode then lists your name as a Personal Team: that is the free account this guide uses.", palette: palette) {
            XcodeWindowArt(highlight: .accounts).frame(height: 190)
            BlockerList(blockers: plan.blockers, palette: palette)
            HStack(spacing: 10) {
                Button("Open Xcode") { openXcode() }.buttonStyle(StudioControlButtonStyle())
            }
            FreeAccountNote(palette: palette)
        }
    }

    private func connectPage(_ plan: CompanionGuidePlan) -> some View {
        StepPage(title: "Connect the iPhone or iPad with a cable", text: "Plug it into this Mac, unlock it, and when it asks Trust This Computer, tap Trust and enter its passcode.", palette: palette) {
            CableArt().frame(height: 176)
            if let device = run.report?.device {
                Text(verbatim: device.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
            }
            BlockerList(blockers: plan.blockers, palette: palette)
        }
    }

    private func developerModePage(_ plan: CompanionGuidePlan) -> some View {
        StepPage(title: "Turn on Developer Mode", text: "On the iPhone or iPad, open Settings › Privacy & Security, scroll to the bottom to Security, tap Developer Mode and turn it on. It restarts the device. After the restart, unlock it and confirm Turn On with its passcode. The row appears only once a device has been connected to this Mac.", palette: palette) {
            PhoneArt(screen: .developerMode).frame(height: 230).frame(maxWidth: .infinity)
            BlockerList(blockers: plan.blockers, palette: palette)
        }
    }

    private func installPage(_ plan: CompanionGuidePlan) -> some View {
        StepPage(title: "Install it on the device", text: "This Mac builds AetherNX Companion for your iPhone or iPad and signs it with your Apple Account, then installs it. The first time it takes a few minutes. Keep the device unlocked.", palette: palette) {
            BlockerList(blockers: plan.blockers, palette: palette)
            if run.phase == .running || !run.said.isEmpty {
                InstallProgressView(run: run, palette: palette)
            }
            if case .failed(let kind) = run.phase {
                FailureView(kind: kind, palette: palette)
            }
            if case .stopped = run.phase {
                Text("The install was stopped. Press Install to start it again.").font(.system(size: 13)).foregroundStyle(palette.secondary)
            }
        }
    }

    private func trustPage() -> some View {
        StepPage(title: "Trust the developer on the iPhone or iPad", text: "The first time, the iPhone stops at Untrusted Developer. That is expected. Open Settings › General › VPN & Device Management, tap your name under Developer App, tap Trust and confirm. The iPhone checks the developer over the internet, so it must be online. A free account needs this again after 7 days, when you renew.", palette: palette) {
            PhoneArt(screen: .untrusted).frame(height: 230).frame(maxWidth: .infinity)
        }
    }

    private func pairPage(_ plan: CompanionGuidePlan) -> some View {
        let host = model.companion
        return StepPage(title: "Open it and pair it with this Mac", text: "Open AetherNX Companion on the iPhone or iPad. Allow Local Network when it asks, then pair with this Mac: the code shown here is read by its camera, or you can type it.", palette: palette) {
            PhoneArt(screen: .localNetwork).frame(height: 200).frame(maxWidth: .infinity)
            Toggle(isOn: Binding(get: { linkOn }, set: { on in linkOn = on; host.setOn(on) })) {
                Text("Live link with AetherNX Companion").font(.system(size: 13, weight: .semibold))
            }
            .toggleStyle(.switch)
            if linkOn, host.state == .listening {
                if let code = host.pairingCode {
                    CompanionPairingCode(code: code, link: host.pairingLink, framed: false)
                } else {
                    Button("Show a Code") { host.beginPairing() }.buttonStyle(StudioControlButtonStyle())
                }
            }
            if !host.phones.isEmpty {
                Text("\(host.phones.count) paired").font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
        }
    }

    private func donePage() -> some View {
        StepPage(title: "AetherNX Companion is on your iPhone or iPad", text: "It is signed with your free Apple Account, so it works for 7 days. Renew it from Settings › Companion: the same install again, with no steps.", palette: palette) {
            if let until = run.report?.companion?.expires {
                Text(verbatim: String(localized: "Works until \(String(until.prefix(10)))")).font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.ink)
            }
            IPANote(palette: palette)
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
            } else if run.phase == .running {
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
            Text(verbatim: NSLocalizedString(kind.whyKey, comment: "")).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.problem)
            Text(verbatim: NSLocalizedString(kind.fixKey, comment: "")).font(.system(size: 13)).foregroundStyle(palette.ink).fixedSize(horizontal: false, vertical: true)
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
