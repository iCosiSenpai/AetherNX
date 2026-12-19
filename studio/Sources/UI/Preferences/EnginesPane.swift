import SwiftUI
import UniformTypeIdentifiers

/// Engines: what `aethernx engines --json` reports, grouped by what Studio can do with each (build with it, only detect it, or
/// leave it out), with the reason and how far its claims were checked; and the nxkit install from a release the person downloaded.
struct PreferencesEnginesPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let records = model.engines.records
        Form {
            Section {
                ForEach(records.filter { $0.build != nil }) { EngineRow(record: $0) }
                if let nxkit = model.engines.record("nxkit"), !nxkit.isUsable {
                    Button("Install nxkit from a Downloaded Release…") { chooseRelease() }
                        .disabled(!model.canStartJob)
                    if let get = nxkit.get, let url = URL(string: get) { Link("nxkit releases", destination: url) }
                }
            } header: {
                Text("Engines AetherNX can build with")
            } footer: {
                Text("Automatic keeps the engine of a build that works, else uses the built-in engine, and says why in a game's Details. No engine covers every game.")
            }
            Section {
                ForEach(records.filter { $0.build == nil && $0.verdict != "c" }) { EngineRow(record: $0) }
            } header: {
                Text("Found or studied, not driven by AetherNX")
            }
            Section {
                ForEach(records.filter { $0.verdict == "c" }) { EngineRow(record: $0) }
            } header: {
                Text("Left out")
            }
            if let error = model.engines.error {
                Section { PreferenceNote(.warning, verbatim: Redaction.redact(error)) }
            }
        }
        .task { model.engines.load(engine: model.engine) }
    }

    private func chooseRelease() {
        let panel = StudioPanel.open(message: String(localized: "Choose the nxkit release you downloaded: its folder or ZIP."),
                                     detail: String(localized: "With its SHA256SUMS and SHA256SUMS.sig. AetherNX checks the signature before anything is copied."))
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.folder, .zip]
        StudioPanel.present(panel) { [model] urls in if let url = urls.first { model.installNxkit(from: url) } }
    }
}

private struct EngineRow: View {
    let record: EngineRecord
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // The words as one element; Details stays a control of its own (G29: a combined row swallowed it)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(verbatim: record.name).font(.system(size: 13, weight: .semibold))
                    Text(verbatim: EngineWords.role(record.role)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: EngineWords.status(record.status)).font(.caption).foregroundStyle(record.isUsable ? palette.ok : palette.secondary)
                }
                if let evidence = record.evidence {
                    Text("Checked so far: \(EngineWords.level(evidence.level))").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            // What the engines command says about it, in its own words (English), with its links and commands: copyable, under Details
            if let reason = record.reasonText, !reason.isEmpty {
                DisclosureGroup {
                    Text(verbatim: reason + (record.evidence?.by.map { "\n(\($0))" } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } label: {
                    Text("Details").font(.caption)
                }
            }
        }
    }
}

/// The kinds `aethernx engines --json` reports, in the app's language; anything else as the command wrote it.
enum EngineWords {
    static func role(_ role: String) -> String {
        switch role {
        case "built-in": String(localized: "built in")
        case "generalist engine": String(localized: "engine for many games")
        case "variant": String(localized: "variant for one game")
        case "front end": String(localized: "front end")
        case "port": String(localized: "port of one game")
        default: role
        }
    }

    static func status(_ status: String) -> String {
        switch status {
        case "built-in": String(localized: "built in")
        case "installed": String(localized: "installed")
        case "not installed": String(localized: "not installed")
        case "deferred": String(localized: "deferred")
        case "not detected": String(localized: "not detected")
        case "detected": String(localized: "detected")
        case "excluded": String(localized: "excluded")
        case "unsupported here": String(localized: "unsupported on this Mac", comment: "An engine's status: this Mac cannot run it (its macOS version or its processor)")
        case "wrong revision": String(localized: "wrong revision", comment: "An engine's status: the linked checkout is not at the commit AetherNX pins")
        default: status
        }
    }

    static func level(_ level: String) -> String {
        switch level {
        case "declared": String(localized: "declared by its authors")
        case "compiled": String(localized: "compiled")
        case "launched": String(localized: "launched")
        case "first frame": String(localized: "first frame drawn")
        case "gameplay": String(localized: "gameplay")
        default: level
        }
    }
}
