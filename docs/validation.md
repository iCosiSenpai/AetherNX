# Validation record

Validated locally on 2026-10-29 with Xcode 27.1 and Python 3.15.2. This checks the independent project identity, application packaging and storage behavior; it does not establish new game compatibility or performance results.

## Initial project rename

The results in this section describe the initial rename, before the additional identity cleanup below.

## Results

- 187 Python tests passed across documentation, bug reporting, Mac app packaging and launcher execution, RomFS commands, incremental builds, shader-chain consistency, regression tooling and launcher settings.
- 37 Python tests passed across Xcode preparation, Swift launcher storage, unsigned IPA handling, IPA packaging and CI toolchain consistency.
- 54 C save-sync checks passed, including the renamed default cloud-save folder.
- The pinned ruff/pyright ratchet passed: 392 pre-existing findings matched the inherited baseline; no new findings and no stale baseline entries. This is not a claim that the imported code has zero lint findings.
- Shell syntax and `git diff --check` passed.
- At this initial stage, the original MIT license and all vendored third-party files were unchanged. All game profiles were retained.

## Commands

Run Python checks in an environment with `.github/requirements/lint.txt` installed:

```sh
python -m unittest -q dm/tools/tests/test_docs.py dm/tools/tests/test_bug_report.py dm/tools/tests/test_nsp_mac_app.py dm/tools/tests/test_nsp_romfs.py dm/tools/tests/test_nsp_incremental.py dm/tools/tests/test_nsp_chain.py dm/tools/tests/test_regress.py dm/tools/tests/test_launcher_settings.py
python -m unittest -q dm/ios/tests/test_xcode_workflow.py dm/ios/tests/test_launcher_storage.py dm/ios/tests/test_ipa_unsigned.py dm/ios/tests/test_pack_ipa.py dm/tools/tests/test_ci_toolchain.py
python dm/tools/lint_python.py
make -C dm/host/tests GAME=010015100B514000 save-sync
bash -n dm/ios/tools/build_ipa.sh
git diff --check
```

At this initial stage, the shader translator, chain fingerprints, host semantics and game profiles did not change. No game was launched, no game shader rebuild or gameplay regression run was performed, and no app was installed on a device for this rename. Packaging tests use synthetic inputs. Imported game notes retain their original validation limits. GitHub Actions workflows are available but start disabled in the private repository; the results above are local checks.

## Additional identity cleanup

The follow-up audit scans the complete tracked file tree, including binary content, for the retired maintainer and project identifiers in UTF-8, UTF-16LE and UTF-16BE. The only remaining identity match is the required copyright notice in `LICENSE`. Personal build paths were present in the old translator DLL and its PDB; the release translator has been rebuilt without debug symbols and the obsolete PDB removed. Required notices remain unchanged. In the vendored C# sources, only annotation comments changed; stripping comments before comparison yields identical source statements.

`AGENTS.md` now describes HorizonNative's ownership, interfaces, validation rules and data handling without inherited personal workstation assumptions. External source addresses and tracker URLs live in local monitor metadata and the associated automation. Report schemas use the HorizonNative identifiers documented in [foundation.md](foundation.md).

The rebuilt translator produces byte-identical SPIR-V for 96 synthetic inputs compared with the prior translator, covering buffer, 2D, array and 3D images with boundary coordinates, returning/discarded results and debug translation variants. The tool-lock check passes. Documentation, chain, regression and cache-fingerprint suites pass 73 tests, and the pinned Python lint/type ratchet still reports no new findings.

The image-atomic suite's 13 tests pass with real translator execution, SPIR-V validation, macOS and iOS Metal compilation and native Mac GPU result/sentinel checks. The geometry suite passes all 18 tests with its native fixtures configured, including 40 GPU PrimitiveID cases. These checks use synthetic shaders, not game data.

The initial native geometry invocation was missing the required test-executable variables. After building `t_geometry` and `t_geometry_primitive_id` and setting both variables, the geometry suite passed without a source-code fix. The native fixture build retains pre-existing compiler warnings; this record does not claim a warning-free engine build.

The pinned release assemblies and source digest changed, so the chain header is now `e25fce867fcc`. This deliberately invalidates old shader libraries: game shaders and the host must be rebuilt together on the next game build. The cleanup has not run real-game regression routes and does not establish improved game compatibility.

The published branch starts with a new HorizonNative import commit rather than retaining the source project's commit authors. The local recovery bundle, archive branch and temporary comparison copies were removed at the owner's request after the identity cleanup. The read-only external source remote and review metadata remain available for the requested monitoring. Required licenses remain in the new tree.

## Audit and launcher redesign: 2026-10-29

[Functional code review](code-review.md) records the defects fixed here and their regression tests. Only the fixes are validated by these checks; no compatibility or performance claim is made.

- All 93 Python test files under `dm/tools/tests`, `dm/ios/tests` and `dm/gfx/tests` passed in isolated processes with `DM_GAME=010015100B514000`: 801 cases, 22 skipped (after the third audit round). Several graphics test files need `DM_GAME` set and fail without it, independently of these changes.
- The pinned ruff/pyright ratchet reported 392 findings, all in the baseline, and no new ones.
- The host built for `010015100B514000`. Its `run`, `asan` (ASan/UBSan) and `tsan-threads` test targets passed after the third round, including `t_save_sync_faults` (49 checks; 20 of its first 33 fail on the reviewed revision), the dynamic-table cases of `t_symbols`, the Ogg paging and odd-size NV12 cases of `t_movie_vpx`, `t_fs` (101 checks, with stale handles and links) and `t_nro` (an NRO header larger than its mapping).
- The 23 graphics unit tests the CI runs in `dm/gfx/tests` passed, `t_cpu_tex` with its new region checks also under `--metal`. `nx_extract` builds with `dotnet build`.
- The deferred-uniform page filter was checked with a harness extracted from `nvn_mtl.m`: the reviewed revision hangs, the fixed one returns.
- The iOS launcher sources type-check against the iOS 26 SDK and the Mac sources against the macOS SDK. `test_launcher_storage` (model, saved choices, invalid env values, controller steps, tint contrast and the Mac window's measured layout) and `test_nsp_mac_app` (including SIGTERM during the cloud send, which fails on the reviewed launcher) passed.
- Screens were captured from the Mac window and, through Mac Catalyst running the iOS sources, for an iPhone in landscape and an iPad. No iOS simulator runtime is installed on this Mac, so text at accessibility sizes and controller focus were checked from the source and the model tests, not on screen. Neither has been checked on a device.
- `dmsh_build.py` is a shader chain input, so the chain is now `5ba3d294ee74`. Game shader libraries and the host must be rebuilt together on the next build.

No game was launched, no gameplay regression route was run, and no app was installed on a device.

## In-game menu, picture options, pipelines and fourth audit round: 2026-10-30

[Functional code review](code-review.md#fourth-audit-round) records the fixes; [settings.md](settings.md#the-in-game-menu) the features. The first iPhone run (Fire Emblem: Three Houses, iPhone 17 Pro Max, iOS 27.2) and its log are in the [game note](../dm/games/010055D009F78000/README.md#on-the-iphone).

- The graphics tests the CI runs (23) and `t_present_crop` (107 checks: stretch, sharp pixels, sharpening against real GPU output, the MetalFX switch, the anisotropy rule), `t_pso_bundle` (54, with the same-run prebuild check), `t_pso_archive` (74) and `t_pso_stall` (41) passed.
- The host's `run`, `asan` and `tsan` targets passed for `010055D009F78000`, including the new checks of `t_fs` (DLC from two folders, 106 checks), `t_nro` (NRR hash tables outside the NRR or its mapping), `t_swkbd` (UTF-16 Strings under one unit) and `t_audio` (AudioOut admission with unreclaimed buffers).
- Python: all 94 test files passed in isolated processes with `DM_GAME=010015100B514000` (804 cases, 22 skipped), among them the launcher storage test with the brand marks and the SVG path reader, the packaging, pipeline-archive default and environment-switch tests; the pinned ruff/pyright ratchet reported no new finding.
- A cross-review of this round's changes found eight defects in them (an alert over the in-game menu, controls pushed off screen, the iCloud resolution race, external textures waiting for an NVN fence, the − + hold, a shake while paused, the sharpness step, a fixed Touch feedback); all are fixed ([code review](code-review.md#fourth-audit-round)).
- On the iPhone 17 Pro Max, the final build booted with no red line: the 511-row prewarm list prepared before the first frame, the bundled `g18p` archive held every pair's base, no pipeline was compiled on the submit thread, 60 fps (p99 16.67 ms). A player session on the same build opened the in-game menu, used the layout editor and changed Screen live, with no red line.
- The iOS sources (the launcher, `InGameMenu.swift`, `SupportLinks.swift`) type-check against the iOS 26 SDK with no warning, `DmGamepad.m`, `front_ios.m`, `CloudSaves.m` and `main.m` compile for iOS (only the existing `mainScreen` deprecation warnings), and the Mac launcher with the support section type-checks against the macOS SDK.
- Xcode on this Mac is 27.2 now, whose Metal compiler (32023.922) is not the one `dmsh_chain.lock` names (32023.921): the device build below was made with `--allow-other-metal`. The libraries built with the tested compiler are kept beside it (`shader/ios/b-5ba3d294ee74.metal921`).
- Automatic iCloud saves need the iCloud container on the App ID, which an App Store Connect API key cannot create: until the account holder signs in to Xcode with the Apple ID once, device builds are signed without it and the launcher offers the folder picker as before.

Not verified: the first battle on the new package (the run did not reach it), controller shortcuts (Home, − and + held) on a physical controller, VoiceOver and accessibility text sizes on the device, and automatic iCloud (it needs the container on the App ID).

## Security audit, README and license: 2026-10-31

[Functional code review](code-review.md#security-audit-round) records the security round: 15 findings from four passes, each checked against the code; twelve fixed, the loader hardened, the build folder documented as trusted, one concerning only the imported base's own history.

- The host's `run`, `asan` and `tsan` targets passed for `010015100B514000`, with the new checks: `t_fs` 6f (a linked `save.new` or `save.work` loses only the link, a linked writable root is not cleaned; 115 checks), `t_save_sync` (the upload ignores a link at the old staging name; 57 checks, 49 fault checks) and `t_symbols` (relocation tables and slots outside a synthetic module refused, inside ones applied).
- Python: all 94 test files passed in isolated processes with `DM_GAME=010015100B514000` (812 cases, 22 skipped), among them the player `env.txt` filter (`test_player_env`), RomFS links and FIFOs refused and `resources.env` read as data (`test_romfs_image`), NRR tables and provisional shader-map rows (`test_untrusted_inputs`), and links planted during an IPA pack (`test_pack_ipa`). The pinned ruff/pyright ratchet reported no new finding; `env_switches.py --check` and `git diff --check` passed. The graphics tests passed.
- The shader chain version is unchanged (`5ba3d294ee74`): the shader-map check lives in the packing script, not in `dmsh_build.py`, so no game's shader libraries need building again.
- `nx_extract` builds with the link checks (.NET 10); no synthetic NSP fixture runs it. The Mac launcher and `crash.c` compile with the new code; `main.m` compiles for iOS.
- The README's banner renders in GitHub's Markdown (checked through GitHub's Markdown API); `test_docs` passed.

Not verified: a device run with the filtered `env.txt`, the watchdog's sampler on a real stall, and the Mac app rebuilt with the new launcher.

## Install on a device, cloud saves in Studio, a full disk: 2026-11-12

What the fifth audit round left unverified (an iPhone, a cloud service, a full disk, the GPU tests after its last changes, AetherNX Studio by hand), and the features that came with this round: `./aethernx install` and `devices`, Studio's Install, Saves and cloud saves, `push_aoc.sh` over AFC ([changelog](../CHANGELOG.md)).

- **GPU tests.** `make -C dm/gfx/tests GAME=010015100B514000 run` passed on an Apple M5 (macOS 27.2, Xcode 27.2): 156 result lines, 72,384 checks, none failed.
- **A full disk, for real.** `make -C dm/host/tests GAME=010015100B514000 full-disk` (`t_save_sync_fulldisk.c`) makes a 24 MB APFS disk image, fills it until a new file gets no byte, and runs the host's own save mount, Commit and sends against it: 17 checks, five runs in a row. With the cloud folder's volume full, the send fails and says so, the cloud keeps the save it had, whole, with nothing left beside it, and the launcher's send after the game fails the same way; with the device's volume full, the start brings nothing in, leaves the device's save as it was with no pending `save.pull` (in 2026-11, `save.sync-stuck`), does not replace the cloud's newer save, and a save the game writes then is the old one, whole; with room again the next start does what it could not. No defect turned up in the save paths. `romfs_image.py` packing 40 MB onto a full 16 MB volume left the older image untouched and no `.part`, but ended in a Python traceback: it is one `[RED]` line now (`test_romfs_image`).
- **iCloud, for real.** The owner played Fire Emblem Fortune's Weave on the Mac with cloud saves set to iCloud Drive › HorizonNative (the iCloud container's folder): 29 sends in that session's log (the last, `save sync: sent: 8 files … to …/iCloud~io~github~icosisenpai~horizonnative/Documents/04007EF01F8AE000/save.dmsync`), and the file is there (183 KB). Studio's Saves section read the same folder, date and log line. The other half, an iPhone app bringing that save in, was not run: no iPhone build of that game is installed.
- **Signing, for real.** `scripts/device_install.py`'s own signing command ran against the CI's synthetic iOS project (`dm/ios/tools/build_smoke.py`) for a paired iPhone 17 Pro Max reached over the network: `xcodebuild` exited 0, signed with the Mac's Apple Development identity and its existing wildcard team profile (no new App ID or profile), and the steps it names (provisioning, compiling, linking, copying the game files into the app, signing) were the ones reported. `./aethernx devices` listed the Mac's five paired iPhones (one reachable) and its team from the keychain. Nothing was installed on the device.
- **AetherNX Studio by hand.** The app built from this tree was opened in Italian: a game's page with the new device row and Saves section, the Game and Help menus, Settings → General (Cloud saves) and Settings → iPhone & iPad, which found the connected iPhone and the team. It showed one defect, fixed: the Saves section did not read the files again after a game session, so it still said the save folder was empty; it now reads them when the game quits, when a build ends, when the app comes to the front and every half minute.
- **Tests.** Python: 176 test files in isolated processes with `DM_GAME=010015100B514000`, 1,993 cases, none failed; among them `test_device_install` (25: the device list, the teams, the signing command, every retry and failure, the whole install against stand-in tools), `test_aethernx_cli` (18), `test_romfs_image` (31, with `push_aoc.sh` over a stand-in `afcclient`) and `test_studio` (the new logic and every string's Italian). The pinned ruff/pyright ratchet reported no new finding; `test_docs` and `git diff --check` passed; clang-tidy (LLVM 23.1.5) found nothing in the new host test.

Not verified: an install on a device from start to finish (`devicectl device install app`, the copy of separate game files, the retries against Apple's real answers for a profile without a capability or a bundle ID of another team); `push_aoc.sh` and `push_romfs.sh` over a real cable (`afcclient` is not installed on this Mac and the iPhone was on the network only); an App Store Connect API key through Studio; an update of the app from a published release.

## Metal compiler 32023.928 (Xcode 27.3) in the lock: 2026-12-19

`dmsh_chain.lock` moved from 32023.922 (Xcode 27.2) to 32023.928 (Xcode 27.3 build 27C47), so the chain moved from `357e9d032dad` to `152288f43899`, and CI moved to Xcode 27.3 with it. The evidence that both compilers give the same shaders is in [Metal compiler 32023.928](reference/shaders.md#metal-compiler-32023928-xcode-273). Checked on an Apple M5 (Mac17,3), macOS 27.2.1, Xcode 27.3 (27C47):

- **Lock.** `tool_lock.py --update-lock` changed only `metal_macosx` and `metal_iphoneos`; `tool_lock.py --check-tools` and `own_compilers.py --check-metal` pass with no `DM_ALLOW_OTHER_METAL`.
- **Python.** The 298 test files tests.yml runs, each in its own process (`DM_GAME=010015100B514000`, `DMSH_TEST_XLATE`): 296 passed; `test_pfs0_storage` and `test_romfs_read` failed only because this Mac has .NET 11 and they run code built for .NET 10, which CI installs. The pinned ruff/pyright ratchet reported 2 new findings, both in `test_aethernx_cli.py` and both already on the revision before this change; `test_docs` and `docs_symptoms.py --check` passed.
- **Synthetic Metal and GPU tests.** 22 files with `DMSH_TEST_METAL=1 DMSH_TEST_GPU=1 DMSH_TEST_METAL_SDKS=macosx,iphoneos`, `t_geometry` and `t_geometry_primitive_id` built as [release-tools.md](release-tools.md) says: 20 passed. `test_dmsh_compute_uniform_handles` (`test_translated_fetch_on_gpu`: the GPU read 0.0, 37.5 expected) and `test_dmsh_meshstage` (`test_a_slice_is_owned_until_its_group_finishes`: `kIOGPUCommandBufferCallbackErrorHang`) failed, as they do on this M5 before the change and with Xcode 27.2's compiler.
- **Skyward Sword HD.** The host rebuilt for `01002DA013484000` holds the new chain. The NSP script, with no override, built the game's Mac app (2,470 of 2,470 shaders; its `applegpu_g17g` archive reused, as the libraries' bytes and `metal-tt` did not change, with the new chain in its stamp) and an unsigned IPA (2,470 of 2,470 shaders; `applegpu_g18p` archive, 2,125 bases, none failed). `regress.py check` (full) against the revision before the change, whose chain was built by the same compiler under the override: PASS, no MSL changed, 60.0 fps in both, no new red line ([game note](../dm/games/01002DA013484000/README.md#mac-routes)).

Not verified: the first CI run on Xcode 27.3 (its Toolchain step must print 32023.928); other NVN games, of which this Mac has no build, so their `validated.tsv` rows stay on the old chain; an iOS device run; other GPUs at run time; Vulkan and OpenGL games, whose compilers the lock does not pin. The workarounds for 32023.922's GPU-compiler defects stay, untested against 32023.928.
