import SwiftUI

/// What's New: after an update, the release's highlights (each with a way to its feature, when there is one), then the settings the
/// update touched, one page each with the real control (WhatsNewControl), then Done. Also the release notes of the versions, and the
/// GitHub page. It is a sheet of the window, shown once per new version by the launch (WhatsNewTrigger) and again from Help and Settings.
/// Every page is a step of its own, so each control keeps its own scrolling and nothing scrolls inside a scrolling page.
struct WhatsNewSheet: View {
    let releases: [WhatsNewRelease]
    @Environment(StudioPresentation.self) private var presentation
    @Environment(MotionGate.self) private var gate
    @Environment(\.studioPalette) private var palette
    @State private var page: Page
    @State private var returnPage: Page = .highlights
    @State private var forward = true
    /// The opening: the mark and the cards arrive once, then stay at rest (MotionGate: nothing runs after this).
    @State private var arrived = false

    /// `page`: where it opens (studio/tools/snapshots.swift draws each page).
    init(releases: [WhatsNewRelease], page: Page = .highlights) {
        self.releases = releases
        _page = State(initialValue: page)
    }

    enum Page: Hashable {
        case highlights
        case setting(ReviewSetting)
        case notes
    }

    /// Each setting once, in the order the releases name them (newest release first), and only those with a control.
    private var settings: [SettingReview] {
        var seen = Set<ReviewSetting>()
        return releases.flatMap(\.settings).filter { WhatsNewControl.hasControl($0.setting) && seen.insert($0.setting).inserted }
    }

    private var steps: [Page] { [.highlights] + settings.map { .setting($0.setting) } }

    private var stepIndex: Int? { steps.firstIndex(of: page) }

    private var newest: String { releases.first?.version.description ?? UpdateCenter.currentVersion }

    private var isLast: Bool { page == steps.last }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: Text("What's New"), subtitle: Text("AetherNX \(newest)")) {
                Button("Close") { presentation.close() }
                    .keyboardShortcut(.cancelAction)
            }
            if steps.count > 1 { rail }
            content
                .id(page)
                .transition(pageTransition)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            footer
        }
        .frame(minWidth: 600, idealWidth: 680, minHeight: 560, idealHeight: 660)
        .background(palette.window)
        .onAppear {
            presentation.whatsNewInput = handle
            withAnimation(gate.animation(.smooth(duration: 0.5), reduced: .easeOut(duration: 0.2))) { arrived = true }
            announce()
        }
        .onDisappear { presentation.whatsNewInput = nil }
        .onChange(of: page) { _, _ in announce() }
        .onKeyPress(.leftArrow) { go(back: true); return .handled }
        .onKeyPress(.rightArrow) { go(back: false); return .handled }
    }

    // MARK: Steps

    /// The steps as dots: the current one long. Its VoiceOver value says which step of how many.
    private var rail: some View {
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                Capsule()
                    .fill(index == stepIndex ? palette.accent : palette.secondary.opacity(0.35))
                    .frame(width: index == stepIndex ? 22 : 7, height: 7)
                    .animation(gate.animation(.smooth(duration: 0.3), reduced: .easeInOut(duration: 0.15)), value: stepIndex)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Steps"))
        .accessibilityValue(Text("\((stepIndex ?? 0) + 1) of \(steps.count)"))
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .highlights: highlights
        case .setting(let setting):
            if let review = settings.first(where: { $0.setting == setting }) { settingPage(review) }
        case .notes: notes
        }
    }

    private var pageTransition: AnyTransition {
        guard gate.level == .full else { return .opacity }
        return .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                           removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
    }

    private func go(to target: Page, forward isForward: Bool) {
        guard target != page else { return }
        forward = isForward
        withAnimation(gate.animation(.smooth(duration: 0.35), reduced: .easeInOut(duration: 0.15))) { page = target }
    }

    private func next() {
        if isLast { presentation.close(); return }
        guard let index = stepIndex else { return }
        go(to: steps[index + 1], forward: true)
    }

    private func back() {
        if page == .notes { go(to: returnPage, forward: false); return }
        guard let index = stepIndex, index > 0 else { return }
        go(to: steps[index - 1], forward: false)
    }

    private func go(back isBack: Bool) {
        if isBack { back() } else if page != .notes { next() }
    }

    private func notesOpened() {
        returnPage = page
        go(to: .notes, forward: true)
    }

    /// A controller: left and right turn the steps, A goes on (Done on the last), and B closes the sheet (sheetInput).
    private func handle(_ event: Gamepad.Event) {
        switch event {
        case .primary: if page == .notes { go(to: returnPage, forward: false) } else { next() }
        case .left: go(back: true)
        case .right: go(back: false)
        default: break
        }
    }

    private func announce() {
        // The page's words are read by VoiceOver where it lands; the announcement says where it is (Step 2 of 4)
        let spoken: String
        switch page {
        case .notes: spoken = String(localized: "All Release Notes")
        default: spoken = String(localized: "Step \((stepIndex ?? 0) + 1) of \(steps.count)")
        }
        AccessibilityNotification.Announcement(spoken).post()
    }

    // MARK: Pages

    private var highlights: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                opening
                ForEach(releases, id: \.version) { release in
                    VStack(alignment: .leading, spacing: 12) {
                        if releases.count > 1 {
                            Text("AetherNX \(release.version.description)")
                                .font(palette.headingFont)
                                .textCase(palette.headingCase)
                                .foregroundStyle(palette.headingInk)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.top, 6)
                        }
                        ForEach(Array(release.highlights.enumerated()), id: \.offset) { index, highlight in
                            card(highlight, index: index)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .scrollIndicators(.automatic)
    }

    /// The opening: the theme's own light on its ground, the mark drawing itself, then the version and the words after it. The light goes on
    /// while the page is seen; the rest happens once.
    private var opening: some View {
        let theme = palette.theme, ink = AmbientStage.ink(theme), full = gate.level == .full
        return ZStack(alignment: .leading) {
            AmbientStage(theme: theme, gain: gate.level == .full ? 1 : 0, running: gate.ambientRuns)
            HStack(spacing: 20) {
                ZStack {
                    BrandGlyph().trim(from: 0, to: arrived || !full ? 1 : 0)
                        .stroke(ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .animation(full ? .easeInOut(duration: 1.1) : nil, value: arrived)
                    BrandGlyph().fill(theme == .neoJapanese ? NeoPalette.vermilion : theme == .luxuryGaming ? Luxury.gold : ink)
                        .opacity(arrived ? 1 : 0)
                        .animation(gate.animation(.easeOut(duration: 0.5).delay(0.75), reduced: .easeOut(duration: 0.2)), value: arrived)
                }
                .frame(width: 66, height: 64)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: "AetherNX \(newest)")
                        .font(.system(size: 30, weight: .bold))
                        .tracking(-0.8)
                    Text("Here is what changed, and what you may want to review.")
                        .font(.callout)
                        .opacity(0.86)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(ink)
                .opacity(arrived ? 1 : 0)
                .offset(x: arrived || !full ? 0 : -18)
                .animation(gate.animation(.smooth(duration: 0.6).delay(0.35), reduced: .easeOut(duration: 0.2)), value: arrived)
            }
            .padding(.horizontal, 26)
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: palette.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func card(_ highlight: WhatsNewHighlight, index: Int) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: highlight.symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 40, height: 40)
                .background(palette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: palette.controlRadius, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(highlight.title)
                    .font(.headline)
                    .foregroundStyle(palette.ink)
                Text(highlight.text)
                    .font(.callout)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let pane = highlight.opens {
                    Button("Open in Settings") { presentation.openSettings(pane) }
                        .buttonStyle(StudioControlButtonStyle())
                        .padding(.top, 4)
                        .accessibilityHint(Text(pane.title))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
        .opacity(arrived ? 1 : 0)
        .offset(y: arrived || gate.level != .full ? 0 : 12)
        .animation(gate.animation(.smooth(duration: 0.45).delay(0.55 + 0.07 * Double(min(index, 6))), reduced: .easeOut(duration: 0.2)), value: arrived)
    }

    /// One setting: what changed and what it was before, then its own control, as Settings draws it.
    private func settingPage(_ review: SettingReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(review.title)
                    .font(palette.titleFont)
                    .foregroundStyle(palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(review.changed)
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let before = review.before {
                    Text(before)
                        .font(.callout)
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            WhatsNewControl.view(for: review.setting)
                .studioForm(StudioFormLayout(leading: 24, trailing: 24, top: 8, bottom: 18, maxWidth: 680), palette: palette)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Every shown version's notes, from the app's CHANGELOG, with its release page. A version the app has no notes for says so.
    private var notes: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                let changelog = ReleaseNotesText.bundled()
                ForEach(releases, id: \.version) { release in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AetherNX \(release.version.description)")
                            .font(palette.headingFont)
                            .foregroundStyle(palette.ink)
                            .accessibilityAddTraits(.isHeader)
                        if let text = changelog.flatMap({ ReleaseNotesText.section(of: release.version, in: $0) }) {
                            Text(verbatim: ReleaseNotes.plain(text))
                                .font(.callout)
                                .foregroundStyle(palette.ink)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text("The notes of this version are on its release page.")
                                .font(.callout)
                                .foregroundStyle(palette.secondary)
                        }
                        Link(destination: UpdateCenter.releasesPage.appending(path: "tag/v\(release.version.description)")) {
                            Text("Release Page")
                        }
                        .foregroundStyle(palette.accent)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .scrollIndicators(.automatic)
    }

    // MARK: Foot

    private var footer: some View {
        SheetFooter {
            if page != .highlights {
                Button("Back") { back() }
            }
            if page != .notes {
                Button("All Release Notes") { notesOpened() }
            }
            Spacer(minLength: 10)
            if page == .notes {
                Button("Back to What's New") { go(to: returnPage, forward: false) }
                    .buttonStyle(StudioProminentButtonStyle())
            } else if isLast {
                Button("Done") { presentation.close() }
                    .buttonStyle(StudioProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Next") { next() }
                    .buttonStyle(StudioProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}
