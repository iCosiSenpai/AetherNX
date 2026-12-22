import SwiftUI
import UIKit

/// The first run, in a few pages: what the app does, the look and motion, pairing with the Mac (optional), and the library (a folder or the
/// demo). Shown while there is no library; repeated from Settings › Introduction, where the library choices are left out. A person who has been
/// through it (a library forgotten, a folder iOS lost) comes back at the library's page: the others are one Back away, never shown again first.
struct WelcomeView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(WhatsNewStore.self) private var whatsNew

    var body: some View {
        IntroPages(mode: .firstRun, start: whatsNew.isKnown || store.message != nil ? IntroLayout.pages - 1 : 0)
    }
}

/// The introduction's pages and its wheel (IntroWheel.swift), which goes with the person from the first to the last. `firstRun` ends with the
/// library: a folder or the demo, and the app leaves the introduction when one is chosen. `replay` only reads, so it ends with Done and changes nothing.
struct IntroPages: View {
    enum Mode { case firstRun, replay }

    let mode: Mode
    let start: Int
    let onDone: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(MacLink.self) private var link
    /// The page the scroll is at, and the one shown: the second follows the first with the look's motion.
    @State private var position: Int?
    @State private var page: Int
    /// The last page that has come in (IntroLayout.reached): each comes in once, and is as it was left when one goes back to it.
    @State private var reached = -1
    @State private var scroll = IntroScroll()
    @AccessibilityFocusState private var heading: Int?

    init(mode: Mode, start: Int = 0, onDone: @escaping () -> Void = {}) {
        self.mode = mode
        self.start = start
        self.onDone = onDone
        _position = State(initialValue: start)
        _page = State(initialValue: start)
    }

    private var isFull: Bool { motion.level == .full }
    private var isLarge: Bool { textSize.isAccessibilitySize }

    var body: some View {
        GeometryReader { geometry in
            let place = IntroLayout.place(in: geometry.size, page: isFull ? page : nil, largeText: isLarge)
            let layout = place.beside ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 0))
            VStack(spacing: 0) {
                layout {
                    if place.side > 0 {
                        IntroWheel(page: page, arrived: reached >= 0, isPaired: !link.pairings.isEmpty, side: place.side, scroll: scroll)
                            .padding(place.beside ? .leading : .top, place.beside ? 24 : 8)
                    }
                    pages
                }
                footer
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
            }
        }
        .background(palette.window.ignoresSafeArea())
        .foregroundStyle(palette.ink)
        .sensoryFeedback(.selection, trigger: page)
        .onAppear { reached = max(reached, start) }
        .onDisappear { leaveLink() }
        .onChange(of: position) { _, now in
            guard let now, now != page else { return }
            withAnimation(motion.animation(.page)) { page = now }
            Task { heading = now }   // VoiceOver goes to the new page's title once it can be read, and not on from the button that turned it
        }
    }

    private var pages: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(0..<IntroLayout.pages, id: \.self) { index in
                    content(index)
                        .environment(\.pageArrived, reached >= index)
                        .containerRelativeFrame(.horizontal)
                        // Where nothing travels a page is shown by a fade in its place; under the finger the next one is there to be pulled in
                        .opacity(isFull || scroll.byFinger || index == page ? 1 : 0)
                        .accessibilityHidden(index != page)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $position)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.containerSize.width > 0 ? geometry.contentOffset.x / geometry.containerSize.width : 0
        } action: { _, now in
            scroll.progress = now
            let come = IntroLayout.reached(reached, progress: now)
            if come != reached { reached = come }
        }
        .onScrollPhaseChange { _, phase in
            scroll.byFinger = phase == .tracking || phase == .interacting || phase == .decelerating
        }
    }

    @ViewBuilder
    private func content(_ index: Int) -> some View {
        switch index {
        case 0: FeaturesPage(heading: $heading)
        case 1: LookPage(heading: $heading)
        case 2: PairPage(heading: $heading)
        default: LibraryPage(mode: mode, heading: $heading)
        }
    }

    // MARK: The foot

    private var footer: some View {
        VStack(spacing: 12) {
            if isLarge { dots }
            HStack(spacing: 16) {
                if page > 0 || !isLarge {
                    Button { turn(-1) } label: { Text("Back").frame(minWidth: 78) }
                        .buttonStyle(ThemedButtonStyle())
                        .modifier(FootButton(isLarge: isLarge))
                        .opacity(page > 0 ? 1 : 0)
                        .disabled(page == 0)
                        .accessibilityHidden(page == 0)
                }
                if !isLarge { dots.frame(maxWidth: .infinity) }
                if page < IntroLayout.pages - 1 {
                    Button { turn(1) } label: { Text(page == 0 ? "Start" : "Next").frame(minWidth: 78) }
                        .buttonStyle(ThemedButtonStyle(role: .primary))
                        .modifier(FootButton(isLarge: isLarge))
                } else if mode == .replay {
                    Button { finish() } label: { Text("Done").frame(minWidth: 78) }
                        .buttonStyle(ThemedButtonStyle(role: .primary))
                        .modifier(FootButton(isLarge: isLarge))
                } else if !isLarge {
                    Color.clear.frame(width: 110, height: 44)   // the first run ends with a choice of the page itself: the dots stay in the middle
                }
            }
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
    }

    private var dots: some View { PageDots(count: IntroLayout.pages, current: page) }

    private func turn(_ by: Int) {
        let next = min(max((position ?? page) + by, 0), IntroLayout.pages - 1)
        if isFull {
            withAnimation(motion.animation(.page)) { position = next }
        } else {
            position = next   // the page is there at once; what fades is its content
        }
    }

    private func finish() {
        onDone()
        dismiss()
    }

    /// The introduction closes: a device that paired with nothing stops looking for Macs, unless a scanned code is still being used.
    private func leaveLink() {
        guard link.scanning == nil, link.pairing != .working else { return }
        link.pageClosed()
    }
}

/// A button of the foot: as wide as its word (never cut in a longer language), or, at the largest text sizes, its half of the row.
private struct FootButton: ViewModifier {
    let isLarge: Bool

    func body(content: Content) -> some View {
        if isLarge {
            content.lineLimit(1).minimumScaleFactor(0.5)
        } else {
            content.lineLimit(1).fixedSize()
        }
    }
}

/// Progress as dots, read by VoiceOver as one value: "Page 2 of 4".
private struct PageDots: View {
    let count: Int
    let current: Int
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? palette.accent : palette.ink.opacity(0.22))
                    .frame(width: index == current ? 22 : 8, height: 8)
            }
        }
        .transaction { if motion.level != .full { $0.animation = nil } }   // the long dot travels: only where things may
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Introduction"))
        .accessibilityValue(Text("Page \(current + 1) of \(count)"))
    }
}

/// A page's content, centred and at most a readable width, scrolling when the text is larger than the screen (Dynamic Type, landscape). The
/// indicator flashes as the page comes when there is more below.
private struct PageScaffold<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.pageArrived) private var arrived

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                content
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(trigger: arrived)
    }
}

/// The page's title, read as a heading, where VoiceOver goes when the page comes.
private struct PageTitle: View {
    let text: LocalizedStringKey
    let page: Int
    let heading: AccessibilityFocusState<Int?>.Binding
    @Environment(\.palette) private var palette

    var body: some View {
        Text(text)
            .font(palette.titleFont)
            .foregroundStyle(palette.ink)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused(heading, equals: page)
    }
}

/// Page 1: what the app does, a line at a time, as the wheel's chips come out.
private struct FeaturesPage: View {
    let heading: AccessibilityFocusState<Int?>.Binding

    var body: some View {
        PageScaffold {
            PageTitle(text: "AetherNX Companion", page: 0, heading: heading)
                .arrives(1)
            VStack(alignment: .leading, spacing: 16) {
                FeatureRow(symbol: "square.stack.3d.up", text: "Your games from AetherNX on the Mac, with their saves, mods and cheats.")
                    .arrives(3)
                FeatureRow(symbol: "icloud", text: "Kept in step through iCloud Drive, in the folder you choose.")
                    .arrives(5)
                FeatureRow(symbol: "macbook.and.iphone", text: "Paired with the Mac, it shows what the Mac is building and when it is done.")
                    .arrives(7)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .themedSurface()
            .arrives(2)
        }
    }
}

private struct FeatureRow: View {
    let symbol: String
    let text: LocalizedStringKey
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(palette.accent)
                .frame(minWidth: 30)
                .accessibilityHidden(true)
            Text(text)
                .font(.body)
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Page 2: the look and the motion. Both are the Settings' own controls, so a choice made here is the one Settings shows; the wheel brings the
/// chosen look to its top.
private struct LookPage: View {
    let heading: AccessibilityFocusState<Int?>.Binding
    @Environment(\.palette) private var palette

    var body: some View {
        PageScaffold {
            PageTitle(text: "Choose a theme", page: 1, heading: heading)
                .arrives(0)
            Text("Four themes, as in AetherNX on the Mac. You can change the theme at any time in Settings.")
                .font(.body)
                .foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .arrives(1)
            VStack(spacing: 10) {
                LookChoices()
            }
            .padding(14)
            .themedSurface()
            .arrives(2)
            VStack(alignment: .leading, spacing: 8) {
                ThemedHeading("Motion")
                MotionPicker()
                Text("Reduce Motion in iOS's Accessibility settings makes Full reduced.")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .arrives(4)
        }
    }
}

/// Page 3, optional: pairing with the Mac by its QR code, read with the same scanner as the Mac page, or by its typed code on that page. What
/// becomes of a scanned code is said here: looking for the Mac, pairing, paired, or why not. Skipping it changes nothing.
private struct PairPage: View {
    let heading: AccessibilityFocusState<Int?>.Binding
    @Environment(MacLink.self) private var link
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(\.openURL) private var openURL
    @State private var scanning = false
    @State private var typing = false
    /// The scanner closed for the typed code: the Mac's page opens once it is gone.
    @State private var wantsTyping = false
    @State private var notice: String?

    /// The Mac this device paired with last.
    private var paired: MacPairing? { link.pairings.max { $0.paired < $1.paired } }

    var body: some View {
        PageScaffold {
            PageTitle(text: "Pair with the Mac", page: 2, heading: heading)
                .arrives(0)
            Text("On the Mac, in AetherNX, open Settings › Companion, turn on the live link and choose Pair an iPhone or iPad. Scan the QR code it shows: a code works only while the Mac shows it.")
                .font(.body)
                .foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .arrives(1)
            state
                .font(.callout)
                .animation(motion.animation(.select), value: link.pairing)
                .animation(motion.animation(.select), value: link.scanning)
            VStack(spacing: 12) {
                Button {
                    notice = nil
                    link.clearPairing()
                    scanning = true
                } label: {
                    Label("Scan the Code", systemImage: "camera.viewfinder")
                }
                .buttonStyle(ThemedButtonStyle(role: paired == nil ? .primary : .plain))
                Button("Type the Code Instead") { typing = true }
                    .buttonStyle(ThemedButtonStyle())
            }
            .disabled(link.scanning != nil || link.pairing == .working)
            .frame(maxWidth: 420)
            .arrives(3)
            Text("Optional. You can pair later from the Mac page.")
                .font(.footnote)
                .foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .arrives(4)
        }
        .sheet(isPresented: $scanning, onDismiss: {
            if wantsTyping { typing = true }
            wantsTyping = false
        }) {
            ScanSheet(onCode: scanned, onType: { wantsTyping = true }).themed(palette, motion)
        }
        .sheet(isPresented: $typing) { MacSheet().themed(palette, motion) }
        .onChange(of: link.pairing) { _, now in
            if case .done = now { JobNotice.askPermission() }   // as on the Mac page: pairing is what a notification answers
        }
    }

    @ViewBuilder
    private var state: some View {
        if let offer = link.scanning {
            VStack(spacing: 8) {
                working(Text("Looking for \(offer.mac) on this network…"))
                if link.problem == .localNetworkDenied { denied }
                Button("Stop Looking", role: .cancel) {
                    link.cancelScan()
                    link.clearPairing()
                }
                .frame(minHeight: 44)
            }
        } else if link.pairing == .working {
            working(Text("Pairing…"))
        } else if link.problem == .localNetworkDenied, case .failed = link.pairing {
            denied   // the Mac was not found because iOS does not let the app look: that is the reason to say
        } else if case .failed(let problem) = link.pairing {
            warning(LinkText.problem(problem))
        } else if let notice {
            warning(notice)
        } else if let paired {
            Label("Paired with \(paired.name)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(palette.ok)
        }
    }

    private var denied: some View {
        VStack(spacing: 8) {
            warning(LinkText.problem(.localNetworkDenied))
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .frame(minHeight: 44)
        }
    }

    private func working(_ text: Text) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            text
        }
        .accessibilityElement(children: .combine)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(palette.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func scanned(_ text: String) {
        switch LinkPairingLink.read(text) {
        case .offer(let offer):
            notice = nil
            link.pairScanned(offer)
        case let reading:
            notice = LinkText.reading(reading)
        }
    }
}

/// Page 4: the library. A first run chooses the AetherNX folder (iCloud Drive or another provider) or the demo library; a replay only says that
/// nothing changed.
private struct LibraryPage: View {
    let mode: IntroPages.Mode
    let heading: AccessibilityFocusState<Int?>.Binding
    @Environment(LibraryStore.self) private var store
    @Environment(WhatsNewStore.self) private var whatsNew
    @Environment(\.palette) private var palette
    @State private var picking = false

    var body: some View {
        PageScaffold {
            PageTitle(text: mode == .firstRun ? "Your library" : "Your library is unchanged", page: 3, heading: heading)
                .arrives(0)
            if mode == .firstRun {
                VStack(alignment: .leading, spacing: 14) {
                    Step(number: 1, text: "On the Mac, in AetherNX: Settings › Saves, Mods & Cheats › Cloud Saves, then choose iCloud Drive › AetherNX.")
                        .arrives(2)
                    Step(number: 2, text: "Here, choose iCloud Drive › AetherNX. Each game you built or installed from the Mac has a folder there.")
                        .arrives(4)
                    Step(number: 3, text: "In each game's app, choose that game's folder in Cloud saves, so the save goes through it.")
                        .arrives(6)
                }
                .padding(18)
                .frame(maxWidth: 420, alignment: .leading)
                .themedSurface()
                .arrives(1)
                VStack(spacing: 12) {
                    Button {
                        picking = true
                    } label: {
                        Label("Choose the AetherNX Folder", systemImage: "folder")
                    }
                    .buttonStyle(ThemedButtonStyle(role: .primary))
                    Button {
                        whatsNew.recordFirstRun()
                        store.useDemo()
                    } label: {
                        Text("Look at a Demo Library")
                    }
                    .buttonStyle(ThemedButtonStyle())
                }
                .frame(maxWidth: 420)
                .arrives(7)
                Text("The games stay their own apps: iOS lets no app install or run another app's code. This one keeps their folders in order and opens them.")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .arrives(8)
            } else {
                Text("Choosing a folder or the demo library is done on the first run. Your folder and your games stay as they are.")
                    .font(.body)
                    .foregroundStyle(palette.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .arrives(1)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                whatsNew.recordFirstRun()
                store.choose(url)
            }
        }
    }
}

private struct Step: View {
    let number: Int
    let text: LocalizedStringKey
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .callout) private var badge: CGFloat = 26

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: "\(number)")
                .font(.callout.bold().monospacedDigit())
                .foregroundStyle(palette.primaryInk)
                .frame(width: badge, height: badge)
                .background(palette.primaryFill, in: .rect(cornerRadius: min(palette.controlRadius, badge / 2)))
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The app's mark, drawn: no picture file to ship.
struct AppMark: View {
    /// The side it is drawn at: its symbols have the sizes of this one, so another side is a scale of it.
    static let drawn: CGFloat = 112

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.24, green: 0.18, blue: 0.62), Color(red: 0.93, green: 0.42, blue: 0.52)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(.white)
            Image(systemName: "icloud.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
                .offset(x: 30, y: -30)
        }
        .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
        .accessibilityHidden(true)
    }
}
