import SwiftUI

/// What each stage of a build or an install does, in the player's words. The scripts give each stage a code beside its English name
/// (docs/frontends.md, `stage` events' `name_i18n`); ToolStage tells the stage by its code, else by the start of the English name for an older
/// engine, and a stage it does not know shows by its name, in the app's language when the engine's table has it.
enum StageGuide {
    struct Entry {
        let title: String
        let detail: String
    }

    static func entry(for stage: ToolLine) -> Entry? { ToolStage(stage).map(entry) ?? engineInstall(stage) }
    static func entry(for stage: String) -> Entry? { entry(for: ToolLine(stage)) }

    static func entry(_ stage: ToolStage) -> Entry {
        switch stage {
        case .copyBuild:
            Entry(title: String(localized: "Copying the build"),
                  detail: String(localized: "The build folder and the Mac app go to their new disk, file by file. The originals stay until the copy is checked."))
        case .checkCopy:
            Entry(title: String(localized: "Checking the copy"),
                  detail: String(localized: "Every file of the copy is compared with the original: names, links and sizes."))
        case .removeOriginal:
            Entry(title: String(localized: "Freeing the old disk"),
                  detail: String(localized: "The original build folder and Mac app are deleted; the game now uses the copy."))
        case .gatherPackages:
            Entry(title: String(localized: "Gathering game files"),
                  detail: String(localized: "Each game's base, updates and DLC go into its own folder: moved on the same disk, copied from another disk, where the original stays."))
        case .checkGameFolders:
            Entry(title: String(localized: "Checking the game folders"),
                  detail: String(localized: "Every package is in its game's folder at its full size, and each folder holds one game."))
        case .decompress:
            Entry(title: String(localized: "Decompressing the packages"),
                  detail: String(localized: "Compressed packages (.nsz, .xcz) are turned into plain ones, once: the next builds reuse them."))
        case .buildID:
            Entry(title: String(localized: "Identifying the game version"),
                  detail: String(localized: "Reads the code modules to find the exact build of the game, which decides the profile and the patches it gets."))
        case .survey:
            Entry(title: String(localized: "Studying the game"),
                  detail: String(localized: "A game without a profile is surveyed: its files, modules and what it asks of the system, to propose a starting profile."))
        case .addOnContent:
            Entry(title: String(localized: "Add-on content"),
                  detail: String(localized: "The DLC is unpacked and packed like the game's own files, so the app finds it as the console would."))
        case .extract:
            Entry(title: String(localized: "Extracting the game files"),
                  detail: String(localized: "Your keys decrypt the package; its code (ExeFS) and data (RomFS) are copied out. Kept extracted files make the next build much faster."))
        case .checkFiles:
            Entry(title: String(localized: "Checking the game files"),
                  detail: String(localized: "The start of every file is read to be sure nothing is damaged or missing before the long steps."))
        case .pack:
            Entry(title: String(localized: "Packing the game data"),
                  detail: String(localized: "The game's data goes into one RomFS image, which the app reads quickly and which copies to a device in one piece."))
        case .rewrite:
            Entry(title: String(localized: "Adapting the game code"),
                  detail: String(localized: "The game's ARM64 modules are rewritten for Apple's memory and process rules: the heart of making the game native."))
        case .collectShaders:
            Entry(title: String(localized: "Collecting shaders"),
                  detail: String(localized: "The game runs for a moment on the Mac so the shaders it makes while running can be collected and translated ahead of time."))
        case .heapCheck:
            Entry(title: String(localized: "Checking memory use"),
                  detail: String(localized: "A short start measures how much memory the game asks for, so the app reserves enough on the device."))
        case .addressRegions:
            Entry(title: String(localized: "Mapping the address space"),
                  detail: String(localized: "Places the game's memory where Apple's systems allow it, as the console laid it out."))
        case .shaderSplit:
            Entry(title: String(localized: "Finding the shaders"),
                  detail: String(localized: "Every GPU program in the game files is found and sorted by kind. On a large game this reads hundreds of thousands of entries."))
        case .translateShaders:
            Entry(title: String(localized: "Translating the shaders to Metal"),
                  detail: String(localized: "The Switch GPU's shaders are translated for Apple's GPUs. The longest step the first time; later builds reuse the cache."))
        case .pipelines:
            Entry(title: String(localized: "Prebuilding the graphics pipelines"),
                  detail: String(localized: "The pipelines are compiled now for the device's GPU, so a scene does not stutter the first time it appears. Minutes when the shaders changed."))
        case .engine:
            Entry(title: String(localized: "Building the engine"),
                  detail: String(localized: "Compiles HorizonNative, the engine that plays the game in place of the console's system, with this game's settings."))
        case .macApp:
            Entry(title: String(localized: "Making the Mac app"),
                  detail: String(localized: "Puts the engine, the translated shaders and the game data together into an app you open from the Finder."))
        case .ipa:
            Entry(title: String(localized: "Packing the IPA"),
                  detail: String(localized: "The iPhone and iPad app goes into one IPA file, ready to sideload."))
        case .prepareXcode:
            Entry(title: String(localized: "Preparing the Xcode project"),
                  detail: String(localized: "Writes the project that Xcode signs for your device: the engine, the shaders, the icon and the game's own settings."))
        case .appBuild:
            Entry(title: String(localized: "Building the app"),
                  detail: String(localized: "Compiles the iPhone and iPad app with Xcode's tools."))
        case .sign:
            Entry(title: String(localized: "Signing for your device"),
                  detail: String(localized: "Xcode signs the app with your Apple team for the chosen iPhone or iPad, and makes the provisioning profile it needs."))
        case .install:
            Entry(title: String(localized: "Installing on the device"),
                  detail: String(localized: "The app is copied to the device. A large game takes minutes: keep the device unlocked and near the Mac (a cable is the fastest)."))
        case .copyGameFiles:
            Entry(title: String(localized: "Copying the game files to the device"),
                  detail: String(localized: "The game data goes to the app's own folder on the device, once: later installs of the app keep it there."))
        }
    }

    /// An engine's install (`aethernx engines install`, and a build that installs its engine first): by its code (`engines.stage_download`,
    /// `engines.stage_verify`, `engines.stage_install`, nxkit's own), else by the English "download <engine> <version>", "verify <engine> <version>"
    /// or "verify the nxkit release", "install <engine> <version>".
    static func engineInstall(_ stage: ToolLine) -> Entry? {
        var action = "", engine = ""
        if let message = stage.message {
            switch message.code {
            case "engines.stage_verify_nxkit": action = "verify-nxkit"
            case "engines.stage_install_nxkit": action = "install"; engine = "nxkit"
            case "engines.stage_download", "engines.stage_verify", "engines.stage_install":
                action = String(message.code.dropFirst("engines.stage_".count))
                if case .text(let id)? = message.args["engine"] { engine = id }
            default: break
            }
        }
        if action.isEmpty {
            if stage.english.lowercased().hasPrefix("verify the nxkit release") { action = "verify-nxkit" }
            else {
                let words = stage.english.split(separator: " ").map(String.init)
                if words.count >= 2, ["download", "verify", "install"].contains(words[0].lowercased()) { action = words[0].lowercased(); engine = words[1] }
            }
        }
        switch action {
        case "verify-nxkit":
            return Entry(title: String(localized: "Checking the nxkit release"),
                         detail: String(localized: "The release's signature by nxkit's own key, then every file against its checksum. A copy that fails a check is never installed."))
        case "download":
            return Entry(title: String(localized: "Downloading \(engine)"),
                         detail: String(localized: "From the engine's official repository on GitHub, over HTTPS only. Nothing of it runs before it is checked."))
        case "verify":
            return Entry(title: String(localized: "Checking \(engine)"),
                         detail: String(localized: "Its publisher's signature where there is one, else the checksums pinned in AetherNX or the hashes of its pinned commit. A copy that fails a check is never installed."))
        case "install":
            return Entry(title: String(localized: "Installing \(engine)"),
                         detail: String(localized: "The checked copy goes into a folder of its own, version by version, and its reports are switched off before it first runs."))
        default:
            return nil
        }
    }

    static func title(for stage: ToolLine) -> String { entry(for: stage)?.title ?? stage.text }
    static func title(for stage: String) -> String { title(for: ToolLine(stage)) }

    /// A step within a stage in the player's words: its code's text when the step has one, else one of the usual English names.
    static func step(_ step: ToolLine) -> String {
        if let message = step.message, let text = ToolText.render(message) { return text }
        return Self.step(step.english)
    }

    /// A step within a stage, as the scripts name it, in the player's words when it is one of the usual ones.
    static func step(_ step: String) -> String {
        switch step.lowercased() {
        case "compiling": String(localized: "compiling")
        case "linking": String(localized: "linking")
        case "signing": String(localized: "signing")
        case "provisioning": String(localized: "making the provisioning profile")
        case "copying the game files into the app": String(localized: "copying the game files into the app")
        case "starting xcodebuild", "starting": String(localized: "starting")
        case "building": String(localized: "building")
        case "checking the inputs": String(localized: "checking what changed since the last build")
        case "reading": String(localized: "reading")
        case "packing": String(localized: "packing")
        case "unpacking": String(localized: "unpacking")
        case "translating": String(localized: "translating")
        case "writing": String(localized: "writing")
        case "splitting": String(localized: "splitting")
        case "booting the game": String(localized: "starting the game")
        case "compiling mesh libraries": String(localized: "compiling mesh libraries")
        case "listing the files": String(localized: "listing the files")
        case "reading the code modules": String(localized: "reading the code modules")
        case "reading file heads": String(localized: "reading the files' headers")
        case "pruning old libraries and cache entries": String(localized: "removing old libraries and cache entries")
        case "shared fonts": String(localized: "shared fonts")
        default: step
        }
    }

    /// What a progress count counts, in words: the units the tools report (files, shaders, modules, batches, pairs, DLC).
    static func unit(_ unit: String) -> String {
        switch unit.lowercased() {
        case "files": String(localized: "files")
        case "shaders": String(localized: "shaders")
        case "modules": String(localized: "modules")
        case "batches": String(localized: "batches")
        case "pairs": String(localized: "pairs")
        default: unit
        }
    }
}
