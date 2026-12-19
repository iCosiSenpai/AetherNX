import SwiftUI
import UniformTypeIdentifiers

/// Step 4: prod.keys, before the library, so the first scan can read the packages that need them. Found at the standard place or
/// chosen (the file or its folder, in a panel or dropped here). Only the number of keys is ever shown, never a key.
struct SetupKeysStep: View {
    @Environment(AppModel.self) private var model
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate
    @State private var targeted = false
    /// The count shown: it rolls up to the file's once the step is there.
    @State private var shownCount = 0
    @State private var arrived = false

    var body: some View {
        let keys = model.keys
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(title: Text("Your keys"),
                         text: Text("prod.keys, dumped from your own Switch, decrypts the game packages. AetherNX passes it to the builds on this Mac; it is never uploaded or put into an app, and no key is ever shown. Game dumps and .nup packages need no keys. The standard location is ~/.switch/prod.keys."))
            SetupCard {
                HStack(alignment: .center, spacing: 16) {
                    Image(systemName: keys.isUsable ? "key.fill" : "key.slash")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(keys.isUsable ? skin.accent : .orange)
                        .contentTransition(gate.level == .full ? .symbolEffect(.replace) : .opacity)
                        .symbolEffect(.bounce, options: .nonRepeating, value: arrived && keys.isUsable && gate.level == .full)
                        .symbolEffect(.wiggle, options: .nonRepeating, value: arrived && !keys.isUsable && gate.level == .full)
                        .frame(width: 40)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        if case .ok = keys.state {
                            Text(verbatim: shownCount.formatted())
                                .font(.system(size: 26, weight: .bold).monospacedDigit())
                                .contentTransition(.numericText(value: Double(shownCount)))
                        }
                        state(keys.state)
                            .font(.system(size: 13, weight: .medium))
                        Text(verbatim: keys.path.isEmpty ? "~/.switch/prod.keys" : (keys.path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: 12))
                            .foregroundStyle(skin.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Choose File…") { model.chooseKeysFile() }
                        .buttonStyle(SetupSmallButtonStyle(prominent: !keys.isUsable))
                }
            }
            .entrance(2)
            if !keys.isUsable {
                SetupDropZone(isTargeted: targeted) {
                    VStack(spacing: 6) {
                        Image(systemName: "arrow.down.doc")
                            .font(.system(size: 22, weight: .medium))
                        Text("Drop prod.keys or its folder here")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(targeted ? skin.text : skin.secondaryText)
                }
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first(where: \.isFileURL) else { return false }
                    model.useKeysFile(url)
                    return true
                } isTargeted: { targeted = $0 }
                .entrance(3)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(gate.animation(.smooth(duration: 0.35)), value: keys.isUsable)
        .onAppear { roll(to: keys.state) }
        .onChange(of: model.keys.state) { _, state in roll(to: state) }
        .task {
            // The file may have changed since the app read it (a dump copied in meanwhile)
            model.keys = await Task.detached(priority: .userInitiated) { KeysStatus.current() }.value
        }
    }

    private func roll(to state: KeysStatus.State) {
        let count: Int
        if case .ok(let keys) = state { count = keys } else { count = 0 }
        withAnimation(gate.animation(.smooth(duration: 0.5).delay(0.15))) {
            shownCount = count
            arrived = true
        }
    }

    @ViewBuilder
    private func state(_ state: KeysStatus.State) -> some View {
        switch state {
        case .ok(let count): Text("\(count) keys, including header_key")
        case .notSet: Text("No keys yet: builds cannot decrypt the games.")
        case .missing: Text("The file is not there any more.")
        case .unreadable: Text("The file cannot be read.")
        case .invalid: Text("This does not look like prod.keys: it has no header_key.")
        }
    }
}
