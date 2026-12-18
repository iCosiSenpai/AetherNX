import AppKit
import SwiftUI

/// Preferences (⌘,): the panes of `PreferencesPane` in a sidebar, the pane on the right. It opens at the pane kept under
/// `PreferencesPane.key`, so a menu item can open it where it is needed (`PreferencesPane.show`, then openSettings) and it opens
/// again where the person left it. The window follows the system's appearance and uses the system's controls.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage(PreferencesPane.key) private var paneName = PreferencesPane.general.rawValue

    private var pane: PreferencesPane { PreferencesPane(rawValue: paneName) ?? .general }

    var body: some View {
        // A sidebar of a fixed width beside the pane, as System Settings has it: every pane's name fits, in English and Italian,
        // and the sidebar cannot be collapsed away (Preferences has no other way to change panes)
        HStack(spacing: 0) {
            List(selection: Binding<PreferencesPane?>(get: { pane }, set: { if let chosen = $0 { paneName = chosen.rawValue } })) {
                ForEach(PreferencesPane.allCases) { item in
                    Label(item.title, systemImage: item.systemImage)
                        .badge(badge(for: item))
                        .tag(item)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 230)
            Divider()
            VStack(spacing: 0) {
                if let message = model.errorMessage {
                    PreferencesErrorBar(message: message) { model.errorMessage = nil }
                    Divider()
                }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .navigationTitle(Text(pane.title))
        .frame(minWidth: 740, idealWidth: 860, maxWidth: 1180, minHeight: 500, idealHeight: 660, maxHeight: 1100)
        // What an action of these panes leads to in the main window (the plan of an Add, a question before a build) shows there: bring it forward
        .onChange(of: model.gatherRequest?.id) { _, id in if id != nil { openWindow(id: "main") } }
        .onChange(of: model.confirmation?.id) { _, id in if id != nil { openWindow(id: "main") } }
    }

    @ViewBuilder
    private var content: some View {
        switch pane {
        case .general: PreferencesGeneralPane()
        case .appearance: PreferencesAppearancePane()
        case .library: PreferencesLibraryPane()
        case .building: PreferencesBuildingPane()
        case .engines: PreferencesEnginesPane()
        case .devices: PreferencesDevicesPane()
        case .saves: PreferencesSavesPane()
        case .online: PreferencesOnlinePane()
        case .companion: PreferencesCompanionPane()
        case .updates: PreferencesUpdatesPane()
        case .requirements: PreferencesRequirementsPane()
        }
    }

    /// A count beside a pane that needs a look: an update to install, a missing requirement.
    private func badge(for item: PreferencesPane) -> Int {
        switch item {
        case .updates:
            return model.updates.hasUpdates ? 1 : 0
        case .requirements:
            let mac = model.prerequisites.filter { !$0.ok && $0.required }.count
            let engine = model.setupReport?.checks.filter { !$0.ok && $0.required }.count ?? 0
            return (model.engine == nil ? 1 : 0) + mac + engine
        default:
            return 0
        }
    }
}

/// The model's last error, over the pane: an action of these panes reports its problem here as well as in the main window.
private struct PreferencesErrorBar: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(verbatim: Redaction.redact(message))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("OK", action: dismiss)
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.orange.opacity(0.12))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Shared pieces of the panes

/// A line of state in a pane: a symbol that says what kind of news it is (never the colour alone), and the words.
struct PreferenceNote: View {
    enum Kind { case ok, info, warning, problem, working }

    let kind: Kind
    let text: Text

    init(_ kind: Kind, _ key: LocalizedStringKey) {
        self.kind = kind
        text = Text(key)
    }

    init(_ kind: Kind, verbatim: String) {
        self.kind = kind
        text = Text(verbatim: verbatim)
    }

    init(_ kind: Kind, text: Text) {
        self.kind = kind
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            icon
            text
                .foregroundStyle(kind == .info ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        switch kind {
        case .working:
            ProgressView().controlSize(.small)
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
        case .info:
            Image(systemName: "info.circle").foregroundStyle(.secondary).accessibilityHidden(true)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel(Text("Warning"))
        case .problem:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).accessibilityLabel(Text("Problem"))
        }
    }
}

/// A file or folder, with the home folder shown as ~ and the whole path in its help tag.
struct PreferencePath: View {
    let path: String

    init(_ path: String) { self.path = path }

    var body: some View {
        let shown = Redaction.redact(path)
        Text(verbatim: shown)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .help(shown)
    }
}

/// An icon button with its name as the label VoiceOver reads and the help tag shows.
struct PreferenceIconButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .help(title)
    }
}
