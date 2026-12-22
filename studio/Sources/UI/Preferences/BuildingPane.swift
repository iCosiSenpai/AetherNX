import SwiftUI

/// Building: what Prepare asks first, what a build keeps, the pipeline archive, the Mac apps' signing identity and the extra options every build gets.
/// What a game's main button builds is the destination of the main window's top bar, not a setting here.
struct PreferencesBuildingPane: View {
    @AppStorage(Pref.asksBeforeBuild) private var asksBeforeBuild = true
    @AppStorage(Pref.keepsAwake) private var keepsAwake = true
    @AppStorage(Pref.keepExtracted) private var keepExtracted = true
    @AppStorage(Pref.pipelineArchive) private var pipelineArchive = true
    @AppStorage(Pref.macSigningIdentity) private var signingIdentity = ""
    @AppStorage(Pref.extraArguments) private var extraArguments = ""

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $asksBeforeBuild) {
                    Text("Ask before preparing a game")
                    Text("Shows the engine, the options and the space it needs first. Off: the button prepares at once.")
                }
                Toggle(isOn: $keepsAwake) {
                    Text("Keep the Mac awake while a job runs")
                    Text("The display can still turn off. Closing a MacBook's lid still puts it to sleep.")
                }
            } header: {
                Text("Preparing Games")
            }

            Section {
                Toggle(isOn: $keepExtracted) {
                    Text("Keep extracted game files")
                    Text("The next build of the game is much faster. They take about as much space as the game.")
                }
                Toggle(isOn: $pipelineArchive) {
                    Text("Include pre-built shader pipelines")
                    Text("No stutter the first time a scene appears, for a longer build and a bigger app.")
                }
            } header: {
                Text("Speed and Disk Space")
            } footer: {
                Text("Xcode projects, installs on a device and iPhone builds with the game files separate always keep the extracted files: they are made from them. A game prepared with choices of its own keeps those.")
            }

            Section {
                LabeledContent("Signing identity") {
                    TextField("Signing identity", text: $signingIdentity, prompt: Text("Ad-hoc"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .frame(maxWidth: 320)
                }
            } header: {
                Text("Mac Apps")
            } footer: {
                Text("A Developer ID Application identity from your keychain lets the Mac app open on other Macs. Left empty, the app is signed ad hoc and opens on this Mac only.")
            }

            Section {
                LabeledContent("Extra build options") {
                    TextField(text: $extraArguments, prompt: Text(verbatim: "--allow-damaged")) {
                        Text("Extra build options")
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .frame(maxWidth: 320)
                }
                if let words = AppModel.splitArguments(extraArguments) {
                    if !words.isEmpty {
                        PreferenceNote(.info, text: Text("Every build gets these words: \(words.map { "[\($0)]" }.joined(separator: " "))"))
                    }
                } else {
                    PreferenceNote(.problem, "A quote is not closed. No build starts until it is closed or removed.")
                }
            } header: {
                Text("Advanced")
            } footer: {
                Text("Added at the end of every build and install command, split as a shell would split them: quotes keep a value with spaces together. Use them when a game's notes or a bug report asks for an option.")
            }

            Section {
                PreferenceNote(.info, "What a game's main button makes follows the destination chosen in the main window's top bar: Mac, iPhone or iPad.")
            }
        }
    }
}
