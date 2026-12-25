# The iPhone and iPad companion

AetherNX Companion is an iPhone and iPad app that shows the games you installed from your Macs. From it you manage their saves, mods and cheats, and you open each game. A game can also be put inside it, and then plays there ([Games inside the Companion](#games-inside-the-companion)); the others stay apps of their own, which it opens. This page covers what iOS allows, what the companion does, the files it shares with Studio and the game apps, and what it needs to be signed. The prototype is in [`companion/`](../companion): phase 1, and a first version of phase 2's live link. 

- [Install it on your iPhone or iPad](#install-it-on-your-iphone-or-ipad)
- [What iOS allows](#what-ios-allows)
- [What the companion does](#what-the-companion-does)
- [Games inside the Companion](#games-inside-the-companion)
- [The game folder](#the-game-folder)
- [How it talks to the Mac](#how-it-talks-to-the-mac)
- [The look](#the-look)
- [Signing, entitlements and containers](#signing-entitlements-and-containers)
- [Live Activities and widgets](#live-activities-and-widgets)
- [What the game apps read](#what-the-game-apps-read)
- [The prototype](#the-prototype)

## Install it on your iPhone or iPad

Studio's guide does this with you, step by step: Settings › Companion › Install AetherNX Companion…, or the Companion step of the first setup. The same steps are here, for a person with a **free Apple Account** who has never used Xcode. A developer with a paid team needs fewer of them: the guide skips the steps that are already done.

**What you need:** a Mac with Xcode 26 or later (free from the Mac App Store, opened once so it finishes its first start), an iPhone or iPad with iOS 26 or later, its cable, and internet on both for the first install.

1. **Xcode and its iOS platform.** Open Xcode once and accept its license. Then in Xcode, Settings › Components, press Get next to iOS if it is not listed. `./aethernx companion status` says which of these is missing.
2. **Your Apple Account in Xcode.** Xcode › Settings › Apple Accounts › Sign In…, and sign in with your Apple ID. Two-factor sign-in asks for the code on your other devices. Then select the account and press Manage Certificates › `+` › Apple Development. Xcode shows the account as **Personal Team**: that is the free account, and it is enough.
3. **Connect the iPhone or iPad** with the cable, unlock it and choose Trust on the device. `./aethernx devices` lists it once it is paired.
4. **Developer Mode.** On the device: Settings › Privacy & Security, then scroll to the bottom to Developer Mode and turn it on. The device restarts; after it starts again, unlock it and confirm Turn On with its passcode. The row only appears once the device has been connected to Xcode.
5. **Install.** `./aethernx companion install` (or Install in Studio's guide) builds the Companion, signs it with your Personal Team and installs it on the device. It asks Xcode to make the signing profile by itself, so the first run can take a few minutes.
6. **Trust the developer on the device.** Open Settings › General › VPN & Device Management, choose your Apple Account under Developer App, and press Trust, then Trust again. The device must be online: Apple checks the developer when you trust it. Opening the Companion before this shows "Untrusted Developer", which is expected.
7. **Open AetherNX Companion, allow Local Network when it asks,** then pair it with your Mac: Studio shows a code and a QR code (Settings › Companion › Pair an iPhone or iPad), and the Companion reads the QR code with the camera or takes the typed code.

**The limits of a free account.** Apple sets them, and they apply to every free-account app, not only this one:

- An app signed with a free account works for **seven days**. After that it does not open until it is signed again: the same install, `./aethernx companion install`, or Renew in Studio's Settings › Companion. Your data is kept, since the install replaces the app and keeps its Documents.
- A free account can register **10 App IDs** every seven days and **3 devices**, and it can have **3 apps** of its own on a device at once.
- Without the App Group, the widgets show their neutral state. A free team may not carry the App Group; the install says so and goes on.

Studio tells you the day the signature ends, and gives a single gentle notice two days before. The record of the last install on each device (its date, the version, the day it ends and whether the account is free or paid) is kept in the companion's build folder on this Mac, so the status can read it without asking Apple.

**Something went wrong?** The install says what it stopped on, with the command's log, and the guide explains each kind:

- *The App ID is taken, or the device limit is reached*: wait for the oldest one to expire (seven days), or use a paid team.
- *Xcode has no iOS platform*: in Xcode, Settings › Components, press Get next to iOS (step 1).
- *Xcode cannot reach the device*: unlock it, keep it connected and trusted, and turn Developer Mode on.
- *Xcode has no Apple Account*: add it in Xcode › Settings › Apple Accounts (step 2).
- *Apple wants a new agreement accepted*: sign in at developer.apple.com/account and accept it, then install again.
- *The screen of this Mac is locked*: Xcode reads its Apple Account only in an unlocked session.

**No signing on this Mac? Use the IPA.** `./aethernx companion ipa` makes an unsigned IPA (`build/AetherNXCompanion-…-unsigned.ipa`), which a sideloading tool signs with the Apple Account of the person who uses it, on a Mac or from the device itself: [SideStore](https://docs.sidestore.io/docs/installation/prerequisites) (its own setup and its LocalDevVPN for every install and refresh) or [AltStore](https://altstore.io) (AltServer on a computer, its own setup). Apple's limits of a free account apply to them as well, and those tools renew the signature while they can reach their server.

Apple's pages: the limits of a free account are in [Apple's comparison of memberships](https://developer.apple.com/support/compare-memberships/), and the trust step and its need for internet are in [Apple's support article on VPN & Device Management](https://support.apple.com/en-us/118254) (that article names enterprise apps: a free account's developer is listed under Developer App).

The command line has the same steps for a script or a terminal: `./aethernx companion status [--json]` (one item per step, with its state, reason and fix), `./aethernx companion install [--device <UDID or name>] [--team <ID>] [--progress json] [--api-key <AuthKey_….p8> --api-key-id <ID> --api-issuer <ID>]` (the API key is for a Mac whose Xcode has no Apple ID signed in), and `./aethernx companion ipa [--out <file>]`. The JSON contracts are in [Front ends](frontends.md#installing-on-a-device).

## What iOS allows

- **An app cannot install apps, and runs only code its own team signed.** iOS loads a library from an app's Documents when the app's team signed it and the app is a development build, and refuses any other (tried on an iPhone 17 Pro Max, iOS 27.2.1: a library signed by the team ran, the same one signed ad hoc was refused, "code signature invalid"). So a game built and signed on the Mac can be copied into the Companion and run there. The Companion never builds or downloads a game, and a game made as an app of its own stays one, installed from the Mac with `./aethernx install` or Studio's Install ([Installing on a device](frontends.md#installing-on-a-device)), or sideloaded as an IPA.
- **Apps share files only in three ways:** a folder the person picks in the Files picker, an iCloud container both apps are signed with, or an App Group of the same team on the same device. Each app otherwise sees only its own sandbox.
- **One app opens another only through a URL scheme or a universal link that the other declares.** No public API opens an app by its bundle ID or lists the apps installed.
- **No daemon.** The companion reads the folders while it runs and when it comes to the front. It cannot watch them in the background or start work on the Mac by itself.

## What the companion does

Phase 1 works through the shared iCloud folder alone:

1. **Library.** It shows one card per game folder of iCloud Drive › AetherNX that has a `game.json`. The card shows the game's name, its icon and version, and when it was last saved and on which device. A folder without `game.json` is listed by its folder name, never by title ID alone, and is marked as not described yet.
2. **Open the game.** Play starts a game that is [inside the Companion](#games-inside-the-companion), and opens the app of any other with `aethernx-<title ID in lower case>://play`, and the app presses its own Play ([below](#what-the-game-apps-read)). A game app built before it declared the scheme does not answer; the companion then says to open the game from the Home Screen.
3. **Saves.** It reads the header of the cloud copy, `<title ID>/save.dmsync` ([the format](../dm/host/save_sync.c)), and shows when it was saved, from which device and how many files it holds. Back Up Now copies it into the game's `Backups` folder in iCloud. The companion lists those copies and can share them. **Restore** puts one back as the cloud's save. It checks the backup first as the engine checks a save it takes (whole, this game's, with files in it), copies the save it replaces to `Backups`, then writes the backup to `<title ID>/save.dmsync` with the time of the restore in its header. The engine takes that for a change of the cloud's save made at that time, not for a save as old as its files ([A restore](frontends.md#the-cloud-saves-folder)). Each device brings the restored save in at the game's next start and keeps its own in its backups. A device whose own save changed since its last sync asks which one to play, as for any two changed saves; where nothing asks, the restored save wins unless the device saved after the restore. A game app built before this rule reads a restored save as any other cloud save: it comes in when the device's own did not change, and where both changed and nothing asks, the one with the older files loses. Restore with the game closed on the other devices: a restore written while one of them is sending its save can lose to that send in iCloud Drive.
4. **Mods.** It lists the mods in `Mods/` by Studio's rules (a folder with a `romfs` folder inside, or Atmosphère's layout). It turns them on and off and orders them. The choice goes into `Mods/mods.json`, which Studio reads as well.
5. **Cheats.** It lists each cheat file's cheats and turns single cheats on and off by writing `<build ID>.enabled` in `Cheats/`, the file the host reads at every start ([Cheats](frontends.md#cheats)). The switch for all of a game's cheats is the same flag file the host reads, `.cheats-off-<title ID>`.

Phase 2 adds the live link with the Mac ([below](#how-it-talks-to-the-mac)). Its first version:

6. **The Mac.** The Mac page, from the library's toolbar, lists the Macs whose AetherNX is on this network and pairs with one by the code of 16 symbols that Mac shows. Once paired, the companion connects by itself whenever it is at the front.
7. **Builds and installs as they run.** A build or an install the Mac runs shows above the library and on the Mac page: the game, "Step 3 of 7: Signing for your device", how far it is, and how it ended. A job that ends while the app is away from the front gives a notification, for as long as iOS lets the app run there.
8. **Install from the Mac.** A game's page asks the connected Mac to install that game on this device. The Mac shows the request, and the page says what became of it.
9. **The theme.** The Mac's `hello` reply may carry an optional `theme` key: the raw value of Studio's theme (`studioTheme`, read from the Mac's own preference, never written by the companion). A Mac of format 2 that does not send the key, or a value this phone does not know, changes nothing: the phone keeps its own theme. The phone stores the last Mac theme and uses it only while *Follow the Mac's Theme* is on.

**The introduction.** With no library yet, the app opens on four pages: what it does, the theme and the motion, pairing with the Mac (optional), and the library, which ends it. A wheel goes with them ([`IntroWheel.swift`](../companion/Sources/App/IntroWheel.swift), the sibling of the one in Studio's setup): a dot per page, the page's symbol in the middle, and four chips that change seat from page to page. It turns under the finger, it is beside the pages when the screen is wide ([`IntroLayout.swift`](../companion/Sources/Core/IntroLayout.swift)), and it leaves a phone's screen to the words at the accessibility text sizes. Each of its scenes plays once, so nothing runs while a page is being read; with Reduced motion the pages fade in place. The pairing page says what becomes of a scanned code. Settings › Help › Introduction shows the pages again and changes nothing. A person who forgets the library, or whose folder iOS lost, comes back at the last page.

## Games inside the Companion

`./aethernx install <game folder> --in-companion` puts a game inside the Companion on the device instead of installing an app for it. **Play** starts it there, and **Game Settings** opens the game's own settings screen first, from which **Library** goes back, keeping the choices. Once a game has been opened, another one needs the Companion closed and opened again. Both that screen and the menu over the game wear the look the Companion shows (`DM_LOOK`, [GameLook.swift](../dm/ios/Sources/GameLook.swift)); a game prepared by AetherNX 2.5.0 or before keeps its old screens until it is prepared again. Nothing else is installed again: not the Companion, not the other games. The game needs no App ID, so a free Apple Account's three apps and ten App IDs no longer count the games. The command first checks that the device has room for the game and 500 MB more, and copies nothing when it has not.

Studio does the same: an install, from the Mac or asked for with **Install from the Mac** on the phone, goes inside the Companion when this Mac installed it on that device. Settings › iPhone & iPad › **Where games go** makes each game its own app instead. A game the Companion cannot run yet (below) becomes its own app by itself.

**What a game is there.** The same sources as the game's own app, linked as a dynamic library ([GameModule.h](../dm/ios/Sources/GameModule.h), `DM_GAME_MODULE=YES` in `build_ipa.sh`) and packed as `<title ID>.framework` with its tables, shader libraries, texts and icon. Each carries its own engine, so updating the engine or the Companion leaves the games already there as they are. The idea is [NX2Apple](https://github.com/LNPANDY/NX2Apple)'s, whose iPhone app holds its games the same way.

```
Documents/Games/<title ID>/          (Files › On My iPhone › AetherNX › Games)
  <title ID>.framework/              the game's code and what it was built with
  romfs.img, aoc/                    the game's files and its add-on content
  save/, save-backups/, log.txt, …   what the game writes, as its own app does in its Documents
```

- **Signing.** [game_module.py](../scripts/game_module.py) signs the framework with the certificate the Companion was signed with, so the Companion must have been installed from the same Mac (`./aethernx companion install`). The copy goes beside the one there and takes its place only once it is whole.
- **One game at a time.** The engine cannot start twice in a process: when a game closes, the app closes, and opening it again shows the library.
- **Its settings are its own.** While a game runs, the app's main bundle and standard defaults are the game's, so its texts, resources and choices are the ones of its own app, and no two games share a setting.
- **Saves.** The first install carries over what the player made in the game's own app on that device, when there is one: every user's saves and their backups, the device's save, screenshots, Miis and amiibo, the SD card, mods and cheats. Each comes whole or not at all; that app keeps its own, and the two go on apart. The game's cloud saves folder is set once to its folder in the library, and the game's settings can choose another or none. **Remove This Game…** takes the code and the files away and keeps all of that.
- **Memory.** A game has the Companion's memory limit, so the Companion asks for the Increased Memory Limit ([which tools keep it](playing.md)). A team that cannot sign it gets a Companion without it, and a large game may be closed by iOS.
- **Not yet:** a game of several programs (Super Mario 3D All-Stars), whose programs restart the app, and Metal's performance overlay, which must be on before the app draws anything.

**With a sideloading tool** (SideStore, AltStore, Feather, Sideloadly) nothing can be added from the Mac later, since the tool's certificate signs the app. `./aethernx companion ipa --game <game folder> [--game …]` makes one IPA of the Companion with those games in its `Frameworks`, which the tool signs together: one app for all of them. `--files separate` leaves the games' files out, to copy as `Games/<title ID>/romfs.img` in the app's folder with the Files app or the Finder. Adding a game means making the IPA again and installing it over the old one, which keeps the saves. The IPA holds your games: it is for you alone.

## The game folder

Studio's library folder iCloud Drive › AetherNX (Settings → Saves, Mods & Cheats → Cloud saves) holds one folder per game, named after the game; a second game of the same name gets `<game name> [<title ID>]`, so two games never share a folder (its `game.json` or marker says whose a folder is: `CloudSaves.libraryTarget`, as `CloudFolders.game` names one on the managed path) ([CloudSaves.swift](../studio/Sources/CloudSaves.swift), [Mods.swift](../studio/Sources/Mods.swift)). Google Drive's My Drive › AetherNX holds the same folders, and the saves of the layout before are moved into them ([the cloud saves layout](frontends.md#the-cloud-saves-layout)):

```
iCloud Drive › AetherNX › <game name>/
  game.json                 Studio: what the game is (below)
  icon.jpg | icon.png       Studio: the picture game.json names (a JPEG, or a PNG when it has transparency, at most 1024 pixels on a side)
  <title ID>/save.dmsync    the engine (Mac app; iPhone app when this folder is its Cloud saves folder); the companion's Restore
  Mods/<mod>/romfs/…        the player (Studio's Add…, the Files app)
  Mods/mods.json            Studio and the companion: mods on and their order
  Cheats/<build ID>.txt     the player
  Cheats/<build ID>.enabled the host and the companion: cheats on
  Cheats/.cheats-off-<title ID>   the host's master switch: no cheat runs while it exists
  Backups/<time> <device>.dmsync  the companion: copies of the cloud save
  Read me.txt               Studio, once: named in the language it ran in then (Leggimi.txt in Italian)
```

Every file is written whole, to a temporary file that is then renamed over the old one. The companion reads and writes through `NSFileCoordinator`, so iCloud Drive never syncs a half-written file. iCloud resolves two devices' writes to the same file by keeping the newer one. Studio writes `game.json` and nothing else writes it. `mods.json` and `<build ID>.enabled` change only when the player acts, so a lost write costs one toggle. `save.dmsync` has two writers: the engine, and the companion's Restore, which keeps the save it replaces in `Backups` first.

### game.json

```json
{
  "bundleId" : "io.github.icosisenpai.horizonnative.0100abcd12340000",
  "format" : 1,
  "icon" : "icon.jpg",
  "name" : "Starfall Tactics",
  "titleId" : "0100ABCD12340000",
  "version" : "1.2.0"
}
```

| Key | Meaning |
|---|---|
| `format` | `1`. A reader skips a file with a larger number it does not know. |
| `name` | The game's name, as Studio shows it. |
| `titleId` | The base title ID, 16 hex digits in upper case: the folder its save is in. |
| `version` | The game's display version (that of the newest update packed), or absent. |
| `icon` | The picture's file name in the same folder, or absent. Studio copies the icon it shows: the online icon when online art is on, else the one in the game's files. |
| `bundleId` | The iPhone or iPad app's bundle ID from the last install from this Mac (`install.json`), or absent when the game was never installed on a device. |

Studio writes the file after every library scan, and when a game's cloud folder is chosen on its page. It writes only when the content changed, so iCloud carries nothing new while the library stays the same. A game gets one when it has a title ID, it was built or installed from this Mac, and its folder is in iCloud Drive › AetherNX. That is the folder its Mac app's cloud saves use. A game with no Mac app gets the folder the library's setting gives it, made the first time with its Mods and Cheats folders. With several Macs, the last one to write wins. The keys are sorted, so two Macs with the same library write the same bytes.

### Mods/mods.json

```json
{ "format" : 1, "off" : ["Big Head Mode"], "order" : ["HD Textures", "Big Head Mode"] }
```

`order` lists mod folder names, highest priority first. Mods not listed come after it, sorted by name. `off` lists the mods turned off. Studio uses this file when it is present, instead of its preference keys `mods.order` and `mods.off`. When the player changes the list on the Mac, Studio writes both. Studio then writes `mods.folders` for the Mac app ([Mods and cheats from a front end](frontends.md#mods-and-cheats-from-a-front-end-mac)). It does that at its next scan, or when the game's page opens. The Mac app's launcher also reads the file itself at every start, before `mods.folders`, so a change made on the phone applies at its next start even when Studio is not opened. The iPhone app reads it at Play ([below](#what-the-game-apps-read)).

## How it talks to the Mac

**Phase 1: the shared iCloud folder.** Studio writes `game.json`, the icon and the Mods and Cheats folders. The engine writes the save. The companion reads them all and writes the player's choices. Nothing needs the Mac to be on, or on the same network. The cost is iCloud Drive's latency, from seconds to minutes. A file iCloud has not brought to the phone yet is listed by its name. The companion asks for it (`startDownloadingUbiquitousItem`) when it reads the library, and finds it at the next read: when the app comes to the front, or on a pull to refresh.

**Phase 2: the live link.** Studio advertises a Bonjour service `_aethernx._tcp` on the local network with Network.framework (`NWListener`), and the companion finds it with `NWBrowser`. Pairing shows a code of 16 symbols on the Mac. The code seeds a TLS pre-shared key (`NWProtocolTLS`) for the pairing, and each paired phone then connects with a key of its own, so only a paired phone connects. The messages are JSON lines:

- **From the Mac:** the events `./aethernx install --progress json` and the packing script already write ([Building: the NSP script](frontends.md#building-the-nsp-script)): `stage`, `step`, `progress`, `stage_end`, `say`. The companion shows "Step 3 of 7: Signing for your device" while a build runs, and a notification when it ends.
- **From the phone:** a request, `{"do": "install", "titleId": …, "device": <this device's name>}`. Studio shows the request and starts the same install as its own Install button. A request never runs without the Mac's own confirmation the first time a phone pairs.

The phone needs `NSLocalNetworkUsageDescription` and `NSBonjourServices` with `_aethernx._tcp` in its Info.plist (and `_http._tcp`, which the games it runs use for local play). Studio needs no new entitlement: it is not sandboxed. Its Info.plist has the same two keys, because macOS asks for the local network too. Away from home, CloudKit (records in the private database of the container below, with a subscription) could carry build results and install requests. That needs the container's CloudKit service and is left for later.

### The link's first version

The first version is in the tree: [`LinkWire.swift`](../companion/Sources/Core/LinkWire.swift) (the lines and the keys) and [`LinkTransport.swift`](../companion/Sources/Core/LinkTransport.swift) (the connections), which Studio compiles too; [`MacLink.swift`](../companion/Sources/Core/MacLink.swift), the phone's end; [`CompanionServer.swift`](../studio/Sources/CompanionServer.swift) and [`CompanionLink.swift`](../studio/Sources/CompanionLink.swift), the Mac's. What has run and what has not is under [The prototype](#the-prototype).

- **Off until turned on.** Studio listens only once the person turns on the live link in its Settings › Companion (the preference `companionLink`). The service is named as the Mac. Its TXT record has the format (`v`), the Mac's tag of the day (`id`, so a renamed Mac is still the paired one) and `pair=1` while a code shows. The tag is 16 hex digits of an HMAC-SHA256 of the day (UTC) keyed by the Mac's own ID (`LinkWire.macTag`), so the service shows another value each day and the Mac is not followed from one network or day to the next by a device that never paired with it; a Mac with no paired phone gives none. A paired phone knows the ID (the `paired` and `hello` lines carry it, inside the link) and finds its Mac by the tag of the day before, the day or the day after; it also takes the ID itself, as a Studio older than 2026-12-17 gave it. A companion older than that finds a newer Studio by its name only, as a Mac it never paired with: update both. A companion that never paired looks for Macs only while its Mac page is open, so iOS asks for the local network there and not at the first launch. One that paired looks whenever it is at the front.
- **Connections.** TCP under TLS 1.2 with a pre-shared key and an ephemeral X25519 exchange (`TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256`, both ends offering it and closing a connection that negotiated anything else), one JSON object per line, 64 KB a line at most. The key authenticates the exchange, so a key learned later does not open sessions recorded before (format 1's `TLS_PSK_WITH_AES_128_GCM_SHA256` had no such exchange). Sessions are not resumed (`sec_protocol_options_set_tls_resumption_enabled`, off at both ends): a resumed handshake proves the earlier session and not the key, and Network.framework resumes by default, so an end that had connected to a listener once got in again with any key. The phone does not connect to the service `NWBrowser` finds: it asks Bonjour for the service's host and port (`DNSServiceResolve`) and connects there. A connection made to a service itself never says that its handshake failed (Network.framework keeps it preparing), so a wrong code read as a Mac that does not answer; one made to a host and a port fails at once. A reader skips a key or a line it does not know, so a format can grow. A `hello` or `pair` of another format is refused (`{"link": "refused", "why": "format"}`). The format is 2 (`LinkWire.format`): the code of 16 symbols, a key for each phone and the ephemeral exchange came with it. The Mac keeps at most 16 connections that have not said who they are, 4 from one address, and closes the others at once: each holds a socket until its deadline (15 seconds for the handshake, 20 for the `hello`).
- **Pairing.** *Pair an iPhone or iPad…* shows a code of 16 symbols of Crockford's base32 (80 bits), in groups of four (`7KQ2-M9XA-B3CD-EF0H`), good for one phone and for two minutes. The phone takes it in any case, with or without spaces and dashes, and reads O as 0 and I or L as 1. While it shows, the listener takes a key made from it (HMAC-SHA256) in place of the phones', so only a phone that typed it completes the handshake. A handshake keyed by a short code can be tried offline against every code by someone who recorded it or answered it in the Mac's place (RFC 4279, section 7): the six digits of format 1 were a million tries, and 80 bits are out of reach. Five failed handshakes end the code, and a connection made under a code pairs only while that code shows (after *Show a New Code*, it pairs nothing). The phone sends `{"do": "pair", "format", "phone", "name", "pub"}`. The Mac answers `{"link": "paired", "mac", "name", "pub", "box"}`. `box` holds a key the Mac made for this phone alone (32 random bytes), the identity the key is named by in the handshake (`aethernx-link-2.` and 24 random hex digits) and a token for this phone, sealed with ChaCha20-Poly1305 under a key the two ends derive from an X25519 exchange and the code.
- **After pairing.** Each phone connects with its own key: the Mac's listener holds every paired phone's key under its identity. The phone's `{"do": "hello", "format", "phone", "name", "token"}` says which phone it is, and the Mac answers `{"link": "hello", "format", "mac", "name", "app"}`. An unknown phone or token is refused (`why: unpaired`), and the phone then forgets that Mac. **Forget** deletes the phone's key and token on the Mac and makes the listener again without that key: the key the phone keeps opens nothing, its handshake fails, and it says that the Mac did not take it. The other phones keep their keys and connections. The Mac keeps its ID and its phones, each with its key, in `~/Library/Application Support/io.github.icosisenpai.aethernx/companion-link.json` (format 2), readable by its owner alone. A file of format 1 (one key every phone shared) is upgraded at the link's start: the Mac keeps its ID, and the phones it listed pair again (the activity log names them); the phone drops a pairing of format 1 by itself. A file that is there and cannot be read now (no permission, a disk error) is left as it is, and the link stays off with the reason on the Companion pane; a damaged one is set aside under a name of its own with the date, and none replaces another. A file the Mac cannot write keeps the link off, and a pairing or Forget that could not be written is said on the pane. The phone keeps its pairings in the Keychain, on that device only.
- **From the Mac.** `{"link": "job", "id", "state", "kind", "target", "titleId", "game", "title", "message"}` when a build or an install starts (`running`) and when it ends (`succeeded`, `failed`, `cancelled`). Between the two, every event the script writes goes to the phones as the script wrote it. A phone that connects during a job gets the job, its ended stages, and its current stage and progress. A job that ended is told for ten minutes. Studio's other commands (an unpack, a setup step) are not told.
- **From the phone.** `{"do": "install", "id", "titleId", "device", "deviceKind"}`. Studio answers `{"link": "answer", "to": "install", "id", "state", "why"}`: `asked` (its alert shows), `started`, `queued` (behind the running job), `declined`, or `refused` with `why` (`no-game`, `no-device`, `no-engine`, `busy`, `mac`, `expired`). The alert has Install, Always Allow and Don't Install. Until Always Allow is chosen for a phone, each of its requests waits for the alert. Requests are bounded: one alert at a time and, while the device list is read for a request (the first that needs it), one request per phone; any other is answered `busy` at once and holds nothing on the Mac. An alert no one answers in 3 minutes goes, and its phone is answered `refused`, `expired`. A phone set to install without asking does so only on the device the person allowed for it: Always Allow records the alert's device by its UDID with the phone (`PairedPhone.installDevice`), and a request of that phone goes to that device when it is reachable. A request that resolves to any other device is asked at the Mac: the name decides nothing, since iOS gives an app "iPhone" and two devices can be called that. A phone turned on in the Devices page with no device yet, or paired by an earlier version, asks once and learns the device from that OK; turned off, the device is forgotten. A request whose device is not in the device list read earlier (the phone was away then) reads the list again once before it is answered `no-device`. On the phone, a request still waiting (`sent`, `asked`) when the link stops, is lost or connects again no longer holds the game's Install from the Mac; an answer that comes later on the new connection still shows. The Devices page lists the paired phones, with that switch and Forget; forgetting a phone whose request is on show declines it. The install is `AppModel.build(_:target:onDevice:)`, the Install button's own, with the same checks and the same queue.
- **The games of the Companion.** `{"do": "games", "games": [{"titleId", "name", "version", "size", "fixed"}], "free"}` from the phone after each `hello` and whenever the games it holds change: the bytes each takes, and the bytes free on the device (`fixed`: it came inside an IPA and goes only with the app; at most 200 games). Studio keeps the last list with the phone, so Settings › Companion shows it while the phone is away. To take a game out, Studio answers with `{"link": "remove", "id", "titleId", "game", "time"}`, at once or, when the phone is away, after its next `games`; the order waits in `companion-link.json` until then, can be taken back, and is dropped when the Mac installs that game again. The phone does it with the function its own **Remove This Game…** uses, which keeps what the player made, and says `{"do": "removed", "id", "titleId", "state"}`: `done`, `absent`, `newer` (the game was installed after `time`, so it stays), `fixed` or `failed`. iOS wakes no closed app for this: the Companion acts when it is opened near the Mac, and not while a game runs. A Studio or a Companion before 2.5.0 skips these lines.
- **Which device.** iOS gives an app the name "iPhone" for every iPhone, unless the app has an entitlement for the person's own name for it. So Studio takes the reachable device with the name the phone sent; else the only reachable device of the phone's kind (iPhone or iPad); else the device chosen in Settings → iPhone & iPad, if it is of that kind (an iPad's request never goes to the iPhone chosen there: the Mac answers that it found no device). An install never lands on another device than the one the alert named.

**Decisions and guesses of this version**, to confirm or change:

- *The code's key alone while it shows.* A Network.framework listener takes several pre-shared keys and picks the one the connection's identity names (seen on macOS 27.2: 40 keys on one listener). It does not say which key a connection used, so the pairing listener holds the code's key alone, to know that a connection may pair. So while a code shows, a paired phone that is not connected yet cannot connect, and each change of key (a code shown or ended, a phone paired or forgotten) starts a new listener on a new port. Connections already made stay. The new listener, started once the old one is gone, keeps the Mac's name on the network without a "(2)": seen on one Mac (macOS 27.2), with a browser in the same process, across four changes of key. Not seen from a device yet.
- *"Never without the Mac's own confirmation the first time a phone pairs"* is read as: every request of a phone asks on the Mac, until the person chooses Always Allow for that phone there.
- *A key for each phone* (format 2). The Mac cannot tell which key a connection used, so a `hello` is matched to its phone by the phone's ID and token, not by the key. That is enough: a phone's token travels only under its own key, which no other phone holds, so no phone can learn another's token by answering in the Mac's place. `CompanionServer.reset()` deletes every key; no button calls it.
- *The Mac's file, not its Keychain.* Studio is signed ad hoc on the Mac that builds it, and a Keychain item is tied to a signature that changes at each build.
- *A code to type, not a password-authenticated exchange.* 80 bits make trying every code out of reach, offline too, but the person types 16 symbols. A PAKE (SPAKE2+, CPace) would keep a short code safe; CryptoKit offers none, and one written here would be new cryptography. A QR code on the Mac that the phone scans would spare the typing: the Mac can draw it, and the phone needs a scanner or a URL scheme, which are not there yet.
- *The stage names* on the phone are Studio's (`StageGuide`), copied into the companion's `LinkText.stage`. A stage added to one list has to be added to the other.

**Limits.** No daemon: the companion follows a job only while it runs. When it leaves the front with a job running, it keeps the link for the short time iOS gives (about half a minute), so a job that ends then gives its notification. A longer one is learned of when the app comes back, for ten minutes after its end. A notification at the end of a long build with the app away needs a push from a server (APNs), or CloudKit, and is left for later. The link carries no game file, key or save: of the games a device holds, only their names, versions and sizes.

## The look

The companion takes the four themes of AetherNX Studio: Apple Premium, Next-Gen Console, Luxury Gaming and Neo Japanese. Each has its own structure, adapted to touch, and not only its palette ([`companion/Sources/App/Theme/`](../companion/Sources/App/Theme)). The values are Studio's (`StudioPalette`), copied, not shared code: the companion compiles without Studio's files.

- **Apple Premium** (light): a shelf of banners to swipe, one for each of the games saved last, over a grid of every game's cover on white.
- **Next-Gen Console** (dark): one screen, filled by the current game's picture. The covers are a row at its foot: the one that comes to the front of the row is the game on screen, larger and ringed, and the picture, the name and the light change with it.
- **Luxury Gaming** (dark): a showroom. One game stands on the stage, its cover in front of its picture, its name in a serif (Georgia), its figures between fine rules and a gold Play. The collection is under it (beside it on a wide screen), and a gold bar slides to the game taken to the stage.
- **Neo Japanese** (light paper): a magazine. Each game is a spread to turn, with its number, its name set very large and its picture askew on a vermilion sun; under the spreads, an index of words alone between rules. A short Japanese title is set in a column.

The four share the game that is current, so it stays when the theme changes. A game's page opens with the same pieces ([`companion/Sources/App/Library/`](../companion/Sources/App/Library)).

**The light.** Each theme draws its own over the current game's picture, as Studio does: a band crossing Apple Premium's banner, beams and motes in the picture's own colours in Next-Gen Console, a warm spotlight with gold dust in Luxury Gaming, the shade of leaves with a few petals in Neo Japanese ([`AmbientLight.swift`](../companion/Sources/App/Theme/AmbientLight.swift)). They are Core Animation layers that the system's render server plays at 15 to 30 frames a second (up to 60 for the band while it crosses), so the app itself does nothing for a frame. The light holds still, and nothing is drawn again, when Motion is not Full or Reduce Motion is on, in Low Power Mode, on a hot device, while the app is not in front, under a sheet, while a game runs, and after 90 seconds without a touch. A game's picture is decoded once at the size a view shows, in a cache of at most 40 MB that iOS can empty.

Each theme has one appearance, as in Studio: Next-Gen Console and Luxury Gaming are dark, Apple Premium and Neo Japanese light. The companion does not force a dark appearance on a light theme or the reverse.

**Settings** (the gear in the library's toolbar, and the sidebar on iPad) holds:

- *Appearance*: the four themes, each with a drawn sample of the look (original art); *Follow the Mac's Theme*, shown only while a Mac is paired; and *Motion*. Following, the phone takes the Mac's theme from the link each time it connects ([the `theme` key](#the-links-first-version)); the tick is on the theme on screen, and choosing one shows it at once and turns the switch off. Motion is Full, Reduced or Off. Full plays the theme's light and motion (its settling or overshooting curve, the zoom from a cover to the game page). Reduced only fades, with no movement or spring. Off plays none of the companion's own animations. iOS still moves its own pages, and Reduce Motion in iOS's Accessibility settings makes Full reduced.
- *Library*: where it is, reading it again, choosing another folder, the demo, and forgetting it.
- *Mac*: the Mac page.
- *Help*: What's New, the introduction again, and reporting a problem.
- *Support AetherNX*: the maintainer's donation pages and the repository.

Each is a button that opens a page of its own. Under them, **Made with love by iCosiSenpai** opens the repository on GitHub.

Text uses Dynamic Type styles up to the accessibility sizes. At those sizes buttons go one under the other and the grid has one column, so a title keeps the width of the page. Every control has a label and a 44-point target, and text keeps at least 4.5:1 contrast against its ground in each theme.

The preferences are in the app's UserDefaults under keys without dots: `companionTheme`, `companionMotion`, `companionFollowMac` and `companionMacTheme` (the last Mac theme received).

**Pictures.** Taken in the Simulator with the demo library, which is invented, not Nintendo art (its covers here are the original drawings of the README's pictures of Studio): iOS 27.3, an iPhone 17 and an iPad Pro 11-inch (M5). The pictures are in English, so one set reads the same, except the one whose name ends in `-italian`, which shows the Italian library. Each is a JPEG under about 200 KB: 1206 px wide for iPhone, 1640 px for iPad.

| | | |
|---|---|---|
| ![Apple Premium library on an iPhone](images/companion/companion-library-applepremium-iphone.jpg) | ![Next-Gen Console library on an iPhone](images/companion/companion-library-nextgen-iphone.jpg) | ![Luxury Gaming game page on an iPhone](images/companion/companion-game-luxury-iphone.jpg) |
| ![Neo Japanese library on an iPhone](images/companion/companion-library-neo-iphone.jpg) | ![Neo Japanese Mac page on an iPhone](images/companion/companion-mac-neo-iphone.jpg) | ![Luxury Gaming Settings on an iPhone](images/companion/companion-settings-luxury-iphone.jpg) |
| ![Neo Japanese welcome on an iPhone](images/companion/companion-welcome-neo-iphone.jpg) | ![Luxury Gaming library at an accessibility text size](images/companion/companion-library-luxury-accessibility.jpg) | ![Neo Japanese library in Italian](images/companion/companion-library-neo-italian.jpg) |
| ![Next-Gen Console library on an iPad with its sidebar](images/companion/companion-library-ipad-nextgen.jpg) | ![Neo Japanese game page on an iPad](images/companion/companion-game-ipad-neo.jpg) | |

What each picture shows (device, language, theme):

- `companion-library-applepremium-iphone.jpg`: the library, a banner to swipe over the grid of covers; iPhone, English, Apple Premium.
- `companion-library-nextgen-iphone.jpg`: the library, the current game filling the screen with its covers at the foot; iPhone, English, Next-Gen Console.
- `companion-game-luxury-iphone.jpg`: a game's page, on its stage with its figures; iPhone, English, Luxury Gaming.
- `companion-library-neo-iphone.jpg`: the library, a spread with its index under it; iPhone, English, Neo Japanese.
- `companion-mac-neo-iphone.jpg`: the Mac's page, with the demo's note as a footnote (no row); iPhone, English, Neo Japanese.
- `companion-settings-luxury-iphone.jpg`: Settings, a button for each page; iPhone, English, Luxury Gaming.
- `companion-welcome-neo-iphone.jpg`: the first screen, before a library is chosen; iPhone, English, Neo Japanese.
- `companion-library-luxury-accessibility.jpg`: the library at an accessibility text size, the figures in two columns; iPhone, English, Luxury Gaming.
- `companion-library-neo-italian.jpg`: the library in Italian; iPhone, Italian, Neo Japanese.
- `companion-library-ipad-nextgen.jpg`: the library in the split view, with the sidebar on the look's ground; iPad Pro 11-inch (M5), English, Next-Gen Console.
- `companion-game-ipad-neo.jpg`: a game's page in the split view; iPad Pro 11-inch (M5), English, Neo Japanese.

**English-only rule:** the pictures in this folder are English, except the one named with `-italian`. A picture in another language is named with its language, so the set's language is visible from its name.

**Not tested on a device or in these runs:** iPhone Duo and foldable sizes, Stage Manager and free resizing of the iPad window, iPhone landscape (the Simulator could not be rotated from the command line; the layouts use size classes, but no landscape picture was taken), the zoom transition's feel on hardware, VoiceOver with a spoken pass, and the Follow the Mac's Theme switch with a real Mac (the link test covers the line, not the screen).

## Signing, entitlements and containers

| Need | What it takes | Phase |
|---|---|---|
| Read and write iCloud Drive › AetherNX | **Nothing.** The person picks the folder once in the Files picker. The app keeps a security-scoped bookmark, as the game apps' Cloud saves do ([CloudSaves.h](../dm/ios/Sources/CloudSaves.h)). Any team can sign it. | 1 |
| Read the saves of game apps that use automatic iCloud (iCloud Drive › AetherNX) | The iCloud container `iCloud.io.github.icosisenpai.horizonnative`, owned by the maintainer's team: entitlements `com.apple.developer.icloud-services = [CloudDocuments]`, `com.apple.developer.icloud-container-identifiers` and `com.apple.developer.ubiquity-container-identifiers` naming it, and the same `NSUbiquitousContainers` entry the game apps have ([project.yml](../dm/ios/project.yml)). Only a build signed by that team gets it. | 1, optional |
| The live link | `NSLocalNetworkUsageDescription`, `NSBonjourServices`, in the companion's Info.plist and in Studio's. No entitlement: browsing Bonjour needs none. The person allows the local network once on each side. | 2 |
| Results and requests away from home | The same container, with `CloudKit` added to `com.apple.developer.icloud-services`. | later |
| Run games inside | `com.apple.developer.kernel.increased-memory-limit` on the app, in [Player.entitlements](../companion/Entitlements/Player.entitlements) with the App Group. The install tries both, then without what the team cannot sign. | 3 |
| The widgets and the job's Live Activity | An App Group (`group.io.github.icosisenpai.aethernx`) on the app and on the widget extension (`io.github.icosisenpai.aethernx.companion.widgets`), with `com.apple.security.application-groups` in [AppGroup.entitlements](../companion/Entitlements/AppGroup.entitlements). `companion/build.sh` passes it to the extension, Player.entitlements to the app, and the team, only when `COMPANION_TEAM` is set. Without the group, the app writes and reads no shared file and every widget shows its neutral state. Live Activities need no entitlement, only `NSSupportsLiveActivities` and the person's permission in Settings. | 2 |
| A handoff on the device without iCloud | An App Group (`group.io.github.icosisenpai.aethernx`) in the companion and in every game app. `./aethernx install` would have to add it to the entitlements it signs with, under the person's team. Not needed while iCloud carries everything. | later |

The proposed bundle ID is `io.github.icosisenpai.aethernx.companion`, with the same team suffix rule as the game apps (`device_install.team_variant`). The prototype builds for the Simulator without signing. No App ID or container is registered for it.

## Live Activities and widgets

The app keeps a small snapshot of the library and the link in its App Group container, for the widgets to read (`companion/Sources/Core/LiveActivity.swift`). It holds the games' names, title IDs and last save times, the Mac's name and state, the look, and the job's words. Nothing secret is in it.

- **Widgets** (`companion/Widgets/`): *Recent games* (small, medium, large), *Mac* (small, and the lock screen's rectangular and circular), and *A game* (small and medium, with a picker of the snapshot's games and a Play). Each tap opens the companion's own link: `aethernx-companion://game/<title ID>`, `…/game/<title ID>/play`, or `…://mac`. The app opens the game's page, or starts the game's app as the game's page does. Widgets reload from a 30-minute timeline and when the app writes a new snapshot that changes what they show; no timer runs in them.
- **Live Activity**: a job the Mac runs while the link is up. It starts while the app is in front and is updated with each word of the Mac. Lock Screen, and the Dynamic Island compact, minimal and expanded views, show the game, the step and its progress, and the time left. A finished job shows its result (with the device name for an install) and goes after fifteen minutes. Without the Mac's words, a job shows as "Last seen at …" with no progress bar: see the stale rule below.
- **The stale rule**: a running job whose last word is more than 120 seconds old is stale. The activity's stale date is set to that time, and the Lock Screen view reads the system's stale flag from it. The Mac page and the widgets apply the same window to a job while the link is gone. The *Mac* widget also believes "Connected" only for that window after the app last wrote its snapshot (it writes one as it leaves the front): then it says when the Mac was last seen, and after twelve hours that it is not connected.
- **The limit**: there is no push server. The phone learns of the Mac's progress only while the app runs or in the short grace time iOS gives an app that leaves the front. After that the activity is stale until the Mac is heard again. A step that is silent for two minutes also shows as stale, even while connected.
- **If Live Activities are off** in Settings, the app starts none and says nothing about it.
- **Without the App Group** (an unsigned build, an unsigned IPA, or an App Group the team did not sign with): the widgets show the app's name and "Open AetherNX Companion to share your library", and a tap opens the app. The Live Activity still works, with a neutral tile in place of the game's icon.
- **Languages**: every string is in the twelve languages of the companion's table (`Resources/*.lproj/Localizable.strings`), the widgets' included.
- **Reduce Motion**: the widgets do not animate. The activity follows the system's own presentation.
- **VoiceOver**: each widget and the activity have a single label built from their words.

What was checked here: the Simulator build with the extension, its embedding, the link and job logic and the snapshot store in the Swift check, and the Mac page's stale states (see the notes in the review). Not checked: a device, the Lock Screen, a widget tap, and the Dynamic Island in a capture (the activity is created and active in the Simulator's log, but its island was not captured).

## What the game apps read

The game apps take the companion's choices from the game folder themselves ([Mods and cheats on the iPhone](frontends.md#mods-and-cheats-on-the-iphone)):

1. **The link.** `build_ipa.sh` names the URL scheme `aethernx-<title ID in lower case>` in the app's `CFBundleURLTypes`. `aethernx-<title ID>://` opens the app. `aethernx-<title ID>://play` also presses Play, with the save check a tap on Play has ([The link](frontends.md#starting-a-game)).
2. **Mods.** When the iPhone app's Cloud saves folder is a game folder, the app lists `Mods/` by Studio's rules at Play and applies `Mods/mods.json`. The `romfs` folders of the mods that are on go into `DM_ROMFS_OVERLAY`. iCloud Drive › AetherNX › `<name>` is such a folder, and so is any folder named by the title ID. A folder every game shares has the game's folder inside it, `<title ID>/`. The picked folder's security scope covers the game folder and is held for the session. A mod whose files iCloud has not brought to the phone yet is asked for and left out of that start.
3. **Cheats.** The same folder's `Cheats/` becomes `DM_CHEATS`, so `<build ID>.enabled` and `.cheats-off-<title ID>` decide which cheats run on the phone too. The host reads `DM_CHEATS` once the game's loading has finished, after the settings screen.
4. **The folder to pick.** The Cloud saves picker opens at the game's folder in iCloud Drive › AetherNX, named as Studio names it. A pick of the `<title ID>` folder inside it is noticed: the settings screen says to pick the folder above, so mods and cheats come with the save.
5. **What Play uses.** The settings screen's Mods and Cheats section shows each mod and the cheats on for the build. It changes nothing: the companion and Studio do that.
6. **The Mac launcher** (`dm/mac/launcher.c`, `mods_and_cheats`) reads `Mods/mods.json` itself, before Studio's `mods.folders`, so a change made on the phone applies at the Mac app's next start even when Studio is not opened.

An app built before these changes has none of them: it needs a new build, which `./aethernx install` or Studio's Install makes. Not tested yet on a device: a real iCloud Drive game folder picked in the Files picker, the picker opening at it, and the companion's Play starting a game app. The synthetic tests (`dm/ios/tests/test_game_extras.py`) cover the folder rules, `mods.json`, the cheats folder, the variables at Play, the link, and the scheme in a built app's `Info.plist` (`build_smoke.py`).

## The prototype

`companion/` holds an iOS 26 SwiftUI app, generated with XcodeGen like `dm/ios`:

- `companion/build.sh` generates the project and builds it for the iOS Simulator, unsigned, into `build/companion` (`COMPANION_BUILD` chooses another folder). `companion/build.sh --run ["iPhone 17"]` then installs it in that Simulator and opens it with the demo library.
- `companion/Sources/Core/` contains no SwiftUI: the game folder reader, the `game.json` and `mods.json` formats, the save header, the cheat files, and the changes the app writes. `python3 -m unittest companion/tests/test_companion.py` compiles it for the Mac and checks it against synthetic folders. The same test checks that every string the app shows has its Italian, in `companion/Resources/it.lproj`.
- The first screen offers to choose iCloud Drive › AetherNX, or to look at a demo library. The demo writes four invented games into the app's own `Documents/Demo` folder: one without `game.json`, one with no save yet, mods (one a code mod), cheat files with a master, a label and a duplicate name. It goes through the same reader as the real folder.
- Launch arguments for the Simulator: `-demo` opens the demo library, `-game "<folder name>"` opens that game's page, `-section saves|mods|cheats|folder` scrolls the page there.
- The live link: `Sources/Core/` has its lines, keys, connections and the phone's end (`LinkWire.swift`, `LinkTransport.swift`, `BuildProgress.swift`, `MacLink.swift`), and `Sources/App/` the Mac page, the job's banner and Install from the Mac (`MacView.swift`, `LinkSupport.swift`). With `-demo` the link is a scripted Mac: nothing looks at the network, and the pages show an install at its third step of seven. To try the real link in the Simulator, which shares the Mac's network, open the app without `-demo` and choose the demo library on its first screen. The build `build.sh` makes is unsigned, and the Simulator's Keychain keeps nothing for an unsigned app: there a pairing lasts until the app is closed. A build signed ad hoc, with no team (`CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES` in place of `CODE_SIGNING_ALLOWED=NO`), keeps it.
- `test_companion.py` also runs the link end to end on one Mac (`link_check.swift`): Studio's own server and the companion's own client, compiled into one library and joined over the loopback interface, with no Bonjour and no device. It covers a wrong code, five wrong tries, an unreadable identity file, a file of format 1, pairing with a code of 16 symbols, two phones with keys of their own, Forget revoking a phone's key, a connection made under an older code, 30 idle connections from one address, the hello, a job's events, a phone that connects during a job, an install request and its answer, a phone with no token, one with another key, a Mac forgotten while the phone connects to it, a phone removed on the Mac, and a Mac found as a service, with a scripted answer in place of Bonjour's.

Tested in the iOS 27.2 Simulator (iPhone 17, iPad Pro 11-inch) with the demo library: the library, a game's page, and its mods and cheats sections, in English and Italian. Not tested yet: a real iCloud Drive folder picked in the Files picker (the Simulator has no iCloud account here), the toggles and Back Up Now driven by taps (the same code paths run in the test), and Play against a game app on a device. Restore came after those runs and had one of its own on 2026-11-22 (MacBook Air M5, macOS 27.2.1, Xcode 27.2): the test passes, and in the iPhone 17 Simulator (iOS 27.2), with no taps, the Saves section showed in English and Italian a backup with its Restore button, "In iCloud now" on the backup that is the cloud's save, the "Restored from a backup" line after a restore `GameActions.restore` wrote into the demo folder, and the confirmation (opened for that run by a launch argument that is not in the source). Not tested yet for Restore: the button and the confirmation driven by taps, the buttons greyed while it works, its failure messages, and a game app taking a restored save from a real iCloud Drive folder. The test compares the companion's reading of a packed save with one the engine's own `ss_pack` made, and the engine's tests read the restore time where the companion writes it (`dm/host/tests/t_save_sync_faults.c`, section 18); on that Mac the engine also read a save the companion packed and one it restored, with the same hash.

Format 2 of the link (2026-12-17, macOS 27.3 SDK): the code of 16 symbols, a key for each phone and `TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256` pass `link_check.swift` and `companion_check.swift` over the loopback interface. Not run yet: format 2 between a device and a Mac over Bonjour, and the companion's code field driven by taps.

The live link was written where no Swift compiler is at hand, then compiled and run on a Mac (macOS 27.2, Xcode 27.2): both apps build, and `test_studio.py` and `test_companion.py` pass, `link_check.swift` among them (41 checks, over the loopback interface). It needed three changes: no resumed TLS sessions; `companion_check.swift`'s calls into `MacLink` moved onto the main actor; and the phone connecting to a found Mac's host and port in place of its service (both under Connections, above). The third showed only when the real companion met a real server over Bonjour.

What ran on that Mac, with no device:

- **Studio itself**, started with `companionLink` on. `dns-sd` shows `_aethernx._tcp` under the Mac's name on the loopback and Wi-Fi interfaces, with `v=1` and the Mac's `id` in its TXT record and no `pair`. The identity file is written readable by its owner alone. The companion in the iOS 27.2 Simulator (iPhone 17) finds that Studio on its Mac page, as not paired. Studio was started from a shell and the macOS firewall was off, so this says nothing of the local network prompt macOS shows for an app opened from the Finder, nor of the firewall's.
- **The companion in the Simulator, by taps**, against Studio's own `CompanionServer` with Bonjour on. A scratch program stood in for Studio's window, and an XCUITest in a scratch project did the tapping; neither is in the tree. 48 checks pass, in English and in Italian. The Mac is found. A wrong code is refused and told as one. The right code pairs, iOS asks to allow notifications, and the status says connected. A job's lines show as the banner above the library and on the Mac page, stage by stage, to its end, and Put Away removes the banner. Install from the Mac on a game's page reaches the server with the title ID, the device's name and its kind, and the server's `asked` and `declined` show under the button. A phone removed on the Mac forgets the Mac and says so. The Mac kept its name, with no "(2)", across four changes of key.
- **After a relaunch** the app connects again by itself, in about three seconds, in a build signed ad hoc. In the unsigned build `build.sh` makes, the pairing is gone with the app (above): 46 of the 48 checks pass there.

- **The card and the pairing sheet, as pictures** (2026-11-26, macOS 27.2.1, Xcode 27.2). `studio/tools/snapshots.sh` draws both off screen from the app's own views, with a link of its own: a scratch identity file with two phones, the loopback interface, no Bonjour. The card says "On the local network as Mac" with its switch on, lists the two phones, each with Installs without asking and Forget, and ends with Pair an iPhone or iPad…. The sheet shows a six-digit code of that link, and says it is good for one device and for two minutes. Nothing is clicked there: these are the views, not the window.

That run found a fault of Studio's outside the link. `snapshots.sh` read this Mac's library as Studio does at every start, always in English, and a game folder's note was looked for under its name in the running language alone. So it wrote `Read me.txt` beside the `Leggimi.txt` of a Studio in Italian, in the real iCloud Drive › AetherNX, as Studio itself would after a change of language. `GameExtras.prepare` now takes a note under any of its names for the note (`noteNames`), and `studio_check.swift` holds it.

The tool itself now writes nothing of the library. It sets `Library.isReadOnly` before it makes the model, and each function a start or a scan writes with then returns at once: the cloud folders (a game's folder, its Mods and Cheats, its note, its `game.json` and picture, a folder named by a title ID renamed after its game), the settings of the games' apps (cloud saves, mods, cheats), and the artwork store, which also asks nothing of the internet. So the tool draws the artwork Studio has stored already, and else each game's own icon. It still writes its pictures and its own preferences domain, and the Updates page's check still runs `git fetch` in the checkout the tool is run from. On that Mac a run left iCloud Drive › AetherNX, `~/Library/Application Support/AetherNX`, Studio's preferences and the game app's as they were, by name, size and date. A run inside a sandbox that ends the program at the first file or folder made, removed or renamed in those places, in the library folders or in the artwork store went to its end with its eight pictures. `studio_check.swift` holds the functions it can call without a model (`GameExtras.prepare` and `set`, `CloudSaves.prepareRoot`, `routes`, `choose` and `followLibrary`, `GameManifest.write`), not `AppModel`'s own or the artwork store's.

Not run yet: Studio's own window with the link on, that is the card's switch, the pairing sheet, the request's alert with Install, Always Allow and Don't Install, the paired phone's row and Forget, driven by clicks. The Mac's screen was locked during the first run and again on 2026-11-26, and a locked Mac gives the accessibility API and a screen capture no window. Also not run: Bonjour between a Mac and a device, the local network prompts on both sides (the Simulator shows none), the notification at a job's end, and an install started by a phone's request.
