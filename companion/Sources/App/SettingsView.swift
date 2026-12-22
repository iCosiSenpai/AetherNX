import SwiftUI

/// Settings: the look, following the Mac's (once paired), the motion, and the app's version. It is a place of the iPad's sidebar and a sheet on an
/// iPhone (SettingsSheet in CompanionApp.swift); the look it chooses is the one on screen at once.
struct SettingsPage: View {
    @Environment(LookStore.self) private var look
    @Environment(MacLink.self) private var link
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @State private var showsIntro = false
    @State private var showsWhatsNew = false

    var body: some View {
        List {
            Section {
                LookChoices()
                    .listRowBackground(palette.surface)
            } header: {
                ThemedHeading("Theme")
            } footer: {
                Text("Each theme has one appearance: Next-Gen Console and Luxury Gaming are dark, Apple Premium and Neo Japanese light, as they are in AetherNX Studio.")
            }

            if !link.pairings.isEmpty {
                Section {
                    FollowMacToggle()
                } header: {
                    ThemedHeading("The Mac")
                } footer: {
                    Text(FollowMacToggle.footer(look))
                }
                .listRowBackground(palette.surface)
            }

            Section {
                MotionPicker(inList: true)
            } header: {
                ThemedHeading("Motion")
            } footer: {
                Text("Full plays the theme's motion. Reduced only fades, with nothing that travels or springs. Off plays none of the app's own animations; iOS still moves its own pages. Reduce Motion in iOS's Accessibility settings makes Full reduced.")
            }
            .listRowBackground(palette.surface)

            Section {
                Button("What's New") { showsWhatsNew = true }
                    .foregroundStyle(palette.accent)
                Button("Introduction") { showsIntro = true }
                    .foregroundStyle(palette.accent)
            } header: {
                ThemedHeading("Help")
            } footer: {
                Text("The introduction is shown again without changing the library or the pairing.")
            }
            .listRowBackground(palette.surface)

            Section {
                LabeledContent("Version") {
                    Text(verbatim: version)
                        .foregroundStyle(palette.secondary)
                }
            } header: {
                ThemedHeading("About")
            }
            .listRowBackground(palette.surface)
        }
        .sheet(isPresented: $showsWhatsNew) {
            WhatsNewSheet(releases: CompanionWhatsNewCatalog.releases(for: WhatsNewPolicy.reopen(
                current: ReleaseVersion.current ?? WhatsNewPolicy.unrecordedBaseline, catalogue: CompanionWhatsNewCatalog.versions)))
                .themed(palette, motion)
        }
        .fullScreenCover(isPresented: $showsIntro) {
            NavigationStack {
                IntroPages(mode: .replay)
                    .navigationTitle("Introduction")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showsIntro = false }
                        }
                    }
            }
            .themed(palette, motion)
        }
        .scrollContentBackground(.hidden)
        .background(palette.window)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(short) (\(build))"
    }
}
