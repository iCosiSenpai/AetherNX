import AppKit
import QuickLookUI
import SwiftUI

/// The screenshots of one game (`game`), or of every game in the library (nil), as a grid of thumbnails. A thumbnail is decoded when its
/// cell comes on screen, at the size it is drawn (ThumbnailCache). Return or Space opens Quick Look; ⌘C copies the picture; Delete (⌘⌫)
/// moves it to the Trash after a question; the context menu offers the same, plus Share and Show in Finder. Nothing is written to the
/// album: a capture leaves it only by the Trash.
struct CapturesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette
    /// The game whose captures these are; nil for the captures of every game.
    var game: Game?

    @State private var captures: [Captures.Capture]?
    @State private var pending: Captures.Capture?
    @State private var problem: String?
    @State private var reloads = 0

    private var titleIDs: [String] {
        if let game { return game.titleId.map { [$0] } ?? [] }
        return model.games.compactMap(\.titleId)
    }

    private struct LoadKey: Equatable {
        let titleIDs: [String]
        let reloads: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let captures {
                if captures.isEmpty {
                    empty
                } else {
                    grid(captures)
                }
            } else {
                ProgressView("Reading the captures…").frame(maxWidth: .infinity, minHeight: 120)
            }
            if let problem {
                Label(problem, systemImage: "xmark.octagon").font(.callout).foregroundStyle(.paletteProblem).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: LoadKey(titleIDs: titleIDs, reloads: reloads)) {
            let ids = titleIDs
            let read = await Task.detached(priority: .utility) { Captures.list(titleIDs: ids, home: FileManager.default.homeDirectoryForCurrentUser) }.value
            captures = read
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reloads += 1 }
        .alert(String(localized: "Move the capture to the Trash?"), isPresented: pendingShown, presenting: pending) { capture in
            Button("Move to Trash", role: .destructive) { trash(capture) }
            Button("Cancel", role: .cancel) {}
        } message: { capture in
            Text("\(capture.name) goes to the Trash. You can put it back until the Trash is emptied.")
        }
    }

    private var pendingShown: Binding<Bool> {
        Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            if let captures, !captures.isEmpty {
                let size = captures.reduce(Int64(0)) { $0 + $1.size }
                Text("Captures: \(captures.count) · \(size.fileSize) on this Mac")
                    .font(.callout).foregroundStyle(palette.secondary)
            }
            Spacer(minLength: 8)
            if let id = game?.titleId {
                Button("Show Folder in Finder") { Finder.reveal(Captures.folder(for: id).path) }
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(game == nil ? "No captures yet." : "No captures of \(game?.name ?? "") yet.")
                .font(.callout)
            Text("Take one while a game is open with Window › Take Screenshot (⌘⇧S), or with the controller's Capture button. The picture goes to the game's album.")
                .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func grid(_ captures: [Captures.Capture]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12, alignment: .top)], alignment: .leading, spacing: 14) {
            ForEach(captures) { capture in
                cell(capture)
            }
        }
    }

    private func cell(_ capture: Captures.Capture) -> some View {
        Button { preview(capture) } label: {
            VStack(alignment: .leading, spacing: 6) {
                CaptureThumbnail(url: capture.url)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .background(palette.window)
                    .clipShape(RoundedRectangle(cornerRadius: min(palette.radius, 10), style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: min(palette.radius, 10), style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
                Text(verbatim: name(of: capture)).font(.caption.weight(.medium)).lineLimit(1)
                Text(capture.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(palette.secondary)
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Capture of \(name(of: capture)), \(capture.date.formatted(date: .abbreviated, time: .shortened))"))
        .accessibilityHint(Text("Opens it in Quick Look"))
        .accessibilityAction(named: Text("Move to Trash")) { pending = capture }
        .onKeyPress(.space) { preview(capture); return .handled }
        .onKeyPress(.return) { preview(capture); return .handled }
        .onDeleteCommand { pending = capture }
        .onCopyCommand { [NSItemProvider(contentsOf: capture.url)].compactMap { $0 } }
        .contextMenu {
            Button("Open in Quick Look") { preview(capture) }
            ShareLink(item: capture.url) { Label("Share", systemImage: "square.and.arrow.up") }
            Button("Copy Image") { copy(capture) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([capture.url]) }
            Divider()
            Button("Move to Trash…", role: .destructive) { pending = capture }
        }
    }

    /// The game's name for a capture of several games; the file's own name for one game.
    private func name(of capture: Captures.Capture) -> String {
        if game != nil { return capture.name }
        return model.games.first { $0.titleId == capture.titleID }?.name ?? capture.name
    }

    /// Quick Look on the captures shown, from the chosen one, with the arrow keys moving through them.
    private func preview(_ capture: Captures.Capture) {
        let urls = (captures ?? []).map(\.url)
        QuickLookPanel.show(urls, selected: capture.url)
    }

    private func copy(_ capture: Captures.Capture) {
        guard let image = NSImage(contentsOf: capture.url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    private func trash(_ capture: Captures.Capture) {
        Captures.trash(capture) { error in
            if let error { problem = error.localizedDescription }
            reloads += 1
        }
    }
}

/// The system's Quick Look panel over a list of files: the panel's own arrow keys move through them, and Space or Escape closes it.
@MainActor
final class QuickLookPanel: NSObject, QLPreviewPanelDataSource {
    private static let shared = QuickLookPanel()
    private var urls: [URL] = []

    static func show(_ urls: [URL], selected: URL) {
        shared.urls = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = shared
        panel.reloadData()
        panel.currentPreviewItemIndex = urls.firstIndex(of: selected) ?? 0
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { urls.indices.contains(index) ? urls[index] as NSURL : nil }
    }
}

/// One capture's picture, decoded at the size of its cell and only when the cell is on screen.
private struct CaptureThumbnail: View {
    let url: URL
    @State private var image: CGImage?
    @Environment(\.studioPalette) private var palette

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").font(.title2).foregroundStyle(palette.secondary).accessibilityHidden(true)
            }
        }
        .task(id: url) { image = await ThumbnailCache.shared.image(at: url.path, maxPixels: 420) }
    }
}

/// The captures of a game, in its Details: the grid, under the section's title.
struct CapturesDetails: View {
    let game: Game

    var body: some View {
        DetailsGroup(title: "Captures") {
            Text("The pictures this game's windows took, from its album on this Mac.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            CapturesView(game: game)
        }
    }
}
