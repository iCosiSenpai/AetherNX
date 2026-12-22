import SwiftUI

/// Step 9: how AetherNX is set up, each part with a check that draws itself in or "later" and a way back to its step; then Start, which
/// writes the first run's settings and hands the window to the theme.
struct SetupDoneStep: View {
    let flow: SetupFlow
    let go: (SetupStep) -> Void
    let celebrate: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.setupSkin) private var skin
    @AppStorage(StudioTheme.key) private var storedTheme: String?
    @AppStorage(Pref.companionLink) private var companion = false
    @Environment(\.setupFirstVisit) private var firstVisit

    private struct Item: Identifiable {
        var step: SetupStep
        var title: Text
        var detail: Text
        var done: Bool
        var id: SetupStep { step }
    }

    var body: some View {
        let open = items.filter { !$0.done }.count
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(title: Text("All set"),
                         text: open == 0 ? Text("Here is how AetherNX is set up. Everything can be changed later in Settings.")
                                         : Text("Here is how AetherNX is set up. What is left for later is one click away, here or in Settings."))
            SetupCard {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        DoneRow(index: index, title: item.title, detail: item.detail, done: item.done) { go(item.step) }
                        if index < items.count - 1 { Divider().overlay(skin.line) }
                    }
                }
            }
            .entrance(2)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled, firstVisit { celebrate() }
        }
    }

    private var items: [Item] {
        let theme = StudioTheme.effective(storedTheme)
        let keys: Text
        if case .ok(let count) = model.keys.state { keys = Text("\(count) keys, including header_key") } else { keys = Text("Not set") }
        return [
            Item(step: .engine, title: Text("Engine"),
                 detail: model.engine.map { Text(verbatim: ($0.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath) } ?? Text("Not set"),
                 done: model.engine != nil),
            Item(step: .keys, title: Text("Keys"), detail: keys, done: model.keys.isUsable),
            Item(step: .library, title: Text("Library"), detail: Text("Games in the library: \(model.games.count)"), done: !model.games.isEmpty),
            Item(step: .builds, title: Text("Builds"),
                 detail: model.buildsFolder.isEmpty ? Text("Beside each game") : Text(verbatim: (model.buildsFolder as NSString).abbreviatingWithTildeInPath),
                 done: true),
            Item(step: .theme, title: Text("Theme"), detail: Text(verbatim: theme.displayName), done: true),
            Item(step: .network, title: Text("Download artwork"), detail: flow.downloadsArtwork ? Text("Turned on") : Text("Turned off"), done: true),
            Item(step: .companion, title: Text("AetherNX Companion"), detail: companion ? Text("Turned on") : Text("Turned off"), done: true),
        ]
    }
}

/// One part of the summary: its check draws itself in a little after the one above it.
private struct DoneRow: View {
    let index: Int
    let title: Text
    let detail: Text
    let done: Bool
    let open: () -> Void
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate
    @Environment(\.setupFirstVisit) private var firstVisit
    @State private var drawn = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if drawn {
                    Image(systemName: done ? "checkmark.circle.fill" : "clock.badge")
                        .foregroundStyle(done ? Color.green : Color.orange)
                        .transition(.drawOn(gate.level == .full))
                }
            }
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 22, height: 22)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                title.font(.system(size: 14, weight: .semibold))
                detail.font(.system(size: 12)).foregroundStyle(skin.secondaryText).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !done {
                Text("Later").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
            }
            Button(done ? "Change" : "Set Up", action: open)
                .buttonStyle(SetupSmallButtonStyle(prominent: !done))
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? Text("Ready") : Text("Left for later"))
        .task {
            guard firstVisit, gate.level == .full else { drawn = true; return }
            try? await Task.sleep(for: .milliseconds(300 + 80 * index))
            if !Task.isCancelled { withAnimation(gate.animation(.smooth(duration: 0.3))) { drawn = true } }
        }
    }
}
