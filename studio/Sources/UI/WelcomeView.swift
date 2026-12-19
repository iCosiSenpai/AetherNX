import SwiftUI

/// How a theme dresses its empty state: the title's type, the accent of the one button, the colour of the text. The content is the same in
/// every theme (reading the library, a problem, Add Games, the requirements), so each empty state already looks like its theme.
struct WelcomeStyle {
    var titleFont: Font
    var titleTracking: CGFloat = -1
    var accent: Color
    var accentLabel: Color = .white
    var text: Color = .primary
    var buttonRadius: CGFloat = 999
}

/// What the window shows with no game to show: reading the library, a library that could not be read, or no games yet.
/// With no games it offers Add Games and the few checks this Mac needs before a first build. A theme puts it in its own frame.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    let style: WelcomeStyle

    var body: some View {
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
                        Button { model.chooseLibraryFolder(selectsGames: true) } label: {
                            Label("Add Games…", systemImage: "plus")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(style.accentLabel)
                                .padding(.horizontal, 22)
                                .frame(minHeight: 46)
                                .background(RoundedRectangle(cornerRadius: min(style.buttonRadius, 23), style: .continuous).fill(style.accent))
                                .contentShape(RoundedRectangle(cornerRadius: min(style.buttonRadius, 23), style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.engine == nil)
                        if !model.libraryFolders.isEmpty {
                            Button("Read Library Again") { model.rescan() }
                                .controlSize(.large)
                        }
                    }
                    RequirementsSummary()
                        .frame(maxWidth: 720, alignment: .leading)
                }
            }
            .foregroundStyle(style.text)
            .padding(.top, 8)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        .task { model.refreshPrerequisites() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your games, on this Mac")
                .font(style.titleFont)
                .tracking(style.titleTracking)
                .accessibilityAddTraits(.isHeader)
            Text(model.libraryFolders.isEmpty
                 ? "Add the folder that holds your game files (NSP, XCI, NSZ, a dump folder or a Switch 2 NUP), or drop it on this window. AetherNX shows where each file goes before it moves anything."
                 : "No games were found in your library folders. Add the folder that holds them, or drop it on this window.")
                .font(.system(size: 16))
                .opacity(0.8)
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
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The checks a first build needs, each with its state in words and the one thing that fixes it, on a card of its own (the Welcome
/// page); Settings › Requirements shows the same rows in its first group.
struct RequirementsSummary: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Before the first build").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if model.isCheckingSetup { ProgressView().controlSize(.small) }
                Button("Check Again") {
                    model.refreshPrerequisites()
                    if model.engine != nil { model.runSetupCheck() }
                }
                .buttonStyle(StudioControlButtonStyle())
                .controlSize(.small)
                .disabled(model.isCheckingSetup)
            }
            RequirementRows()
                .buttonStyle(StudioControlButtonStyle())
                .controlSize(.small)
        }
        .padding(18)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
        .task { if model.engine != nil, model.setupReport == nil { model.runSetupCheck() } }
    }
}

/// The rows of what a first build needs: the engine folder, this Mac's tools (MacPrerequisites), and — once the engine is there — the
/// engine's own `doctor` report, a check both make listed once.
struct RequirementRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        RequirementRow(ok: model.engine != nil, title: Text("AetherNX engine"),
                       detail: model.engine.map { Text(verbatim: Redaction.redact($0.path(percentEncoded: false))) } ?? Text("Not found. Download it, or choose the folder you already have.")) {
            if model.engine == nil {
                Button("Download") { model.downloadEngine() }.disabled(model.isJobBusy)
                Button("Choose…") { model.chooseEngineFolder() }
            }
        }
        ForEach(model.prerequisites) { check in
            RequirementRow(ok: check.ok, title: Text(verbatim: check.name),
                           detail: Text(verbatim: Redaction.redact(check.ok ? check.detail : (CheckGuide.why(check.key) ?? check.fix)))) {
                if !check.ok, let install = check.install, let title = CheckGuide.actionTitle(install) {
                    Button(title) { model.installPrerequisite(check) }.disabled(model.isJobBusy)
                }
            }
        }
        if let report = model.setupReport {
            ForEach(model.engineOnlyChecks.filter { !$0.ok && $0.required }) { check in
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
            RequirementRow(ok: false, title: Text("Build tools"), detail: Text(verbatim: Redaction.redact(error))) { EmptyView() }
        }
    }
}

/// One requirement: its state by symbol and in words, its name and what fixes it, and the buttons that fix it. VoiceOver reads the words
/// as one element and reaches the buttons on their own.
struct RequirementRow<Actions: View>: View {
    let ok: Bool
    let title: Text
    let detail: Text
    @ViewBuilder var actions: () -> Actions
    @Environment(\.studioPalette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(ok ? palette.ok : palette.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    title.font(.body.weight(.semibold)).foregroundStyle(palette.ink)
                    detail.font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(ok ? Text("Ready") : Text("Needs attention"))
            Spacer(minLength: 12)
            actions()
        }
    }
}
