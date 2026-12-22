import SwiftUI
import WidgetKit
import UIKit

// What every widget builds on: the look the snapshot names, the entry a timeline holds, the neutral state, and a game's cover or its neutral tile.
// Nothing here reads a preference of its own: the look comes from the snapshot the app wrote (Core/LiveActivity.swift).

extension Palette {
    /// The palette of the look the snapshot names; Apple Premium when it names none.
    static func widget(_ theme: String?) -> Palette {
        Palette.of(theme.flatMap(CompanionTheme.init(rawValue:)) ?? Appearance.proposed)
    }
}

/// One moment of a widget: what the snapshot said then, or the neutral state when there is no snapshot.
struct SnapshotEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent

    /// The look of the snapshot; Apple Premium for the neutral state.
    var theme: String? {
        if case .ready(let snapshot) = content { return snapshot.theme }
        return nil
    }
}

/// The timeline of the widgets that show the library and the Mac: the snapshot the app last wrote, read again every thirty minutes and when the
/// app writes a new one (WidgetCenter.reloadAllTimelines, App/SharedSnapshot.swift). No timer runs in the widget.
struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, content: .neutral)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        // One entry now, and one at each moment the Mac's state goes stale by itself (MacHeadline.changes)
        let snapshot = SnapshotStore.shared().read()
        let now = Date.now
        let entries = ([now] + MacHeadline.changes(snapshot, after: now)).map { SnapshotEntry(date: $0, content: WidgetContent.of(snapshot)) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }

    private func entry() -> SnapshotEntry {
        SnapshotEntry(date: .now, content: WidgetContent.of(SnapshotStore.shared().read()))
    }
}

/// The neutral state: the app's name, and the one line that says what to do (no App Group in this build, or nothing written yet). A tap opens the app.
struct NeutralView: View {
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AetherNX")
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.accent)
            Text("Open AetherNX Companion to share your library")
                .font(.footnote)
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// A game's icon copy from the shared container, or the neutral tile: an SF Symbol on the look's tint.
struct CoverView: View {
    let titleId: String
    let palette: Palette
    var corner: CGFloat = 10

    var body: some View {
        Group {
            if let url = SnapshotStore.shared().coverURL(titleId: titleId), let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    palette.accent.opacity(0.18)
                    Image(systemName: "gamecontroller.fill")
                        .font(.title3)
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The date of a save, as the widgets write it.
func savedText(_ date: Date?) -> String? {
    date.map { String(localized: "Last save \($0.formatted(date: .abbreviated, time: .shortened))") }
}
