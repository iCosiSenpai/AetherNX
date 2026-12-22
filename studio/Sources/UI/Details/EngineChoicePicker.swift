import SwiftUI

/// Automatic (the recommended engine, by name) or one of the engines that can make the game at a destination, installed or offered for its
/// version. Details › Engine keeps the choice at once; Prepare's sheet when the build starts.
struct EngineChoicePicker<Label: View>: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let destination: Destination
    /// `EngineResolver.automatic`, or an engine's ID.
    @Binding var chosen: String
    @ViewBuilder var label: () -> Label

    var body: some View {
        let options = EngineOptions.options(for: game, at: destination, catalog: model.engines.records)
        let automaticName = game.capabilities?.recommendation(for: destination).map { model.engines.shortName($0.engine, fallback: $0.name) }
        let isAutomatic = chosen == EngineResolver.automatic
        if options.count < 2, isAutomatic {
            // One engine makes it here: its name, not a menu with nothing to choose
            LabeledContent {
                if let automaticName { Text("Automatic (\(automaticName))") } else { Text("Automatic") }
            } label: { label() }
        } else {
            picker(options, automaticName: automaticName, isAutomatic: isAutomatic)
        }
    }

    private func picker(_ options: [EngineOptions.Option], automaticName: String?, isAutomatic: Bool) -> some View {
        Picker(selection: $chosen) {
            if let automaticName {
                Text("Automatic (\(automaticName))").tag(EngineResolver.automatic)
            } else {
                Text("Automatic").tag(EngineResolver.automatic)
            }
            ForEach(options) { option in
                if option.installed {
                    Text(verbatim: option.name).tag(option.id)
                } else {
                    Text("\(option.name), downloaded first").tag(option.id)
                }
            }
            // A chosen engine that cannot make it here any more stays named, with why, instead of a blank picker (G22)
            if !isAutomatic, !options.contains(where: { $0.id == chosen }) {
                Divider()
                Text("\(model.engines.name(chosen)): not usable here now").tag(chosen)
            }
        } label: { label() }
        .fixedSize()
    }
}
