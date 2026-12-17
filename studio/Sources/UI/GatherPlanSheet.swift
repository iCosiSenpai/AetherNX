import SwiftUI

/// The plan of `aethernx gather --dry-run --json`, shown before any file moves: for each game, the folder its files go to and
/// what happens to each file; then the files that stay where they are, with the reason. Nothing moves until Add.
struct GatherPlanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: GatherRequest
    @State private var copy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Add to your library").font(.system(size: 22, weight: .bold))
                Text("Each game keeps its base, updates and DLC in one folder of \(Redaction.redact(request.plan.library)). Nothing moves until you choose Add.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            Divider()
            List {
                ForEach(request.plan.games) { game in
                    Section {
                        ForEach(game.parts) { part in PlanPartRow(part: part, copies: copy) }
                    } header: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: game.name).font(.headline).foregroundStyle(.primary)
                            Text(game.newFolder ? "New folder: \(URL(filePath: game.folder).lastPathComponent)" : "Its folder: \(Redaction.redact(game.folder))")
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                if !request.plan.unknown.isEmpty {
                    Section {
                        ForEach(request.plan.unknown) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: URL(filePath: item.path).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Text(verbatim: Self.reason(item)).font(.caption).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        Text("Left where they are")
                    }
                }
            }
            .frame(minHeight: 260)
            Divider()
            HStack {
                Toggle("Copy instead of moving", isOn: $copy)
                    .help(Text("Moving on the same disk is instant and needs no extra space. A copy keeps the originals."))
                    .disabled(!request.plan.games.contains { $0.parts.contains { $0.action == "move" } })
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(request.plan.hasWork ? "Add" : "Add as They Are") {
                    model.gather(request, copy: copy)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(request.plan.games.isEmpty)
            }
            .padding(16)
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 460)
    }

    /// The tool's reason code in the person's words; its English sentence for a code this app does not know.
    static func reason(_ item: GatherPlan.Unknown) -> String {
        switch item.reason ?? "" {
        case "missing": String(localized: "Not found.")
        case "not-a-package": String(localized: "Not a game package.")
        case "nup": String(localized: "A Switch 2 NUP holds a whole game: keep it in its own folder.")
        case "unreadable": String(localized: "Could not be read.")
        case "no-title-id": String(localized: "Its game could not be told from the file.")
        case "two-games": String(localized: "It holds parts of two games.")
        case "other-game": String(localized: "It belongs to another game than the folder it is in.")
        default: item.why
        }
    }
}

private struct PlanPartRow: View {
    let part: GatherPlan.Part
    let copies: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: part.name).lineLimit(1).truncationMode(.middle)
                Text(verbatim: "\(kind) · \(part.size.formatted(.byteCount(style: .file)))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(verbatim: action).font(.caption).foregroundStyle(part.action == "conflict" ? .orange : .secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var kind: String {
        switch part.kind {
        case "base": String(localized: "Base game")
        case "update": part.version > 0 ? String(localized: "Update v\(part.version)") : String(localized: "Update")
        case "dlc": String(localized: "DLC")
        default: part.kind
        }
    }

    private var action: String {
        switch part.action {
        case "move": copies ? String(localized: "Copied") : String(localized: "Moved")
        case "copy": String(localized: "Copied (another disk)")
        case "stays": String(localized: "Already in place")
        case "drop": String(localized: "Same file there: this copy is removed")
        case "there": String(localized: "Same file there: left as it is")
        case "conflict": String(localized: "Another file has its name there")
        default: part.action
        }
    }
}
