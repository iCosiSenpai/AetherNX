# Other engines

HorizonNative, this repository's engine, is the engine AetherNX builds with. The `aethernx` tool also knows the other engines and tools that were studied for AetherNX on 2026-12-17, and drives one of them, nxkit, where that is safe: a Mac app from a release whose signature it checked. This page says what each engine is, what is claimed for it and by whom, how to install nxkit, and the contract a front end such as AetherNX Studio reads. No engine here, HorizonNative included, covers every game.

The code is `scripts/engine_adapters.py`; its tests are `dm/tools/tests/test_engine_adapters.py`.

- [Verdicts and evidence](#verdicts-and-evidence)
- [The engines](#the-engines)
- [nxkit](#nxkit)
- [Variants of nxnative](#variants-of-nxnative)
- [Installs found on this Mac](#installs-found-on-this-mac)
- [The contract](#the-contract)
- [Limits](#limits)

## Verdicts and evidence

| Verdict | Meaning |
|---|---|
| `built-in` | HorizonNative |
| `a` | an adapter drives it: `aethernx` installs it, checks it and builds with it |
| `a-gated` | a variant: offered only for the (title ID, main build ID) pairs it was made for, on the devices and tools it asks for |
| `a-deferred` | an adapter is possible, and waits on a decision (nxnative: after the next sync) |
| `b` | found on this Mac by its paths and shown; never driven, never written into |
| `c` | excluded, with a reason that cites files anyone can read at the recorded revision |

Evidence, from lowest to highest: `declared` (a README says so), `compiled` (CI or release binaries exist), `launched` (a run is recorded), `first frame`, `gameplay` (a route is recorded as played). Each record says who recorded it: `this repository`, or `source project` for a project's own claim, which was not reproduced here. A record's level is never higher than what was recorded. HorizonNative's `gameplay` holds per game, for the routes in `dm/games/<title ID>/validated.tsv` and the game notes; a profile alone is no evidence.

## The engines

`./aethernx engines` lists them with their status on this Mac; `./aethernx engines --json` gives the full records.

| Engine | Role | Verdict | Makes | Evidence | Why |
|---|---|---|---|---|---|
| HorizonNative | built-in | built-in | Switch 1: Mac app and IPA; Switch 2: Mac app | gameplay, this repository, per game | — |
| nxkit (v0lumehi/nxkit) | generalist engine, its own runtime | a | Mac app, Switch 1 (packages and `prod.keys`) and Switch 2 (a NUP) | compiled (signed releases); runs of a few titles are its own claim | a documented command line, events, exit codes and signed releases |
| NX 18 (kencalx/NX18) | variant | a-gated | Mac app; IPA for A20 iPhones and M3 iPads | gameplay, its own claim, 12 Switch 2 games on a Mac | the same build script; needs macOS 27.2, Xcode 27.2 or 27.3 |
| Kid with Sword (cheemu21/kid-with-sword-remake) | variant | a-gated | Mac app and IPA of Ocarina of Time 1.1.1 | gameplay, its own claim | one game and one build |
| No Lag Kart (kingbumi31/no-lag-kart) | variant | a-gated, low | Mac app of Mario Kart World 1.8.0 | gameplay, its own claim, one M2 Pro | one game and one build; to be dropped when HorizonNative matches it |
| nxnative (seedds, command line) | generalist engine | a-deferred | Mac app and IPA | gameplay, its own claim, per game | HorizonNative's origin: the next sync decides |
| NxNative.app, S2Arm, MacNativeGames, Hermit, LASRecomp, AC-Recomp, D2R Mobile, NX2Apple, NX Port Studio, LumaNX, NX Play | front ends and ports | b | their own | see each record | their own GUI, telemetry, unpinned code or internals: shown, not driven |
| kartnative, hermit-builds, pokopia-native, nxrt, nx (nathsou), MetalNX, NXNative Easy Builder, TVPort | | c | — | see each record | licence, no contract, diverged or unpinned code: the record cites where |

## nxkit

nxkit is a separate engine in Rust: `nxb` builds a game's Mac app, whose program is `nxkit-host`. It makes Mac apps only, on Apple silicon with the macOS its release names (26.0 for 0.18.4), and needs Xcode's Metal toolchain at build time. Its title modules were imported from nxnative's profiles, and its project says none of them has run yet; a game without one takes an experimental generic path. An nxkit build is untested until it is played on this Mac.

### Installing it

Nothing is downloaded by `aethernx`. From the release page of v0lumehi/nxkit on GitHub, download these three files of one release into one folder:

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

NX 18, Kid with Sword and No Lag Kart keep nxnative's build script and its events. Each record pins one revision and lists the (title ID, main build ID) pairs it is offered for: Kid with Sword Ocarina of Time `0400486024DEC000` with main `e0f3ccfaf50065ae4ea01eb5aeb13b1a` (1.1.1), No Lag Kart Mario Kart World `0400C3F00006E000` with main `d00e4f399e411d0613aa8d26b1c02fef` (1.8.0), so a 1.0.0 dump is never offered the 1.8.0 fork. NX 18 lists its 12 Switch 2 titles, and their main builds are the `build` rows of the linked checkout's own profiles. Each also records its device and toolchain gates, the suffix of its app's name and of its work folder, and its save policy: its own saves, none shared with another engine unless the player asks, after a verified backup.

A variant is `not installed` until a checkout at its pinned revision is linked:

```sh
./aethernx engines link no-lag-kart ~/src/no-lag-kart
./aethernx engines link no-lag-kart --remove
```

The revision is read from the checkout's files (`.git/HEAD`, its ref, `packed-refs`, a worktree's `gitdir`): no `git` command runs there. A checkout at another revision is refused, and shows as `wrong revision` if it moves later. `aethernx` has no build adapter for the variants yet: their records and capabilities tell a front end what they are for, and they are built with their own scripts.

## Installs found on this Mac

A `b` record lists the apps (`/Applications` and `~/Applications`) and the Application Support folders that mean it is installed. `aethernx` only checks whether those paths exist: it reads nothing in them, runs nothing, writes nothing, and its status is `detected` or `not detected`, with `found`. `~/Library/Application Support/nxnative` is NxNative.app's, and every nxnative-family app uses it too.

## The contract

**`./aethernx engines --json`** prints `{"schema": 1, "engines": [record, …]}`. Every record has `id`, `name`, `role` (`built-in`, `generalist engine`, `variant`, `port`, `front end`), `verdict`, `source` (`url`, `revision`, and `tag` or `note`), `license`, `generations`, `evidence` (`level`, `by`, `note`), `status`, `reason` (`null` when there is nothing to say) and `build`, the `aethernx` arguments that build with it, or `null`. The engines a front end can build with have `inputs` (`packages`, `nup`, `dump`, `nx`), `outputs` per generation (`{"1": ["mac-app", "ipa"], "2": ["mac-app"]}`), `platforms`, `macos_min` and `requirements` (English). Status:

| Record | `status` |
|---|---|
| HorizonNative | `built-in` |
| nxkit | `installed`, `not installed`, `unsupported here` (this Mac cannot run it); `installed` holds `active`, `previous`, `versions`, `folder` |
| a variant | `installed`, `not installed`, `wrong revision`; with `checkout`, `allowlist`, `allowlist_resolved`, `gates`, `output_suffix`, `work_suffix`, `save_policy` |
| nxnative | `deferred` |
| `b` | `detected` or `not detected`, with `found` |
| `c` | `excluded` |

Schema 1 grows only by fields; a reader ignores a field or a status it does not know.

**`./aethernx engines verify nxkit [<release>] --json`** prints `{"schema": 1, "engine": "nxkit", "ok", "version", "folder", "source", "checks": [{"key", "ok", "detail"}]}`: the checks in order up to the first that fails (`signature`, `license`, `checksums`, `hash`, `layout`, `manifest`, `manifest-format`, `platform`, `arch`, `version`, `manifest-hash`, `apple-silicon`, `macos`, `not-installed`, `input`), then `metal-toolchain` with `"required": false`, which a build needs and a verification does not. Exit 0 when `ok`, else 1; 143, 130 or 129 when stopped, with the copies it was checking removed.

**`./aethernx engines install nxkit <release> --progress json`** writes two stages, `verify the nxkit release` (steps `signature`, `checksums`, `manifest`) and `install nxkit <version>`, then a `say`. Exit 0 installed; 1 refused or failed, with a last `say` starting with `[RED] `; 2 bad arguments; 143, 130 or 129 when stopped, with nothing installed.

**`./aethernx scan --json`** gives each game `capabilities` (scan stays version 1): `generation` (1 or 2; `null` for a game still in an archive), `generation_source` (`profile`: the games table of [the profile index](../dm/games/README.md) marks it, else `title-id`: a title ID starting with 04 is a Switch 2 game), and `engines`, one entry for each installed engine: `{"mac": bool, "ios": bool, "reason": str or null}`.

- HorizonNative: both for a Switch 1 game, Mac only for a Switch 2 game.
- nxkit: Mac only; from packages of a Switch 1 game or a Switch 2 NUP, never a dump folder; not when this Mac cannot run the installed release. Its entry also has `apps`, the nxkit apps recorded for the game.
- A variant: only for its allowlisted title and main build, on a Mac its gates allow. The main build is read from the header of a dump's newest `exefs/main` or an extraction's `ExeFS/main` (`nso`), else from the profile's row of the folder's newest version (`profile`); the reason names which, or says it cannot be told before a build. Its reason also says that `aethernx` has no build adapter for it.

The scan extracts nothing for these and reads no package beyond what it read before.

## Limits

- No external engine was built, installed or run for this work: the nxkit adapter was tested against stand-in programs and releases signed with a test key. A real nxkit release, a real `nxb` run and the Ed25519 check of a real release with nxkit's key are not verified here.
- nxkit makes no IPA. Its `--dry-run` writes a plan for a person to stderr, which ends in the log; `--plan` is `aethernx`'s own.
- `nxb` puts the programs it runs in process groups of its own and stops them on SIGINT and SIGTERM; a SIGKILL of `nxb`'s group, 5 seconds after a stop it ignored, does not reach those.
- A variant linked at its pinned revision is not checked for local changes (that needs `git status`, which runs code a repository may configure), nor for its toolchain, before it is listed as installed.
- Detection is by name and path. An app renamed or kept elsewhere is not found, and a folder of the same name is taken for the install.
