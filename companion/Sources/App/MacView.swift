import SwiftUI
import UIKit

/// The Mac's page: the Macs whose AetherNX is on this network, pairing with one, and the build or install it runs. An iPhone shows it as a sheet
/// (MacSheet in CompanionApp.swift), an iPad as a place of its sidebar.
struct MacPage: View {
    @Environment(MacLink.self) private var link
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @State private var pairingWith: FoundMac?
    @State private var scanning = false
    /// What a scanned code says when it cannot pair (expired, another version, not AetherNX's): shown as an alert.
    @State private var notice: String?

    var body: some View {
        List {
            Group {
                statusSection
                if let job = link.job {
                    Section {
                        JobProgressView(job: job, live: link.isConnected)
                            .padding(.vertical, 2)
                    } header: {
                        // a job the Mac still reports as running, while the link is gone, is the last one seen: not a job running now
                        ThemedHeading(job.isRunning && link.isConnected ? "Running on the Mac" : "Last on the Mac")
                    }
                }
                foundSection
                if !away.isEmpty { awaySection }
            }
            .listRowBackground(palette.row)
        }
        .scrollContentBackground(.hidden)
        .background(palette.window)
        .navigationTitle("Mac")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $pairingWith) { mac in PairView(mac: mac) }
        .sheet(isPresented: $scanning) { ScanSheet(onCode: scanned) }
        .alert(Text(verbatim: "AetherNX"), isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
        .onAppear { link.pageOpened() }
        .onDisappear {
            link.pageClosed()
            link.clearPairing()   // a result shown here is not shown again on the next visit
        }
    }

    /// A code the camera read: a code that can pair starts pairing with the Mac it names; the rest says why it cannot.
    private func scanned(_ text: String) {
        switch LinkPairingLink.read(text) {
        case .offer(let offer):
            link.pairScanned(offer)
        case let reading:
            notice = LinkText.reading(reading)
        }
    }

    /// The Macs this device paired with that are not on this network now.
    private var away: [MacPairing] {
        link.pairings.filter { pairing in !link.macs.contains { $0.id == pairing.mac } }
    }

    private var statusSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: link.isConnected ? "macbook.and.iphone" : "macbook")
                    .font(.title3)
                    .foregroundStyle(link.isConnected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)   // the status beside it says it
                VStack(alignment: .leading, spacing: 3) {
                    Text(LinkText.status(link))
                        .font(.body.weight(.medium))
                    if MacLink.isScripted {
                        Text("A scripted Mac, for the demo: nothing here is on the network.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 2)
            if let offer = link.scanning {
                HStack {
                    ProgressView()
                    Text("Looking for \(offer.mac) on this network…")
                        .font(.callout)
                }
                Button("Stop Looking", role: .cancel) {
                    link.cancelScan()
                    link.clearPairing()
                }
            }
            if let problem = link.problem {
                Label(LinkText.problem(problem), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(palette.warning)
                if problem == .localNetworkDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } else if !link.isConnected, problem != .unpaired {   // unpaired: trying again cannot help, pairing again can
                    Button("Try Again") { link.reconnect() }
                }
            }
            if let name = link.unpairedMac, !link.isConnected {
                // the one step an old pairing needs: the Mac is in sight, so its code is typed; else the code is scanned
                Button("Pair Again") {
                    if let mac = link.macs.first(where: { $0.name == name }) { pairingWith = mac } else { scanning = true }
                }
            }
            if case .failed(let problem) = link.pairing, pairingWith == nil, !scanning {
                Label(LinkText.problem(problem), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(palette.warning)
            }
        }
    }

    private var foundSection: some View {
        Section {
            Button { scanning = true } label: {
                Label("Scan the Code on the Mac", systemImage: "qrcode.viewfinder")
            }
            ForEach(link.macs) { mac in
                let known = link.known(mac) != nil
                HStack(spacing: 12) {
                    Image(systemName: "macbook")
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(minWidth: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: mac.name)
                            .font(.body.weight(.medium))
                        Text(state(of: mac, known: known))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !known {
                        Button { pairingWith = mac } label: { Text("Pair").lineLimit(1).frame(minWidth: 72) }
                            .buttonStyle(ThemedButtonStyle(role: .primary))
                            .fixedSize()   // as wide as its word, in every language and at every text size
                    }
                }
                .padding(.vertical, 2)
                .swipeActions {
                    if known {
                        Button("Forget", role: .destructive) { link.forget(mac.id) }
                    }
                }
            }
        } header: {
            ThemedHeading("On this network")
        } footer: {
            // the empty note is a footnote, not a row: it says why the list is empty, and what to do about it
            VStack(alignment: .leading, spacing: 6) {
                if link.macs.isEmpty {
                    Text(MacLink.isScripted ? "The demo looks for no Mac." : "No Mac found yet.")
                }
                Text("In AetherNX on the Mac, open Settings › Companion and turn on the live link. The Mac and this device must be on the same network. Swipe a paired Mac to forget it.")
            }
        }
    }

    private func state(of mac: FoundMac, known: Bool) -> String {
        if link.connectedMac == mac.id { return String(localized: "Connected") }
        if known { return String(localized: "Paired") }
        return mac.isPairing ? String(localized: "It shows a pairing code") : String(localized: "Not paired")
    }

    private var awaySection: some View {
        Section {
            ForEach(away) { pairing in
                HStack(spacing: 12) {
                    Image(systemName: "macbook")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: pairing.name)
                            .font(.body.weight(.medium))
                        Text("Paired \(pairing.paired.formatted(date: .abbreviated, time: .omitted))")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
                .swipeActions {
                    Button("Forget", role: .destructive) { link.forget(pairing.mac) }
                }
            }
        } header: {
            ThemedHeading("Paired, not on this network now")
        }
    }
}

/// Pairing with a Mac: the code of 16 symbols it shows, typed here.
private struct PairView: View {
    @Environment(\.palette) private var palette
    let mac: FoundMac
    @Environment(MacLink.self) private var link
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var scanning = false
    @State private var notice: String?
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Code", text: $code, prompt: Text(verbatim: "XXXX-XXXX-XXXX-XXXX"))
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(.title3, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .focused($typing)
                } header: {
                    Text("The code on the Mac")
                } footer: {
                    Text("In AetherNX on \(mac.name), open Settings › Companion and choose Pair an iPhone or iPad. Type the code it shows: it is good for two minutes.")
                }
                Section {
                    Button { scanning = true } label: {
                        Label("Scan the Code on the Mac", systemImage: "qrcode.viewfinder")
                    }
                } footer: {
                    Text("The QR code beside the code on the Mac pairs this device with the Mac it names, as typing does.")
                }
                if let notice {
                    Section {
                        Label(notice, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(palette.warning)
                    }
                }
                if case .failed(let problem) = link.pairing {
                    Section {
                        Label(LinkText.problem(problem), systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(palette.warning)
                    }
                }
            }
            .navigationTitle("Pair with the Mac")   // short: the Mac's name, in the footer, would be cut in an inline title
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if link.pairing == .working {
                        ProgressView()
                    } else {
                        // the Mac as the network shows it now: whether it shows a code decides what a refusal means
                        Button("Pair") { link.pair(with: link.macs.first(where: { $0.id == mac.id }) ?? mac, typed: code) }
                            .disabled(LinkKeys.code(typed: code) == nil)
                    }
                }
            }
            .onAppear {
                link.clearPairing()
                typing = true
            }
            .onChange(of: link.pairing) { _, state in
                if case .done = state {
                    JobNotice.askPermission()
                    dismiss()
                }
            }
            .sheet(isPresented: $scanning) { ScanSheet(onCode: scanned) }
        }
        .presentationDetents([.medium, .large])
    }

    /// A code the camera read: a code that can pair is paired with the Mac it names (the scanned Mac, not necessarily the one chosen here).
    private func scanned(_ text: String) {
        notice = nil
        switch LinkPairingLink.read(text) {
        case .offer(let offer):
            link.pairScanned(offer)
        case let reading:
            notice = LinkText.reading(reading)
        }
    }
}

/// A job of the Mac as the phone follows it: the game, the step it is at and how far, or how it ended.
struct JobProgressView: View {
    let job: BuildProgress
    /// Whether the Mac is connected now. A running job with no link shows its last stage and when the Mac was last heard, with no progress bar.
    var live = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(minWidth: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: job.game ?? LinkText.jobTitle(job))
                    .font(.body.weight(.medium))
                if job.game != nil {
                    Text(verbatim: LinkText.jobTitle(job))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if job.isRunning, !live {
                    Text(LinkText.progress(job))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text(LinkText.lastSeen(job))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if job.isRunning {
                    ProgressView(value: job.fraction ?? 0)
                        .padding(.vertical, 3)
                    Text(LinkText.progress(job))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if let eta = job.eta, eta.isFinite, eta >= 45 {   // a Mac's figure, clamped: an absurd one would trap converting to Int
                        Text("About \(Int((min(eta, 86_400) / 60).rounded(.up))) min left in this step")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(LinkText.result(job))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch job.state {
        case .running: job.isInstall ? "arrow.down.app" : "hammer"
        case .succeeded: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .cancelled: "stop.circle"
        }
    }

    private var tint: AnyShapeStyle {
        switch job.state {
        case .running: AnyShapeStyle(.tint)
        case .succeeded: AnyShapeStyle(.green)
        case .failed: AnyShapeStyle(.red)
        case .cancelled: AnyShapeStyle(.secondary)
        }
    }
}

/// The Mac's job above the library's games: tap it for the Mac's page. One that ended stays until it is put away.
struct JobBanner: View {
    let job: BuildProgress
    let open: () -> Void
    @Environment(MacLink.self) private var link
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            JobProgressView(job: job, live: link.isConnected)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture(perform: open)
                .accessibilityAddTraits(.isButton)
            if !job.isRunning {
                Button {
                    link.dismissJob()
                } label: {
                    Label("Put Away", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(palette.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .themedSurface()
    }
}

/// On a game's page: asks the connected Mac to install the game on this device, and says what the Mac did with it.
struct InstallFromMac: View {
    let titleId: String
    @Environment(MacLink.self) private var link

    var body: some View {
        // the wait of a request is counted from the clock, so the view looks again each minute
        TimelineView(.everyMinute) { timeline in
            let answer = link.answers[titleId.uppercased()]
            let job = link.job.flatMap { $0.titleId == titleId.uppercased() && $0.isRunning ? $0 : nil }
            let waiting = answer.map { MacLink.isPending($0) && timeline.date.timeIntervalSince($0.at) < MacLink.answerWait } ?? false
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    JobNotice.askPermission()
                    link.requestInstall(titleId: titleId)
                } label: {
                    Label("Install from the Mac", systemImage: "macbook.and.iphone")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ThemedButtonStyle())
                .disabled(!link.isConnected || job != nil || waiting)
                Text(caption(answer: answer, job: job, waiting: waiting))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func caption(answer: MacLink.Answer?, job: BuildProgress?, waiting: Bool) -> String {
        if let job { return LinkText.progress(job) }
        guard link.isConnected else { return String(localized: "Your Mac is not connected: open AetherNX on it, on the same network as this device.") }
        if let answer, MacLink.isPending(answer), !waiting { return String(localized: "The Mac has not answered for four minutes. Ask again when someone is at the Mac.") }
        if let answer { return LinkText.answer(answer) }
        return String(localized: "The Mac builds the game if it has to and installs it on this device. It asks for your OK there the first time.")
    }
}
