#!/bin/bash
# Pictures of AetherNX Studio's windows (studio/tools/snapshots.swift) with a synthetic library, into the folder given:
#   studio/tools/snapshots.sh <output folder> <scan JSON> [width height]…
# <scan JSON> is the output of `./aethernx scan --json` over fictional games (no game data). The pictures shown are the ones stored under
# SNAPSHOT_HOME (default: a new empty folder), used as the program's home folder, so it never reads this Mac's own artwork, library or saves.
# SNAPSHOT_FIXTURE, SNAPSHOT_THEMES, SNAPSHOT_ROUTES (settings: one picture per pane), SNAPSHOT_PANES, SNAPSHOT_LIBRARY_FOLDERS, SNAPSHOT_SCALE
# and SNAPSHOT_SHEETS: see snapshots.swift. SNAPSHOT_TABLES names a folder of extra <language>.lproj string tables put beside the program
# (a language in the works, or a pseudo-language of long words to check the layouts at 960 × 640); SNAPSHOT_LANGUAGE picks the language.
# SNAPSHOT_TOOL=ambient_frames draws the themes' ambient light over time instead (ambient_frames.swift).
set -euo pipefail
studio="$(cd "$(dirname "$0")/.." && pwd -P)"
root="$(cd "$studio/.." && pwd -P)"
out="${1:?output folder}"; scan="${2:?scan JSON}"; shift 2
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
home="${SNAPSHOT_HOME:-$work/home}"; mkdir -p "$home"
target=arm64-apple-macos26.0
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$studio/Sources" -name '*.swift' -type f | LC_ALL=C sort)
xcrun swiftc -emit-library -enable-testing -parse-as-library -swift-version 5 -target "$target" -module-name AetherNXStudio -emit-module \
  -emit-module-path "$work/AetherNXStudio.swiftmodule" "${sources[@]}" "$root/dm/ios/Sources/CloudFolders.swift" \
  "$root/companion/Sources/Core/LinkWire.swift" "$root/companion/Sources/Core/LinkTransport.swift" "$root/companion/Sources/Core/ToolText.swift" "$root/companion/Sources/Core/WhatsNewPolicy.swift" "$root/dm/ios/Sources/Nextendo.swift" -o "$work/libAetherNXStudio.dylib"
xcrun swiftc -swift-version 5 -target "$target" -I "$work" -L "$work" -lAetherNXStudio -Xlinker -rpath -Xlinker "$work" \
  "$studio/tools/${SNAPSHOT_TOOL:-snapshots}.swift" -o "$work/snapshots"
cp -R "$studio/Resources/"*.lproj "$work/"   # the app's string tables, beside the program: SNAPSHOT_LANGUAGE=it draws it in Italian
if [ -n "${SNAPSHOT_TABLES:-}" ]; then cp -R "$SNAPSHOT_TABLES"/*.lproj "$work/"; fi
AETHERNX_ROOT="$root" CFFIXED_USER_HOME="$home" "$work/snapshots" "$out" "$scan" "$@" -AppleLanguages "(${SNAPSHOT_LANGUAGE:-en})" -AppleLocale "${SNAPSHOT_LOCALE:-en_US}"
