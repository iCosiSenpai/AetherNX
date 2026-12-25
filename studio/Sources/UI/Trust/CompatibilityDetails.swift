import AppKit
import SwiftUI

/// Details › Compatibility: does this version work, on what, and who says so. What was recorded for the Mac and for iPhone and iPad, each
/// record with its engine, device, date, problems and source; how the game's last run on this Mac ended, and why when it ended badly; and the
/// player's own word on it, kept on this Mac.
struct CompatibilityDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette
    let game: Game

    var body: some View {
        let card = model.diagnoses.card(for: game)
        Group {
            if let card {
                PlatformCard(title: "On Mac", platform: card.mac)
                PlatformCard(title: "On iPhone and iPad", platform: card.ios)
                if !card.notes.isEmpty { notes(card) }
            } else {
                DetailsGroup(title: "Compatibility") {
                    Text(game.isBuildable ? "This engine folder does not say yet: update AetherNX's engine in Settings › Updates." : "Unpack the archive first: then its version is known.")
                        .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if game.isBuildable { OnThisMac(game: game, card: card) }
            Text("Most of these records come from the engines' own projects. AetherNX shows each one with its source, and has reproduced only those it recorded itself. Nothing of yours is sent.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task(id: game.id) { await model.diagnoses.refresh(game) }
    }

    private func notes(_ card: GameCompatibility) -> some View {
        DetailsGroup(title: "Known problems and what was not tried") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(card.notes, id: \.self) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "•").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(verbatim: note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
            .font(.system(size: 13))
            .environment(\.locale, Locale(identifier: "en"))
            HStack(alignment: .firstTextBaseline) {
                Text("From AetherNX's note on this game, in English.").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let url = GameCompatibility.link(card.noteSource) { Button("Open the Note") { NSWorkspace.shared.open(url) }.controlSize(.small) }
            }
        }
    }
}

/// One platform: the answer first, who gives it, then the records behind it.
private struct PlatformCard: View {
    let title: LocalizedStringKey
    let platform: GameCompatibility.Platform
    @Environment(\.studioPalette) private var palette

    var body: some View {
        let mine = platform.records.filter(\.isOfThisVersion), others = platform.records.filter { !$0.isOfThisVersion }
        DetailsGroup(title: title) {
            CompatibilityHeadline(platform: platform, size: 15)
            if let detail = platform.detail { Text(verbatim: detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if !mine.isEmpty {
                Divider().overlay(palette.separator)
                ForEach(Array(mine.enumerated()), id: \.offset) { _, record in RecordRow(record: record) }
            }
            if !others.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(others.enumerated()), id: \.offset) { _, record in RecordRow(record: record) }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("Records of other versions (\(others.count))").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The answer with its symbol: the words say it, the colour only repeats it. In one line, beside the engine that would make the game (Overview,
/// Prepare), it names the engine of the record: it can be another.
struct CompatibilityHeadline: View {
    let platform: GameCompatibility.Platform
    var size: CGFloat = 12
    var namesEngine = false
    @Environment(\.studioPalette) private var palette

    var body: some View {
        Label {
            Text(verbatim: namesEngine ? CompatibilityText.compact(platform) : platform.headline).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol.name).foregroundStyle(symbol.color).accessibilityHidden(true)
        }
        .font(.system(size: size, weight: size > 13 ? .semibold : .regular))
    }

    private var symbol: (name: String, color: Color) {
        switch platform.state {
        case .verified: platform.level == "gameplay" ? ("checkmark.seal.fill", palette.ok) : ("circle.lefthalf.filled", palette.warning)
        case .otherVersion: ("arrow.triangle.branch", palette.warning)
        case .elsewhere: ("arrow.up.forward.circle", palette.secondary)
        case .notPossible: ("nosign", palette.secondary)
        case .notTried, nil: ("questionmark.circle", palette.secondary)
        }
    }
}

private struct RecordRow: View {
    let record: GameCompatibility.Record

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: CompatibilityText.engine(record)).font(.system(size: 13, weight: .medium))
                Text(verbatim: CompatibilityText.facts(record)).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if let problem = record.problem {
                    Label { Text(verbatim: problem).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.paletteWarning) }
                        .font(.system(size: 12))
                }
                Text(verbatim: CompatibilityText.author(record)).font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if let url = GameCompatibility.link(record.source) {
                Button("View Source") { NSWorkspace.shared.open(url) }
                    .controlSize(.small)
                    .help(Text(verbatim: url.absoluteString))
                    .accessibilityLabel(Text("Source of the record of \(record.name)"))
            }
        }
    }
}

// MARK: On this Mac

private struct OnThisMac: View {
    let game: Game
    let card: GameCompatibility?
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette

    var body: some View {
        DetailsGroup(title: "On this Mac") {
            Text(verbatim: played).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            if let run = model.diagnoses.runs[game.id] {
                Divider().overlay(palette.separator)
                DiagnosisCard(diagnosis: run, game: game)
            }
            Divider().overlay(palette.separator)
            VerdictEditor(game: game, card: card)
        }
    }

    /// When it was played here, and how its last run ended.
    private var played: String {
        let summary = model.playLog.record(for: game)?.summary ?? ""
        guard let run = card?.here?.lastRun else { return summary.isEmpty ? String(localized: "You have not played it here yet.") : Self.capitalized(summary) }
        let when = CompatibilityText.moment(run.ended)?.formatted(date: .abbreviated, time: .shortened) ?? ""
        let ended = switch run.outcome {
        case "quit": String(localized: "The last run ended normally (\(when)).")
        case "crash": String(localized: "The last run ended with an error (\(when)).")
        default: String(localized: "The last run was cut off (\(when)).")
        }
        return summary.isEmpty ? ended : "\(Self.capitalized(summary))\n\(ended)"
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).localizedUppercase + text.dropFirst() }
}

/// The player's own word on the game: three choices and a few words, once it was played here; changed or removed at any time; and the exact
/// text to copy for whoever wants to share it.
private struct VerdictEditor: View {
    let game: Game
    let card: GameCompatibility?
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette
    @State private var note = ""
    @State private var showsShare = false
    @State private var copied = false
    @FocusState private var writing: Bool

    var body: some View {
        let verdict = model.verdicts.verdict(for: game)
        VStack(alignment: .leading, spacing: 10) {
            Text("How does it work for you?").font(.system(size: 13, weight: .semibold))
            if verdict == nil, !wasPlayed {
                Text("Play it once, then say here how it went.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { choices(verdict) }
                    VStack(alignment: .leading, spacing: 6) { choices(verdict) }
                }
                if let verdict {
                    TextField(text: $note, prompt: Text("A few words, if you like"), axis: .vertical) { Text("Your words") }
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .focused($writing)
                        .onSubmit { save(verdict.word) }
                        .onChange(of: writing) { _, now in if !now { save(verdict.word) } }
                    Text(verbatim: PlayerVerdictText.about(verdict, engineName: engineName(verdict))).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let version = verdict.version, let now = game.displayVersion, version != now {
                        Text("You said this of \(version); you have \(now) now.").font(.caption).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Button(showsShare ? "Hide the Text" : "Share…") { save(verdict.word); showsShare.toggle(); copied = false }
                        Button("Remove", role: .destructive) { note = ""; showsShare = false; model.verdicts.set(nil, for: game) }
                    }
                    .controlSize(.small)
                    if showsShare { share(verdict) }
                }
                Text("What you say stays on this Mac until you share it.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { note = verdict?.note ?? "" }
        .onDisappear { if let verdict = model.verdicts.verdict(for: game) { save(verdict.word) } }
    }

    private var wasPlayed: Bool { model.playLog.record(for: game)?.lastPlayed != nil || card?.here?.lastRun != nil }

    @ViewBuilder private func choices(_ verdict: PlayerVerdict?) -> some View {
        ForEach(PlayerVerdict.Word.allCases) { word in
            Button { save(word, said: true) } label: {
                Label { Text(verbatim: word.title) } icon: { Image(systemName: word.systemImage).foregroundStyle(tint(word)) }
            }
            .overlay {
                if verdict?.word == word { RoundedRectangle(cornerRadius: min(palette.controlRadius, 15), style: .continuous).strokeBorder(palette.accent, lineWidth: 2) }
            }
            .accessibilityAddTraits(verdict?.word == word ? .isSelected : [])
        }
    }

    private func tint(_ word: PlayerVerdict.Word) -> Color {
        switch word {
        case .works: palette.ok
        case .problems: palette.warning
        case .fails: palette.problem
        }
    }

    /// The word and the words as they are now, about the game and the build that are here now; nothing when nothing changed. `said`: the
    /// person pressed the word.
    private func save(_ word: PlayerVerdict.Word, said: Bool = false) {
        let new = PlayerVerdict.about(game, card: card, app: presentation.engine(for: game, at: .mac).app, word: word, note: note)
        if new.replaces(model.verdicts.verdict(for: game), said: said) { model.verdicts.set(new, for: game) }
    }

    private func engineName(_ verdict: PlayerVerdict) -> String? { verdict.engine.map { model.engines.shortName($0) } }

    private func share(_ verdict: PlayerVerdict) -> some View {
        let text = PlayerVerdictText.share(verdict, game: game, mac: card?.here?.mac, engineName: engineName(verdict), appVersion: UpdateCenter.currentVersion)
        return VStack(alignment: .leading, spacing: 8) {
            Text("This is all that is shared. Copy it where you like, or open it as a report on GitHub: you read it there and send it yourself, with your GitHub account, and it is public.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: text)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.window.opacity(0.6), in: RoundedRectangle(cornerRadius: min(palette.radius, 8), style: .continuous))
            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                } label: { if copied { Text("Copied") } else { Text("Copy") } }
                Button("Report on GitHub…") {
                    NSWorkspace.shared.open(PlayerVerdictText.report(verdict, game: game, mac: card?.here?.mac, engineName: engineName(verdict), appVersion: UpdateCenter.currentVersion))
                }
                .help(Text("Opens AetherNX's compatibility form in your browser with these answers in it. Reports tell other players which games work, on what."))
                if game.isExtracted {
                    Button("Make Bug Report") { presentation.startJob(for: game) { model.makeBugReport(game) } }
                        .disabled(!model.canStartJob)
                        .help(Text("A zip of the game's logs, versions and settings, never any game data. It is saved on the Desktop and shown in the Finder."))
                }
            }
            .controlSize(.small)
        }
    }
}
