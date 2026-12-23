#!/bin/bash
# Builds AetherNX Studio into build/AetherNX.app.
#   studio/build.sh                      ad-hoc signed, for this Mac
#   studio/build.sh --sign "<identity>"  signed for distribution (hardened runtime, secure timestamp)
set -euo pipefail

studio="$(cd "$(dirname "$0")" && pwd -P)"
root="$(cd "$studio/.." && pwd -P)"
version="$(tr -d '[:space:]' < "$root/VERSION")"
build_number="$(git -C "$root" rev-list --count HEAD 2>/dev/null || echo 1)"
identity=""
case "${1:-}" in
  "") ;;
  --sign) identity="${2:?--sign needs an identity}"; [ "$#" -eq 2 ] || { echo "usage: studio/build.sh [--sign \"<identity>\"]" >&2; exit 2; } ;;
  *) echo "usage: studio/build.sh [--sign \"<identity>\"]   (not: $*)" >&2; exit 2 ;;   # a mistyped --sign must not make an ad-hoc build that looks like a signed one
esac

# The app is made beside its final place and moved there once it is whole and signed: a compile that fails leaves the app that was there, not a folder with no program in it
final="$root/build/AetherNX.app"
mkdir -p "$root/build"
staging="$(mktemp -d "$root/build/.AetherNX-building.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/AetherNX.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

sed -e "s/@VERSION@/$version/" -e "s/@BUILD@/$build_number/" "$studio/Info.plist" > "$app/Contents/Info.plist"
cp "$root/assets/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp "$root/CHANGELOG.md" "$app/Contents/Resources/CHANGELOG.md"   # What's New shows a version's notes from it
for item in "$studio/Resources"/*; do
  case "$item" in *.lproj) ;; *) cp -R "$item" "$app/Contents/Resources/" ;; esac
done
# The string tables of the languages the app ships (Info.plist's CFBundleLocalizations): a draft language's folder stays out until it is listed there
# (dm/tools/l10n_check.py). Each language folder takes the app's own tables and the engine's messages by code (dm/i18n: docs/frontends.md, Messages in
# the player's language)
languages="$(plutil -extract CFBundleLocalizations json -o - "$studio/Info.plist" | tr -d '[]"' | tr ',' ' ')"
for language in $languages; do
  mkdir -p "$app/Contents/Resources/$language.lproj"
  for tables in "$studio/Resources/$language.lproj" "$root/dm/i18n/$language.lproj"; do
    [ -d "$tables" ] && cp "$tables"/* "$app/Contents/Resources/$language.lproj/"
  done
done

# The app's sources, in every subfolder of Sources (sorted, so a build does not depend on the file system's order)
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$studio/Sources" -name '*.swift' -type f | LC_ALL=C sort)

echo "Compiling AetherNX Studio ${version}..."
xcrun swiftc \
  -O -parse-as-library -swift-version 5 \
  -target arm64-apple-macos26.0 \
  -module-name AetherNXStudio \
  "${sources[@]}" "$root/dm/ios/Sources/CloudFolders.swift" \
  "$root/companion/Sources/Core/LinkWire.swift" "$root/companion/Sources/Core/LinkTransport.swift" "$root/companion/Sources/Core/ToolText.swift" "$root/companion/Sources/Core/WhatsNewPolicy.swift" \
  "$root/dm/ios/Sources/Nextendo.swift" \
  -o "$app/Contents/MacOS/AetherNX"

if [ -n "$identity" ]; then
  codesign --force --options runtime --timestamp --sign "$identity" "$app"
else
  codesign --force --sign - "$app"
fi
rm -rf "$final"
mv "$app" "$final"
echo "Built $final"
