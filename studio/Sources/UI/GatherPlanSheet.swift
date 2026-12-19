import SwiftUI

/// The plan of `aethernx gather --dry-run --json`, shown before any file moves: for each game, the folder its files go to and
/// what happens to each file; then the files that stay where they are, with the reason. Nothing moves until Add.
struct GatherPlanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.studioPalette) private var palette
    let request: GatherRequest
    @State private var copy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: Text("Add to your library"),
                        subtitle: Text("Each game keeps its base, updates and DLC in one folder of \(Redaction.redact(request.plan.library)). Nothing moves until you choose Add.")) {
                EmptyView()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(request.plan.games) { game in
                        group {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: game.name).font(.headline).foregroundStyle(palette.ink)
                                Text(game.newFolder ? "New folder: \(URL(filePath: game.folder).lastPathComponent)" : "Its folder: \(Redaction.redact(game.folder))")
                                    .font(.callout).foregroundStyle(palette.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isHeader)
                        } rows: {
                            ForEach(game.parts) { part in PlanPartRow(part: part, copies: copy) }
                        }
                    }
                    if !request.plan.unknown.isEmpty {
                        group {
                            Text("Left where they are").font(.headline).foregroundStyle(palette.ink).accessibilityAddTraits(.isHeader)
                        } rows: {
                            ForEach(request.plan.unknown) { item in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: URL(filePath: item.path).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Text(verbatim: Self.reason(item)).font(.caption).foregroundStyle(palette.secondary)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .frame(minHeight: 260)
            SheetFooter {
                Toggle("Copy instead of moving", isOn: $copy)
                    .toggleStyle(.checkbox)
                    .help(Text("Moving on the same disk is instant and needs no extra space. A copy keeps the originals."))
                    .disabled(!request.plan.games.contains { $0.parts.contains { $0.action == "move" } })
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(request.plan.hasWork ? "Add" : "Add as They Are") {
                    model.gather(request, copy: copy)
                    dismiss()
                }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(request.plan.games.isEmpty)
            }
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 460)
        .background(palette.window)
    }

    /// A group of the plan: its head, then its rows on the theme's surface with hairlines between them.
    private func group(@ViewBuilder head: () -> some View, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            head()
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: rows()) { subviews in
                    ForEach(subviews) { row in
                        if row.id != subviews.first?.id { Rectangle().fill(palette.separator).frame(height: 1) }
                        row.padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
        }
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
            Text(verbatim: action).font(.caption).foregroundStyle(part.action == "conflict" ? AnyShapeStyle(.paletteWarning) : AnyShapeStyle(.paletteSecondary))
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
