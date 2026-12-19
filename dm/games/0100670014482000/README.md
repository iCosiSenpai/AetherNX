# Assassin’s Creed The Ezio Collection (`0100670014482000`)

Switch update 1.3 (`v196608`) includes four AArch64 programs. They share Nintendo SDK 11.4.3, NVN and the Ubisoft Scimitar engine. Program 0 starts the collection selector and relaunches itself with the launcher disabled for Assassin’s Creed II.

| Program | Contents | Game data |
|---|---|---|
| 0 | Collection selector and Assassin’s Creed II | The base and update RomFS |
| 1 | [Assassin’s Creed Brotherhood](../0100670014482001/README.md) | Add-on `0100670014483001` |
| 2 | [Assassin’s Creed Revelations](../0100670014482002/README.md) | Add-on `0100670014483002` |
| 3 | [The Lost Archive](../0100670014482003/README.md) | The same Revelations add-on |

The host uses the standard [program handover](../../../docs/reference/services.md#multi-program-applications-oeexecuteprogram). The selector mounts Revelations at DLC index 2 and the Lineage and Embers films at indices 4 and 5. The supplied dump lacked the Brotherhood add-on at index 1. Add-on indices count from the collection title ID. [Program add-on content](../../../docs/reference/packing.md#a-program-of-a-multi-program-game-mounts-the-wrong-dlc)

Each program declares zero system-resource memory. The standard 4 GiB layout fits the 3.14 GiB heap requested by AC II in its 3.25 GiB heap region. AC II reports NVN API 55.15 and sets depth near to zero. The shader splitter uses the game’s Oodle decoder to read Scimitar archives from both the base RomFS and available DLC. [Scimitar and Anvil forge archives](../../../docs/reference/shaders.md#control-sections-and-code-areas-in-scimitar--anvil-forge-archives)

## Mac validation

The Mac development build used the shared rewriter and host. The split found 52,979 distinct shader keys for program 0 with the supplied DLC. The smoke tests use the libraries for the scenes exercised, built with chain `b1ae71a6f159`.

The selector rendered and relaunched program 0 into AC II. On a Mac mini with Apple M6 (`Mac18,5`), macOS 27.2.1 (`26B131`) and Xcode 27.2 (`27B52`), the HUD-enabled development host entered Story Mode and reached the playable Abstergo corridor. All 460 shaders in the test library compiled. The corridor retest had no shader misses, pipeline failures or audio underruns.

## Frame rate

AC II, [Revelations](../0100670014482002/README.md) and [The Lost Archive](../0100670014482003/README.md) default to 60 fps through the host’s [display pacing](../../../docs/reference/frame-rate.md#a-present-interval-that-is-the-games-only-limit-in-display-mode). The native window requests two display ticks per frame. The launcher’s **Frame rate** setting chooses one tick at 60 fps or two at 30 fps. The profiles use the same setting across builds. Brotherhood keeps its original pacing until its campaign can be tested.

In the Abstergo corridor at 1920 × 1080, AC II went from 29.8 fps on the original profile to 60.0 fps on the M6. The median displayed interval fell from 33.33 to 16.67 ms. Paired runs from the same save reached the same corridor view and dialogue on the same schedule. The steady corridor samples reported about 0.65 W of CPU power at 30 fps and 1.26 W at 60 fps. With chain `e817950f9e5c` and the profile defaults, the corridor presented at 59.95 fps over 10 seconds.

Frame-counted animations in some 2D-only scenes can advance faster at 60 fps. The **30 fps** setting restores the original presentation cadence. [FPSLocker’s AC II timing notes](https://github.com/masagrator/FPSLocker-Warehouse/blob/v4/SaltySD/plugins/FPSLocker/patches/0100670014482000/824B38A25986B2AB.yaml)

## Open

- Brotherhood gameplay requires add-on `0100670014483001`.
- Extended gameplay remains untested.
- Full shader compilation, final macOS and iOS builds, and on-device testing were skipped.

## iPad community report

Upstream discussion #4230 reports a short check of Assassin's Creed II (build 1.3) on an 11-inch M4 iPad Pro (`iPad16,3`, 8 GB, iPadOS 27.2.1) from Dec 12–18 `main`: **60 fps** in the controllable opening. Longer play remains untested.

## HorizonNative's bring-up (2026-10-31 to 11-01)

Before this profile came from upstream, a provisional profile was brought up here on program 0 alone (Brotherhood was not packed, its shaders split from add-on content 1). Those runs predate the multi-program handover above; they are kept as the record of what was seen here.

### On the Mac

- **2026-10-31, headless runs of `dmhost`** (`DM_NVN_SHOT` screenshots; the shader libraries of the 35 shaders the boot asks for, built alone with `own_compilers.py`, as the full Mac build takes hours): `nnMain` at once, the RomFS image mounted, no add-on content offered (no `DM_AOC_DIR`), the NVN device up with window origin upper left and depth mode near = 0, `AC2SAVE` mounted and committed twice, two audio outputs. The warning screen at frame 600, the title screen by frame 2600 (90 s), the game menu after A (frame 3000). 33 shaders by then, all in the map, none failing to load: 17 from `main`, the rest from `DataNX.forge`, `DataNX_Abstergo.forge` and `DataNX_WhiteRoom.forge`.
- **Frame time:** 30 fps, p50 33.2 ms, p95 85.7 ms on the menu (M5, GPU p50 7.2 ms; the longer frames are the menu's streaming). Resident memory 1.86 GB, GPU allocations 1.35 GB; the heap is 3.13 GB.
- **SDK 11.4.3:** the same SDK as [Metroid Dread](../010093801237C000/README.md) and [13 Sentinels](../01003FC01670C000/README.md), with another `sdk` build (`4fd34bc9…`, theirs is `2d369d99…`): the SDK-wide cuts apply by function match (the AddressRegionManager node area and the 1 GB region alignment, `patched_*/sdk.match.tsv`). The host answers NVN API 55.15 and the game creates its device. Of the 537 NVN names the null device knows, 434 are implemented; the game called none of the other 103 up to the menu.
- **Starting Assassin's Creed II (restart):** A on the collection's title, A on the AC2 page: `oe::ExecuteProgram(0, 100 bytes of parameters): restarting the program inside this process`; every guest thread ended in 8–12 ms; the old program's NVN objects were finalized (421 memory pools, 204 textures, 351 buffers, 48–59 programs, 44 samplers, 320 command buffers, 93 syncs, 5 queues, 1 device) and its AudioOut closed; the reset took 70–100 ms. The program entered `nnMain` again and popped the 100-byte launch parameter at once, then opened its window, renderer and audio again: AC2's title screen by frame 6000, its session menu after A. The `DM_KEYS` frame count goes on across the restart.
- **Into a new game:** "Create new game" opens the system keyboard for the save's name (initial text `Desmond`); a headless run cancels it unless `DM_KBD=Desmond` gives the text. With it: the loading screen (the Animus icon, frame 8,100) and the opening cutscene's subtitles (frame 11,400), no crash to frame 12,300. The 3D scenes need 247 shaders the partial libraries of that run lacked (a full Mac build has them).
- **Red lines:** `stage 1 cb2 has no uniform buffer bound` once at the first menu frame; the partial libraries' missing stamp (`c1_full.tsv`, a full build makes it).

### iPhone

- The IPA (8.7 GB: the RomFS, 46,700 iOS shader libraries, a pipeline archive for `g18p`) packs with `DM_COPY_AOC=NO`; the add-on content stays in `<title ID>_build/aoc` for `scripts/push_aoc.sh`. The first one (`AssassinsCreedTheEzioCollection.ipa`) predates the program restart and `depth_mode zero`; `AssassinsCreedTheEzioCollection-restart.ipa` has both. Not run on a phone here.
- Installed on an iPhone 17 Pro Max (2026-10-31) from this Mac, not launched. `devicectl device install app` refuses the IPA itself (ad-hoc signature: `0xe8008014`, "The executable contains an invalid signature"), so the app from `-restart.ipa` was installed without its `romfs.img`, signed with an Apple Development identity and the game's development profile (`increased-memory-limit` included). The RomFS went to `Documents/romfs.img` (`scripts/push_romfs.sh`, from `extract/v196608/RomFS.img`; the bundle has no `romfs.id`, so any complete image is used) and the add-on content to `Documents/aoc` (`scripts/push_aoc.sh`: 3, 1, 4, 5).
