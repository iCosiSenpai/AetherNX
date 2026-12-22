<p align="center">
  <a href="https://icosisenpai.github.io/AetherNX/"><img src="studio/Resources/Startup.jpg" width="100%" alt="AetherNX artwork with a brushed titanium mark on midnight blue"></a>
</p>

<h1 align="center">AetherNX</h1>

<p align="center">
  <b>Build and launch your Switch games on Apple silicon.</b><br>
  AetherNX Studio manages your game files, builds and saves. HorizonNative rewrites the game code ahead of time and runs it with Metal.
</p>

<p align="center">
  <a href="https://github.com/iCosiSenpai/AetherNX/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/iCosiSenpai/AetherNX?include_prereleases&label=release&color=0A84FF"></a>
  <img alt="Apple silicon and macOS 26.6 or later" src="https://img.shields.io/badge/macOS-26.6%2B%20%7C%20Apple%20silicon-172438?logo=apple&logoColor=white">
  <a href="LICENSE"><img alt="License: PolyForm Strict for the apps, MIT for the engine" src="https://img.shields.io/badge/license-PolyForm%20Strict%20%2B%20MIT-2EA043"></a>
</p>

<p align="center">
  <a href="https://github.com/iCosiSenpai/AetherNX/releases/latest"><b>Download</b></a> ·
  <a href="#get-started"><b>Get started</b></a> ·
  <a href="#the-app"><b>Studio</b></a> ·
  <a href="#iphone-and-ipad"><b>iPhone and iPad</b></a> ·
  <a href="#games"><b>Games and compatibility</b></a>
</p>

## Get started

Use a Mac with Apple silicon and macOS 26.6 or later. Download [AetherNX.app](https://github.com/iCosiSenpai/AetherNX/releases/latest), move it to Applications and open it. The first window lists what a first build needs (the engine, Xcode, the Metal toolchain, Homebrew, Python) and installs what is missing; **Settings → Requirements** keeps the full check.

1. **Add your games.** Choose **Add Games…** (<kbd>⌘</kbd> <kbd>O</kbd>) or drop a folder on the window. AetherNX shows where each file goes, one folder per game, before anything moves.
2. **Pick a game and a destination.** Home shows a featured game with your recent games, and the library holds the whole collection. The destination (Mac, iPhone, iPad) decides what the game's one button does: **Prepare**, **Play**, **Export IPA**, **Show Progress** or **Resolve**, from the game's real state.
3. **Check, then prepare.** **Prepare** first shows what it will make: the engine, the version with its update and add-on content, the space it needs and the options of this build. Nothing starts before you confirm. Follow the build in **Activity** and press **Play** when it is ready. Later builds reuse the extracted files and shaders.

| Your game files | What to add |
|---|---|
| NSP, XCI, NSZ or XCZ | A folder with the base game, update and DLC. Set your own `prod.keys` in **Settings → Library**. |
| NUP | A folder containing one `.nup`. It can contain the base game, updates and DLC. Builds use the decrypted files in the container. |
| Extracted dump | The folder containing `exefs/` and `romfs/`, or the documented [versioned dump layout](docs/development.md#the-packing-script-in-detail). |
| ZIP, RAR or 7-Zip | Choose **File → Unpack Archive…** to extract it, or add the parent folder to see it in the library. |

Build time and disk use depend on the game and target. **Settings → Library → Builds and Mac apps** lets you use a different drive. A game without a profile is surveyed and built with provisional settings. Check the [games index](dm/games/README.md) and each game's note for verified routes and limitations.

<img src="docs/images/studio/apple-premium.png" width="49%" alt="Apple Premium: a sidebar with Home, Library, Favorites, Recents, Activity, Devices and Engines, a banner of the game to continue with Play, Details and the favorite, and a row of recently played games with their play time (fictional games and artwork from a test library)">
<img src="docs/images/studio/next-gen-console.png" width="49%" alt="Next-Gen Console: the featured game's picture across the window, tabs above, Play, Details and the favorite, a row of recent games with a counter, and a legend of the controller's buttons at the bottom (fictional games and artwork from a test library)">

## What it is

The Switch and Apple silicon speak the same processor language, 64-bit ARM. So a game's code does not need to be translated, instruction by instruction, while you play: it needs a few changes, made once. The engine in this repository, **HorizonNative**, makes them on your Mac:

1. **It rewrites the game's code once.** The few instructions that break Apple's rules (a Switch game uses the register `x18` freely; on Apple platforms it belongs to the system) move into small stubs beside the code.
2. **It stands in for the console's system.** When the game asks for a file, a thread, a save or a frame on screen, HorizonNative answers in place of Horizon OS, with the Mac's own services.
3. **It draws with Metal.** The game's graphics API, NVN (or Vulkan, or OpenGL), is implemented on Metal, and its shaders are translated to Metal ahead of time.

The result is an ordinary app of that game: a Mac app, or an app for your iPhone or iPad. **AetherNX** puts a home for your whole library on top of it:

- **AetherNX Studio**, a Mac app in four themes (**Apple Premium**, **Next-Gen Console**, **Luxury Gaming**, **Neo Japanese**), one button per game that prepares and plays it for the destination you choose (Mac, iPhone or iPad), and Details with builds, saves, mods, cheats and storage.
- **Couch mode**: the window full screen, driven by a game controller, so the Mac plays like a console from the couch.
- **`./aethernx`**, a command-line tool that does everything the app does.
- **Developer tools** for reverse engineering your own copy: function and symbol tables, and a C translation with [nxrt](https://github.com/fedebuonco/nxrt).

HorizonNative is a fork of [**nxnative**](https://github.com/seedds/nxnative) by seedds, which did the hard part. AetherNX bundles it with its game profiles; see [Thank you](#thank-you).

Use your own game files and, for encrypted packages, the `prod.keys` from your own Switch.

<img src="docs/images/studio/luxury-gaming.png" width="49%" alt="Luxury Gaming: the library as a list with play times beside the selected game's card, with its play time, when it was last played, its engine and version, Play and Details, and Saves, Play Options and Manage Builds below (fictional games and artwork from a test library)">
<img src="docs/images/studio/neo-japanese.png" width="49%" alt="Neo Japanese: an editorial page on paper, the featured game's title set large beside its cover tilted over a vermilion disc, Play, Details and the favorite, and the recently played games below (fictional games and artwork from a test library)">

<details>
<summary><b>From a terminal, or installing the tools by hand</b></summary>

The tools Settings → Requirements installs, if you prefer to do it yourself ([Xcode](https://developer.apple.com/download/all/?q=Xcode%2027.3) 27.3 first (Xcode 27.0 at least; 27.3 has the Metal compiler the shaders are tested with), selected with `sudo xcode-select -s /Applications/Xcode.app`; building for iPhone also needs its iOS platform, in Xcode → Settings → Components; with several Xcode versions installed, select Xcode 27.3, whose Metal compiler builds the shaders):

```bash
xcodebuild -downloadComponent MetalToolchain
brew install xcodegen zstd glslang sevenzip libimobiledevice
brew install --cask dotnet-sdk
```

Then the repository itself, instead of the app's download:

```bash
git clone https://github.com/iCosiSenpai/AetherNX.git ~/AetherNX
cd ~/AetherNX
./aethernx setup      # a Python environment with the packages the build needs
./aethernx doctor     # checks Xcode, the tools and your keys, saying why each one matters
./aethernx studio     # builds and opens the app
```

`prod.keys` goes in Settings → Library, or in `~/.switch/prod.keys`.
</details>

## The app

One window in four themes, each a whole way of moving through the same library, chosen in **Settings → Appearance** or **View → Theme** (<kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>1</kbd>–<kbd>4</kbd>), without a restart and without losing a running build, the selection or the search:

- **Apple Premium**: a sidebar (Home, Library, Favorites, Recents; Activity, Devices, Engines), a banner of the featured game and a row of recent games. The sidebar shrinks to its symbols (<kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>S</kbd>).
- **Next-Gen Console**: the featured game's picture across the window, tabs, a row of recent games and a legend of the controller's (or the keyboard's) buttons; made to be driven with a controller.
- **Luxury Gaming**: the library as a list beside the game's card, with its play time, when it was last played, its engine and version, and Saves, Play Options and Builds at hand.
- **Neo Japanese**: an editorial page with the featured game over a vermilion disc and a row of recent games below.

Every theme reaches the same things: Home, the whole library with **Search** (<kbd>⌘</kbd> <kbd>K</kbd>), filters (system, state, what runs at the destination, favorites) and order (title, last played, size), Favorites, Recents, the **destination** (Mac, iPhone, iPad), **Activity**, Devices, Engines and Settings. The selection, the destination, the filters and the favorites are kept between launches; a game is found by its folder, and a game that went away falls back to the one played last, then to the first by title. Two games with one name are told apart by their folders.
- **The primary action** comes from the game's real state at the destination: **Play**, **Prepare**, **Export IPA**, **Show Progress**, **Resolve** (keys, engine, an archive, a disconnected disk) or why it is not available (a Switch 2 game on iPhone). A build already there keeps its engine; nothing switches engine behind your back.
- **Prepare** opens a sheet before a build: the destination, the recommended engine and the others, what goes in, the free space, and this game's options, which the next build remembers. **Settings → Building** can turn the question off, and keeps the Mac awake while a build runs.
- **Your panel** opens from the profile picture: play time, the games played last, the state of cloud saves, Nextendo and Companion, and your name and picture.
- **Activity** shows the running job's real stage, the progress the tool counts (indeterminate when it cannot, "about" when the total is an estimate), Stop, Try Again, the queue, and a diagnostic log with your home folder hidden.
- **Details** (<kbd>⌘</kbd> <kbd>I</kbd> or <kbd>Space</kbd>): an overview at each destination, the builds and what they made, the game's own **play options** (its launcher settings, kept as the game app keeps them), saves with backups, restore and **Export a Copy…**, mods and cheats, online availability, **Storage and Removal** with three separate actions (remove the build; remove the game from the library, by hiding it or by moving its files to the Trash; delete saved data, with a copy of the save made first), and **Advanced** for logs, bug reports and developer tools.
- **Settings** (<kbd>⌘</kbd> <kbd>,</kbd>), a page of the window drawn by the theme: General, Appearance (the theme, and the name on the profile), Library (folders, hidden games, builds folder, keys, engine folder), Building, **Engines**, iPhone & iPad, Saves, Mods & Cheats, Online, Companion, Updates and Requirements.
- **Engines.** The built-in engine, HorizonNative, makes Mac apps of Switch and Switch 2 games and iPhone and iPad apps of Switch games. For each game version AetherNX recommends the native-port engine with the best recorded verification of it, HorizonNative on a tie, and downloads that engine from its own repository when needed: nxkit, nxnative and its forks, and per-game ports, each checked (signature, pinned checksum or pinned commit) before anything of it runs, with its telemetry switched off. Engines are looked up once a day while nothing runs: one whose publisher's signature is pinned and that still fits its verified games installs by itself, any other waits for your click, and **Roll Back** returns to the version before. Other projects are listed with what they are and why AetherNX does not drive them ([Engines](docs/engines.md)).
- **Compatibility** (in a game's Details): does the version you have work, on what, and who says so. Each record names its engine and engine version, how far it went, its device ("device not stated" when it does not say), its date, its known problems and its source; records of another version are shown as such, and a game nobody recorded running reads "Not tried yet". After playing you can note how it works for you: it stays on this Mac, and you can copy it as text.
- **When something fails**, a build, an install or a game that closes by itself, AetherNX says in plain words what happened, the cause (or the most likely one), and what to do, with a button where it can do it. When it does not know the cause it says so, and shows the last lines that mean something. It all happens on this Mac; in Terminal, `./aethernx diagnose <game>` and `./aethernx compatibility <game>` answer the same.
- **Couch mode** (<kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>C</kbd>, or ≡ on a controller): the window full screen, in the theme you chose. The stick and d-pad move, **A** runs the primary action (or what the focus is on), **B** goes back, **X** opens Details, **Y** adds or removes the favorite, the triggers open where you play (left) and your panel (right), ≡ goes in and out of full screen.
- **Privacy.** At the first start AetherNX says what it sends over the network and asks before looking up artwork (only the title ID goes to nlib.cc and the name to Wikipedia). Cloud saves stay off until you choose a folder.
- **Accessibility.** Every control has a label for VoiceOver, the tiles say their state in words, and Reduce Motion, Increase Contrast and Reduce Transparency are respected.

The apps (AetherNX Studio, AetherNX Companion and the game apps) are in 12 languages: English, Italian, French, German, Dutch, Spanish, Brazilian and European Portuguese, Japanese, Simplified and Traditional Chinese, and Korean.

| Shortcut | Action |
|---|---|
| <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌘</kbd> <kbd>4</kbd> | Home, Library, Favorites, Recents |
| <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>4</kbd> | Theme: Apple Premium, Next-Gen Console, Luxury Gaming, Neo Japanese |
| <kbd>←</kbd> <kbd>→</kbd> <kbd>↑</kbd> <kbd>↓</kbd> | Move the selection |
| <kbd>↵</kbd> or <kbd>⌘</kbd> <kbd>R</kbd> | The selected game's primary action |
| <kbd>⌘</kbd> <kbd>I</kbd> or <kbd>Space</kbd> | Details |
| <kbd>⌘</kbd> <kbd>K</kbd> | Search the library |
| <kbd>.</kbd> or <kbd>⌘</kbd> <kbd>D</kbd> | Add to or remove from Favorites |
| <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>L</kbd> | Activity |
| <kbd>⌘</kbd> <kbd>B</kbd> | Build the Mac app (Game → Build has every target) |
| <kbd>⌘</kbd> <kbd>.</kbd> | Stop the running job |
| <kbd>⌘</kbd> <kbd>O</kbd> | Add games |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>O</kbd> | Unpack an archive |
| <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>O</kbd> | Add an update or DLC to the selected game |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>R</kbd> | Read the library again |
| <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>R</kbd> | Show the game in Finder |
| <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>C</kbd> | Couch mode |
| <kbd>⌘</kbd> <kbd>,</kbd> | Settings |

## Mods and cheats

Each game has a **Mods** folder and a **Cheats** folder next to its save. With its cloud saves in iCloud Drive (iCloud Drive › AetherNX › the game's name), every Mac of yours plays with the same ones; with cloud saves off, they stay on this Mac. Details → **Mods and Cheats** lists them, with **Add…** and **Show in Finder**.

- **Mods** replace the game's files: one folder per mod, with a `romfs` folder inside (Atmosphère's `atmosphere/contents/<title ID>/romfs` layout works too). Turn them on and off and put them in order in Details; the first mod that has a file wins. They apply at the game's next start, with no rebuild. **Find Mods on GameBanana** searches for the game there. Code mods (`exefs`) and mods that need a loader do not run.
- **Cheats** are Atmosphère cheat files, named after the game's build ID. Turn single cheats on and off while you play, from the game's Cheats menu.

The iPhone and iPad apps read them too, at Play, from the game folder they use for cloud saves ([Mods and cheats on the iPhone](docs/frontends.md#mods-and-cheats-on-the-iphone)); the format is in [Mods and cheats from a front end](docs/frontends.md#mods-and-cheats-from-a-front-end-mac).

## Command line

`./aethernx` does everything the app does; the app runs it.

| Command | What it does |
|---|---|
| `./aethernx scan [folders] [--json]` | List the games in your library folders (default: `$AETHERNX_LIBRARY`, else `~/Games`) |
| `./aethernx build <game folder> [--target mac\|ios\|ios-slim\|xcode]` | Build a game; other options go to the packing script (`-k` for the keys, `--language it`, `--progress json`, …) |
| `./aethernx devices [--json]` | List the iPhones and iPads paired with this Mac, over the cable or Wi-Fi, and the Apple teams it can sign with |
| `./aethernx install <game folder> [--device <UDID or name>] [--team <team ID>] [--files auto\|bundle\|separate]` | Build a game, sign it with your Apple team and install it on an iPhone or iPad; `auto` keeps large game files on the device, so the next install copies only the app |
| `./aethernx move-build <game folder> [--to <folder> \| --here]` | Move a game's build folder and Mac app to the builds folder (`$AETHERNX_BUILDS`, Studio's setting) or back beside the game |
| `./aethernx unpack <archive or folder>` | Extract `.zip`, `.rar`, `.7z` and `.tar` archives of game packages |
| `./aethernx doctor [--json]` | Check Xcode, the tools, the Python packages and your keys: what each is for, and the command that fixes each missing piece |
| `./aethernx report <game folder>` | Collect a game's logs, versions and settings into one zip for a bug report (no game data) |
| `./aethernx setup [--tools]` | Create `.venv` with the Python packages (`--tools` adds the developer tools' ones) |
| `./aethernx decomp-init <game folder>` | Function and symbol tables of a built game, with a C++ starter project |
| `./aethernx lift <game folder>` | Translate the game's `main` module to C with nxrt |
| `./aethernx studio` | Build and open the app |

`build` finds your keys in `-k`, then `$AETHERNX_KEYS`, then `~/.switch/prod.keys`. Everything about the packing script itself (`scripts/build_ipa_from_nsp.py`, which `build` runs) is in [The packing script in detail](docs/development.md#the-packing-script-in-detail).

## iPhone and iPad

There are two ways to get a game onto the device.

**Install from the Mac.** The first time, connect the iPhone or iPad with a cable, unlock it, choose Trust and turn on Developer Mode (Settings › Privacy & Security). In AetherNX, pick the device and your Apple team in Settings → iPhone & iPad, then choose **Install on iPhone or iPad** in the game's Details → Builds (or Game → Build → **Install on iPhone or iPad**, <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>I</kbd>): the app builds the game, has Xcode sign it with your own team, free or paid, and installs it, saying at every step what it is doing. Installing again keeps the saves. Once paired, a device on the same Wi-Fi network works too (in Finder, turn on *Show this iPhone when on Wi-Fi*). From a terminal it is `./aethernx install <game folder>`. Your team comes from the Apple ID you add in Xcode › Settings › Apple Accounts ([Install on a device from the Mac](docs/development.md#install-on-a-device-from-the-mac)).

**The game files stay on the device.** With **Game files: Automatic** (the Devices page; `--files auto`) and `afcclient` installed (`brew install libimobiledevice`), a game's files are copied once, next to the app instead of inside it, and the next install copies only the app: Fire Emblem Fortune's Weave copies its 27 GB of data once, then only the app, after an engine update say. The copy runs at about 30 MB/s over the cable and 8 MB/s over Wi-Fi, so over Wi-Fi Automatic copies them only once the device already has them; choose **On the device, copied once** to make the first copy there anyway.

**Sideload an IPA.** **Build for iPhone & iPad** makes an unsigned IPA next to the game files. Install it with a sideloading tool such as AltStore, SideStore, Sideloadly or LiveContainer. To sign in Xcode yourself, **Prepare Xcode Project** makes the project the install uses ([Build and run on a device with Xcode](docs/development.md#build-and-run-on-a-device-with-xcode)).

- **Big games need the Increased Memory Limit.** Without it iOS gives an app about 3.4 GB and closes a game that needs more, with no message. The app asks for it; an install from the Mac or from Xcode carries it, a sideloading tool may drop it ([which keep it, and how to check](docs/playing.md#the-increased-memory-limit)).
- **No JIT.** The game's code is rewritten and compiled into the app on the Mac, so iOS runs it like any other app: no JIT, no debugger, no second device.
- **Free Apple ID.** Apps signed with a free account expire after 7 days; install again from the Mac (the game files stay), or let SideStore or AltStore sign a sideloaded IPA again from the phone.
- **Saves on both.** The Mac app and the iPhone app of a game share a save through iCloud Drive ([Cloud saves](docs/settings.md#cloud-saves)).
- **A companion app** that lists the games you installed from your Macs, with their saves, mods and cheats, is in the works ([AetherNX Companion](docs/companion.md); its install on your iPhone or iPad, with a free Apple Account, is [step by step](docs/companion.md#install-it-on-your-iphone-or-ipad)).
- It needs iOS or iPadOS 26 on an iPhone 15 Pro or later, or an iPad with an M1 chip or later.

Controls, saves and in-game settings: [Playing](docs/playing.md) and [Settings](docs/settings.md).

## Games

The engine has profiles for 276 games: their patches, shaders and tested settings. The [website](https://icosisenpai.github.io/AetherNX/#games) puts the ones below on a shelf. A game without a profile still gets a best-effort build and a survey, which may not start. The results below come from the nxnative project and its contributors; see each game's note for the platforms and known issues ([all game notes](dm/games/README.md#games)). Under a game, "60 fps with 1.2.0" means it runs at 60 fps (30 on the Switch) with that update.

<details>
<summary><b>Show the games reported working</b></summary>

<!-- gallery: written by dm/tools/docs_gallery.py from docs/images/gallery.tsv; change the table, then run it -->
<table>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/donkey-kong-bananza.jpg" width="256" alt="Donkey Kong Bananza"><br><small><b><a href="dm/games/040074A01BF12000/README.md">Donkey Kong Bananza</a></b><br>Switch 2, Mac only, from a dump</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/splatoon-raiders.jpg" width="256" alt="Splatoon Raiders"><br><small><b><a href="dm/games/0400380020056000/README.md">Splatoon Raiders</a></b><br>Switch 2, Mac only, from a dump</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/fire-emblem-fortunes-weave.jpg" width="256" alt="Fire Emblem Fortune's Weave"><br><small><b><a href="dm/games/04007EF01F8AE000/README.md">Fire Emblem Fortune's Weave</a></b><br>Switch 2, Mac only, from a dump, up to 120 fps</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/pokemon-pokopia.jpg" width="256" alt="Pokémon Pokopia"><br><small><b><a href="dm/games/0400A3A01EE4C000/README.md">Pokémon Pokopia</a></b><br>Switch 2, Mac only, from a dump</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/hyrule-warriors-age-of-imprisonment.jpg" width="256" alt="Hyrule Warriors: Age of Imprisonment"><br><small><b><a href="dm/games/04003F40232DE000/README.md">Hyrule Warriors: Age of Imprisonment</a></b><br>Switch 2, Mac only, from a NUP</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/mario-kart-world.jpg" width="256" alt="Mario Kart World"><br><small><b><a href="dm/games/0400C3F00006E000/README.md">Mario Kart World</a></b><br>Switch 2, Mac only, from a dump</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/mario-tennis-fever.jpg" width="256" alt="Mario Tennis Fever"><br><small><b><a href="dm/games/0400D4201C6EA000/README.md">Mario Tennis Fever</a></b><br>Switch 2, Mac only, from a dump</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/yoshi-and-the-mysterious-book.jpg" width="256" alt="Yoshi and the Mysterious Book"><br><small><b><a href="dm/games/0400245021D2C000/README.md">Yoshi and the Mysterious Book</a></b><br>Switch 2, Mac only</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/zelda-ocarina-of-time.jpg" width="256" alt="The Legend of Zelda: Ocarina of Time"><br><small><b><a href="dm/games/0400486024DEC000/README.md">The Legend of Zelda: Ocarina of Time</a></b><br>Switch 2, Mac only, from a NUP</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/mario-kart-8-deluxe.jpg" width="256" alt="Mario Kart 8 Deluxe"><br><small><b><a href="dm/games/0100152000022000/README.md">Mario Kart 8 Deluxe</a></b><br>no Mii heads</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/mario-vs-donkey-kong.jpg" width="256" alt="Mario vs. Donkey Kong"><br><small><b><a href="dm/games/0100B99019412000/README.md">Mario vs. Donkey Kong</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/paper-mario-the-thousand-year-door.jpg" width="256" alt="Paper Mario: The Thousand-Year Door"><br><small><b><a href="dm/games/0100ECD018EBE000/README.md">Paper Mario: The Thousand-Year Door</a></b><br>60 fps with 1.0.1</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/super-mario-3d-world.jpg" width="256" alt="Super Mario 3D World + Bowser's Fury"><br><small><b><a href="dm/games/010028600EBDA000/README.md">Super Mario 3D World + Bowser's Fury</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/super-mario-bros-wonder.jpg" width="256" alt="Super Mario Bros. Wonder"><br><small><b><a href="dm/games/010015100B514000/README.md">Super Mario Bros. Wonder</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/super-mario-3d-all-stars.jpg" width="256" alt="Super Mario 3D All-Stars"><br><small><b><a href="dm/games/010049900F546000/README.md">Super Mario 3D All-Stars</a></b><br>Super Mario 64 and Sunshine; Galaxy is 32-bit ARM, which Apple silicon cannot run</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/super-mario-galaxy.jpg" width="256" alt="Super Mario Galaxy"><br><small><b><a href="dm/games/010099C022B96000/README.md">Super Mario Galaxy</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/super-mario-galaxy-2.jpg" width="256" alt="Super Mario Galaxy 2"><br><small><b><a href="dm/games/0100FD8022DAA000/README.md">Super Mario Galaxy 2</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/super-mario-odyssey.jpg" width="256" alt="Super Mario Odyssey"><br><small><b><a href="dm/games/0100000000010000/README.md">Super Mario Odyssey</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/zelda-breath-of-the-wild.jpg" width="256" alt="The Legend of Zelda: Breath of the Wild"><br><small><b><a href="dm/games/01007EF00011E000/README.md">The Legend of Zelda: Breath of the Wild</a></b><br>60 fps with 1.9.0</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/zelda-links-awakening.jpg" width="256" alt="The Legend of Zelda: Link's Awakening"><br><small><b><a href="dm/games/01006BB00C6F0000/README.md">The Legend of Zelda: Link's Awakening</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/zelda-tears-of-the-kingdom.jpg" width="256" alt="The Legend of Zelda: Tears of the Kingdom"><br><small><b><a href="dm/games/0100F2C0115B6000/README.md">The Legend of Zelda: Tears of the Kingdom</a></b><br>60 fps with 1.4.3</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/13-sentinels.jpg" width="256" alt="13 Sentinels: Aegis Rim"><br><small><b><a href="dm/games/01003FC01670C000/README.md">13 Sentinels: Aegis Rim</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/absolum.jpg" width="256" alt="Absolum"><br><small><b><a href="dm/games/0100A83022A22000/README.md">Absolum</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/ace-attorney-investigations.jpg" width="256" alt="Ace Attorney Investigations Collection"><br><small><b><a href="dm/games/010005501E68C000/README.md">Ace Attorney Investigations Collection</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/advance-wars-1-2-re-boot-camp.jpg" width="256" alt="Advance Wars 1+2: Re-Boot Camp"><br><small><b><a href="dm/games/0100300012F2A000/README.md">Advance Wars 1+2: Re-Boot Camp</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/ai-the-somnium-files.jpg" width="256" alt="AI: THE SOMNIUM FILES"><br><small><b><a href="dm/games/010089B00D09C000/README.md">AI: THE SOMNIUM FILES</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/ai-the-somnium-files-nirvana-initiative.jpg" width="256" alt="AI: THE SOMNIUM FILES - nirvanA Initiative"><br><small><b><a href="dm/games/0100713016CCC000/README.md">AI: THE SOMNIUM FILES - nirvanA Initiative</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/animal-crossing-new-horizons.jpg" width="256" alt="Animal Crossing: New Horizons"><br><small><b><a href="dm/games/01006F8002326000/README.md">Animal Crossing: New Horizons</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/animal-well.png" width="256" alt="ANIMAL WELL"><br><small><b><a href="dm/games/010020D01AD24000/README.md">ANIMAL WELL</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/astral-chain.png" width="256" alt="ASTRAL CHAIN"><br><small><b><a href="dm/games/01007300020FA000/README.md">ASTRAL CHAIN</a></b><br>60 fps target with 1.0.1</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/balatro.jpg" width="256" alt="Balatro"><br><small><b><a href="dm/games/0100CD801CE5E000/README.md">Balatro</a></b><br>played by touch</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/ball-x-pit.jpg" width="256" alt="BALL x PIT"><br><small><b><a href="dm/games/010086A022444000/README.md">BALL x PIT</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/bayonetta.jpg" width="256" alt="Bayonetta"><br><small><b><a href="dm/games/010076F0049A2000/README.md">Bayonetta</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/bayonetta-2.jpg" width="256" alt="Bayonetta 2"><br><small><b><a href="dm/games/01007960049A0000/README.md">Bayonetta 2</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/bayonetta-3.jpg" width="256" alt="Bayonetta 3"><br><small><b><a href="dm/games/01004A4010FEA000/README.md">Bayonetta 3</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/big-brain-academy-brain-vs-brain.jpg" width="256" alt="Big Brain Academy: Brain vs. Brain"><br><small><b><a href="dm/games/0100620012D6E000/README.md">Big Brain Academy: Brain vs. Brain</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/brain-memory-training-academy.jpg" width="256" alt="Brain Memory Training Academy"><br><small><b><a href="dm/games/0100F5D01DA3A000/README.md">Brain Memory Training Academy</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/captain-toad-treasure-tracker.jpg" width="256" alt="Captain Toad: Treasure Tracker"><br><small><b><a href="dm/games/01009BF0072D4000/README.md">Captain Toad: Treasure Tracker</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/catherine-full-body.jpg" width="256" alt="Catherine: Full Body"><br><small><b><a href="dm/games/0100BF00112C0000/README.md">Catherine: Full Body</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/celeste.jpg" width="256" alt="Celeste"><br><small><b><a href="dm/games/01002B30028F6000/README.md">Celeste</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/cuphead.jpg" width="256" alt="Cuphead"><br><small><b><a href="dm/games/0100A5C00D162000/README.md">Cuphead</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/dark-souls-remastered-creation.jpg" width="256" alt="DARK SOULS: REMASTERED"><br><small><b><a href="dm/games/01004AB00A260000/README.md">DARK SOULS: REMASTERED</a></b><br>60 fps with 1.0.3</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/digimon-story-cyber-sleuth.jpg" width="256" alt="Digimon Story Cyber Sleuth: Complete Edition"><br><small><b><a href="dm/games/010014E00DB56000/README.md">Digimon Story Cyber Sleuth: Complete Edition</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/donkey-kong-country-tropical-freeze.jpg" width="256" alt="Donkey Kong Country: Tropical Freeze"><br><small><b><a href="dm/games/0100C1F0051B6000/README.md">Donkey Kong Country: Tropical Freeze</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/dragon-quest-vii-reimagined.jpg" width="256" alt="DRAGON QUEST VII Reimagined"><br><small><b><a href="dm/games/0100A9D01C446000/README.md">DRAGON QUEST VII Reimagined</a></b><br>60 fps with 1.2.0</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/dragon-quest-xi-s.jpg" width="256" alt="DRAGON QUEST XI S: Echoes of an Elusive Age – Definitive Edition"><br><small><b><a href="dm/games/01006C300E9F0000/README.md">DRAGON QUEST XI S: Echoes of an Elusive Age – Definitive Edition</a></b><br>60 fps with 1.0.4</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/final-fantasy-resonance.jpg" width="256" alt="FINAL FANTASY RESONANCE"><br><small><b><a href="dm/games/0100606026F12000/README.md">FINAL FANTASY RESONANCE</a></b><br>60 fps with 1.0.1</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/final-fantasy-tactics.jpg" width="256" alt="FINAL FANTASY TACTICS - The Ivalice Chronicles"><br><small><b><a href="dm/games/010038B015560000/README.md">FINAL FANTASY TACTICS - The Ivalice Chronicles</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/fire-emblem-engage.jpg" width="256" alt="Fire Emblem Engage"><br><small><b><a href="dm/games/0100A6301214E000/README.md">Fire Emblem Engage</a></b><br>60 fps</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/fire-emblem-three-houses.jpg" width="256" alt="Fire Emblem: Three Houses"><br><small><b><a href="dm/games/010055D009F78000/README.md">Fire Emblem: Three Houses</a></b><br>60 fps with 1.2.0</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/ghost-trick-phantom-detective.jpg" width="256" alt="Ghost Trick: Phantom Detective"><br><small><b><a href="dm/games/010029B018432000/README.md">Ghost Trick: Phantom Detective</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/the-great-ace-attorney-chronicles.jpg" width="256" alt="The Great Ace Attorney Chronicles"><br><small><b><a href="dm/games/010036E00FB20000/README.md">The Great Ace Attorney Chronicles</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/hades.jpg" width="256" alt="Hades"><br><small><b><a href="dm/games/0100535012974000/README.md">Hades</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/hades-ii.jpg" width="256" alt="Hades II"><br><small><b><a href="dm/games/0100A00019DE0000/README.md">Hades II</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/hollow-knight-silksong.jpg" width="256" alt="Hollow Knight: Silksong"><br><small><b><a href="dm/games/010013C00E930000/README.md">Hollow Knight: Silksong</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/hyrule-warriors-age-of-calamity.jpg" width="256" alt="Hyrule Warriors: Age of Calamity"><br><small><b><a href="dm/games/01002B00111A2000/README.md">Hyrule Warriors: Age of Calamity</a></b><br>60 fps with 1.3.0</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/kirby-and-the-forgotten-land.jpg" width="256" alt="Kirby and the Forgotten Land"><br><small><b><a href="dm/games/01004D300C5AE000/README.md">Kirby and the Forgotten Land</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/luigis-mansion-3.jpg" width="256" alt="Luigi's Mansion 3"><br><small><b><a href="dm/games/0100DCA0064A6000/README.md">Luigi's Mansion 3</a></b><br>60 fps with 1.4.0</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/metroid-dread.jpg" width="256" alt="Metroid Dread"><br><small><b><a href="dm/games/010093801237C000/README.md">Metroid Dread</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/monster-hunter-rise.jpg" width="256" alt="Monster Hunter Rise"><br><small><b><a href="dm/games/0100B04011742000/README.md">Monster Hunter Rise</a></b><br>60 fps with 16.0.2</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/monster-train-2.jpg" width="256" alt="Monster Train 2"><br><small><b><a href="dm/games/010051701FB46000/README.md">Monster Train 2</a></b><br>60 fps with 1.1.1</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/octopath-traveler.jpg" width="256" alt="OCTOPATH TRAVELER"><br><small><b><a href="dm/games/010057D006492000/README.md">OCTOPATH TRAVELER</a></b><br>60 fps</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/octopath-traveler-0.jpg" width="256" alt="Octopath Traveler 0"><br><small><b><a href="dm/games/01005270232F2000/README.md">Octopath Traveler 0</a></b><br>60 fps with 1.0.5</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/octopath-traveler-ii.jpg" width="256" alt="Octopath Traveler II"><br><small><b><a href="dm/games/0100A3501946E000/README.md">Octopath Traveler II</a></b><br>60 fps with 1.1.1</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/patricks-parabox.jpg" width="256" alt="Patrick's Parabox"><br><small><b><a href="dm/games/0100E44016C22000/README.md">Patrick's Parabox</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/persona-5-royal.jpg" width="256" alt="Persona 5 Royal"><br><small><b><a href="dm/games/01005CA01580E000/README.md">Persona 5 Royal</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/pikmin-4.jpg" width="256" alt="Pikmin 4"><br><small><b><a href="dm/games/0100B7C00933A000/README.md">Pikmin 4</a></b><br>60 fps, up to 120 on the Mac</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/pokemon-brilliant-diamond.jpg" width="256" alt="Pokémon Brilliant Diamond"><br><small><b><a href="dm/games/0100000011D90000/README.md">Pokémon Brilliant Diamond</a></b><br>60 fps</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/pokemon-legends-z-a.jpg" width="256" alt="Pokémon Legends: Z-A"><br><small><b><a href="dm/games/0100F43008C44000/README.md">Pokémon Legends: Z-A</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/pokemon-scarlet.png" width="256" alt="Pokémon Scarlet"><br><small><b><a href="dm/games/0100A3D008C5C000/README.md">Pokémon Scarlet</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/pokemon-violet.jpg" width="256" alt="Pokémon Violet"><br><small><b><a href="dm/games/01008F6008C5E000/README.md">Pokémon Violet</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/pokemon-sword.jpg" width="256" alt="Pokémon Sword"><br><small><b><a href="dm/games/0100ABF008968000/README.md">Pokémon Sword</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/pokemon-shield.jpg" width="256" alt="Pokémon Shield"><br><small><b><a href="dm/games/01008DB008C2C000/README.md">Pokémon Shield</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/portal.jpg" width="256" alt="Portal"><br><small><b><a href="dm/games/01007BB017812000/README.md">Portal</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/raging-loop.jpg" width="256" alt="Raging Loop"><br><small><b><a href="dm/games/010020400E1C2000/README.md">Raging Loop</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/rhythm-heaven-groove.jpg" width="256" alt="Rhythm Heaven Groove"><br><small><b><a href="dm/games/0100D9F01D474000/README.md">Rhythm Heaven Groove</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/romance-of-the-three-kingdoms-8-remake.jpg" width="256" alt="ROMANCE OF THE THREE KINGDOMS 8 REMAKE"><br><small><b><a href="dm/games/0100C2A01A730000/README.md">ROMANCE OF THE THREE KINGDOMS 8 REMAKE</a></b><br>controller only</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/sea-of-stars.jpg" width="256" alt="Sea of Stars"><br><small><b><a href="dm/games/01008C0016544000/README.md">Sea of Stars</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/shin-megami-tensei-v-vengeance.jpg" width="256" alt="SHIN MEGAMI TENSEI V: Vengeance"><br><small><b><a href="dm/games/010069C01AB82000/README.md">SHIN MEGAMI TENSEI V: Vengeance</a></b><br>60 fps with 1.0.3</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/stardew-valley.jpg" width="256" alt="Stardew Valley"><br><small><b><a href="dm/games/0100E65002BB8000/README.md">Stardew Valley</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/steins-gate-reboot.jpg" width="256" alt="STEINS;GATE RE:BOOT"><br><small><b><a href="dm/games/01008BC024FDE000/README.md">STEINS;GATE RE:BOOT</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/super-smash-bros-ultimate.jpg" width="256" alt="Super Smash Bros. Ultimate"><br><small><b><a href="dm/games/01006A800016E000/README.md">Super Smash Bros. Ultimate</a></b><br>offline</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/taiko-risshiden-v-dx.jpg" width="256" alt="Taiko Risshiden V DX"><br><small><b><a href="dm/games/0100346017304000/README.md">Taiko Risshiden V DX</a></b><br>Japanese · played by touch</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/unicorn-overlord.jpg" width="256" alt="Unicorn Overlord"><br><small><b><a href="dm/games/010069401ADB8000/README.md">Unicorn Overlord</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/yoshis-crafted-world.jpg" width="256" alt="Yoshi's Crafted World"><br><small><b><a href="dm/games/01006000040C2000/README.md">Yoshi's Crafted World</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/nier-automata.png" width="256" alt="NieR:Automata The End of YoRHa Edition"><br><small><b><a href="dm/games/010056B015FE8000/README.md">NieR:Automata The End of YoRHa Edition</a></b><br>60 fps with 1.0.3</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/zelda-echoes-of-wisdom.jpg" width="256" alt="The Legend of Zelda: Echoes of Wisdom"><br><small><b><a href="dm/games/01008CF01BAAC000/README.md">The Legend of Zelda: Echoes of Wisdom</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/donkey-kong-country-returns-hd.png" width="256" alt="Donkey Kong Country Returns HD"><br><small><b><a href="dm/games/01009D901BC56000/README.md">Donkey Kong Country Returns HD</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/mario-rabbids-sparks-of-hope.jpg" width="256" alt="Mario + Rabbids Sparks of Hope"><br><small><b><a href="dm/games/0100317013770000/README.md">Mario + Rabbids Sparks of Hope</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/xenoblade-chronicles-2.jpg" width="256" alt="Xenoblade Chronicles 2"><br><small><b><a href="dm/games/0100E95004038000/README.md">Xenoblade Chronicles 2</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/xenoblade-chronicles-3.jpg" width="256" alt="Xenoblade Chronicles 3"><br><small><b><a href="dm/games/010074F013262000/README.md">Xenoblade Chronicles 3</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/final-fantasy-crystal-chronicles.jpg" width="256" alt="FINAL FANTASY CRYSTAL CHRONICLES Remastered Edition"><br><small><b><a href="dm/games/0100CE4010AAC000/README.md">FINAL FANTASY CRYSTAL CHRONICLES Remastered Edition</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/return-of-the-obra-dinn.png" width="256" alt="Return of the Obra Dinn"><br><small><b><a href="dm/games/010032E00E6E2000/README.md">Return of the Obra Dinn</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/blasphemous-2.png" width="256" alt="Blasphemous 2"><br><small><b><a href="dm/games/010040801A4C8000/README.md">Blasphemous 2</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/silver-pines.jpg" width="256" alt="Silver Pines"><br><small><b><a href="dm/games/0100D5B026844000/README.md">Silver Pines</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/blasphemous.jpg" width="256" alt="Blasphemous"><br><small><b><a href="dm/games/0100698009C6E000/README.md">Blasphemous</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/final-fantasy-x-x2-hd-remaster.jpg" width="256" alt="FINAL FANTASY X/X-2 HD Remaster"><br><small><b><a href="dm/games/0100BC300CB48000/README.md">FINAL FANTASY X/X-2 HD Remaster</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/mario-rabbids-kingdom-battle.jpg" width="256" alt="Mario + Rabbids Kingdom Battle"><br><small><b><a href="dm/games/010067300059A000/README.md">Mario + Rabbids Kingdom Battle</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/persona-4-golden.jpg" width="256" alt="Persona 4 Golden"><br><small><b><a href="dm/games/010062B01525C000/README.md">Persona 4 Golden</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/xenoblade-chronicles-definitive-edition.jpg" width="256" alt="Xenoblade Chronicles: Definitive Edition"><br><small><b><a href="dm/games/0100FF500E34A000/README.md">Xenoblade Chronicles: Definitive Edition</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/pokemon-legends-arceus.jpg" width="256" alt="Pokémon Legends: Arceus"><br><small><b><a href="dm/games/01001F5010DFA000/README.md">Pokémon Legends: Arceus</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/super-mario-party-jamboree.jpg" width="256" alt="Super Mario Party Jamboree"><br><small><b><a href="dm/games/0100965017338000/README.md">Super Mario Party Jamboree</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/cult-of-the-lamb.jpg" width="256" alt="Cult of the Lamb"><br><small><b><a href="dm/games/01002E7016C46000/README.md">Cult of the Lamb</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/paper-mario-the-origami-king.jpg" width="256" alt="Paper Mario: The Origami King"><br><small><b><a href="dm/games/0100A3900C3E2000/README.md">Paper Mario: The Origami King</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/batman-arkham-knight.jpg" width="256" alt="Batman: Arkham Knight"><br><small><b><a href="dm/games/0100ACD0163D0000/README.md">Batman: Arkham Knight</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/bastion.jpg" width="256" alt="Bastion"><br><small><b><a href="dm/games/010038600B27E000/README.md">Bastion</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/baba-is-you.jpg" width="256" alt="Baba Is You"><br><small><b><a href="dm/games/01002CD00A51C000/README.md">Baba Is You</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/steamworld-heist-ii.jpg" width="256" alt="SteamWorld Heist II"><br><small><b><a href="dm/games/010089C01E9CA000/README.md">SteamWorld Heist II</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/steamworld-heist.jpg" width="256" alt="SteamWorld Heist: Ultimate Edition"><br><small><b><a href="dm/games/010016100A186000/README.md">SteamWorld Heist: Ultimate Edition</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/subnautica-below-zero.jpg" width="256" alt="Subnautica: Below Zero"><br><small><b><a href="dm/games/010014C011146000/README.md">Subnautica: Below Zero</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/steamworld-dig-2.jpg" width="256" alt="SteamWorld Dig 2"><br><small><b><a href="dm/games/0100CA9002322000/README.md">SteamWorld Dig 2</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/streets-of-rage-4.jpg" width="256" alt="Streets of Rage 4"><br><small><b><a href="dm/games/0100EC9010258000/README.md">Streets of Rage 4</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/mario-party-superstars.jpg" width="256" alt="Mario Party Superstars"><br><small><b><a href="dm/games/01006FE013472000/README.md">Mario Party Superstars</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/subnautica.jpg" width="256" alt="Subnautica"><br><small><b><a href="dm/games/0100429011144000/README.md">Subnautica</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/steamworld-dig.jpg" width="256" alt="SteamWorld Dig"><br><small><b><a href="dm/games/01009320084A4000/README.md">SteamWorld Dig</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/team-sonic-racing.jpg" width="256" alt="Team Sonic Racing"><br><small><b><a href="dm/games/010092B0091D0000/README.md">Team Sonic Racing</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/well-dweller.jpg" width="256" alt="Well Dweller"><br><small><b><a href="dm/games/0100217023F6C000/README.md">Well Dweller</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/need-for-speed-hot-pursuit-remastered.jpg" width="256" alt="Need for Speed: Hot Pursuit Remastered"><br><small><b><a href="dm/games/010029B0118E8000/README.md">Need for Speed: Hot Pursuit Remastered</a></b><br>60 fps with 1.0.3</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/ea-sports-fc-27.jpg" width="256" alt="EA SPORTS FC 27"><br><small><b><a href="dm/games/0100C49025D3E000/README.md">EA SPORTS FC 27</a></b><br>60 fps with 1.8d.310c</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/portal-2.jpg" width="256" alt="Portal 2"><br><small><b><a href="dm/games/0100ABD01785C000/README.md">Portal 2</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/super-monkey-ball-banana-rumble.jpg" width="256" alt="Super Monkey Ball Banana Rumble"><br><small><b><a href="dm/games/010031F019294000/README.md">Super Monkey Ball Banana Rumble</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/atelier-ryza-dx.jpg" width="256" alt="Atelier Ryza: Ever Darkness &amp; the Secret Hideout DX"><br><small><b><a href="dm/games/0100199023B2E000/README.md">Atelier Ryza: Ever Darkness &amp; the Secret Hideout DX</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/dragon-quest-iii-hd-2d-remake.jpg" width="256" alt="DRAGON QUEST III HD-2D Remake"><br><small><b><a href="dm/games/01003E601E324000/README.md">DRAGON QUEST III HD-2D Remake</a></b><br>60 fps with 1.1.2</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/hyrule-warriors-definitive-edition.jpg" width="256" alt="Hyrule Warriors: Definitive Edition"><br><small><b><a href="dm/games/0100AE00096EA000/README.md">Hyrule Warriors: Definitive Edition</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/metroid-prime-remastered.jpg" width="256" alt="Metroid Prime Remastered"><br><small><b><a href="dm/games/010012101468C000/README.md">Metroid Prime Remastered</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/dragon-quest-i-ii-hd-2d-remake.jpg" width="256" alt="DRAGON QUEST I &amp; II HD-2D Remake"><br><small><b><a href="dm/games/0100D7C01F254000/README.md">DRAGON QUEST I &amp; II HD-2D Remake</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/dead-cells.jpg" width="256" alt="Dead Cells"><br><small><b><a href="dm/games/0100646009FBE000/README.md">Dead Cells</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/hollow-knight.jpg" width="256" alt="Hollow Knight"><br><small><b><a href="dm/games/0100633007D48000/README.md">Hollow Knight</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/triangle-strategy.jpg" width="256" alt="TRIANGLE STRATEGY"><br><small><b><a href="dm/games/0100CC80140F8000/README.md">TRIANGLE STRATEGY</a></b><br>60 fps with 1.1.1</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/castlevania-belmonts-curse.jpg" width="256" alt="Castlevania: Belmont's Curse"><br><small><b><a href="dm/games/0100BA4026E94000/README.md">Castlevania: Belmont's Curse</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/super-robot-wars-y.jpg" width="256" alt="SUPER ROBOT WARS Y"><br><small><b><a href="dm/games/010063301BD50000/README.md">SUPER ROBOT WARS Y</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/super-mario-rpg.jpg" width="256" alt="Super Mario RPG"><br><small><b><a href="dm/games/0100BC0018138000/README.md">Super Mario RPG</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/zelda-skyward-sword-hd.jpg" width="256" alt="The Legend of Zelda: Skyward Sword HD"><br><small><b><a href="dm/games/01002DA013484000/README.md">The Legend of Zelda: Skyward Sword HD</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/princess-peach-showtime.jpg" width="256" alt="Princess Peach: Showtime!"><br><small><b><a href="dm/games/01007A3009184000/README.md">Princess Peach: Showtime!</a></b><br>60 fps with 1.0.0</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/kirby-star-allies.jpg" width="256" alt="Kirby Star Allies"><br><small><b><a href="dm/games/01007E3006DDA000/README.md">Kirby Star Allies</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/dave-the-diver.jpg" width="256" alt="DAVE THE DIVER"><br><small><b><a href="dm/games/010097F018538000/README.md">DAVE THE DIVER</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/mario-luigi-brothership.jpg" width="256" alt="Mario &amp; Luigi: Brothership"><br><small><b><a href="dm/games/01006D0017F7A000/README.md">Mario &amp; Luigi: Brothership</a></b><br>up to 120 fps</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/dragon-quest-builders-2.jpg" width="256" alt="DRAGON QUEST BUILDERS 2"><br><small><b><a href="dm/games/010042000A986000/README.md">DRAGON QUEST BUILDERS 2</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/star-fox.jpg" width="256" alt="Star Fox"><br><small><b><a href="dm/games/0400E88025B1A000/README.md">Star Fox</a></b><br>Switch 2, Mac only, from a NUP</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/kirby-air-riders.jpg" width="256" alt="Kirby Air Riders"><br><small><b><a href="dm/games/040077201BE50000/README.md">Kirby Air Riders</a></b><br>Switch 2, Mac only, from a NUP</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/okami-hd.jpg" width="256" alt="ŌKAMI HD"><br><small><b><a href="dm/games/0100276009872000/README.md">ŌKAMI HD</a></b></small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/minecraft-dungeons-ii.jpg" width="256" alt="Minecraft Dungeons II"><br><small><b><a href="dm/games/0100A7C01B792000/README.md">Minecraft Dungeons II</a></b><br>60 fps, up to 120 on the Mac</small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/sonic-superstars.jpg" width="256" alt="Sonic Superstars"><br><small><b><a href="dm/games/01008F701C074000/README.md">Sonic Superstars</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/dragon-ball-sparking-zero.jpg" width="256" alt="DRAGON BALL: Sparking! ZERO"><br><small><b><a href="dm/games/010035F022078000/README.md">DRAGON BALL: Sparking! ZERO</a></b><br>60 fps, up to 120 on the Mac</small></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><img src="docs/images/romance-of-the-three-kingdoms-xiv.jpg" width="256" alt="ROMANCE OF THE THREE KINGDOMS XIV"><br><small><b><a href="dm/games/0100ED7012DB2000/README.md">ROMANCE OF THE THREE KINGDOMS XIV</a></b></small></td>
<td align="center" valign="top" width="33%"><img src="docs/images/the-rogue-prince-of-persia.jpg" width="256" alt="The Rogue Prince of Persia"><br><small><b><a href="dm/games/01008D9022462000/README.md">The Rogue Prince of Persia</a></b><br>60 fps, up to 120 on the Mac</small></td>
<td></td>
</tr>
</table>
<!-- end of gallery -->
</details>

Switch 2 games build from one `.nup` container or a folder of their files instead of packages, on the Mac only: see [the packing script](docs/development.md#the-packing-script-in-detail), `scripts/pack_nup.py` and `scripts/pack_dump.py`. A Nintendo Switch 2 Edition whose NUP holds both programs builds as its Switch 2 program, with the Switch 1 program's game files and the upgrade add-on as DLC (`--program 0` builds the Switch 1 program instead).

## Developer tools

For reverse engineering and decompilation work on your own copy. Both read the files a build extracted (keep them: Settings → Building → Keep extracted game files), and write into the game's build folder. Keep what they produce private: it describes the game's code.

- `./aethernx decomp-init <game folder>`: every module's functions (from its unwind tables and exports) and dynamic symbols, demangled, as TSV files, plus a C++ project with the Nintendo SDK and sead headers on its include path.
- `./aethernx lift <game folder>`: the `main` module translated to C by nxrt's static recompiler. Needs `./aethernx setup --tools`.

Related projects are in `vendor/` as Git submodules, each with its own license and history: static recompilers (nxrt, SwitchRecomp, mush8 and per-game recomp tools), decompilation headers and tools (nnheaders, sead, dread-decomp), other front ends and reverse-engineering guides. The engine does not need them; fetch the ones you want:

```bash
git submodule update --init --depth 1 vendor/nxrt vendor/nnheaders vendor/sead
```

More: [How the engine works](docs/development.md#how-it-works) · [Game notes](dm/games/README.md#games) · [Bring-up and debugging](docs/agents/README.md) · [Front-end contract](docs/frontends.md) · [Contributing](CONTRIBUTING.md)

## Thank you

AetherNX exists because many people did years of careful work and gave it away. To every one of them: thank you.

- **[seedds](https://github.com/seedds)** and everyone who contributed to **[nxnative](https://github.com/seedds/nxnative)**: the engine at the heart of AetherNX, from the rewriter and the Horizon host to NVN on Metal and the profile of every game listed above. HorizonNative carries their work forward, and every sync brings their newest in.
- **[d2r-mobile](https://github.com/jhaizhou-ops/d2r-mobile)**, where the approach began, for Diablo II: Resurrected.
- **The Ryujinx team**, whose shader translator is inside the engine, and **[Atmosphère](https://github.com/Atmosphere-NX/Atmosphere)**, **[switchbrew](https://switchbrew.org)**, **[LibHac](https://github.com/Thealexbarney/LibHac)**, **hactool** and **yuzu**, for what everyone knows today about Horizon OS, its services and its file formats. Atmosphère's mod and cheat formats are the ones AetherNX reads.
- **Khronos** ([SPIRV-Cross](https://github.com/KhronosGroup/SPIRV-Cross), [glslang](https://github.com/KhronosGroup/glslang), the Vulkan headers), **libvpx**, **dav1d**, **stb_vorbis**, **deko3d** and **NVIDIA FLIP**, inside the engine.
- The front ends that showed the way: **[NX2Apple](https://github.com/LNPANDY/NX2Apple)** by LNPANDY, whose device install and cloud saves AetherNX follows; **[NX Library](https://github.com/Bium23/NxLibrary)** by Bium23, for its mods, cheats and build progress; **[LumaNX](https://github.com/Xc1Ym/LumaNX)** by Xc1Ym and **[NX OS](https://github.com/tripathishubham1/nx-os)** by tripathishubham1.
- **[nxrt](https://github.com/fedebuonco/nxrt)** by fedebuonco, and the decompilation community: [open-ead](https://github.com/open-ead) (nnheaders, sead), [zeldaret](https://github.com/zeldaret), MonsterDruide1 and every project in `vendor/`.
- **[libimobiledevice](https://libimobiledevice.org)**, whose `afcclient` carries the game files to the device; **[Homebrew](https://brew.sh)**; **[XcodeGen](https://github.com/yonaskolb/XcodeGen)**; **Capstone**, **lz4** and **fontTools** in the build; **[Pillow](https://python-pillow.org)** for the website's pictures; **[Mona Sans](https://github.com/github/mona-sans)** by GitHub, the website's type.
- **[nlib.cc](https://nlib.cc)** and **Wikipedia**, for the game artwork.
- Every player who reported a game that stopped, with a log: the game notes are made of those reports.

Each project, with its authors and its license, is in [CREDITS.md](CREDITS.md).

## Credits and legal

**AetherNX** (the Studio app, the `aethernx` tool, the website and this packaging) is created by **Alessio Cosi** ([iCosiSenpai](https://github.com/iCosiSenpai)). **HorizonNative** is iCosiSenpai's fork of [nxnative](https://github.com/seedds/nxnative) by **seedds** and its contributors (MIT), which traces back to d2r-mobile (MIT). Third-party code in the engine keeps its own license ([dm/third_party](dm/third_party/README.md)).

**License.** AetherNX's apps and tools (Studio, Companion, the `aethernx` tool and the website) are under the PolyForm Strict License 1.0.0, © 2026 Alessio Cosi (iCosiSenpai): you may use them for any noncommercial purpose, such as playing your own games, but not distribute them, change them or build on them. The HorizonNative engine stays under the MIT License, © 2026 Alessio Cosi (iCosiSenpai) and © 2026 seedds. [LICENSE](LICENSE) says which license covers which folder. Code in `dm/third_party/` and in each `vendor/` submodule keeps its own license; the website's fonts are under the SIL Open Font License ([site/fonts/OFL.txt](site/fonts/OFL.txt)). AetherNX 1.2.0 and earlier were MIT. Contributions: [Contributing](CONTRIBUTING.md).

**Name and logo.** "AetherNX", its logo, icons and artwork are not licensed: a fork of the engine takes a name of its own, and only the downloads on [Releases](https://github.com/iCosiSenpai/AetherNX/releases) are official ([TRADEMARKS.md](TRADEMARKS.md)).

**Legal.** AetherNX is not affiliated with, endorsed or sponsored by Nintendo or any game publisher. Nintendo Switch is a trademark of Nintendo; game names and images belong to their owners and appear only to identify the games. The repository contains no game, no game data, no keys and no system firmware, and it does not tell you where to find them: use games you own and keys dumped from your own console, as the law where you live allows. You are responsible for how you use it.

**Support.** AetherNX is free. If it lets you play your games, you can support it on [PayPal](https://paypal.me/AlessioCosi) or [Buy Me a Coffee](https://buymeacoffee.com/icosisenpai).

<p align="center"><sub>© 2026 Alessio Cosi (iCosiSenpai) · Made on a Mac, for the games you own.</sub></p>
