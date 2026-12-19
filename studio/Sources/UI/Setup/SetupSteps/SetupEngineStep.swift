import SwiftUI

/// Step 3: the engine, and what this Mac needs before a first build. Download and Choose Folder… are the Library pane's own; the checks are
/// those of the empty window's requirements. Continue never waits for the download: it goes on in the header's badge.
struct SetupEngineStep: View {
    @Environment(AppModel.self) private var model
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate
    @Environment(\.setupFirstVisit) private var firstVisit
    /// One sheen on the Recommended badge, once the card has arrived (the first time the step is seen).
    @State private var sheen = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(title: Text("The engine"),
                         text: Text("The engine turns a game into an app. AetherNX downloads it into ~/AetherNX, or uses a copy you already have; Updates keeps it current."))
            engineCard
                .entrance(2)
            ForEach(Array(otherEngines.enumerated()), id: \.element.id) { index, record in
                otherEngine(record)
                    .entrance(3 + index)
            }
            checks
                .entrance(3 + otherEngines.count)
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

    /// The engines Studio can build with besides the built-in one (nxkit, when the engine folder lists it).
    private var otherEngines: [EngineRecord] {
        model.engines.records.filter { $0.build != nil && !$0.isBuiltIn }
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
        .keyframeAnimator(initialValue: 0.0, trigger: ready) { card, lift in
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

    private func otherEngine(_ record: EngineRecord) -> some View {
        SetupCard(padding: 12) {
            HStack(spacing: 12) {
                SetupStateIcon(state: record.isUsable ? .ok : .off)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: record.name).font(.system(size: 14, weight: .semibold))
                    Text(verbatim: "\(EngineWords.role(record.role)) · \(EngineWords.status(record.status))")
                        .font(.system(size: 12))
                        .foregroundStyle(skin.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !record.isUsable, let get = record.get, let url = URL(string: get) {
                    Link(destination: url) { Text("Releases") }
                        .font(.system(size: 12, weight: .semibold))
                }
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
