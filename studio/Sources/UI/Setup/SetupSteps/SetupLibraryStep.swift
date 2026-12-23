import SwiftUI

/// Step 5: the games. Add Games… and a drop take the main window's path (a dry run first, the gather sheet when parts are apart); the
/// scan's count rolls as it lands, and up to twelve covers fall onto a shelf in each game's own colour (shapes only: no artwork is asked
/// for before the setup ends, D-6). A problem with a folder slides in as a calm note.
struct SetupLibraryStep: View {
    @Environment(AppModel.self) private var model
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate
    @State private var targeted = false

    var body: some View {
        let shelf = Array(model.games.sorted(by: StudioSelection.titleOrder).prefix(12))
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(title: Text("Your games"),
                         text: Text("Add the folder that holds your game files (NSP, XCI, NSZ, a dump folder or a Switch 2 NUP), or drop it on this window. AetherNX shows where each file goes before it moves anything."))
            SetupDropZone(isTargeted: targeted) {
                HStack(spacing: 14) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(targeted ? skin.accent : skin.secondaryText)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Drop a game folder here")
                            .font(.system(size: 14, weight: .semibold))
                        HStack(spacing: 8) {
                            Button("Add Games…") { model.chooseLibraryFolder(selectsGames: true) }
                                .buttonStyle(SetupSmallButtonStyle(prominent: true))
                                .disabled(model.engine == nil)   // as File › Add Games…: packages need the engine's plan (a dropped folder still joins)
                            if !model.libraryFolders.isEmpty {
                                Button("Read Library Again") { model.rescan() }
                                    .buttonStyle(SetupSmallButtonStyle())
                                    .disabled(model.isScanning || model.engine == nil)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
            }
            .dropDestination(for: URL.self) { urls, _ in
                let usable = urls.filter(\.isFileURL)
                guard !usable.isEmpty else { return false }
                model.addGameLocations(usable, selectsGames: true)   // a dry run first: nothing moves before the plan is accepted
                return true
            } isTargeted: { targeted = $0 }
            .entrance(2)
            status
                .entrance(3)
            if !shelf.isEmpty {
                ShelfOfCovers(games: shelf)
                    .entrance(4)
            }
        }
        .animation(gate.animation(.smooth(duration: 0.35)), value: model.scanFailure)
        .animation(gate.animation(.smooth(duration: 0.35)), value: model.scanErrors.count)
    }

    @ViewBuilder
    private var status: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.engine == nil {
                note(Text("The engine reads your games: they show here once it is in place."), symbol: "info.circle")
            }
            if let failure = model.scanFailure {
                note(Text(verbatim: Redaction.redact(failure)), symbol: "exclamationmark.triangle.fill")
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if let first = model.scanErrors.first {
                note(Text("Folders not recognized as games: \(model.scanErrors.count). The first one says: \(Redaction.redact(first.message))"),
                     symbol: "exclamationmark.triangle.fill")
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if !model.libraryFolders.isEmpty {
                HStack(spacing: 10) {
                    if model.isScanning {
                        ProgressView().controlSize(.small)
                        Text("Reading your library…")
                    } else {
                        Text(verbatim: model.games.count.formatted())
                            .font(.system(size: 22, weight: .bold).monospacedDigit())
                            .contentTransition(.numericText(value: Double(model.games.count)))
                        Text("Games in the library: \(model.games.count)")
                            .accessibilityHidden(false)
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .animation(gate.animation(.smooth(duration: 0.4)), value: model.games.count)
            }
        }
    }

    private func note(_ text: Text, symbol: String) -> some View {
        Label { text.fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: symbol).foregroundStyle(symbol.hasPrefix("exclamation") ? .orange : skin.accent)
        }
        .font(.system(size: 12))
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(skin.text.opacity(0.06), in: RoundedRectangle(cornerRadius: min(skin.buttonRadius, 12), style: .continuous))
    }
}

/// Up to twelve covers, landing one after another as the scan finds them: each a shape in the colour its title ID gives it.
private struct ShelfOfCovers: View {
    let games: [Game]
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [Self.color(for: game), Self.color(for: game).opacity(0.7)], startPoint: .top, endPoint: .bottom))
                        .overlay(alignment: .bottomLeading) {
                            Text(verbatim: String(game.name.prefix(1)))
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(5)
                        }
                        .frame(width: 38, height: 38)
                        .transition(gate.level == .full
                                    ? .scale(scale: 0.8).combined(with: .opacity).combined(with: .offset(y: -18))
                                        .animation(gate.animation(.spring(duration: 0.4, bounce: 0.2).delay(Double(index) * 0.04)))
                                    : .opacity)
                }
            }
            .frame(height: 40, alignment: .bottom)
            Rectangle().fill(skin.line).frame(height: 1)
        }
        .animation(gate.animation(.spring(duration: 0.4, bounce: 0.2)), value: games.map(\.id))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(games.map(\.name).formatted(.list(type: .and))))
    }

    /// A colour of the game's own, from its title ID or folder: the same every time.
    static func color(for game: Game) -> Color {
        var hash: UInt64 = 1469598103934665603
        for byte in (game.titleId ?? game.id).utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.55, brightness: 0.72)
    }
}
