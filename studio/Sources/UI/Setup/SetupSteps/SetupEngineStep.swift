import SwiftUI

/// Step 3: the engine, and what this Mac needs before a first build. Download and Choose Folder… are the Library pane's own; the checks are
/// those of the empty window's requirements. The other engines are those of Settings › Engines, with the same states and Install: none is
/// needed now, since a game whose recommended engine this Mac lacks gets it when it is prepared. Continue never waits for a download: it
/// goes on in the header's badge.
struct SetupEngineStep: View {
    @Environment(AppModel.self) private var model
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate
    @Environment(\.setupFirstVisit) private var firstVisit
    /// One sheen on the Recommended badge, once the card has arrived (the first time the step is seen).
    @State private var sheen = 0
    /// The list of the other engines is open.
    @State private var showsOthers = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(title: Text("The engine"),
                         text: Text("The engine turns a game into an app. AetherNX downloads it into ~/AetherNX, or uses a copy you already have; Updates keeps it current."))
            engineCard
                .entrance(2)
            if !otherEngines.isEmpty {
                othersCard
                    .entrance(3)
            }
            checks
                .entrance(otherEngines.isEmpty ? 3 : 4)
        }
        .task {
            model.refreshPrerequisites()
            if model.engine != nil {
                model.engines.load(engine: model.engine)
                if model.setupReport == nil { model.runSetupCheck() }
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled, firstVisit, gate.level == .full { sheen += 1 }
        }
        .onChange(of: model.engine) { _, engine in
            if engine != nil { model.runSetupCheck() }
        }
    }

    /// The engines AetherNX downloads besides the built-in one, as Settings › Engines lists them.
    private var otherEngines: [EngineRecord] {
        model.engines.records.filter { !$0.isBuiltIn && $0.isDownloadable }
    }

    private var engineJob: Job? {
        guard let job = model.job, job.isRunning, job.gameID == nil, model.engine == nil else { return nil }
        return job
    }

    private var engineCard: some View {
        let ready = model.engine != nil
        return SetupCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        if ready {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .transition(.drawOn(gate.level == .full))
                        } else if let job = engineJob {
                            if let fraction = job.fraction {
                                ProgressView(value: fraction).progressViewStyle(.circular).controlSize(.small)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        } else {
                            Image(systemName: "cube.transparent")
                                .foregroundStyle(skin.secondaryText)
                        }
                    }
                    .font(.system(size: 24, weight: .semibold))
                    .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(verbatim: "HorizonNative").font(.system(size: 15, weight: .semibold))
                            Text("Recommended")
                                .font(.system(size: 10, weight: .bold))
                                .textCase(.uppercase)
                                .foregroundStyle(skin.accentLabel)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(skin.accent, in: Capsule())
                                .shimmerOnce(trigger: sheen, cornerRadius: 10)
                        }
                        if let engine = model.engine {
                            Text(verbatim: [engine.path(percentEncoded: false), model.engineVersion].compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 12))
                                .foregroundStyle(skin.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else if let job = engineJob {
                            HStack(spacing: 6) {
                                Text(verbatim: job.title)
                                if let fraction = job.fraction {
                                    Text(verbatim: fraction.formatted(.percent.precision(.fractionLength(0))))
                                        .monospacedDigit()
                                        .contentTransition(.numericText(value: fraction))
                                }
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(skin.secondaryText)
                        } else {
                            Text("Built in: it makes Mac apps of Switch and Switch 2 games, and iPhone and iPad apps of Switch games.")
                                .font(.system(size: 12))
                                .foregroundStyle(skin.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !ready, let failure = model.engineFailure(nil) {
                    SetupRow(state: .attention, title: Text(verbatim: failure)) { EmptyView() }
                }
                if !ready {
                    HStack(spacing: 8) {
                        if let job = engineJob {
                            Button("Stop") { job.cancel() }
                                .buttonStyle(SetupSmallButtonStyle())
                        } else {
                            Button("Download") { model.downloadEngine() }
                                .buttonStyle(SetupSmallButtonStyle(prominent: true))
                                .disabled(model.isJobBusy)
                            Button("Choose Folder…") { model.chooseEngineFolder() }
                                .buttonStyle(SetupSmallButtonStyle())
                        }
                    }
                }
            }
        }
        .keyframeAnimator(initialValue: 0.0, trigger: gate.level == .full && ready) { card, lift in   // Motion reduced or off: no lift
            card.offset(y: -lift)
        } keyframes: { _ in
            // The card lifts a little and settles as the engine arrives
            KeyframeTrack {
                SpringKeyframe(ready ? 4 : 0, duration: 0.2)
                SpringKeyframe(0, duration: 0.35)
            }
        }
        .animation(gate.animation(.smooth(duration: 0.35)), value: ready)
        .animation(gate.animation(.smooth(duration: 0.25)), value: engineJob == nil)
    }

    /// The other engines: how one is chosen and fetched, how many are on this Mac, and, opened, each with its state and Install.
    private var othersCard: some View {
        let installed = otherEngines.filter(\.isInstalled)
        return SetupCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Other engines").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("\(installed.count) of \(otherEngines.count) on this Mac")
                        .font(.system(size: 12))
                        .foregroundStyle(skin.secondaryText)
                        .monospacedDigit()
                }
                Text("For each game version AetherNX recommends the engine with the best recorded verification, and HorizonNative on a tie. When a game needs an engine this Mac does not have, preparing it downloads the engine from its official repository, checks it and installs it first. Nothing needs installing now.")
                    .font(.system(size: 12))
                    .foregroundStyle(skin.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    withAnimation(gate.animation(.smooth(duration: 0.3))) { showsOthers.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .rotationEffect(.degrees(showsOthers ? 90 : 0))
                            .accessibilityHidden(true)
                        if showsOthers { Text("Hide the engines") } else { Text("Show the engines") }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(SetupSmallButtonStyle())
                .accessibilityValue(showsOthers ? Text("Shown") : Text("Hidden"))
                if showsOthers {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(otherEngines) { otherEngine($0) }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private func otherEngine(_ record: EngineRecord) -> some View {
        let job = model.engineJob(record.id)
        return HStack(spacing: 12) {
            SetupStateIcon(state: job != nil ? .working : record.isUsable ? .ok : .off)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: record.name).font(.system(size: 13, weight: .semibold))
                    Text(verbatim: EngineWords.statusTitle(record)).font(.system(size: 11)).foregroundStyle(skin.secondaryText)
                }
                Text(verbatim: [EngineWords.role(record), EngineWords.platforms(record), record.license].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(skin.secondaryText)
                if (record.gamesCount ?? 0) > 1 { EngineGamesButton(record: record) }
                if let job, let fraction = job.fraction {
                    ProgressView(value: fraction).controlSize(.small)
                }
                if let failure = model.engineFailure(record.id) {
                    Text(verbatim: failure).font(.system(size: 11)).foregroundStyle(skin.text).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if job != nil {
                Button("Stop") { job?.cancel() }
                    .buttonStyle(SetupSmallButtonStyle())
            } else if !record.isInstalled {
                Button {
                    model.installEngine(record.id)
                } label: {
                    if let size = record.download?.size { Text("Install (\(EngineWords.size(size)))") } else { Text("Install") }
                }
                .buttonStyle(SetupSmallButtonStyle())
                .disabled(!model.canStartJob)
            }
        }
    }

    /// This Mac's tools, then the engine's own check once it is there.
    private var checks: some View {
        SetupCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("This Mac").font(.system(size: 13, weight: .semibold)).foregroundStyle(skin.secondaryText)
                    Spacer()
                    Button("Check Again") {
                        model.refreshPrerequisites()
                        if model.engine != nil { model.runSetupCheck() }
                    }
                    .buttonStyle(SetupSmallButtonStyle())
                    .disabled(model.isCheckingSetup)
                }
                if model.prerequisites.isEmpty {
                    SetupRow(state: .working, title: Text("Checking this Mac…")) { EmptyView() }
                }
                ForEach(model.prerequisites) { check in
                    SetupRow(state: check.ok ? .ok : .attention, title: Text(verbatim: check.name),
                             detail: Text(verbatim: check.ok ? check.detail : (CheckGuide.why(check.key) ?? check.fix))) {
                        if !check.ok, let install = check.install, let title = CheckGuide.actionTitle(install) {
                            Button(title) { model.installPrerequisite(check) }
                                .buttonStyle(SetupSmallButtonStyle())
                                .disabled(model.isJobBusy)
                        }
                    }
                }
                if model.engine != nil {
                    if model.isCheckingSetup && model.setupReport == nil {
                        SetupRow(state: .working, title: Text("Build tools")) { EmptyView() }
                    } else if let report = model.setupReport {
                        ForEach(report.checks.filter { !$0.ok && $0.required }) { check in
                            SetupRow(state: .attention, title: Text(verbatim: check.name), detail: Text(verbatim: CheckGuide.why(check.key) ?? check.fix)) {
                                if let install = check.install, let title = CheckGuide.actionTitle(install) {
                                    Button(title) { model.installPrerequisite(check) }
                                        .buttonStyle(SetupSmallButtonStyle())
                                        .disabled(model.isJobBusy)
                                }
                            }
                        }
                        if report.checks.allSatisfy({ $0.ok || !$0.required }) {
                            SetupRow(state: .ok, title: Text("Build tools"), detail: Text("Every required tool is in place.")) { EmptyView() }
                        }
                    } else if let error = model.setupError {
                        SetupRow(state: .attention, title: Text("Build tools"), detail: Text(verbatim: error)) { EmptyView() }
                    }
                }
            }
        }
        .animation(gate.animation(.smooth(duration: 0.3)), value: model.prerequisites.map(\.ok))
    }
}
