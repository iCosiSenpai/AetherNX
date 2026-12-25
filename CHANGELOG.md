# Changelog

## 2.6.0

One name everywhere, a game's options in order and in the Companion's look, and AetherNX on Homebrew.

- **AetherNX is on Homebrew**, now the recommended way to install it: `brew install --cask icosisenpai/tap/aethernx`. It is the same signed and notarized app, and it still updates itself.
- **One name everywhere: AetherNX.** The engine's old name is gone from the apps, the code, the site and the documentation. On the Mac the folders with the games' saves, logs and screenshots take the new name by themselves, at the first start; the games you have already made keep working, saves included. What keeps its value, and why: [Names kept from before](docs/foundation.md#names-kept-from-before).
- **From a game's settings you can go back to the Companion's library**, with a button at the top of the screen, and your choices are kept. Before, closing the app was the only way out.
- **A game's options, before it starts and in its menu, wear the Companion's look**: all four, on the iPhone and iPad. Prepare the game again to have them.
- **The options are in order.** The main ones first, then a button for each group: Game, Picture, Screen, Sound, Controls, Rumble and Performance, each with a page of its own. The menu during the game works the same way: Picture, Controllers, Touch controls and Performance. The Mac app's settings window has the same groups.
- **What deletes or resets is red**, on the Mac, in the Companion and in the games' menu: remove a game, a build or an engine, delete saved data, forget a device, reset the options.
- **Every option has an info button** that says in plain words what it does and what it costs, in 12 languages.
- **Fixed in the Companion:** choosing a theme while *Follow the Mac's Theme* was on changed nothing on screen. The theme you choose now shows at once and turns that switch off, and the tick is always on the theme on screen.
- **A game's settings screen on the iPhone opens upright too.** It was only sideways, as the game is. The game still plays sideways, and *Rotation* locks both as before. Prepare the game again to have it.
- **Fixed on iPhone and iPad:** turning the device and back left some touch controls a little away from their place, more so for the ones moved with the layout editor. They now return to where they were.

## 2.5.0

Games play inside AetherNX Companion, which has a new look.

- **Games inside AetherNX Companion.** With the Companion on the device, Install puts a game inside it, and Play starts it there: no app per game, and no App ID per game. Settings › iPhone & iPad › **Where games go** keeps each game its own app instead (`./aethernx install <game folder> --in-companion` on the command line). The save of the game's own app comes along the first time. `./aethernx companion ipa --game <game folder>` makes one IPA with your games inside, for SideStore, AltStore, Feather or Sideloadly.
- **The Mac and the Companion keep in step.** Settings › Companion on the Mac lists the games each paired iPhone and iPad holds, what they take and the space left there, also while the device is away. **Remove…** there, or on the game's page, takes a game out of the Companion: at once when it is connected, else as soon as the Companion opens. Its saves, mods and screenshots stay on the device. A game installed or removed shows on the other side at once.
- **The Companion's four themes are four different pages**, with the light and motion they have on the Mac: banners to swipe over a grid of covers (Apple Premium), the game filling the screen with its covers at the foot (Next-Gen Console), a showroom with one game on the stage (Luxury Gaming), a magazine to turn with its index (Neo Japanese). The light rests in Low Power Mode, on a hot device, while a game runs and when nobody touches the screen.
- **The Companion's Settings are buttons that open pages of their own**: Appearance, Library, Mac, Help and Support AetherNX.
- **Who makes AetherNX, and how to support it**, in the Settings of AetherNX and of the Companion.
- **Fixed:** `unpack --delete-archives` deleted an archive no game came out of when the folder already held one; removing a game from the Companion keeps every user's saves, Miis, amiibo and the SD card's files; every file of a game copied to the device is checked; a save's cloud folder is never moved while its game starts; a link to a Mac that stops answering is closed and tried again; two quick changes to a game's mods both stay.

## 2.4.1

- **Aiming with the iPhone's or iPad's motion works as you point it.** In TV mode, turning the device left and right turns the aim; before, only turning it like a steering wheel did. Prepare the game and install it again to have it.

## 2.4.0

The built-in engine takes nxnative's work up to 2026-12-23 (d22f8e1b), and a few later fixes. Every game's shaders are made again at its next build.

- **On iPhone and iPad a game holds no file lock any more**, for which iOS could close it while it was in the background (`0xdead10cc`).
- **Quit Game** in the in-game menu on iPhone and iPad: a game that keeps its saves in memory until it is asked to close (The Wolf Among Us Remastered, KINGDOM HEARTS II FINAL MIX) writes them first.
- **A game opened while the Mac is still copying its files says so**, in the device's language and with how much has come, and tells you when to open it again. It used to show a command for the Terminal.
- **49 more games have a profile**, among them Assassin's Creed Shadows, Cronos: The New Dawn, Minecraft: Nintendo Switch 2 Edition, Fallout 4 Anniversary Edition, FATAL FRAME II REMAKE, GOD EATER 3, Darksiders I to III, Cities: Skylines, Inscryption and Enter the Gungeon. Each game's note says what was tested, by nxnative and not here. Tears of the Kingdom 1.5.0 gets its frame step and the fix of the Ultrahand crash.
- **Graphics:** hair and leaves no longer hide what is behind them; faces in Fallout 4 are not washed out; flicker and stale picture parts from textures and buffers written during a frame; less memory held by render targets a game has replaced; games that compute beside drawing use a second Metal 4 queue (`DM_NVN_MTLQ2=0` turns it off).
- **Sound, movies, network:** HE-AAC movie sound keeps its high notes; a movie's decoder survives a memory shortage; Unity 6 games that open a local socket start their solo mode; in local play a game sees the network only when it asks for local play, as on the console.
- **Mac:** a trackpad pinch is a two-finger pinch in the game; notices open above a game window kept on top; Switch Pro compatible controllers whose sticks or motion work only in part are read directly.
- **Preparing a game:** progress counts render and compute pipelines apart; shaders of more engines and archives are found; a `:` in a folder's path no longer hides a game's profile.
- **For developers:** `regress.py` shows its progress and tracks more of the tools' inputs. An unimplemented system call is logged as `[RED]`.
- **An engine update that does not pass its check waits for the next version.** Before, AetherNX downloaded the same version and tried it again every day. Settings › Engines says why it waits, and **Update to …** still tries it when you choose. A download that failed is tried again as before.

## 2.3.0

Code mods in your games, an idea of how long a build takes, a way to tell others how a game runs, and a second audit of everything.

- **Code mods.** The code patches of the mods that are on (`.ips` named after the build ID, `.pchtxt`), such as a higher frame rate, go into the game's app when AetherNX prepares it, for the Mac and for iPhone and iPad. Mods and Cheats says for each mod whether its patches are in the app, wait for the next build, or are for another version, and **Prepare Again…** makes them agree. **Add…** takes patch files too. An app with code patches plays offline: Nextendo bans altered play ([docs/frontends.md](docs/frontends.md#code-mods)).
- **How long a build takes.** Prepare says about how long, as the same build took last time, or going by the other first builds of this Mac.
- **Say how a game runs for you.** Details › Compatibility › **Share…** opens a filled-in report on GitHub, which you read and send yourself. Nothing is sent by AetherNX.
- **Support AetherNX** in Settings › General and in the Help menu: Buy Me a Coffee, PayPal, a star, a report.
- **Your saves are safer.** Restoring a backup keeps the other local users' saves, which the cloud used to replace at the next start; removing a game's iCloud saves never touches the games that share its folder; with two copies of a game in the library, removing one leaves the other its save and hours; a game opened from Applications or made by another engine counts as open, so its save is not restored or removed under it; a backup cut off half way is no longer listed as a good one; cloud saves reach folders on exFAT drives and network shares; a save still downloading is waited for.
- **In the games:** every mod folder counts, however many are on; the log no longer holds what you type in a game's keyboard; Finder's `.DS_Store` files in a save or a mod are not shown to the game; a blocking network send takes every byte, for local and online play; a Mii made in a game stays when another game makes one; a cheat's decimal value keeps its digits; patches with accented text or a byte order mark apply.
- **Engines reviewed one by one** ([docs/engines.md](docs/engines.md)). An installed nxnative, or a variant of it, now follows the version AetherNX verifies: before, it stayed at the one first installed. The verified versions of nxnative, HookLink's engine, nxnative for A16 iPhones, SkywardRecomp (0.9.1) and MacNativeGames (1.3.0) moved forward, and 52 more games have a recorded verification. Stopping **update --all** stops it; a failed update keeps your rollback; removing the last nxnative engine frees the files they share. `aethernx engines list` works.
- **From nxnative:** a Switch Pro Controller stick that goes silent comes back without reconnecting; a damaged old shader cache no longer stops builds; the last frame of some movies is shown.
- **Command line:** `build-mac -k KEYS FOLDER` works; `move-build` refuses a folder inside the build it moves; `install --engine auto --no-install` downloads nothing; a library with a link to one of its own games lists it once; an old Python is named as the problem before anything runs.
- **Every label and action of Studio reviewed:** one name for one thing in Italian and US English; the banner no longer says Start Playing over a game that needs keys; a game's status is not cut under its cover in Neo Japanese; the Dock shows a job's percent as your language writes it; the backup buttons wait while the game is starting, too.
- **Fixed in Studio:** Add Games, Unpack Archive and Add Update or DLC work with a sheet open; Play waits while a game's build is being moved; a controller's held direction stops when a game takes the front; turning online play off keeps the Nextendo sign-in; two mods named "Mod v1.1" and "Mod v1.2" can both be added.
- **Companion:** VoiceOver reads a game's mods and cheats once. **Website:** the games shelf can be reached with the keyboard after a filter.
- **On GitHub:** discussions, a compatibility report form, [private security reports](SECURITY.md), a [code of conduct](CODE_OF_CONDUCT.md) and [where to get help](SUPPORT.md).
- **No picture of a game in the repository or on the website.** The README's gallery lists the games by name with their notes, and the website's shelf draws a spine and a case for each with its name: captures belong to the games' publishers.

## 2.2.0

A guided install of the Companion for a free Apple Account, honest answers about what works and why something failed, and light on the Home of every theme.

- **Install AetherNX Companion on your iPhone or iPad, step by step.** Settings › Companion has a guide made for a free Apple Account and no developer program: Xcode and its iOS platform, the account, the cable, Developer Mode, the install itself, trusting the developer, pairing. Each step checks itself, acts out what to do in a small scene and says exactly what is missing; steps already done are skipped. A free account's install works for 7 days: Settings › Companion says until when, warns two days before and renews it with one button. The same from the command line: `./aethernx companion status`, `install` and `ipa` (an unsigned IPA for SideStore or AltStore). With several Apple teams it asks which one signs; quitting during an install asks first. Not yet tried on a device with a free account ([docs/companion.md](docs/companion.md)).
- **What's New.** After an update, AetherNX and the Companion open a window with what changed and the real controls of the settings the update touched, never the first-run setup. It is also in Help and in Settings › Updates.
- **A first run that moves with you.** The setup has a wheel of its nine steps that turns, fills and changes symbol as you go; the Companion has a short introduction with a wheel of its own, an icon, and installs on iOS 26 and later.
- **A compatibility card for each game**, in its Details: who tried this version, with which engine, on which device, how far it got and when, "device not stated" where nobody said, and "Not tried yet" for a game without a record. You can add your own word after playing; it stays on this Mac.
- **Failures in plain words.** When a build, an install or a game stops, AetherNX says what happened, the likely cause and what to do, with a button that does it when it can. `./aethernx diagnose` gives the same answer. Nothing leaves the Mac.
- **Light on the Home banner, in every theme, on by default:** the game's own colours, beams and motes in Next-Gen Console; a clean band of light in Apple Premium; a spotlight with gold dust in Luxury Gaming; sun through leaves and falling petals in Neo Japanese. One setting (Settings › Appearance: Off, Subtle, Bright) replaces the two switches of 2.1.0, each of which worked in one theme only. The window server plays it: AetherNX uses 0.1 % of the processor for it, and it rests while a game runs.
- **The profile button looks like one:** a ring and a chevron, the running job's progress around your picture, and a dot when a paired device is connected. The bars' controls answer the pointer in every theme.
- **Settings › Engines names the games:** the game of a variant or a port, or a button that opens the scrollable list of an engine's games, with how far each was checked and by whom. `./aethernx engines --json` has the same data.
- **Engine updates respect a rollback:** an engine you rolled back stays where it is until you update it, `update --all` leaves a version that needs another version of the game, and a failed daily check installs nothing. The automatic update was run for real in the app, against GitHub.
- **Moving, gathering and building are safer:** a move to an exFAT or Mac OS Extended drive works, and never deletes what it has not copied; two builds of one game no longer break each other (the second says the folder is in use); a base and an update that are NSZ files of the same name both build; a stopped or failed extraction gives its disk space back; gather no longer overwrites unfinished downloads or breaks links; setup recovers after being stopped, or after Homebrew updates Python; libraries on exFAT drives no longer show games named `._…`.
- **Bug reports leave out who you are:** your name, e-mail, Apple team and device are removed from the logs in the zip.
- **Fixed in Studio:** choosing prod.keys, the engine folder, an update or DLC, or exporting an IPA from a game's sheet opens the file panel (the panel used to leave with the sheet); Settings › Engines no longer offers an update to an engine that is up to date, and says why a download failed, as the setup does; a build queue you stopped and emptied no longer holds later builds; Install Again and installs asked from the Companion use the engine chosen for the game; update and Companion notices follow the theme on screen; artwork removed from Disk Space comes back without a restart; the window no longer freezes on mods and cheats that iCloud Drive has not downloaded.
- **Fixed:** a controller's Stick dead zone saved in the launcher applies from each start, on the Mac and on iPhone and iPad (it was ignored until changed again); the submodules in `vendor/` come from their authors' repositories (the copies they pointed to are gone); the website said the apps are open source: their source is available under PolyForm Strict, the engine is MIT.

## 2.1.0

Prepare asks first, cloud saves get one folder per game on iCloud Drive and Google Drive, the engines update, and the Companion pairs with a QR code and looks like Studio.

- **Prepare asks first.** The button opens a sheet with what will be made (Mac app, IPA, or an install on a device), the engine and why it is recommended, the packages used and the build's options; **Ask every time** turns it off. Settings › Building brings it back.
- **The menu for where to play and the profile are panels of the theme**, readable in all four themes. The profile panel shows your picture and name, the time played, the last three games, how cloud saves, Nextendo and the Companion stand, and the way to every page.
- **One cloud layout, on iCloud Drive and Google Drive:** `AetherNX/<game>/<title ID>/`, with the game's `Mods` and `Cheats` beside it and AetherNX's icon on the folder. Saves in the older layouts are copied, checked and only then set aside in `Backups`; when two saves differ, Studio shows both and you choose. **Rebuild the games you play with cloud saves on every device:** an app built before this version keeps writing to the old folder ([docs/frontends.md](docs/frontends.md#the-cloud-saves-layout)).
- **Engines update:** `./aethernx engines updates`, `update` and `rollback`, and the same in Settings › Engines. Once a day, while nothing runs, Studio installs by itself only the engines whose publisher's signature AetherNX pins and whose game version matches the verified one; every other update waits for a click. An update that fails leaves the working version ([docs/engines.md](docs/engines.md)).
- **AetherNX Companion pairs with a QR code**, has Studio's four themes with their motion, and shows a build's progress on the Lock Screen and in the Dynamic Island, with widgets for the last games and the running job. The widgets need a build signed with a team that has the App Group ([docs/companion.md](docs/companion.md)). Not yet tried on a device.
- **Play statistics:** each day's play time, streaks and the last four weeks, for one game or the whole library. Days are recorded from this version on.
- **Captures:** the screenshots of every game in one grid, with Quick Look, Share and Move to Trash.
- **Settings › Disk Space:** what the library takes, by kind, and what can be made again, moved to the Trash one item at a time. Packages, saves and built apps are never offered there.
- **Spotlight, the Dock menu and `aethernx-studio://` links** open a game; a link that starts one asks first.

## 2.0.0

A new AetherNX Studio, engines chosen per game, twelve languages, and the engine synced with nxnative up to `e269d64a` (19 December).

- **Four structural themes** replace Cinema and the Gallery and the seven colour themes: Apple Premium, Next-Gen Console, Luxury Gaming and Neo Japanese, each with its own layout and motion; every function is reachable in every theme. **Settings** is a page of the main window drawn by the theme (⌘,), as are Details, Activity and Search. Library, Favorites and Recents have their own empty pages.
- **An animated first-run setup** over the whole window, in nine steps (welcome, network, engine, keys, library, builds, theme, Companion, done), run again from Settings › General or Help › Setup Assistant without erasing anything. Motion (Full, Reduced, Off) is in Settings › Appearance; all continuous motion stops when the window is not visible, and at rest the app uses no CPU.
- **Engines** ([docs/engines.md](docs/engines.md)): sixteen native-port engines besides the built-in one, downloaded only from their official repositories, verified (signature, pinned checksum or pinned commit) and installed atomically, with telemetry switched off; a blocklist of unsafe projects. `scripts/verified_games.tsv` holds 786 verifications of 694 titles; `aethernx engines recommend` picks, per game version, the best and most recent verification (AetherNX on a tie, and nxnative's records count for AetherNX where its own profile covers them); `build`/`install --engine auto` installs the recommended engine first. Studio shows it all in Settings › Engines and Details › Engine.
- **Twelve languages** in Studio, the Companion, the game apps and the tools' messages: English, Italian, French, German, Dutch, Spanish, Portuguese (Brazil and Portugal), Japanese, Chinese (Simplified and Traditional) and Korean. The tools send a stable code beside each English message (`*_i18n`, [Messages in the player's language](docs/frontends.md)); plurals come from `.stringsdict`. The new languages were machine-translated and cross-reviewed by independent agents with automatic checks, not by native speakers.
- **The scan reads packages that do not name their game** (a base game NSP with no ticket and no `[title ID]`) with the player's prod.keys (`-k`, `AETHERNX_KEYS`, Studio's keys setting, which also takes the folder holding prod.keys).
- **Engine synced with nxnative** in eight reviewed blocks (1,429 commits): hundreds of new profiles, online play and local wireless on upstream's network layer (interoperating with real Switches through ldn_mitm) with Nextendo on top, multi-user saves, Opus audio, ARM32, the redesigned game launcher with AetherNX's iCloud saves, online rows and languages, and AetherNX's own in-game menu with screenshots, keyboard navigation and button swaps. Prewarm lists are never uploaded and are downloaded only from this repository.
- **Metal compiler 32023.928** (Xcode 27.3) is the pinned one; CI builds with Xcode 27.3. Every NVN game's shaders are rebuilt at its next build.
- **AetherNX Companion pairs again, once.** Each iPhone or iPad now gets its own key, so **Forget** really shuts a device out, and the pairing code has 16 characters (80 bits) instead of six digits. Phones paired before must pair again (the link format is 2; the activity log names them).
- **The command line is safer to stop and to point at your files:** `gather` never removes or replaces a package that is the same file under another spelling or that shares a name with another; `unpack` extracts into a staging folder and never replaces a file; `move-build`, `unpack`, `gather` and `install` stop their tools and clean up on SIGTERM or SIGHUP and now exit 143 or 129 as the build does (130 before); a `.aethernx-build` record is trusted only when it names this game's `<title ID>_build`; `report <game folder>` finds a build in the builds folder; the bug report leaves out anything that looks like a key file, whatever its name.
- **Fixed:** a cancel now sends SIGTERM and, 20 seconds later, SIGKILL (it never killed before, and 143 showed as a failure); a job no longer stays "running" when a tool's child keeps its output open; the scan and the setup check have time limits; one unreadable entry no longer empties the library; a stage that ended without its result is a warning; gathering runs only the plan you saw; every path of a removal passes the same safety check as the game's folder; mod ZIPs with links or paths outside their folder are refused; play time is not counted twice after AetherNX restarts; cloud saves and artwork lookups wait for your choice; the engine update cannot hang on a Git prompt.

## 1.3.0

Studio gets themes and a simpler Updates page. The engine is synced with nxnative up to `5f2147dc` (28 November), and the first steps of online play and local wireless are in, off until you turn them on and not yet tried with a game.

- **Themes.** Settings → Appearance has seven: Aether (the default), Arcade, Sakura, Lagoon, Ember, Grove and Classic, the system's own colours. Each gives the window its accent colour and a backdrop that moves behind the pages: twinkling stars and shooting stars, a neon grid, falling petals, bubbles under rays of light, rising sparks, fireflies. Light or dark follows the Mac or stays fixed. **Background effects** and **Animations** turn off on their own, and Reduce Motion in System Settings stops every animation. The backdrop is played by the system (Core Animation): AetherNX uses no processor time for it, and it stands still while AetherNX is not in front, so a game you play has the whole Mac.
- **Embellishments**, part of Animations: pages fade into one another, game tiles lift and glow under the pointer, the Updates icon turns while it checks, and a finished build's icon bounces.
- **The Updates page says only what you need**: whether AetherNX is up to date, and one **Update Now** that installs the engine's new changes first and then the new app. *What is new* opens the release notes. It no longer counts nxnative's commits: AetherNX cannot apply them by itself, since its engine is its own copy that takes nxnative's work in syncs, and that work arrives as an update of the AetherNX engine.
- **The engine is synced with nxnative** from `0c07813` (13 November) to `5f2147dc` (28 November): Metal and present fixes, each texture's block order from the device it was made on (the profile key `tex_gob_order` is gone), shader tables made at build time, archive readers, the HID gyro fallback, microphone input on the Mac, rotation on iPhone and iPad and a save backup at each start. AetherNX's picture options (sharpening, sharp pixels, stretch) carry over.
- **Online play, first steps** ([Online play](docs/online.md)): Settings → Online signs you in to [Nextendo Network](https://nextendo.network), a community online service, on its own page (your password never passes through AetherNX), and lists which of your games its servers take at the version you have. With online play on, Play starts such a game connected to Nextendo, with mods and cheats off for that session; the iPhone and iPad game apps sign in by themselves. **No game has been played online yet.**
- **Local wireless between Macs, iPhones and iPads** on the same network, for games that have it: the launcher's **Local wireless** row (off by default). Not yet tried with a game.

- **The setup does not go on with something missing.** In the Setup Assistant, Continue on the Tools step waits until AetherNX is there, its check has found everything a build needs and no download or install is running, and says why beside the button.
- **Every download and install of the setup is checked twice.** AetherNX downloads into a hidden folder, passes `git fsck` and a check of its files, and only then becomes `~/AetherNX`: a download that is stopped or damaged leaves nothing behind. After an install, Studio runs the setup check again and says which pieces are in place and which are still missing. `./aethernx setup` imports every Python module it installed, installs one that does not import again, and the setup check counts a module only when it imports.
- **Ask Each Time** for the Build button (Settings → Building, and the Setup Assistant): a click opens the list of what it can make.
- **Add Folder puts a game's base, updates and DLC together.** Choose folders or game files in the library or the Setup Assistant: when an update or a DLC is in a folder beside its game's, the packages of several games are loose in one folder, or a package is outside the library, Studio shows how they go into one folder per game and moves nothing before you say Gather. On the same disk the files move, a second copy of a file already in its game's folder is removed, and the folders left empty go too; from another disk they are copied and the originals stay (or always copied, if you choose so). After gathering, every file is checked in its game's folder ([gather](docs/frontends.md#one-folder-per-game-gather)).
- **Remove…** on a game's page (beside Build) and in its right-click menu: every part of the game with a checkbox, under one for everything on this Mac, so you remove all of it or only some.
- **The removal sheet says what iCloud saves takes:** the game's whole folder in iCloud Drive, so its mods and cheats there go too, from every device. It said only saves. Its list now scrolls, so the sheet fits the smallest window.
- **Remove Everything works after a stopped build.** Each read of the library dropped the sizes the Danger Zone had measured, and a game that came back from it unchanged was never measured again: its Remove Everything stayed grey with a spinner until you left the page.
- **The library says which files it takes:** Switch games as .nsp, .xci, .nsz or .xcz, Switch 2 games as .nup, or a dump. It said only NUP.
- **The Setup Assistant's step names read whole** ("Benvenuto", not "Be…"), and one missing piece reads "Manca un elemento" in Italian.

## 1.2.0

The first download since 1.0.0: 1.1.0 was prepared but never published, so its changes (below) reach you with this one. New here: a live link between Studio and AetherNX Companion, Restore in the companion, and the fixes of an audit of the app.

- **A live link between Studio and AetherNX Companion** (first version, not yet tried on a device). Turn on AetherNX Companion on Studio's Devices page and pair an iPhone or iPad with the six digits it shows: the companion then follows the Mac's builds and installs as they run ("Step 3 of 7: Signing for your device"), and its *Install from the Mac* asks the Mac to install a game on that device. The Mac asks for your OK, until you choose Always Allow for that device. The link stays on the local network (Bonjour, TLS with a pre-shared key) and is off until you turn it on ([the companion](docs/companion.md#the-links-first-version)).
- **Restore a backup from the companion.** In AetherNX Companion, each backup in a game's Saves has **Restore**: it puts the backup back as the save in iCloud Drive, after copying the save it replaces to Backups. The engine takes a restored save for a change made at the time of the restore, so a device's own save no longer replaces it for having newer files: each device brings it in at the game's next start and keeps its own in its backups, and a device with progress it has not sent asks which one to play. The rule is in game apps built from this version on.

- **Two more games validated on the current shader chain** (`a5e7fb6e4fa4`): The Legend of Zelda: Skyward Sword HD and Tears of the Kingdom, quick and full runs on an M5 Mac ([Skyward Sword HD](dm/games/01002DA013484000/README.md), [Tears of the Kingdom](dm/games/0100F2C0115B6000/README.md)).
- **Stop during an install stops it all.** Stopping an install from Studio could leave xcodebuild, the build script or devicectl running and writing to the build folder after the job said it had stopped; the next queued job then started on the same folder.
- **Moving a build moves only that game's IPAs.** `move-build` (and *Move* on a game's page) also took the IPAs of other games kept in the same library folder.
- **A game's page reads whole.** The iPhone or iPad install line wraps instead of cutting the device's name and the date in the middle, and *Built for* says iPhone or iPad. Release notes on the Updates page show bullets.
- **One note in a game's folder**, whatever language Studio was in when it wrote it (an Italian Studio and an English one each added theirs).
- **Releases can be notarized with an App Store Connect API key** (`studio/release.sh`, `AETHERNX_NOTARY_KEY`), which also works while the Mac's screen is locked.

## 1.1.0

- **New Mac game launcher.** A shorter, resizable window with a game header, settings by category and a fixed Play button. Advanced options, cloud saves and controller assignments are available from their own categories.
- **Studio refresh.** AetherNX has a new icon and startup splash, a clearer library and add-game flow, and removal actions that show which files they will delete.
- **NUP support in Studio.** Find and build NUP dump folders, including indexed Switch 2 programs and their add-ons.
- **Xenoblade Chronicles X: Definitive Edition – Nintendo Switch 2 Edition.** The Mac build can read its Monolith archives and NDSR upscaler shaders. On the tested local profile, selecting the correct texture block order restores clean title-screen graphics. Verification covers the title screen and Settings.
- **Cloud folders by game name.** Use AetherNX’s iCloud document container or Google Drive for desktop. On the Mac, a second provider can keep a standby copy and take over when the primary folder is unavailable. Separate changes to a standby copy are preserved.
- **New Mac installer.** The notarized disk image includes an illustrated installation window and an Applications shortcut.

- **Metal 4 pipelines on by default on an iPhone or iPad with 10 GB of memory or more** (profile key `pso_mtl4 auto`, the new default; `on` / `off` still pin a tested setting). Without them every new pipeline was built while playing: in Hyrule Warriors: Age of Calamity 18 s of builds in 3 minutes and a black 3D scene at a mission's start. 8 GB devices keep them off, sparing the archive's memory.
- **The depth mode is learned from a run** when a profile does not say it: the host logs it, and the build reads it from the build folder's record (written by `./aethernx install` from the device's log), this Mac's log of the game, or its own boots. A pipeline archive made for the wrong mode was refused and the device built every base itself at its first start (Hyrule Warriors: 3,176 bases in 170 s, the phone hot before play).
- **Builds and Mac apps on another disk.** Settings → Library → *Builds and Mac apps*: in a folder on an external drive or a network share, each game's build folder (extracted files, shaders, Xcode project: tens of GB for a large game) and its Mac app take no room on this Mac. A game's page shows where its build is and moves it there, or back, with the copy checked file by file before the original is deleted (`./aethernx move-build`). A build on a disk that is not connected says so instead of starting over on the Mac.
- **A build queue.** Build and Install while another job runs: the game waits its turn, listed under the running job (and on the Activity page), and starts when that job ends, well or not. A stopped job pauses the queue until **Continue**.
- **Save backups.** The Saves section of a game's page lists the backups beside the save (the cloud sync's, made before it replaces a save, and yours), with **Back Up Now** and **Restore**: a restore sets this Mac's save aside first, and the game sends the restored save to iCloud Drive at its next start.
- **Cartridge dumps with No-Intro names.** An XCI without a title ID in its name ("Game (USA, Europe) (En,…).xci") beside its update is the game's base, where the scan said "no base game NSP found"; a bare `v327680` in a name is the version.
- The game apps on the iPhone and iPad read the game folder's Mods and Cheats, and open with an `aethernx-<title ID>://` link (`…://play` presses Play).
- **The game apps in Italian.** The launcher, the in-game menu and the app's notices on the iPhone and iPad, and the Mac app's settings window, follow the system language: English or Italian, the settings' names and notes included. The Mac game window's own menus and the engine's messages stay in English. In the Mac's settings window a menu now keeps its value whole beside a long note (the game language was cut to "American…").

## 1.0.0

A new Studio: one window for everything, a home for your library, mods and cheats, a setup that explains itself, and installs that move only what changed. The engine is the same as in 0.2.0 (nxnative up to `7479adf`): the next nxnative sync comes as an engine update, without a new app.

**One window**

- The sidebar has **Home**, your games, and AetherNX's own pages: **Activity**, **Devices**, **Updates** and **Settings**. Settings is a page of the window (⌘, opens it, as does the gear in the toolbar), not a window of its own; so is the update notice at launch.
- **Home**: the game you played last, large, with Play; tiles for the engine, your keys, your devices, the cloud and updates, each opening its page; and every game in a grid that takes as many columns as the window has room for, on a laptop or a large display.
- **A game's page** uses the width: two columns when the window is wide (what the game is and what was built on the left, saves, mods and cheats on the right), a strip of facts (play time, last session, version, size, what it is built for), and buttons that become icons when the window is narrow.
- **Builds and installs say what they are doing**: "Step 5 of 9", what that step does and why, the step within it, the time left, and the steps already done with their times. When it ends well the card says so for a few seconds and the page goes back to how it was; a failure stays, with what went wrong and **Try Again**.

**Mods and cheats**

- A **Mods** section on each game's page: turn mods on and off, choose which wins when two change the same file, add a mod folder or a .zip, move one to the Trash, or look for mods on GameBanana. No rebuild: they apply at the game's next start. Code mods (exefs) are told apart, since the engine does not run them.
- A **Cheats** section: the game's Atmosphère cheat files and how many cheats each holds, with **Add**; single cheats are turned on and off from the game's Cheats menu while it runs.
- Both folders sit next to the game's save. The new cloud choice **iCloud Drive › AetherNX** gives each game a folder with its name, holding its save, its Mods and its Cheats, so every Mac (and, choosing the same folder there, every iPhone or iPad) sees the same ones.

**Saves**

- The cloud folder panel opens at once, as a sheet in the folder in use, instead of listing the whole of iCloud Drive first.

**Setup**

- The Setup Assistant checks what this Mac needs before anything else (Xcode, its command-line tools, Git, Homebrew, Python), says what each piece is for and why, and installs what it can: **Install with Homebrew**, the Metal toolchain, the Python packages, or **Install Everything Missing** in one go. `./aethernx doctor` explains each missing piece too, and also checks Xcode's license, `afcclient` and your signing certificate.

**Faster installs on iPhone and iPad**

- The game files can stay on the device: **Game files: Automatic** keeps them there when the device is on a cable and `afcclient` is installed (`brew install libimobiledevice`), so installing again copies only the app. Fire Emblem Fortune's Weave's install moved 29 GB, 27 of them its data, at every install.
- The graphics pipelines compile in parallel where the Mac's memory allows (two at a time on 16 GB): Fortune's Weave's took 6 minutes one after the other.

**Updates**

- The Updates page explains the two parts that update apart: the app, from its releases, and the engine, from its repository, in seconds and without a new app. It lists the engine's new changes and says what they mean: a rebuild to get engine fixes, shaders translated again, or nothing to do.

**Install on your iPhone or iPad from the Mac**

- **Install** on a game's page (Build → Install on iPhone or iPad, ⇧⌘I) builds the game, signs it with your own Apple team, free or paid, and installs it on a device paired with the Mac: no Xcode window and no sideloading tool. Installing again keeps the saves and the game files on the device. Settings → **iPhone & iPad** chooses the device, the team, whether the game files stay out of the app (copied once, for games too big to install whole), and for a Mac with no Apple ID in Xcode an App Store Connect API key.
- `./aethernx install <game folder>` does the same from a terminal, and `./aethernx devices` lists the paired devices and the signing teams. A bundle ID that belongs to another team is signed under your team's own and kept; a profile that cannot carry the Increased Memory Limit, or a team without the iCloud container, is signed without it and says so.
- The route follows [NX2Apple](https://github.com/LNPANDY/NX2Apple)'s launcher ([credits](CREDITS.md)).

**Saves**

- A **Saves** section on each game's page: the save on this Mac, the cloud folder its Mac app syncs through with **Change** (iCloud Drive › AetherNX, iCloud Drive › HorizonNative Saves, another folder, off), when the cloud's copy last changed and what the last session said about the sync.
- Settings → General → **Cloud saves** sets one folder for the whole library; a game with a choice of its own keeps it.

**Also**

- **Make Bug Report…** (a game's More menu, and Help) and `./aethernx report <game folder>`: the game's logs, versions and settings in one zip on the Desktop, never any game data.
- `scripts/push_aoc.sh` sends add-on content over AFC, as `push_romfs.sh` sends the game's image: a DLC as large as a game no longer goes through the Mac's memory, an image is renamed into place only once the device holds all of it, and the DLC already on the phone stay.
- [The Increased Memory Limit](docs/playing.md#the-increased-memory-limit): which ways of installing keep it, and how to read from `log.txt` whether it took effect.

## 0.2.0

Switch 2 games, and an app that sets itself up and keeps itself up to date.

**Engine**, synced with nxnative up to `7479adf` (2026-11-09), 358 changes:

- **Switch 2 games**: Fire Emblem Fortune's Weave, Splatoon Raiders, Mario Kart World, Ocarina of Time, Hyrule Warriors: Age of Imprisonment and more; NVN2 task and mesh shaders, DLSS on MetalFX, AV1 movies (VideoToolbox, else dav1d).
- Dump folders without `base/` (an update that holds the whole game, as Fortune's Weave's dumps do), NUP containers, and applications of several programs.
- The shader translator was rebuilt (chain `c1ab2399d5c7`): **every game's shaders are translated again** at its next build.
- AetherNX's own features carried over: the in-game menu and picture options, iCloud saves (now with the stricter rule that only the game's start decides between two changed saves), Assassin's Creed's in-place restart and the launcher.

**AetherNX Studio**

- A **Setup Assistant** on first launch: the build tools (found or downloaded), the setup check with its fixes, `prod.keys`, the library folder and a few choices. Help → Setup Assistant opens it again.
- **Game artwork from the internet**: icons and banners from nlib.cc by title ID, box art from Wikipedia by name for games nlib does not list (Switch 2 games among them), kept on the Mac; the icon in the game's files is the fallback. The game's page shows the banner and the publisher and year; Console Mode uses the banner behind the game.
- A red **Danger Zone** on each game's page: the space each part of the game takes, **Remove…** for the build folder, the apps or the saves, and **Remove Everything…** (also in the sidebar's context menu), to the Trash or deleted for good. A game folder left empty goes too, and a library folder that was only that game leaves the library.
- Before a first build, a **space check** that says what is missing; space held by local Time Machine snapshots can be freed from the dialog.
- **Play time** and last played for each game, Console Mode ordered by last played, a **Switch 2** tag, the free space in the sidebar, and a **notification** when a build ends in the background.
- A dump folder builds without `prod.keys`.
- The setup check counts `zbic` as required: every build needs it (Switch 2 and system 22 games are compressed with it), so a Python without it no longer passes the check and then stops the build.
- **Update checks** at launch, in the AetherNX menu (Check for Updates…) and in a new **menu bar item**: the app's newest release, installed in place after its checksum and Developer ID signature are checked; the tools' new commits, with Update; and nxnative's changes since AetherNX's last sync, with a link. A toolbar button appears while an update is ready.

## 0.1.0

The first release under the AetherNX name.

**AetherNX Studio**, rebuilt from scratch:

- A library sidebar with search, and one page per game: its files (base game, update, DLC), its builds, and Build, Play and More.
- Builds show their real progress (step, progress bar, time left) from the build script's JSON events, can be stopped, and log to an Activity panel.
- Settings (⌘,) in three panes: General, Keys, Building. Choices are kept between launches.
- Keyboard shortcuts for every action, listed in the README.
- **Console Mode**: the library full screen for the couch, driven by a game controller (A plays, B goes back, Y builds again) or the arrow keys, with each game's art behind it and the controller's own button glyphs. ≡ on a controller or ⌃⌘C opens it.
- A setup check that lists what is missing and the command that installs it, and installs the Python packages for you.
- First launch finds the AetherNX tools or downloads them; it no longer depends on one machine's folders.
- English and Italian.
- A new icon, original artwork with no console or controller shapes.
- Signed with a Developer ID and notarized.

**`./aethernx`**, rewritten:

- Works with macOS's own bash: builds no longer stop at once with `KEYS_ARGS[@]: unbound variable`.
- New `setup` (a Python environment with the packages the build needs) and `version`; `doctor` tells required from optional pieces and prints the fix for each.
- `build <folder> --target mac|ios|ios-slim|xcode` replaces the four build commands, which remain as aliases.
- `scan --json` reports folders it could not read instead of dropping them, and gives each game's display version and icon once built.
- `unpack` extracts archives only: `.nsz` and `.xcz` packages were always converted by the build.
- Unknown commands fail with an error.

**Fixes**

- The app passed options the build script does not have (`--re-extract`, `--re-rewrite`, `--re-translate`, `--gpu ryujinx`); the Metal HUD and language settings did not reach the game. Removed or replaced with the build's real options.
- Removed paths of the maintainer's own Mac from the code, the app and the docs.
- The firmware and `title.keys` settings were never used by a build; they are gone.
- Deleting a build folder or a shader cache asks first and moves it to the Trash.

**Repository**

- Third-party projects are Git submodules in `vendor/` instead of copies that had lost their license files. [CREDITS.md](CREDITS.md) lists each with its real license.
- The built app is no longer committed; it is attached to each release.
- CI builds the Studio app and checks the command-line tool.
