import SwiftUI

/// What the window shows with no game to show: reading the library, a library that could not be read, or no games yet.
/// With no games it offers Add Games and the few checks this Mac needs before a first build.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    let size: CGSize

    var body: some View {
        let margin = StudioStyle.margin(for: size.width)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !model.hasScanned || (model.isScanning && model.games.isEmpty) {
                    HStack(spacing: 14) {
                        ProgressView().controlSize(.small)
                        Text("Reading your library…").font(.system(size: 17))
                    }
                    .padding(.top, 40)
                } else {
                    header
                    if let failure = model.scanFailure {
                        LibraryProblem(message: failure)
                    } else if !model.scanErrors.isEmpty {
                        LibraryProblem(message: String(localized: "Some folders could not be read: \(model.scanErrors.count). The first one says: \(model.scanErrors[0].message)"))
                    }
                    HStack(spacing: 12) {
                        Button { model.chooseLibraryFolder(selectsGames: true) } label: { Label("Add Games…", systemImage: "plus") }
                            .buttonStyle(PrimaryPillStyle())
                            .keyboardShortcut(.defaultAction)
                            .disabled(model.engine == nil)
                        if !model.libraryFolders.isEmpty {
                            Button("Read Again") { model.rescan() }
                                .buttonStyle(SecondaryPillStyle())
                        }
                    }
                    RequirementsSummary()
                        .frame(maxWidth: 720, alignment: .leading)
                }
            }
            .padding(.horizontal, margin)
            .padding(.top, 48)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { model.refreshPrerequisites() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your games, on this Mac")
                .font(.system(size: StudioStyle.heroTitleSize(for: size.width) * 0.7, weight: .heavy))
                .tracking(-2)
                .accessibilityAddTraits(.isHeader)
            Text(model.libraryFolders.isEmpty
                 ? "Add the folder that holds your game files (NSP, XCI, NSZ, a dump folder or a Switch 2 NUP), or drop it on this window. AetherNX shows where each file goes before it moves anything."
                 : "No games were found in your library folders. Add the folder that holds them, or drop it on this window.")
                .font(.system(size: 16))
                .foregroundStyle(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 640, alignment: .leading)
        }
    }
}

private struct LibraryProblem: View {
    let message: String
    var body: some View {
        Label { Text(verbatim: message).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        }
        .padding(14)
        .background(StudioStyle.secondaryFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The checks a first build needs, each with its state in words and the one thing that fixes it: the engine folder, this
/// Mac's tools (MacPrerequisites), and — once the engine is there — the engine's own `doctor` report.
struct RequirementsSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Before the first build").font(.system(size: 17, weight: .semibold))
                Spacer()
                if model.isCheckingSetup { ProgressView().controlSize(.small) }
                Button("Check Again") {
                    model.refreshPrerequisites()
                    if model.engine != nil { model.runSetupCheck() }
                }
                .disabled(model.isCheckingSetup)
            }
            RequirementRow(ok: model.engine != nil, title: Text("AetherNX engine"),
                           detail: model.engine.map { Text(verbatim: $0.path(percentEncoded: false)) } ?? Text("Not found. Download it, or choose the folder you already have.")) {
                if model.engine == nil {
                    Button("Download") { model.downloadEngine() }.disabled(model.isJobBusy)
                    Button("Choose…") { model.chooseEngineFolder() }
                }
            }
            ForEach(model.prerequisites) { check in
                RequirementRow(ok: check.ok, title: Text(verbatim: check.name),
                               detail: Text(verbatim: check.ok ? check.detail : (CheckGuide.why(check.key) ?? check.fix))) {
                    if !check.ok, let install = check.install, let title = CheckGuide.actionTitle(install) {
                        Button(title) { model.installPrerequisite(check) }.disabled(model.isJobBusy)
                    }
                }
            }
            if let report = model.setupReport {
                ForEach(report.checks.filter { !$0.ok && $0.required }) { check in
                    RequirementRow(ok: false, title: Text(verbatim: check.name), detail: Text(verbatim: CheckGuide.why(check.key) ?? check.fix)) {
                        if let install = check.install, let title = CheckGuide.actionTitle(install) {
                            Button(title) { model.installPrerequisite(check) }.disabled(model.isJobBusy)
                        }
                    }
                }
                if report.checks.allSatisfy({ $0.ok || !$0.required }) {
                    RequirementRow(ok: true, title: Text("Build tools"), detail: Text("Every required tool is in place.")) { EmptyView() }
                }
            } else if let error = model.setupError {
                RequirementRow(ok: false, title: Text("Build tools"), detail: Text(verbatim: error)) { EmptyView() }
            }
        }
        .padding(18)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task { if model.engine != nil, model.setupReport == nil { model.runSetupCheck() } }
    }
}

struct RequirementRow<Actions: View>: View {
    let ok: Bool
    let title: Text
    let detail: Text
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                title.font(.system(size: 14, weight: .semibold))
                detail.font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            actions()
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(ok ? Text("Ready") : Text("Needs attention"))
    }
}
