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
            if let error = model.engines.error { Text(verbatim: error).foregroundStyle(.orange) }
        }
        .formStyle(.grouped)
        .task { model.engines.load(engine: model.engine) }
    }

    private func chooseRelease() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.folder, .zip]
        panel.message = String(localized: "Choose the nxkit release folder or ZIP you downloaded, with its SHA256SUMS and SHA256SUMS.sig. AetherNX checks the signature before anything is copied.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.installNxkit(from: url)
    }
}

private struct EngineRow: View {
    let record: EngineRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(verbatim: record.name).font(.system(size: 13, weight: .semibold))
                Text(verbatim: record.role).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: record.status).font(.caption).foregroundStyle(record.isUsable ? .green : .secondary)
            }
            if let reason = record.reason, !reason.isEmpty {
                Text(verbatim: reason).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let evidence = record.evidence {
                Text("Checked so far: \(evidence.level)\(evidence.by.map { " (\($0))" } ?? "")").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
