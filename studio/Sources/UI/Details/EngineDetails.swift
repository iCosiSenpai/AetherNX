import SwiftUI

/// Details › Engine: for the Mac and for iPhone and iPad, the engine recommended for this game's version and why (its evidence, how it
/// matched the version, the measured frame rate, the date, and who recorded it: "verified by nxnative" for a record HorizonNative inherits),
/// the other engines that have a record of it, and the engine chosen for this game. Automatic follows the recommendation; an engine that is
/// not on this Mac is downloaded, checked and installed by Prepare first, which this section says before anything is downloaded.
struct EngineDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(StudioSelection.self) private var selection
    let game: Game

    var body: some View {
        PlatformEngineGroup(game: game, destination: .mac)
        // The built-in engine makes Switch 2 games for the Mac only; another engine may have a record of this one on iPhone and iPad
        if game.isSwitch2, game.capabilities?.recommendation(for: .iPhone) == nil, selection.chosenEngine(for: game, at: .iPhone) == nil {
            DetailsGroup(title: "On iPhone and iPad") {
                Text("Switch 2 games run on the Mac only.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        } else {
            PlatformEngineGroup(game: game, destination: .iPhone)
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("The records are the engines' own, read from their projects at the revisions AetherNX names; only the records of this repository are AetherNX's own verification. A recommended engine is untested on this Mac until you play the game with it.")
            Text("With a controller, left and right change the engine for the destination chosen in the window.")
            HStack {
                Spacer()
                Button("Engines…") { presentation.openSettings(.engines) }.controlSize(.small)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One destination's engine: the recommendation, the choice for this game, and the other engines.
private struct PlatformEngineGroup: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(StudioSelection.self) private var selection
    @Environment(\.studioPalette) private var palette
    let game: Game
    let destination: Destination

    var body: some View {
        let recommendation = game.capabilities?.recommendation(for: destination)
        let choice = presentation.engine(for: game, at: destination)
        DetailsGroup(title: destination == .mac ? "On Mac" : "On iPhone and iPad") {
            if let recommendation {
                RecommendationSummary(recommendation: recommendation, name: name(recommendation.engine, recommendation.name))
            } else {
                Text(verbatim: choice.reason).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(palette.separator)
            chooser(choice)
            outcome(choice, recommendation: recommendation)
            if let others = recommendation?.others, !others.isEmpty {
                Divider().overlay(palette.separator)
                Text("Other engines with a record of this version").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(others, id: \.engine) { CandidateRow(candidate: $0, name: name($0.engine, $0.name)) }
            }
        }
    }

    private func name(_ id: String, _ fallback: String?) -> String { model.engines.name(id, fallback: fallback) }

    /// Automatic (the recommended engine) or one of the engines that can make it here, installed or offered for this version.
    @ViewBuilder
    private func chooser(_ choice: EngineResolver.Choice) -> some View {
        let options = EngineOptions.options(for: game, at: destination, catalog: model.engines.records)
        let chosen = selection.chosenEngine(for: game, at: destination)
        let automaticName = game.capabilities?.recommendation(for: destination).map { EngineWords.shortName(name($0.engine, $0.name)) }
        Picker(selection: Binding(get: { chosen ?? EngineResolver.automatic }, set: { selection.setEngine($0, for: game, at: destination) })) {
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
            if let chosen, !options.contains(where: { $0.id == chosen }) {
                Divider()
                Text("\(name(chosen, nil)): not usable here now").tag(chosen)
            }
        } label: {
            if destination == .mac { Text("Engine for the Mac app") } else { Text("Engine for iPhone and iPad") }
        }
        .fixedSize()
        .disabled(options.count < 2 && chosen == nil)
    }

    /// What Prepare does with the choice: plays or builds with it, installs it first (said before anything is downloaded), or cannot.
    @ViewBuilder
    private func outcome(_ choice: EngineResolver.Choice, recommendation: GameCapabilities.Recommendation?) -> some View {
        if let id = choice.engine {
            let engineName = EngineWords.shortName(name(id, recommendation?.engine == id ? recommendation?.name : nil))
            if choice.needsInstall {
                Label {
                    Text(verbatim: EngineWords.installFirst(name: engineName, download: model.engines.record(id)?.download))
                } icon: {
                    Image(systemName: "arrow.down.circle").foregroundStyle(palette.accent)
                }
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            } else if choice.basis == .build, let recommended = recommendation, recommended.engine != id {
                Text("This game plays with its \(engineName) build. Choose \(EngineWords.shortName(name(recommended.engine, recommended.name))) above to build it with that engine.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if choice.basis == .chosen {
                Text("Prepare uses \(engineName), chosen for this game.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if id != EngineRecord.builtIn, choice.basis != .build {
                Text("\(engineName) has not been tried with this game on this Mac: it is untested here until you play it.")
                    .font(.system(size: 12)).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Label { Text(verbatim: choice.reason) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.paletteWarning) }
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The recommended engine with its state, the record's facts in the player's words, and the command's own sentence under The Record.
private struct RecommendationSummary: View {
    let recommendation: GameCapabilities.Recommendation
    let name: String
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Recommended").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Text(verbatim: name).font(.system(size: 15, weight: .semibold))
                EngineStateBadge(text: state, ok: recommendation.installed || recommendation.engine == EngineRecord.builtIn)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            Text(verbatim: RecommendationText.headline(recommendation, name: name))
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            if let facts = RecommendationText.facts(recommendation) {
                Text(verbatim: facts).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if recommendation.isInherited {
                Text("nxnative's record counts for HorizonNative because both build this game from the same profile: it was not reproduced by AetherNX.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            // The command's own sentence, with the record's words and its source: English, copyable
            if let why = recommendation.why {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: why)
                        if let source = recommendation.source { Text(verbatim: source).foregroundStyle(.secondary) }
                    }
                    .font(.caption)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                } label: {
                    Text("The record").font(.caption)
                }
            }
        }
    }

    private var state: String {
        if recommendation.engine == EngineRecord.builtIn { return String(localized: "Built in") }
        return recommendation.installed ? String(localized: "Installed") : String(localized: "Not installed")
    }
}

/// Another engine's best record of this version, and whether it can make the game here.
private struct CandidateRow: View {
    let candidate: GameCapabilities.Recommendation.Candidate
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: name).font(.system(size: 13, weight: .medium))
                EngineStateBadge(text: state, ok: candidate.installed || candidate.engine == EngineRecord.builtIn)
                Spacer(minLength: 0)
            }
            if let facts = RecommendationText.facts(candidate) {
                Text(verbatim: facts).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !candidate.offered, let reason = candidate.reason {
                Text("Not offered here: \(reason)").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var state: String {
        if candidate.engine == EngineRecord.builtIn { return String(localized: "Built in") }
        if !candidate.offered { return String(localized: "Not offered") }
        return candidate.installed ? String(localized: "Installed") : String(localized: "Not installed")
    }
}

/// A short state beside an engine's name, in a capsule: never the colour alone, the words say it.
struct EngineStateBadge: View {
    let text: String
    let ok: Bool
    @Environment(\.studioPalette) private var palette

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(ok ? palette.ok : palette.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(ok ? palette.ok.opacity(0.6) : palette.separator, lineWidth: 1))
    }
}
