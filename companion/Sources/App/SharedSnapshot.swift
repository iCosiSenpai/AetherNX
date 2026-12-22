import UIKit
import WidgetKit

// Keeps the shared snapshot (Core/LiveActivity.swift) in step with the library and the link, for the widgets. Written at each change; the widgets are
// reloaded only when what they show changed, not with each tick of a job's progress. Without the App Group nothing is written at all.

@MainActor
final class SharedSnapshot {
    private let store: SnapshotStore
    private var shown: CompanionSnapshot?

    init(store: SnapshotStore = .shared()) { self.store = store }

    func publish(games: [GameFolder], link: MacLink, theme: CompanionTheme, leaving: Bool = false) {
        guard store.isAvailable else { return }
        let paired = link.pairings.first { $0.mac == link.connectedMac } ?? link.pairings.first
        let mac = paired.map { pairing in
            CompanionSnapshot.Mac(name: pairing.name, connected: link.isConnected && link.connectedMac == pairing.mac,
                                  job: link.job.map { JobActivityState.make(from: $0, device: link.deviceName, stageText: LinkText.stage) })
        }
        // The icons are copied into the container first: a widget cannot read the library's folder, and `hasCover` says whether the copy is there
        for game in games {
            guard let titleId = game.titleId?.uppercased(), store.coverURL(titleId: titleId) == nil,
                  let icon = game.iconURL, let data = try? Data(contentsOf: icon) else { continue }
            store.storeCover(data, titleId: titleId)
        }
        let entries = games.compactMap { game -> CompanionSnapshot.Game? in
            guard let titleId = game.titleId?.uppercased() else { return nil }
            return CompanionSnapshot.Game(titleId: titleId, name: game.name, lastSaved: game.save?.header?.saved,
                                          hasCover: store.coverURL(titleId: titleId) != nil)
        }
        let snapshot = CompanionSnapshot(written: Date(), theme: theme.rawValue, mac: mac, games: entries)
        store.write(snapshot)
        // The app is leaving the front: the widgets are seen from now on, and what they say of the Mac counts from this snapshot
        if leaving || snapshot.shape != shown?.shape { WidgetCenter.shared.reloadAllTimelines() }
        shown = snapshot
    }
}
