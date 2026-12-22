import SwiftUI

@main
struct CompanionApp: App {
    @State private var store = LibraryStore()
    /// The live link with AetherNX Studio on the Mac (LinkSupport.swift).
    @State private var lifecycle = LinkLifecycle()

    var body: some Scene {
        WindowGroup {
            RootView(lifecycle: lifecycle)
                .environment(store)
                .environment(lifecycle.link)
        }
    }
}

struct RootView: View {
    let lifecycle: LinkLifecycle
    @Environment(LibraryStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    /// A pairing code a link opened from outside (the system Camera, a message) holds: the person says yes before it pairs.
    @State private var offer: LinkPairingLink.Offer?

    var body: some View {
        @Bindable var store = store
        Group {
            if store.source == .none {
                WelcomeView()
            } else {
                LibraryView()
            }
        }
        .alert(Text(verbatim: "AetherNX"), isPresented: Binding(get: { offer != nil }, set: { if !$0 { offer = nil } }), presenting: offer) { offer in
            Button("Pair") {
                lifecycle.link.pairScanned(offer)
                lifecycle.link.showsPage = true
            }
            Button("Not Now", role: .cancel) {}
        } message: { offer in
            Text("Pair this device with \(offer.mac)? Pair only with a Mac you own, and only with a code its screen shows now.")
        }
        .onOpenURL { url in open(url) }
        .task(id: store.source) { await store.reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.reload() } }   // iCloud may have brought changes from the Mac meanwhile
        }
        .onChange(of: scenePhase, initial: true) { _, phase in lifecycle.phaseChanged(to: phase) }
        .alert(Text(verbatim: "AetherNX"), isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }
}

extension RootView {
    /// A link from outside: a pairing code asks first (the alert above); anything else of ours says why it cannot pair.
    fileprivate func open(_ url: URL) {
        let reading = LinkPairingLink.read(url.absoluteString)
        if case .offer(let found) = reading {
            offer = found
        } else {
            store.message = LinkText.reading(reading) ?? ""
        }
    }
}
