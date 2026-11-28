import SwiftUI

/// Before anything moves: how the parts of each game the person added come together, one folder per game (`./aethernx gather --dry-run`), and whether
/// they are moved or copied. Gather runs `./aethernx gather` as a job (AppModel.gather).
struct GatherSheet: View {
    let request: GatherRequest
    @Environment(AppModel.self) private var model
    @State private var copy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("One Folder per Game")
                    .font(.title2.weight(.semibold))
                Text("A game's base, updates and DLC build together from its own folder. AetherNX puts them there, in \(abbreviated(request.plan.library)):")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            Divider()
            List {
                ForEach(request.plan.games) { game in
                    Section {
                        ForEach(game.parts) { PartRow(part: $0, copies: copy) }
                    } header: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: game.name)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Group {
                                if game.newFolder {
                                    Text("New folder: \(URL(filePath: game.folder).lastPathComponent)")
                                } else {
                                    Text("Its folder: \(abbreviated(game.folder))")
                                }
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        }
                        .textCase(nil)
                    }
                }
                if !request.plan.unknown.isEmpty {
                    Section {
                        ForEach(request.plan.unknown) { file in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: URL(filePath: file.path).lastPathComponent)
                                reason(file)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } header: {
                        Text("Not recognized, left where they are")
                            .textCase(nil)
                    }
                }
            }
            .listStyle(.inset)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $copy) {   // outside a Form a label's second Text is not made a subtitle (DangerZone's list does the same)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Copy the files and leave the originals")
                        Text("Moving takes no time and no space on the same disk, and removes the folders it leaves empty. Files on another disk are always copied, and their originals stay.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Spacer()
                    Button("Cancel") { model.gatherRequest = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Gather") { model.gather(request, copy: copy) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.isJobBusy)
                        .help(model.isJobBusy ? Text("A job is running: gather when it ends.") : Text("Moves or copies the files as listed, then checks every game folder."))
                }
            }
            .padding(16)
        }
        .frame(width: 620, height: 540)
    }

    private func abbreviated(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    private func reason(_ file: GatherPlan.Unknown) -> Text {
        switch file.reason {
        case "missing": Text("Not there")
        case "not-a-package": Text("Not a game package (.nsp, .xci, .nsz or .xcz)")
        case "nup": Text("A Switch 2 NUP holds the whole game already: add its folder as it is")
        case "unreadable": Text("It cannot be read")
        case "no-title-id": Text("Its name and its tickets do not say which game it is: put it in its game's folder yourself")
        case "two-games": Text("It holds parts of more than one game")
        case "other-game": Text("It is another game's, and this folder holds one game")
        default: Text(verbatim: file.why)
        }
    }
}

private struct PartRow: View {
    let part: GatherPlan.Part
    let copies: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.tint)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                kind
                Text(verbatim: part.action == "stays" ? part.name : "\(URL(filePath: part.path).deletingLastPathComponent().lastPathComponent)/\(part.name)")   // where it comes from
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                action
                    .font(.callout)
                    .foregroundStyle(part.action == "conflict" ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                Text(verbatim: part.size.fileSize)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch part.kind {
        case "base": "gamecontroller"
        case "update": "arrow.triangle.2.circlepath"
        default: "puzzlepiece.extension"
        }
    }

    @ViewBuilder private var kind: some View {
        switch part.kind {
        case "base": Text("Base game")
        case "update": Text("Update")
        default: Text("DLC")
        }
    }

    @ViewBuilder private var action: some View {
        switch part.action {
        case "move" where copies, "copy": Text("Copied here")
        case "move": Text("Moved here")
        case "stays": Text("Already in its folder")
        case "drop" where copies, "there": Text("Already there: left where it is")
        case "drop": Text("Already in its folder: this second copy is removed")
        default: Text("Its name is taken there: left where it is")
        }
    }
}
