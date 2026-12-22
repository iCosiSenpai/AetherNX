import SwiftUI

/// The first run, in a few pages: what the app does, the look and motion, pairing with the Mac (optional), and the library (a folder or the
/// demo). Shown while there is no library; repeated from Settings › Introduction, where the library choices are left out.
struct WelcomeView: View {
    var body: some View {
        IntroPages(mode: .firstRun)
    }
}

/// The introduction's pages. `firstRun` ends with the library: a folder or the demo, and the app leaves the introduction when one is chosen.
/// `replay` only reads, so its last page ends with Done and changes nothing.
struct IntroPages: View {
    enum Mode { case firstRun, replay }

    let mode: Mode
    var onDone: () -> Void = {}
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private let pageCount = 4

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                FeaturesPage().tag(0)
                LookPage().tag(1)
                PairPage().tag(2)
                LibraryPage(mode: mode, onDone: finish).tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .animation(motion.animation(.page), value: page)

            footer
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
        }
        .background(palette.window.ignoresSafeArea())
        .foregroundStyle(palette.ink)
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Button("Back") { withAnimation(motion.animation(.page)) { page -= 1 } }
                .buttonStyle(ThemedButtonStyle())
                .frame(width: 110)
                .opacity(page > 0 ? 1 : 0)
                .disabled(page == 0)
                .accessibilityHidden(page == 0)
            PageDots(count: pageCount, current: page)
                .frame(maxWidth: .infinity)
            if page < pageCount - 1 {
                Button(page == 0 ? "Start" : "Next") { withAnimation(motion.animation(.page)) { page += 1 } }
                    .buttonStyle(ThemedButtonStyle(role: .primary))
                    .frame(width: 110)
            } else if mode == .replay {
                Button("Done") { finish() }
                    .buttonStyle(ThemedButtonStyle(role: .primary))
                    .frame(width: 110)
            } else {
                Color.clear.frame(width: 110, height: 44)
            }
        }
        .frame(maxWidth: 620)
    }

    private func finish() {
        onDone()
        dismiss()
    }
}

/// Progress as dots, read by VoiceOver as one value: "Page 2 of 4".
private struct PageDots: View {
    let count: Int
    let current: Int
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? palette.accent : palette.separator)
                    .frame(width: index == current ? 22 : 8, height: 8)
            }
        }
        .animation(nil, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Introduction"))
        .accessibilityValue(Text("Page \(current + 1) of \(count)"))
    }
}

/// A page's content, centred and at most a readable width, scrolling when the text is larger than the screen (Dynamic Type, landscape).
private struct PageScaffold<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                content
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 24)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The page's title, read as a heading.
private struct PageTitle: View {
    let text: LocalizedStringKey
    @Environment(\.palette) private var palette

    var body: some View {
        Text(text)
            .font(palette.titleFont)
            .foregroundStyle(palette.ink)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Page 1: what the app does, with its mark. The parts come in one after another (a fade and a rise in full motion, a fade when reduced,
/// nothing when off), once, when the page first shows.
private struct FeaturesPage: View {
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @State private var shown = false

    var body: some View {
        PageScaffold {
            AppMark()
                .frame(width: 112, height: 112)
                .scaleEffect(shown ? 1 : 0.85)
                .opacity(shown ? 1 : 0)
            PageTitle(text: "AetherNX Companion")
                .opacity(shown ? 1 : 0)
            VStack(alignment: .leading, spacing: 16) {
                FeatureRow(symbol: "square.stack.3d.up", text: "Your games from AetherNX on the Mac, with their saves, mods and cheats.")
                FeatureRow(symbol: "icloud", text: "Kept in step through iCloud Drive, in the folder you choose.")
                FeatureRow(symbol: "macbook.and.iphone", text: "Paired with the Mac, it shows what the Mac is building and when it is done.")
            }
            .padding(18)
            .themedSurface()
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : (motion.level == .full ? 12 : 0))
        }
        .onAppear(perform: reveal)
    }

    private func reveal() {
        withAnimation(motion.animation(.page)) { shown = true }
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
                .frame(width: 30)
                .accessibilityHidden(true)
            Text(text)
                .font(.body)
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Page 2: the look and the motion. Both are the Settings' own controls, so a choice made here is the one Settings shows.
private struct LookPage: View {
    @Environment(\.palette) private var palette

    var body: some View {
        PageScaffold {
            PageTitle(text: "Choose a theme")
            Text("Four themes, as in AetherNX on the Mac. You can change the theme at any time in Settings.")
                .font(.body)
                .foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center)
            VStack(spacing: 0) {
                LookChoices()
            }
            .padding(.vertical, 6)
            .themedSurface()
            VStack(alignment: .leading, spacing: 8) {
                ThemedHeading("Motion")
                VStack(spacing: 0) {
                    MotionPicker()
                }
                .padding(.vertical, 6)
                .themedSurface()
                Text("Reduce Motion in iOS's Accessibility settings makes Full reduced.")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
            }
        }
    }
}

/// Page 3, optional: pairing with the Mac by its QR code, read with the same scanner as the Mac page. Skipping it changes nothing; the Mac page
/// pairs later.
private struct PairPage: View {
    @Environment(MacLink.self) private var link
    @Environment(\.palette) private var palette
    @State private var scanning = false
    @State private var notice: String?

    var body: some View {
        PageScaffold {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 56, weight: .regular))
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            PageTitle(text: "Pair with the Mac")
            Text("On the Mac, in AetherNX, open Settings › Companion, turn on the live link and choose Pair an iPhone or iPad. Scan the QR code it shows: a code works only while the Mac shows it.")
                .font(.body)
                .foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center)
            Button {
                scanning = true
            } label: {
                Label("Scan the Code", systemImage: "camera.viewfinder")
            }
            .buttonStyle(ThemedButtonStyle(role: .primary))
            .frame(maxWidth: 360)
            if let notice {
                Text(notice)
                    .font(.callout)
                    .foregroundStyle(palette.warning)
                    .multilineTextAlignment(.center)
            }
            Text("Optional. You can pair later from the Mac page.")
                .font(.footnote)
                .foregroundStyle(palette.secondary)
        }
        .sheet(isPresented: $scanning) { ScanSheet(onCode: scanned) }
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

/// Page 4: the library. A first run chooses the AetherNX folder (iCloud Drive or another provider) or the demo library; a replay only closes.
private struct LibraryPage: View {
    let mode: IntroPages.Mode
    let onDone: () -> Void
    @Environment(LibraryStore.self) private var store
    @Environment(WhatsNewStore.self) private var whatsNew
    @Environment(\.palette) private var palette
    @State private var picking = false

    var body: some View {
        PageScaffold {
            Image(systemName: "folder.badge.gearshape")
                .font(.system(size: 56, weight: .regular))
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            PageTitle(text: mode == .firstRun ? "Your library" : "Your library is unchanged")
            if mode == .firstRun {
                VStack(alignment: .leading, spacing: 14) {
                    Step(number: 1, text: "On the Mac, in AetherNX: Settings → General → Cloud saves → iCloud Drive › AetherNX.")
                    Step(number: 2, text: "Here, choose iCloud Drive › AetherNX. Each game you built or installed from the Mac has a folder there.")
                    Step(number: 3, text: "In each game's app, choose that game's folder in Cloud saves, so the save goes through it.")
                }
                .padding(18)
                .frame(maxWidth: 420, alignment: .leading)
                .themedSurface()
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
                Text("The games stay their own apps: iOS lets no app install or run another app's code. This one keeps their folders in order and opens them.")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("Choosing a folder or the demo library is done on the first run. Your folder and your games stay as they are.")
                    .font(.body)
                    .foregroundStyle(palette.secondary)
                    .multilineTextAlignment(.center)
                Button("Done", action: onDone)
                    .buttonStyle(ThemedButtonStyle(role: .primary))
                    .frame(maxWidth: 360)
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
