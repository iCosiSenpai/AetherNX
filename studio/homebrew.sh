#!/bin/bash
# Writes the Homebrew cask of the published release VERSION into a checkout of iCosiSenpai/homebrew-tap (docs/release-tools.md, Homebrew).
#
#   studio/homebrew.sh <checkout of the tap>
#
# The digest is the published SHA256SUMS', so the release comes first. Nothing is committed or pushed.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd -P)"
tap="${1:?give the checkout of iCosiSenpai/homebrew-tap}"
[ -e "$tap/.git" ] || { echo "[RED] $tap is not a git checkout" >&2; exit 1; }
version="$(tr -d '[:space:]' < "$root/VERSION")"
sums="$(curl -fsSL "https://github.com/iCosiSenpai/AetherNX/releases/download/v$version/SHA256SUMS")" \
  || { echo "[RED] release v$version is not published, or has no SHA256SUMS" >&2; exit 1; }
sha="$(awk -v f="AetherNX-$version.dmg" '$2 == f { print $1 }' <<< "$sums")"
[[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "[RED] SHA256SUMS of v$version names no AetherNX-$version.dmg" >&2; exit 1; }

mkdir -p "$tap/Casks"
cat > "$tap/Casks/aethernx.rb" <<RUBY
cask "aethernx" do
  version "$version"
  sha256 "$sha"

  url "https://github.com/iCosiSenpai/AetherNX/releases/download/v#{version}/AetherNX-#{version}.dmg"
  name "AetherNX"
  desc "Makes native apps of your own Switch games"
  homepage "https://github.com/iCosiSenpai/AetherNX"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: ">= :tahoe"

  app "AetherNX.app"

  uninstall quit: "io.github.icosisenpai.aethernx"

  # Never the games' saves: ~/Library/Application Support/AetherNX stays
  zap trash: [
    "~/Library/Caches/io.github.icosisenpai.aethernx",
    "~/Library/HTTPStorages/io.github.icosisenpai.aethernx",
    "~/Library/Preferences/io.github.icosisenpai.aethernx.plist",
    "~/Library/Saved Application State/io.github.icosisenpai.aethernx.savedState",
  ]
end
RUBY
echo "Wrote $tap/Casks/aethernx.rb for $version"
