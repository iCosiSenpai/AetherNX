# Other engines

HorizonNative, this repository's engine, is the engine AetherNX ships. The `aethernx` tool also knows the other native-port engines studied for AetherNX (on 2026-12-17, refreshed on 2026-12-19 and 2026-12-23), downloads the ones it can drive from their official repositories, checks each copy before it becomes an installed engine, switches their telemetry off, and recommends, for each game version, the engine with the best recorded verification of it. Emulators are not engines here. This page says what each engine is, what is claimed for it and by whom, how one is fetched and checked, how the recommendation is made, and the contract a front end such as AetherNX Studio reads. No engine here, HorizonNative included, covers every game.

The code is `scripts/engine_adapters.py` (the catalog, the recommendation, the command line), `scripts/engine_sources.py` (downloads, checks, installs, the builds of downloaded engines), `scripts/engine_updates.py` (updates and rollbacks) and `scripts/verified_games.py` with its data, `scripts/verified_games.tsv`. Their tests are `dm/tools/tests/test_engine_adapters.py`, `test_engine_sources.py` (its `EngineUpdates` class) and `test_verified_games.py`.

- [Verdicts and evidence](#verdicts-and-evidence)
- [The engines](#the-engines)
- [Getting an engine](#getting-an-engine)
- [Updates](#updates)
- [Telemetry](#telemetry)
- [Recommending an engine](#recommending-an-engine)
- [Building with a downloaded engine](#building-with-a-downloaded-engine)
- [nxkit](#nxkit)
- [Variants of nxnative](#variants-of-nxnative)
- [Installs found on this Mac](#installs-found-on-this-mac)
- [The blocklist](#the-blocklist)
- [The contract](#the-contract)
- [Limits](#limits)

## Verdicts and evidence

| Verdict | Meaning |
|---|---|
| `built-in` | HorizonNative |
| `a` | an adapter drives it: `aethernx` downloads it, checks it and builds with it (or opens it, when its own window does the build) |
| `a-pinned` | as `a`, from a git commit pinned by its full SHA: the engine publishes no releases |
| `a-gated` | offered only for the (title ID, main build ID) pairs it was made for, on the devices and tools it asks for |
| `a-deferred` | could be driven, and waits on maturity or a decision; the reason says which. One with a source can still be installed on request |
| `b` | found on this Mac by its paths and shown; never driven, never written into |
| `c` | excluded, with a reason that cites files anyone can read at the recorded revision |

Evidence, from lowest to highest: `declared` (a README says so), `compiled` (CI or release binaries exist), `launched` (a run is recorded), `first frame`, `gameplay` (a route is recorded as played). Each record says who recorded it: `this repository`, or `source project` for a project's own claim, which was not reproduced here. A record's level is never higher than what was recorded. HorizonNative's `gameplay` holds per game, for the routes in `dm/games/<title ID>/validated.tsv` and the game notes; a profile alone is no evidence.

## The engines

`./aethernx engines` (or `engines list`) lists them with their status on this Mac; `./aethernx engines --json` gives the full records.

| Engine | Verdict | Makes | Fetched as, checked by | Telemetry off by |
|---|---|---|---|---|
| HorizonNative | built-in | Switch 1: Mac app and IPA; Switch 2: Mac app | this repository | none in it |
| nxkit (v0lumehi/nxkit) | a | Mac app | release `v0.18.4`; Ed25519 over `SHA256SUMS` | none found |
| nxnative (seedds/nxnative) | a-pinned | Mac app and IPA | commit `d22f8e1b`; git object hashes, each blob hashed again | `DM_PREWARM_UPLOAD_URL=` |
| NX 18 (kencalx/NX18) | a-gated, 12 Switch 2 games, macOS 27.2 | Mac app; IPA for A20 iPhones and M3 iPads | tag `X2.0.3` = `7037a21b` | (no inbox) `DM_PREWARM_UPLOAD_URL=` |
| Kid with Sword, No Lag Kart, HookLink's engine | a-gated, one game and build each | Mac app; IPA (Kid with Sword, HookLink) | pinned commits | `DM_PREWARM_UPLOAD_URL=` |
| nxnative-nobc, TonTon Gamebox | a-gated / a-pinned, by device | IPA for A16 iPhones; iOS 16.1 to 17 | pinned commits | `DM_PREWARM_UPLOAD_URL=` |
| d2r-metal (Diablo II: Resurrected) | a, Mac | its launcher builds | `v2.1.0`: Ed25519 over `manifest.json`, the ZIP's digest in it, Developer ID of team `FK2D8X36G2` | none found |
| ReTri (Echoes of Wisdom) | a, Mac | prepared game for its app | `v0.2.2`: Sparkle EdDSA over the disk image | `LARECOMP_NO_UPDATE_CHECK=1` |
| Bowshot, NativeNavi (Ocarina of Time) | a-gated, Mac | Mac app; NativeNavi's window builds | `v0.3.1`, `v0.1.0`: SHA-256 pinned here and the release's checksum file | `DM_UPDATE_CHECK=0`; none found |
| MacNativeGames (MNG Launcher) | a-gated, Mac only | its launcher builds | `launcher-v1.3.0`: SHA-256 pinned here and `.sha256` | three off files, [Telemetry](#telemetry) |
| SkywardRecomp, LAS Recomp, sf2recomp | a-deferred | prepared game; LAS Recomp's window; sf2recomp by hand | SHA-256 pinned here (LAS Recomp: GitHub's digest only) | `LARECOMP_NO_UPDATE_CHECK=1` |
| Napple | a-deferred, no adapter | — | — | its build needs the console firmware, which AetherNX never handles |
| NxNative.app, S2Arm, Hermit, D2R Mobile, NX2Apple, NX Port Studio, LumaNX, NX Play, Cartouche, Docked, nxnative Easy, Cartridge, nxLaunch, AtelierNX, iBuilder | b | their own | — | their own GUI, telemetry, unpinned code or internals: shown, not driven |
| kartnative, hermit-builds, pokopia-native, nxrt, nx (nathsou), MetalNX, NXNative Easy Builder, TVPort, AC-Recomp, Recompia, the visionOS fork, Lumysia, GreenKid-MV, totk-mobile, nx-pocket, the iPhone ports on NX 18 (ibuhs), nxnative (stonejing) | c | — | — | licence, telemetry that cannot be switched off, no contract, diverged, stale or unpinned code: the record cites where |

## Getting an engine

```sh
./aethernx engines install nxnative --progress json
./aethernx engines install bowshot --version 0.3.1
./aethernx engines install retri --version latest
./aethernx engines verify nxnative --json
./aethernx engines uninstall bowshot --json
```

`install` downloads from the engine's official repository only: HTTPS on GitHub's hosts, every redirect checked again, never a [blocklisted](#the-blocklist) repository. With no `--version` it installs the version the catalog pins, whose digests were recorded here; `--version latest` asks GitHub for the newest release: the highest version number among those with the files an install needs (GitHub's list is by date, and a fix of an older line may be the last one published), whose tag must name a version as one given by name does; a git engine takes its pinned commit or a full 40-digit SHA, never a branch or tag that can move. A SHA you name must be a commit on a branch or tag of the engine's official repository: GitHub also serves a fork's commits through the original's URL (a blocklisted fork's included, and a pull request's), so every commit of those branches and tags is fetched first, without trees or files, and the SHA must be among them. How a copy is checked, strongest first:

1. **A publisher's signature.** nxkit: the Ed25519 signature of `SHA256SUMS` by its release key, then every file against it ([nxkit](#installing-it)). d2r-metal: the Ed25519 signature of `manifest.json` by the key its launcher pins (`dm/launcher/Sources/LauncherCore/Trust.swift`), the launcher ZIP against the digest and size in that manifest, then the app's Developer ID signature of team `FK2D8X36G2` (`codesign --verify --deep --strict -R` with the team in quotes) and, informatively, Gatekeeper's assessment. ReTri: the Sparkle EdDSA signature in its appcast, an Ed25519 signature of the whole disk image by the update key in its `runtime/update.cpp`, and the appcast must name this release's own asset.
2. **SHA-256.** For the catalogued version, the digest pinned in `engine_sources.py` (read from the release's checksum file and from GitHub's API on 2026-12-19 or, for SkywardRecomp 0.9.1 and MacNativeGames 1.3.0, 2026-12-23, which agreed), which the release's checksum file must repeat. For another version, the release's checksum file and GitHub's asset digest must both be there and agree: an asset GitHub gives no digest for (an older one) is refused, whatever its checksum file says. LAS Recomp publishes no checksum file: only GitHub's digest stands behind a version not pinned here, which proves integrity against the release page, not authorship.
3. **A pinned commit.** The commit's objects are fetched one commit deep into a bare store AetherNX made (`<engines home>/.git-store`, shared by the nxnative forks), with `transfer.fsckObjects` on, no hooks, and no system or global git configuration; then every blob of its tree is written as git stores it (no filters or attributes), each hashed again as git names it. A link that leaves the tree is refused, and so is a tree with two entries that are one file on a Mac: names that differ only in letter case or Unicode composition, which git keeps apart and APFS does not (beside a link `A -> .`, every folder `a/` is the top, so a link that looks inside points out). Every folder is made and checked on the way down, and every file is created new without following a link, so nothing is written outside the version folder. A submodule is listed as left out. The listing is kept as `aethernx-tree.tsv`. git follows no redirect (`http.followRedirects=false`: the URL checked is the one fetched) and gives up on a fetch slower than 1 kB/s for a minute. What a git killed in the middle of a fetch leaves in the store (its lock, the part of a pack it had received) is deleted before the next fetch, and the store goes when the last git engine is uninstalled.

The copy is unpacked in a staging folder beside its version folder (a ZIP with `ditto` into a folder of its own, of which only the app is kept; a disk image attached read-only without browsing; a tarball with Python's data filter) and renamed in only once every check passed: an interrupted download (a short body against its length), a refused check or a stop leaves no version folder and no change to `state.json`. A stop that comes as the version is renamed in waits until `state.json` names it, and one during the check after the install ends only that check: the engine is installed, and the command says so and exits 0. A reinstall sets the installed copy aside, named for its version, while the checked one is renamed in; if the process dies between the two renames, the next install puts that copy back rather than deleting it. `hdiutil`, `codesign` and `spctl` run with a time limit, and one that runs out is a refusal like any other (`[RED] `). The install is `<engines home>/<id>/<version>/`, where the engines home is `~/Library/Application Support/AetherNX/engines`, or the folder `AETHERNX_ENGINES` names. The version folder holds the app, checkout or files, and `aethernx-engine.json`: what was fetched, every check and its detail, the digests of every file, and the telemetry setup. Only after that does anything of the engine run: the stage's last `say` is its version or usage line where that runs without side effects (`nxb --version`, a checkout's `build_ipa_from_nsp.py --help`, Bowshot's script with no arguments), else the version, identifier and signer the verified app's `Info.plist` and signature give.

`verify <engine>` checks an installed copy again in place, against the commit's blob hashes or the digests recorded at install, both ways: a file added to a release fails it, and so does one added to a git engine's checkout unless the commit's own `.gitignore` rules name it (a build writes `__pycache__`, `dm/build` and shader tables there; a planted `scripts/json.py`, which the build script would import before Python's own, is not one, nor is an added `.gitignore`). Whether an engine is a git engine is its source's, never a file of the version folder. `uninstall <engine> [--version V]` moves a version folder aside, makes `state.json` forget it, then deletes the folder (a stop meanwhile leaves a folder the next install deletes, never a `state.json` that names a version that is gone); when it was the active one, the previous version becomes active if it is still there, else the newest left (by version number, so 0.10.0 after 0.9.0; a git engine's commits by install time). The apps built with it, their saves and MacNativeGames' off files stay.

## Updates

`./aethernx engines updates [--json] [--refresh]` lists each installed engine: its version, the version the catalogue pins, the newest upstream (a release's newest version, or the newest commit of a git engine's branch, read with `git ls-remote`: the default branch, or `hooklink` for HookLink's engine, whose `main` is an old copy of nxnative), whether `engines update` may install the newer one by itself, and the reason when it may not. An upstream that cannot be asked (offline, or GitHub's rate limit, a 403 or 429) is a reason in that list, not a failure. The answer is kept in `updates.json` under the engines home: a found version for 24 hours, a failed check for an hour; `--refresh` asks again.

Only a newer version is ever installed: a release is compared by its number, a commit by ancestry. The store holds each commit without its parents, so the order of two commits is read from the history of the official repository's branches and tags (commits only, in a temporary folder), once for each pair: `updates.json` keeps it. When it cannot be read (offline), the row says it cannot tell, and nothing is installed. What may install by itself depends on how the publisher is checked:

| Checked by | Updates by itself to | Else |
|---|---|---|
| a publisher's signature AetherNX pins: nxkit (Ed25519 key), d2r-metal (manifest key and team), ReTri (Sparkle key) | the newest release, whose signature is checked against the pinned key on install | not needed |
| a pinned SHA-256 (checksum files, unsigned): Bowshot, NativeNavi, SkywardRecomp, sf2recomp, MacNativeGames; or GitHub's digest alone: LAS Recomp | the catalogued version only | a newer one upstream: "not verified by AetherNX yet", never installed by itself |
| a pinned commit (the nxnative family) | the catalogued commit only | a newer commit upstream: "not verified" as above; a commit newer than the pin, or on another line of the project, installed by hand, is kept |

`./aethernx engines update <engine>` (or `--all`, every installed engine) installs what `updates` names, through the install path described in [Getting an engine](#getting-an-engine): the same checks, the same telemetry switches, the same stages (`--progress json` gives them). The version it replaces stays installed, as the `previous` version in `state.json`. A new version that does not pass its check (its program does not run, or ends with a status other than 0 or 2) is removed, and the version it replaces stays active; so is one whose check was stopped before it ended. The version a rollback returns to and a rollback's hold are then as they were before the update. A version that did not pass, there or in the checks of its files before the install (signature, checksums, manifest, layout, telemetry switch), is remembered in `updates.json`: the automatic path and `--all` do not try it again, and its row says so in `hold`, until the update is to another version. A download that failed, a stop, or a macOS too old holds nothing: those are tried again. For an engine with no program that runs without a side effect the check is smaller: an app's `Info.plist` and signature are read, and of a plain folder only that its files are there. With `--all`, an engine that may not update, or whose update is held (below), is reported with its reason and the others go on; a named `engines update <engine>` installs a held update, since it is the person's own choice. A stop (SIGTERM, SIGINT, SIGHUP) ends the whole command: the engines after the one it came at are not touched. With `--progress json` every line on stdout is an event: what was done, or why not, is a `say` (starting with `[RED] ` when the command fails).

`./aethernx engines rollback <engine>` makes the previous version active again, if its files are whole and its check passes; otherwise nothing changes. A version stays installed until `./aethernx engines uninstall`. A rollback also holds the forward move: the automatic path and `engines update --all` do not install the version rolled back from, or a newer one, until the person names the engine in `engines update <engine>` or installs a version themselves. The row says so in `hold`, the same way as a held game version, and the hold ends when the version rolled back from, or a newer one, is installed (for a git engine: that commit, or the one the catalogue pins), or when an uninstall makes that version active again. Each version is a full copy on disk: a git engine's checkout is about 170 MB, Bowshot's app about 51 MB, d2r-metal's launcher about 6.5 MB.

d2r-metal 2.2.x needs Diablo II: Resurrected's game update 1.0.35.0 (2.1.0 works with 1.0.34.0). The catalogue records each version's game requirement (`game_needs`), and an update whose game version is above the one the verified record covers is held: its row says so in `hold`, it is shown as available with that reason, and nothing installs it by itself. AetherNX cannot read the owner's game version, so a version with no recorded game version is held too. The catalogue still pins 2.1.0 (this repository's profile of the game, and the verified record, are of 1.0.34.0), so nothing recommends 2.2.1 yet; the update is one click in Settings › Engines, or `engines update d2r-metal`, once the game is at 1.0.35.0.

Settings › Engines has **Update engines automatically** (on by default, the setting `engineAutoUpdate`). Studio asks `engines updates` once a day, from a minute after launch and a look every ten minutes, only while no job runs, no build is queued and no game plays, and it installs by itself only what the table above allows and nothing holds. The quiet line under the setting says what was updated and when; Check Now asks at once.

`install --version` of a version AetherNX does not pin installs only when the release's checksum file and GitHub's digest both exist and agree, as [Getting an engine](#getting-an-engine) describes; the check's detail says it is not pinned in AetherNX. That is the intended rule: a hand install of an unpinned SHA-256 release is checked against the release only, which is weaker than a pin, and the output says so.

## Telemetry

An engine's reports are switched off before anything of it runs, and again before each run:

- **nxnative family.** Since `ab8ba46ffb` (2026-11-27) nxnative packs its prewarm inbox's upload URL (`dm/services/prewarm-inbox/endpoint.txt`) into every app unless `DM_PREWARM_UPLOAD_URL` is set (`dm/mac/pack_app.py`, `dm/ios/tools/build_ipa.sh`). Every build of an nxnative-family engine runs with it set and empty. A pinned commit that packs the inbox and whose packers do not read that switch is refused at install, and a built app or IPA whose `Info.plist` still holds `DMPrewarmUploadURL` is removed, and the build fails. So is a prepared Xcode project (`--target xcode`: its `xcode/Gen/Info.plist`), and `./aethernx install --engine` neither signs such a project nor installs an app signed from one. The check at install is a text search of the two packers for the switch, which a comment would satisfy: it keeps out a commit that plainly lacks it, and the outputs are what stands behind the promise.
- **MacNativeGames.** Its source at `915810b1` (1.3.0; the four files that hold the switches are those of `714f84bf`, 1.2.8) sends three reports by default, each to mac-native-games.com, each with its own off file in `~/Library/Application Support/MacNativeGames`: usage statistics (`usage-stats-off`: `shared/runtime/mng_active.h` and the launcher's `UsageStats.swift` read it in the report's body, ten seconds after start, before the install ID is even made, so a file written before the first launch stops the first report too), build errors (`build-errors-off`: `tools/builder_jobs/build_errors.py` and `error_reports.py`, before a report is queued and before one is sent) and crash reports (`crash-reports-off`, `error_reports.py`). AetherNX writes all three (`off`) at install and before each opening, and leaves them when the engine is removed. Its shader sharing asks first, and its leaderboard and screenshot sharing are off until turned on. On an iPhone or iPad the switch exists only in the Settings app after install, so MacNativeGames is offered for the Mac only. The catalogue stays at 1.3.0: from 1.3.1 on, *Express update* in its launcher downloads newer code from GitHub or mac-native-games.com and builds with it, code no pin here covers (its release notes, 2026-12-23). Its launcher offers that version by itself, and installing it is the player's choice.
- **Update checks** are switched off where a switch exists: `LARECOMP_NO_UPDATE_CHECK=1` (ReTri, SkywardRecomp, LAS Recomp), `DM_UPDATE_CHECK=0` (Bowshot). d2r-metal's launcher checks GitHub for a newer release.

Recompia stays excluded: its achievements sharing is on by default and its update check cannot be turned off.

## Recommending an engine

`scripts/verified_games.tsv` lists the games each engine was verified with: one row per title, engine and game version, with the title ID, name, engine and the engine version the record was made with, the game version as the source writes it, its version number (`v<number>` of the update) and main build ID where known, the platform (`mac`, `ios`, `mac+ios`, or empty when the source does not say), the device, the record's date, its evidence level, a measured frame rate, known errors, the source's own words, who recorded it (`this repository` or `source project`) and the source's URL at the revision read. It covers the 687 titles of the 2026-12-19 study's appendix and the 52 nxnative added by 2026-12-23, from every engine that can be integrated (nxnative's games table and game notes, NX 18's games table, nxkit's titles, MacNativeGames' README and test records, and the per-game ports), and 7 titles verified only by projects AetherNX does not drive, so that every game an engine's developers verified is covered. A record from a blocklisted repository is left out, and so is a game whose source gives no title ID (Shadow Fight 2, MLB The Show 26). The level is read from the source's words by fixed rules (`verified_games.level_of`), and a display version's number and full main build come from this repository's profile of the title when they agree with the source.

The file is generated, never edited by hand:

```sh
python3 scripts/verified_games.py generate --report <engines-landscape.md>
python3 scripts/verified_games.py refresh --engine nxnative [--revision <SHA>]   # also skywardrecomp, retri
python3 scripts/verified_games.py check
```

`python3 scripts/verified_games.py list [--title <title ID>] [--json]` prints the records as the recommendation reads them, the inherited ones with `inherited_from` (`{"schema": 1, "records": [...]}`). `refresh` reads an engine's own published list at a revision (default: the one the catalogue pins) and keeps the other engines' rows. nxnative: its games table (a row for each version it names), its README's list of Switch 2 games that passed Mac gameplay testing, its profiles' `build` rows and the date each game note last changed, from a blob-less sparse clone; a record of an earlier build that the game's profile still names stays, with the revision it was read at. SkywardRecomp and ReTri: the games their RecompLauncher manifest names; a manifest says which game a release sets up, never that it ran, so it adds a game as `compiled` and changes no record there is. `check` checks the format; the tests run it.

**The rule.** For a title, a version (its number, display version or main build) and a platform, the records that count are those of that version (the main build decides when both name one; a range of versions holds the versions in it; a record of another version does not count) and of that platform (a record that names no platform counts below one that does). Of the engines that can make that output here (an adapter, the output for that generation, the kind of input, the allowlist of a gated engine, the macOS it needs; shown, excluded and unknown projects never), the one whose best record ranks first wins, ranked by evidence level, then a measured frame rate, then a record that names the platform, then the most recent date. A tie goes to HorizonNative, then to an engine that is installed. With no record of that version from an engine that can make it, HorizonNative is recommended: it builds any game from its profile or a provisional one, untested.

**What HorizonNative inherits from nxnative.** HorizonNative's own records are this repository's (`validated.tsv` and its game notes): Skyward Sword HD 1.0.1 and Tears of the Kingdom 1.4.3. Beside them, HorizonNative holds every nxnative record that its own profile covers, since the two share that profile: the title has `dm/games/<title ID>/game.tsv`, and a record that names a main build needs a `build` row with that main (one that names only a version needs a row of that version when the profile has `build` rows; one that names neither is covered by the title). Such a record is HorizonNative's with `inherited_from: "nxnative"` and `by: "source project"`, read as *verified by nxnative*, never as AetherNX's own verification; its level, rate and date are nxnative's, so it ties with nxnative's own record and the tie goes to HorizonNative. nxnative is recommended for download only where it is ahead: a version or main build the profile does not name, or a title with no profile here. This is worked out from the profiles as they are when the recommendation is read, not stored in the file, so a sync that brings nxnative's profiles moves it without regenerating anything. On 2026-12-23, 699 of nxnative's 749 records were inherited (688 titles); of the rest, 49 are of titles with no profile here and one of a newer version than the profile names (Boomerang Fu 1.4.0).

```sh
./aethernx engines recommend 01002DA013484000 --version 65536 --platform mac --json
```

prints `{"schema": 1, "title_id", "platform", "version_number", "display_version", "main_build", "engine", "name", "why" (English), "record" (the winning row), "installed", "install" (the command that installs it, or null), "build" (the build arguments), "follows_build" (false for an engine whose own window builds), "match" (how the winning record matched: "main build", "version" or "title"; null with no record), "candidates": [{"engine", "name", "offered", "reason", "installed", "match" ("main build", "version" or "title"), the record's fields, "inherited_from"}]}`; `record` and each candidate carry `inherited_from` (`"nxnative"` for a record HorizonNative inherits, else empty). `--build <main build>`, `--input packages|nup|dump` and `--device <model>` narrow it as the scan does.

**`./aethernx build <game folder> --engine auto`** builds with the engine the scan recommends for the target's platform. When that engine is not installed, it is installed first (its three stages, then the build's own, whose `k` and `n` start again); `--no-install` refuses instead, with a last `say` naming `./aethernx engines install <engine>`. `./aethernx install <game folder> --engine auto` does the same for an iPhone or iPad, with an nxnative-family engine (the only ones whose Xcode project the install signs) or HorizonNative. Both write `say` `engine: <id> (<why>)` first.

AetherNX Studio reads the scan's recommendation: a game's Details › Engine shows it for the Mac and for iPhone and iPad, with its evidence, version match, measured rate, date and author ("verified by nxnative" for an inherited record), the other engines' records and a per-game choice. Its primary action builds with `--engine auto` when the recommended engine is not HorizonNative, says in one line which engine it downloads first, from where and how large (`download.size`), and asks first only for a download of 500 MB or more. A build that is already there keeps playing with its engine. Settings › Engines installs, checks and removes each engine through these commands.

## Building with a downloaded engine

```sh
./aethernx build "<game folder>" --engine nxnative --progress json
```

Every downloaded engine builds through `aethernx build --engine <id>`, with `--progress json`, `-o` and `--plan` (the build as one JSON document, nothing run). The app (or IPA) and the work folder are the engine's own, beside the game or in its folder of the builds folder (`AETHERNX_BUILDS`), never HorizonNative's: `<Game> (<engine>).app` and `<title ID>_<engine>` (a variant's record names its own suffixes). The program runs in a process group of its own, stopped whole on SIGTERM, SIGINT or SIGHUP (exit 143, 130, 129), its stderr in `<work>/logs/<engine>.log`.

- **nxnative family** (nxnative and its forks): the checkout's own `scripts/build_ipa_from_nsp.py <game folder> [-k <prod.keys>] --platform mac-app|ios --progress json --work-dir <work> -o <out>`, with `DM_PREWARM_UPLOAD_URL=` and any other option given passed on, as for HorizonNative; its events are this page's stream, unchanged. A gated variant refuses a title or main build it was not made for before it starts. The app is checked for an upload URL and recorded in `<engines home>/<id>/apps.json`.
- **Bowshot**: its app's `Contents/Resources/engine/scripts/bowshot_build.sh --build <game folder>` with `BOWSHOT_PROGRESS=json` and `BOWSHOT_KEYS`; its JSON events pass as they are, an `ERROR: ` line is a `say` starting with `[RED] `, and its `READY: <app>` line names the app.

The keys' path is written to no event, plan or log of `aethernx`, whichever engine gets it: `--plan` shows `BOWSHOT_KEYS` and a recompilation's `--keys=` as `<prod.keys>`, and so do every event an engine writes and its stderr, which reaches its log redacted.
- **SkywardRecomp, ReTri**: their program's `--prepare` (SkywardRecomp: `--game=<package, NUP or folder> --keys=<prod.keys>` with `LARECOMP_DATA_ROOT=<work>`, from its `recomplauncher.json`; ReTri: `--new-data-dir <work> --game-files <game folder>`); `progress <fraction> <step>` lines become `progress` events. The game is prepared in the work folder, not packed into an app of its own: the `game` event's `out` is the engine's app and its `play` gives the arguments and environment that start the game.
- **d2r-metal, NativeNavi, MacNativeGames, LAS Recomp**: their own window sets up and builds the game. `aethernx` opens the app (`open -n`, with the update-check switches in its environment and MacNativeGames' off files written first), writes a `handoff` event (`engine`, `app`, `title_id`) and a `say`, and exits 0; it follows no progress and records no run.
- **sf2recomp** has no adapter: it is installed on request only, and run with its own instructions.

## nxkit

nxkit is a separate engine in Rust: `nxb` builds a game's Mac app, whose program is `nxkit-host`. It makes Mac apps only, on Apple silicon with the macOS its release names (26.0 for 0.18.4), and needs Xcode's Metal toolchain at build time. Its title modules were imported from nxnative's profiles, and its project says none of them has run yet; a game without one takes an experimental generic path. An nxkit build is untested until it is played on this Mac.

### Installing it

`./aethernx engines install nxkit` downloads release 0.18.4 (or `--version`) from v0lumehi/nxkit on GitHub, checks the three files against the digests pinned here, then checks and installs them as below. A release you downloaded yourself installs the same way: from the release page, download these three files of one release into one folder:

- `nxb-v<version>-macos-arm64.zip`
- `SHA256SUMS`
- `SHA256SUMS.sig`

Then:

```sh
./aethernx engines install nxkit ~/Downloads/nxkit-0.18.4 --progress json
```

The source may be that folder, the ZIP (with the two files beside it), or the ZIP's folder unpacked in its place. Before anything is installed:

1. `SHA256SUMS.sig` must be an Ed25519 signature of the exact bytes of `SHA256SUMS` by nxkit's release key. The key is pinned in `scripts/engine_adapters.py` (`NXKIT_RELEASE_KEYS`), from `release-signing.pub` at nxkit's commit `967d6854` (v0.18.4); a release signed by another key is refused, so a key rotation needs a change there. The verification is RFC 8032's, in Python, with no package to install.
2. Releases 0.9.3 to 0.10.0 were published under GPL-3.0-only, and are refused. The others are MIT.
3. The ZIP must match its line of `SHA256SUMS`, and hold its own folder with `nxb`, `nxkit-host`, `MANIFEST.json`, `LICENSE` and `THIRD_PARTY.md` and nothing else: no link, no other file.
4. `nxb`, `nxkit-host` and `MANIFEST.json` must match their lines of `SHA256SUMS`.
5. `MANIFEST.json` must be `format` 1, `platform` `macos`, `arch` `arm64`, the version of the release's name, with both programs' checksums, and a `macos_min` this Mac meets. This Mac must be Apple silicon.

The checked copies are what is installed, as `~/Library/Application Support/AetherNX/engines/nxkit/<version>/`, with `SHA256SUMS` and its signature beside them: written in a staging folder beside it and renamed in, so a version folder is whole or absent. `state.json` there records the active version and the one before it. A refusal changes nothing; its reason is the last `say`, starting with `[RED] `, and a key in `engines verify nxkit <release> --json`.

The installed copies carry no quarantine flag, which macOS gives a file a browser downloads and which keeps an ad-hoc signed program from running (nxkit's own instructions remove it with `xattr`). The release signature stands in for that check, and the install says so. The downloaded files are left as they were.

`./aethernx engines verify nxkit --json` checks the installed pair again in place, from its own signed `SHA256SUMS`; `./aethernx engines verify nxkit <release> --json` checks a download without installing it.

### Building with it

```sh
./aethernx build "<game folder>" --engine nxkit -k <prod.keys> --progress json
```

`aethernx` runs this array, with no shell, with `NXB_NXKIT_HOST=<the installed folder>/nxkit-host` added to the environment, so `nxb` and `nxkit-host` come from the same verified folder:

```
<folder>/nxb build <game folder> -k <prod.keys> --platform mac -o <app> --work-dir <work> --progress json --title-id <title ID>
<folder>/nxb build <NUP's folder> --nup <NUP> --platform mac -o <app> --work-dir <work> --progress json --title-id <title ID>
```

The first is for game packages (Switch 1), the second for a Switch 2 NUP, which needs no keys. A dump folder is refused: nxkit does not read one. The pair is verified again before each build, and `nxb` does not start when it does not match.

- **Where it writes.** The app is `<Game> (nxkit).app`, its work folder `<title ID>_nxkit`, both in the game's folder, or in the game's folder of the builds folder when `AETHERNX_BUILDS` is set ([Builds in another folder](frontends.md#builds-in-another-folder)). When that app is recorded for another game of the same name (two game folders of one name share their folder of the builds folder), the app is `<Game> [<title ID>] (nxkit).app`. `-o <app>` names another app. One build of an app runs at a time: a second one is refused (`another nxkit build of <app> is running`), since it would share the first one's work folder and `<app>.partial`.
- **The output guard.** `nxb -o` deletes and replaces an existing app that is nxkit's or has nxnative's layout, and a HorizonNative app has that layout (`Contents/MacOS/dmhost` and `Contents/Resources/dm`); the new app would not find the old one's save. So the build refuses, before `nxb` starts, any output that exists and is not an nxkit app this tool built and recorded (`nxkit/apps.json`) for this game's title ID.
- **Options passed on to nxb:** `--aoc`, `--app-name`, `--bundle-id`, `--gpu`, `--pipeline-list`, `--threads`, `--load-limit`, `--own-front`, `--resource-patch`, `--update`, `--base-package`, `--allow-damaged`, `--auto-analyze`. Any other option, and `--target` other than `mac`, is a usage error (exit 2): `--platform switch2` makes no Mac app.
- **`--plan`** prints the build as one JSON document and runs nothing: `{"schema": 1, "engine": "nxkit", "nxkit_version", "title_id", "argv", "env", "out", "work_dir"}`.
- **The keys' path** is made absolute before `nxb` gets it (`nxb` runs in its work folder, where a relative path names another file), and is written to no event, plan or log of `aethernx`: in every string of every event `nxb` writes, whatever its field, it shows as `<prod.keys>`.

**The stream.** `nxb` writes the events of [the NSP script](frontends.md#building-the-nsp-script) with two more fields, `code` (`NXB1001` …) and `severity`. `aethernx` passes them on in that schema:

| From nxb | To the front end |
|---|---|
| `stage`, `step`, `progress`, `stage_end` | as they are, with `code`, `severity` and any field AetherNX does not know (the keys' path in any of them shown as `<prod.keys>`) |
| `say` with `severity: "error"` | the same `say`, its `msg` starting with `[RED] ` |
| another `say`, an event AetherNX does not know | as they are |
| a line on stdout that is no event | a `say` with that line |
| nxb's stderr | `<work>/logs/nxb.log` only; after a failure, its last 40 lines in one `say` |
| (the build ended and the app checked) | a `game` event: `title_id`, `name`, `version`, `bundle_id`, `out`, `icon` (or `null`), `engine: "nxkit"`, `nxkit_version`, `nxkit_build` (the `build` object of the app's `launcher.json`, or `null`) |

Unlike HorizonNative's, the `game` event comes at the end, and there is no `shaders_stale`.

**Exit codes.** 0 built; `nxb`'s own for its failures: 1 an error, 2 bad arguments (often one `say` and nothing else), 3 damaged data, 4 not supported, 6 a key missing from `prod.keys`, 130 when `nxb` was interrupted by something else; 1 for a refusal before `nxb` starts, for an app that is not as nxkit makes it, and when a process `nxb` started still ran (or held its output) 2 seconds after `nxb` ended: it is stopped, the app is recorded but may be incomplete, and the `say` names the process. A failure's last `say` starts with `[RED] nxkit: ` and gives the meaning, the code and nxb's last error.

**Cancelling.** Send SIGTERM (or SIGINT) to the `aethernx` process. `nxb` runs in a process group of its own (`dm/tools/proc_group.py`); `aethernx` forwards the signal to that group (SIGHUP as SIGTERM), relays the events `nxb` still writes, kills what is left of the group 5 seconds after the last signal (`nxb` or a process it started, whether or not `nxb` itself has ended), removes the `<out>.partial` app that this `nxb` wrote (one that was there before it started is left), and exits as the build script does: 143 for SIGTERM, 130 for SIGINT, 129 for SIGHUP, after a `say` of `[RED] stopped (SIGTERM)`, `[RED] interrupted` or `[RED] stopped (SIGHUP)`. `nxb` itself ends with 130 whichever signal it got; the exit code `aethernx` gives is its own.

**The result.** Exit 0 only when `<app>/Contents/MacOS/nxkit-host` exists and `<app>/Contents/Resources/nxkit/launcher.json` reads as a JSON object. That file has the settings list's schema 1 ([The settings list](frontends.md#the-settings-list)) with `NXKIT_*` variables, and the saved choices are `launcher.<env>` strings in the app's own preferences domain, as for HorizonNative's apps. The app is recorded in `~/Library/Application Support/AetherNX/engines/nxkit/apps.json` (`path`, `title_id`, `nxkit_version`, `bundle_id`, `built`). Its save is `~/Library/Application Support/nxkit/<title ID>/save`, not HorizonNative's; nothing moves a save between the two.

## Variants of nxnative

NX 18, Kid with Sword, No Lag Kart, HookLink's engine, nxnative-nobc and TonTon Gamebox keep nxnative's build script and its events. Each record pins one revision and lists the (title ID, main build ID) pairs it is offered for: Kid with Sword Ocarina of Time `0400486024DEC000` with main `e0f3ccfaf50065ae4ea01eb5aeb13b1a` (1.1.1), No Lag Kart Mario Kart World `0400C3F00006E000` with main `d00e4f399e411d0613aa8d26b1c02fef` (1.8.0), so a 1.0.0 dump is never offered the 1.8.0 fork. NX 18 lists its 12 Switch 2 titles, and their main builds are the `build` rows of the linked checkout's own profiles. Each also records its device and toolchain gates, the suffix of its app's name and of its work folder, and its save policy: its own saves, none shared with another engine unless the player asks, after a verified backup.

A variant is `installed` once `./aethernx engines install <id>` has fetched its pinned commit ([Getting an engine](#getting-an-engine)), or once a checkout at that commit is linked:

```sh
./aethernx engines link no-lag-kart ~/src/no-lag-kart
./aethernx engines link no-lag-kart --remove
```

The revision of a linked checkout is read from its files (`.git/HEAD`, its ref, `packed-refs`, a worktree's `gitdir`): no `git` command runs there. A checkout at another revision is refused, and shows as `wrong revision` if it moves later. Either way the variant builds through `aethernx build --engine <id>` ([Building with a downloaded engine](#building-with-a-downloaded-engine)). nxnative-nobc (A16 iPhones) and TonTon Gamebox (iOS 16.1 to 17) are gated by device: they are not recommended unless the device is named.

## Installs found on this Mac

A `b` record lists the apps (`/Applications` and `~/Applications`) and the Application Support folders that mean it is installed. `aethernx` only checks whether those paths exist: it reads nothing in them, runs nothing, writes nothing, and its status is `detected` or `not detected`, with `found`. `~/Library/Application Support/nxnative` is NxNative.app's, and every nxnative-family app uses it too.

## The blocklist

`engine_adapters.BLOCKLIST` lists the repositories AetherNX never suggests, links or downloads, each with its reason, as the 2026-12-19 study found them from their metadata (nothing of theirs was downloaded): a suspected lure, forks and CI builders that publish a built commercial game or game code, or take the player's keys or games into a third party's CI, name-squats and impersonations, and an emulator presented as a port. A download whose URL names one is refused before any request, no record or verified game links one, and `./aethernx engines blocklist --json` prints them (`{"schema": 1, "blocklist": [{"repo", "reason"}]}`).

## The contract

**`./aethernx engines --json`** prints `{"schema": 1, "engines": [record, …], "blocklist": [{"repo", "reason"}, …]}`. Every record has `id`, `name`, `role` (`built-in`, `generalist engine`, `variant`, `port`, `front end`), `verdict`, `source` (`url`, `revision`, and `tag` or `note`), `license`, `generations`, `evidence` (`level`, `by`, `note`), `status`, `reason` (`null` when there is nothing to say) and `build`, the `aethernx` arguments that build with it, or `null`. The engines a front end can build with have `inputs` (`packages`, `nup`, `dump`, `nx`), `outputs` per generation (`{"1": ["mac-app", "ipa"], "2": ["mac-app"]}`), `platforms`, `macos_min`, `requirements` (English) and `telemetry` (English: what it sends and what switches it off). An engine `aethernx` downloads also has `get` (its release page or its pinned tree, a URL), `adapter` (`nxkit`, `nxnative`, `bowshot`, `recomp`, `open`, `none`), `download` (`repo`, `kind` `release` or `git`, `verify` `nxkit`, `ed25519-manifest`, `sparkle`, `sha256`, `digest` or `git`, `version` it installs by default, `command`, `telemetry` with its `env`, `files` and `note`, and `size`: the bytes of that version's download as GitHub listed them on 2026-12-19, a git engine's the blobs of its pinned tree before compression, so a front end can say how large it is before it starts) and `installed` (`active`, `previous`, `versions`, `folder`). Every record also has `games` (its games, by title ID: `title_id`, `name`, `offered` (the adapter offers the engine for it: a gated variant's own titles, `checks` empty until one is verified), `versions` (the game versions verified), `platforms` (`mac`, `ios`), `level` and `date` of its best check, `by` who recorded it, and `checks`, one per verification: `version`, `platforms`, `level`, `date`, `by`, `inherited_from`), `games_count` and `games_offered`. `games` is additive to schema 1: a reader ignores what it does not know. It is built from `scripts/verified_games.tsv` with HorizonNative's inherited records, as `verified_games.py list --json` reads it (that command has each record in full), and from each adapter's allowlist. Status:

| Record | `status` |
|---|---|
| HorizonNative | `built-in` |
| an engine `aethernx` downloads (nxkit, nxnative, the ports) | `installed`, `not installed`, `unsupported here` (this Mac cannot run it) |
| a variant | `installed` (fetched at its pin, or a linked checkout at it), `not installed`, `wrong revision`, `unsupported here`; with `checkout`, `allowlist`, `allowlist_resolved`, `gates`, `output_suffix`, `work_suffix`, `save_policy` |
| an `a-deferred` record with no source (Napple) | `deferred` |
| `b` | `detected` or `not detected`, with `found` |
| `c` | `excluded` |

Schema 1 grows only by fields; a reader ignores a field or a status it does not know.

**`./aethernx engines verify <engine> [<nxkit release>] --json`** prints `{"schema": 1, "engine", "ok", "version", "folder", "source", "checks": [{"key", "ok", "detail"}]}`: the checks in order up to the first that fails (nxkit: `signature`, `license`, `checksums`, `hash`, `layout`, `manifest`, `manifest-format`, `platform`, `arch`, `version`, `manifest-hash`, `apple-silicon`, `macos`, then `metal-toolchain` with `"required": false`, which a build needs and a verification does not; another engine: `revision` or `checksums`, `hash`; any: `not-installed`, `input`). Exit 0 when `ok`, else 1; 143, 130 or 129 when stopped, with the copies it was checking removed.

**`./aethernx engines install <engine> [--version V] --progress json`** writes three stages, `download <engine> <version>` (`progress` in bytes; for a git engine, `done` is the bytes git has received and `frac` the share of objects received, with `total` null, since git knows no total in bytes), `verify <engine> <version>` (step `signature`, `checksums` or `revision`; its summary gives each check) and `install <engine> <version>` (its summary: the checks made while unpacking, such as Developer ID and Gatekeeper, and the folder), then a `say` with the check that runs after verification. nxkit's are `download nxkit <version>`, then its own two below. **`./aethernx engines install nxkit <release> --progress json`** (a release you downloaded) writes two stages, `verify the nxkit release` (steps `signature`, `checksums`, `manifest`) and `install nxkit <version>`, then a `say`. Exit 0 installed; 1 refused or failed, with a last `say` starting with `[RED] ` (and `aethernx: <reason>` on stderr); 2 bad arguments; 143, 130 or 129 when stopped, with nothing installed.

**`./aethernx engines uninstall <engine> [--version V] --json`** prints `{"schema": 1, "engine", "ok", "removed": [versions]}`, with `error` (`key`, `detail`) when it fails (exit 1).

**`./aethernx engines recommend <title ID> … --json`**: [Recommending an engine](#recommending-an-engine).

**`./aethernx scan --json`** gives each game `capabilities` (scan stays version 1): `generation` (1 or 2; `null` for a game still in an archive), `generation_source` (`profile`: the games table of [the profile index](../dm/games/README.md) marks it, else `title-id`: a title ID starting with 04 is a Switch 2 game), `engines`, one entry for each installed engine: `{"mac": bool, "ios": bool, "reason": str or null}`, and `recommended`: `{"mac": …, "ios": …}`, each `null` (no engine makes it for that platform) or `{"engine", "name", "installed", "why", "level", "date", "source", "install", "inherited_from", "version", "fps", "by", "match", "candidates"}`, the recommendation for the folder's newest version (`inherited_from` is `"nxnative"` when HorizonNative is recommended on nxnative's record, else `null`; `version`, `fps` and `by` are the winning record's, `null` when it does not say; `match` as `recommend` gives it; `candidates` holds each engine's best record of that version and platform, best first, as `{"engine", "name", "offered", "reason", "installed", "match", "version", "level", "fps", "date", "by", "inherited_from"}`).

- HorizonNative: both for a Switch 1 game, Mac only for a Switch 2 game.
- nxkit: Mac only; from packages of a Switch 1 game or a Switch 2 NUP, never a dump folder; not when this Mac cannot run the installed release. Its entry also has `apps`, the nxkit apps recorded for the game.
- A variant: only for its allowlisted title and main build, on a Mac its gates allow; a device-gated one makes no IPA until the device is named. The main build is read from the header of a dump's newest `exefs/main` or an extraction's `ExeFS/main` (`nso`), else from the profile's row of the folder's newest version (`profile`); the reason names which, or says it cannot be told before a build.
- Another installed engine: what `offer` allows (its outputs, inputs, allowlist and macOS), with `apps`, the apps recorded for the game.

The scan extracts nothing for these and reads no package beyond what it read before; the recommendation reads the main build only when a verified record of the title names one.

## Limits

- **Tested for real on 2026-12-19** (an M5 Mac, macOS 27.2.1, Xcode 27.3), into a scratch engines home (`AETHERNX_ENGINES`) and builds folder (`AETHERNX_BUILDS`), never the player's folders: every engine with a source was downloaded from its repository, checked and installed, and its check after verification ran: nxkit 0.18.4 (Ed25519 with its pinned key; `nxb 0.18.4`), d2r-metal 2.1.0 (its signed manifest; Developer ID of team `FK2D8X36G2`; Gatekeeper: Notarized Developer ID), ReTri 0.2.2 (Sparkle EdDSA), Bowshot 0.3.1, NativeNavi 0.1.0 (Developer ID `SQBRTWLB5Q`), SkywardRecomp 0.9.0, LAS Recomp 0.6.4 (GitHub's digest), sf2recomp 0.2.0, MacNativeGames 1.2.8 (its three off files written in a scratch home; Developer ID `CSL9L993H3`), and the seven pinned commits of the nxnative family (each blob hashed; No Lag Kart and NX 18 pack no prewarm inbox, the others do and their packers take the switch). Skyward Sword HD 1.0.1 was built as a Mac app with nxnative (9 stages, 295 s, no `[RED]` line, no upload URL in the app) and with nxkit 0.18.4 (its title module; 7 stages, 270 s), and SkywardRecomp 0.9.0 prepared its 1.0.0 base package (1,265 objects, 235 s). None of these apps was opened: each is untested until it plays.
- **On 2026-12-23** (the same Mac), into a scratch engines home: nxnative was installed at the former pin, `173427ea`, and `engines update --all` moved it to `d22f8e1b`; HookLink's engine at `c7b4eac2` (the commit HookLink 7.0 ships), nxnative-nobc at `b6b318b0`, SkywardRecomp 0.9.1 and MacNativeGames 1.3.0 were downloaded, checked, installed and verified again in place. For each new pin the changes to its source were searched for new network calls, uploads and reports (none, but for the mod, randomizer and upscaler downloads a player starts in SkywardRecomp, and a shader contribution in MacNativeGames' new ARK port that asks first, as its other games do), and the switches of [Telemetry](#telemetry) are still there. No game was built with them.
- TonTon Gamebox stays at `b0a10bdb`: its later commits connect the apps to a CloudKit container of its author's, which was not reviewed. d2r-metal stays at 2.1.0 ([Updates](#updates)).
- nxnative's build script records its last build in `~/Library/Application Support/nxnative/<title ID>/last_build.json` (for its own app's rebuild), with the paths of the game folder and of `prod.keys`, never the keys.
- Not run here: an install on an iPhone or iPad with another engine (none was asked for), the windows of the engines that build in their own (d2r-metal, NativeNavi, MacNativeGames, LAS Recomp: AetherNX cannot follow them), and builds with the gated forks, whose games are not on this Mac.
- The verified games are the source projects' claims, read from their files at the revisions named; only HorizonNative's two records are this repository's. A record's level comes from fixed rules over its words, its date is the record's (a game note's last change, a README at a commit, a release), and frame rates measured on different Macs are compared only as present or absent. The research report that generated the file is local to the maintainer; `refresh` reads the engines' own lists.
- nxkit makes no IPA. Its `--dry-run` writes a plan for a person to stderr, which ends in the log; `--plan` is `aethernx`'s own.
- `nxb` puts the programs it runs in process groups of its own and stops them on SIGINT and SIGTERM; a SIGKILL of `nxb`'s group, 5 seconds after a stop it ignored, does not reach those.
- A variant linked at its pinned revision is not checked for local changes (that needs `git status`, which runs code a repository may configure), nor for its toolchain, before it is listed as installed. One `aethernx` fetched is checked file by file by `engines verify`.
- Detection is by name and path. An app renamed or kept elsewhere is not found, and a folder of the same name is taken for the install.
