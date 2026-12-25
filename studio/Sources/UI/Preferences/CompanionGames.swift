import SwiftUI

/// A game about to be taken out of a phone's Companion, while the Mac asks for the person's OK.
struct CompanionGameRemoval: Identifiable {
    let game: LinkGame
    let phone: PairedPhone
    var id: String { phone.id + game.titleId }
}

/// The games one paired device's Companion holds, as it last said: what each takes there, and taking one out. Shown while the device is away too: a game removed
/// then waits, and goes when the Companion opens there.
struct CompanionGamesSection: View {
    let phone: PairedPhone
    let isConnected: Bool
    let remove: (LinkGame) -> Void
    let keep: (LinkGame) -> Void

    var body: some View {
        let games = phone.games ?? []
        Section {
            if games.isEmpty {
                Text("No game in the Companion on this device yet.").foregroundStyle(.secondary)
            }
            ForEach(games) { game in
                CompanionGameRow(game: game, isWaiting: phone.isRemoving(game.titleId), remove: { remove(game) }, keep: { keep(game) })
            }
            if let free = phone.free {
                LabeledContent("Free space") { Text(verbatim: free.fileSize) }
            }
        } header: {
            Text("Games on \(phone.name)")
        } footer: {
            if isConnected {
                Text("The device is connected: a game you remove goes at once. Its saves, mods and screenshots stay there.")
            } else {
                Text("As the Companion last said, \((phone.gamesSeen ?? phone.paired).formatted(date: .abbreviated, time: .shortened)). A game you remove now goes when the Companion next opens near this Mac. Its saves, mods and screenshots stay there.")
            }
        }
    }
}

private struct CompanionGameRow: View {
    let game: LinkGame
    let isWaiting: Bool
    let remove: () -> Void
    let keep: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Group {
                    if let mine = model.games.first(where: { $0.titleId?.uppercased() == game.titleId }) {
                        GameArtwork(game: mine, kind: .square).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    } else {
                        Image(systemName: "gamecontroller").font(.title3).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: game.name).lineLimit(1)
                    Group {
                        if isWaiting {
                            Text("Goes when the Companion opens")
                        } else {
                            Text(verbatim: [game.version, game.size?.fileSize].compactMap { $0 }.joined(separator: " · "))
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if isWaiting {
                Button("Keep It", action: keep).accessibilityLabel(Text("Keep \(game.name)"))
            } else if game.fixed == true {
                Text("Part of the app").font(.callout).foregroundStyle(.secondary)
                    .help(Text("It came inside the IPA of the Companion: it goes only with the app."))
            } else {
                Button("Remove…", role: .destructive, action: remove).accessibilityLabel(Text("Remove \(game.name)"))
            }
        }
    }
}

extension View {
    /// Asks before a game leaves a phone's Companion, wherever its Remove is.
    func companionGameRemoval(_ removal: Binding<CompanionGameRemoval?>, host: CompanionHost) -> some View {
        confirmationDialog(Text("Remove \(removal.wrappedValue?.game.name ?? "") from \(removal.wrappedValue?.phone.name ?? "")?"),
                           isPresented: Binding(get: { removal.wrappedValue != nil }, set: { if !$0 { removal.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: removal.wrappedValue) { asked in
            Button("Remove", role: .destructive) { host.removeGame(asked.game, from: asked.phone) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its code and files leave the device. Its saves, mods and screenshots stay there, for when you install it again.")
        }
    }
}
