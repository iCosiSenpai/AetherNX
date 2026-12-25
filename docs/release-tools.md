# Release translator identity

The shipped translator contains no personal source-machine paths or debug symbols. `dmsh_xlate.csproj` disables Release debug symbols and the translator's source-revision suffix. Keep all required license notices when rebuilding its vendored dependencies.

## Rebuild

Use the supported .NET 10 SDK and a scratch directory outside the repository. For example:

```sh
dotnet publish dm/gfx/tools/dmsh_xlate/dmsh_xlate.csproj \
  -c Release --self-contained false -p:UseAppHost=false \
  -p:IncludeSourceRevisionInInformationalVersion=false \
  -p:EnableSourceControlManagerQueries=false \
  --artifacts-path /tmp/aethernx-xlate-artifacts \
  -o /tmp/aethernx-xlate-publish
```

The existing universal `dmsh_xlate` apphost is kept. Replace only `dmsh_xlate.dll`, `Ryujinx.Graphics.Shader.dll` and `Ryujinx.Common.dll` with the rebuilt versions when the dependency graph is unchanged. Do not distribute a stale `dmsh_xlate.pdb`. Dependency updates require reviewing the full publish output and dependency manifest together.

Update `dm/gfx/tools/dmsh_chain.lock` with `tool_lock.py --update-lock`, regenerate `dm/gfx/nvn/dmsh_chain.h` with `dmsh_chain.py --header`, and run `tool_lock.py --check-tools`. Compare synthetic shader output with the prior translator and run the affected compiler tests before publishing.

Every changed chain requires rebuilding the affected game's shader libraries and the host together. An artifact cleanup is not permission to keep using an old cache under a new chain identifier. See [AGENTS.md](../AGENTS.md) and the [validation record](validation.md).

## Synthetic compiler and GPU checks

```sh
make -C dm/gfx/tests GAME=010015100B514000 -j2 t_geometry t_geometry_primitive_id
DMSH_TEST_XLATE="$PWD/dm/gfx/tools/dmsh_xlate_bin/dmsh_xlate" \
DM_TEST_GEOMETRY="$PWD/dm/gfx/tests/t_geometry" \
DM_TEST_GEOMETRY_PRIMITIVE_ID="$PWD/dm/gfx/tests/t_geometry_primitive_id" \
DMSH_TEST_METAL=1 DMSH_TEST_GPU=1 DMSH_TEST_METAL_SDKS=macosx,iphoneos \
python3 -m unittest -q dm/tools/tests/test_image_atomic_bounds.py dm/gfx/tests/test_dmsh_geometry.py
```

## Homebrew

`brew install --cask icosisenpai/tap/aethernx` is the installation the README recommends. The cask is in [iCosiSenpai/homebrew-tap](https://github.com/iCosiSenpai/homebrew-tap), `Casks/aethernx.rb`: it downloads the release's disk image and checks its SHA-256. After a release is published, `studio/homebrew.sh <checkout of the tap>` writes the cask for `VERSION`, with the digest of the published `SHA256SUMS`; then commit and push the tap. The app updates itself, so the cask says `auto_updates true`; `brew upgrade` leaves it alone unless asked with `--greedy`. The cask never lists the games' saves (`~/Library/Application Support/AetherNX`) among what `--zap` removes.

## What's New and the settings ledger

Every release has a **What's New** entry, written with the release: a `WhatsNewRelease(version: "x.y.z", …)` in `studio/Sources/State/WhatsNewCatalog.swift` (AetherNX Studio) and in `companion/Sources/App/WhatsNew/WhatsNew.swift` (AetherNX Companion, `CompanionWhatsNewRelease`). It holds the release's highlights, each with the Settings page that opens its feature, and the settings the release touched. Each of those settings has its real control, the one Settings draws (`studio/Sources/UI/WhatsNew/WhatsNewControls.swift`), so it keeps the same key and side effect.

- **When it shows.** After an update, once per new version and for each version skipped, newest first, when the window is free: no setup, sheet, alert, job, game or engine update on screen. A first run records the version as seen and shows nothing. The same version and a downgrade show nothing. A Mac with no record of a version, but a finished setup, is treated as coming from 2.1.0. Help › What's New in AetherNX and Settings › Updates open the release of the build at any time.
- **The first-run setup never comes back for an update.** It runs once; Help › Setup Assistant… runs it again without erasing anything.
- **The ledger.** `studio/settings_ledger.tsv` lists every defaults key (`UserDefaults`, `@AppStorage`, `forKey:`) of the sources, with the release that introduced it, the release that last changed what it means, the setting it is reviewed as in What's New (`shown`), or the reason it is not (`reason`). A row changed in the release being built needs one of the two.
- **The checks.** `studio/tests/test_settings_ledger.py` reads the sources and the ledger only (no git history, so it runs in CI's shallow clone). It fails when a key is missing from the ledger, when a row changed in VERSION is neither reviewed nor explained, when VERSION has no entry, or when a shown setting is not in its entry. `studio/release.sh` refuses a VERSION without an entry. To check the next version before raising VERSION: `AETHERNX_TEST_VERSION=2.2.0 python3 studio/tests/test_settings_ledger.py`.
- **Release notes.** build.sh copies `CHANGELOG.md` into the app, and What's New reads a version's section from it; the GitHub release page is linked beside it.
