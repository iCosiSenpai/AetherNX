#!/bin/bash
# Copy a game's files to its iPhone app's Documents/romfs.img; resources.env also replaces Documents/aoc with the build's DLC set (see docs/development.md, Quick reinstalls).
# The files go as one RomFS image (dm/tools/romfs_image.py), packed next to the RomFS folder on first use: one file copies at full speed, where a folder of a few hundred
# thousand files ran the phone's file service out of open files (Tears of the Kingdom: 304,000). main.m only takes a complete image, so a copy cut off halfway is never used.
# Usage: push_romfs.sh <device UDID> <bundle ID> <game>_build/xcode/Gen/resources.env [--repack]
#    or: push_romfs.sh <device UDID> <bundle ID> <RomFS.img>   (the image build_ipa_from_nsp.py --romfs separate prints: <game>_build/extract/<version>/RomFS.img)
# A build made with DM_COPY_ROMFS=NO carries the identity of its image (romfs.id); the app uses only a Documents/romfs.img with that identity, so push again whenever the game or its version changed.
# Run it while the app (any build with that bundle ID) is installed. Rerun after a failure, before launching the game. A direct image push leaves DLC unchanged.
# The whole body is one { …; exit; } block: bash reads a script while it runs it, and a copy of an hour (a large image over Wi-Fi) outlasts an engine update that rewrites
# this file; read whole first, the run is the one that started (a rewrite mid-copy gave "syntax error near unexpected token `fi'" after the copy, and exit 0).
{
set -eu
[ "$#" = 3 ] || { [ "$#" = 4 ] && [ "$4" = --repack ]; } || { echo "usage: $0 <device UDID> <bundle ID> <resources.env> [--repack]" >&2; exit 1; }
dev=$1 id=$2 sync_aoc=0
# PUSH_FOLDER=<folder in the app's container>: a game inside AetherNX Companion has a folder of its own, Documents/Games/<title ID> (scripts/game_module.py); a game's own app, Documents
docs=${PUSH_FOLDER:-Documents}
DM_RESOURCE_ROMFS= DM_RESOURCE_MARKER= DM_RESOURCE_AOC=
# A resources.env is read as data (read_resources.py: DM_RESOURCE_ names, one value each), never run as shell
case "$3" in *.env) sync_aoc=1
                    while IFS= read -r -d '' k && IFS= read -r -d '' v; do printf -v "$k" '%s' "$v"; done < <(python3 -I "$(dirname "$0")/../dm/ios/tools/read_resources.py" "$3" || echo "[RED] cannot read $3" >&2)
                    [ -n "$DM_RESOURCE_ROMFS" ] || { echo "no DM_RESOURCE_ROMFS in $3" >&2; exit 1; };;
             *) DM_RESOURCE_ROMFS=$3;; esac
if [ "$sync_aoc" = 1 ] && [ -n "$DM_RESOURCE_AOC" ] && [ ! -d "$DM_RESOURCE_AOC" ]; then
    echo "[RED] Add-on content unavailable: $DM_RESOURCE_AOC" >&2; exit 1
fi
if [ -f "$DM_RESOURCE_ROMFS" ]; then img=$DM_RESOURCE_ROMFS
else
    img=${DM_RESOURCE_ROMFS%/}.img
    repack=${4:-}; set -- "$DM_RESOURCE_ROMFS" "$img"
    [ "$repack" = --repack ] || set -- --reuse "$@"
    python3 -I "$(dirname "$0")/../dm/tools/romfs_image.py" "$@"
fi
python3 -I "$(dirname "$0")/../dm/tools/romfs.py" "$img" "${DM_RESOURCE_MARKER:-}"
ident=$(python3 -I "$(dirname "$0")/../dm/tools/romfs_image.py" --identity "$img")
echo "identity: $ident"
# Documents/romfs.img.id holds the identity of the image after its last complete copy: when it is this image's (and, over AFC, the image on the device has its
# size), the copy is skipped, so installing the app again (an engine update, a setting) moves only the app. ROMFS_PUSH_FORCE=1 copies all the same.
# afcclient's get refuses to overwrite a file without -f, and $have is one mktemp already made: without -f the check never matched and every push copied the image again.
have=$(mktemp "${TMPDIR:-/tmp}/romfs-id.XXXXXX"); idfile=$(mktemp "${TMPDIR:-/tmp}/romfs-id.XXXXXX"); trap 'rm -f "$have" "$idfile"' EXIT
printf '%s' "$ident" > "$idfile"
# The image goes over AFC (house_arrest, the channel of Finder's file sharing; libimobiledevice's afcclient), which streams it. devicectl's copy has the Mac's CoreDeviceService read
# the whole file into its own memory: a 26 GB image filled a 16 GB Mac's swap, macOS asked to quit applications and killed the service ("The connection was interrupted";
# docs/reference/packing.md). AFC writes Documents/romfs.img.part, which main.m never takes, and renames it once the device holds all of it: afcclient exits 0 even when a
# command fails, so the size on the device decides. ROMFS_PUSH_VIA=afc / devicectl chooses (default: afc when afcclient is installed).
size=$(stat -f %z "$img")
via=${ROMFS_PUSH_VIA:-auto}
if [ "$via" = auto ]; then if command -v afcclient > /dev/null; then via=afc; else via=devicectl; fi; fi
if [ "$via" = afc ]; then
    # A device on the network only (Wi-Fi sync): idevice_id -n lists it and afcclient reaches it with -n, at about 8 MB/s against 30 over USB (an iPhone 17 Pro Max
    # on Wi-Fi 6E: 256 MB in 33 s). Slow once, for a large image; a later push of the same image copies nothing. ROMFS_PUSH_NETWORK=1 / 0 decides instead
    net=${ROMFS_PUSH_NETWORK:-}
    if [ -z "$net" ]; then net=0; if command -v idevice_id > /dev/null && ! idevice_id -l 2> /dev/null | grep -qx "$dev" && idevice_id -n 2> /dev/null | grep -qx "$dev"; then net=1; fi; fi
    afc() { if [ "$net" = 1 ]; then afcclient -u "$dev" --container "$id" -n -- "$@"; else afcclient -u "$dev" --container "$id" -- "$@"; fi; }
    remote_size() { afc info "$1" 2> /dev/null | sed -n 's/^ *"st_size": *\([0-9][0-9]*\).*/\1/p'; }
    remote_type() { afc info "$1" 2> /dev/null | sed -n 's/^ *"st_ifmt": *"\([A-Z_]*\)".*/\1/p'; }
    # afcclient finds a device only by its UDID, over USB (devicectl also takes its own identifier or the device's name, and Wi-Fi): check that it opens the app's
    # Documents before copying, so a wrong ID or a Wi-Fi-only device is named as such instead of ending as an incomplete copy.
    [ "$(remote_type /$docs)" = S_IFDIR ] || { echo "[RED] afcclient cannot open Documents of $id on device $dev: it needs the device's UDID (idevice_id -l lists the connected ones, idevice_id -n those on the network; devicectl's identifier and the device's name do not work) and the app installed. ROMFS_PUSH_VIA=devicectl copies through devicectl instead" >&2; exit 1; }
    if [ "${ROMFS_PUSH_FORCE:-}" != 1 ] && [ "$(remote_size /$docs/romfs.img)" = "$size" ] && afc get -f /$docs/romfs.img.id "$have" > /dev/null 2>&1 && [ "$(cat "$have")" = "$ident" ]; then
        echo "the device already has this image ($((size >> 20)) MB): not copied again"
        copied=0
    else
    copied=1
    afc rm /$docs/romfs.img.id > /dev/null 2>&1 || true
    if [ "$net" = 1 ]; then echo "copying $((size >> 20)) MB over AFC on the network (about 8 MB/s: $((size / 8000000 / 60 + 1)) minutes; a cable is about four times faster)"
    else echo "copying $((size >> 20)) MB over AFC (about 30 MB/s over USB)"; fi
    # afcclient's put -f writes over a file without truncating it (6 bytes over 25 left 25): the .part of a copy cut off before, longer than this image, would keep its
    # tail, and the size check below would call every copy incomplete; so it goes first
    afc rm /$docs/romfs.img.part > /dev/null 2>&1 || true
    afc put -f "$img" /$docs/romfs.img.part
    got=$(remote_size /$docs/romfs.img.part)
    [ "$got" = "$size" ] || { echo "[RED] the copy is incomplete: $docs/romfs.img.part holds ${got:-nothing} of $size bytes (a full device, or the cable); $docs/romfs.img is unchanged. Run this again" >&2; exit 1; }
    afc rm /$docs/romfs.img > /dev/null 2>&1 || true
    afc mv /$docs/romfs.img.part /$docs/romfs.img
    got=$(remote_size /$docs/romfs.img)
    [ "$got" = "$size" ] || { echo "[RED] $docs/romfs.img.part was not renamed to romfs.img (romfs.img holds ${got:-nothing} of $size bytes). Run this again" >&2; exit 1; }
    afc put -f "$idfile" /$docs/romfs.img.id > /dev/null 2>&1 || true
    fi
elif [ "$via" = devicectl ]; then
    mem=$(sysctl -n hw.memsize)
    if [ -z "${ROMFS_PUSH_VIA:-}" ] && [ "$size" -gt $((mem / 2)) ]; then
        echo "[RED] the image ($((size >> 20)) MB) is larger than half this Mac's memory ($((mem >> 20)) MB): devicectl copies it through memory and can fill the swap. Install afcclient (brew install libimobiledevice) and run this again, or set ROMFS_PUSH_VIA=devicectl to copy it anyway" >&2
        exit 1
    fi
    if [ "${ROMFS_PUSH_FORCE:-}" != 1 ] && xcrun devicectl device copy from --device "$dev" --domain-type appDataContainer --domain-identifier "$id" --source $docs/romfs.img.id --destination "$have" -q > /dev/null 2>&1 && [ "$(cat "$have")" = "$ident" ]; then
        echo "the device already has this image ($((size >> 20)) MB): not copied again"
    else
        xcrun devicectl device copy to --device "$dev" --domain-type appDataContainer --domain-identifier "$id" --source "$img" --destination $docs/romfs.img -q
        xcrun devicectl device copy to --device "$dev" --domain-type appDataContainer --domain-identifier "$id" --source "$idfile" --destination $docs/romfs.img.id -q || true
    fi
else echo "ROMFS_PUSH_VIA is afc or devicectl, not $via" >&2; exit 1; fi
# Add-on content (DLC): <index>.img files or legacy <index>/ trees. resources.env describes the complete DLC set, so Documents/aoc is replaced, not merged (a merge would keep
# removed DLC that the host still reports owned). An empty set leaves an empty Documents/aoc, which also takes precedence over bundled DLC at startup. Over AFC only: devicectl's
# --remove-existing-content true, given Documents/aoc, empties the app's whole data container, saves included, and then fails with "Failed to retrieve the file node for
# Documents/aoc" (CoreDevice 651.32; docs/reference/packing.md), so devicectl never syncs DLC here.
if [ "$sync_aoc" = 1 ]; then
    if [ "$via" = afc ]; then
        if [ -n "$(remote_type /$docs/aoc)" ]; then afc rm -rf /$docs/aoc < /dev/null > /dev/null; fi
        [ -z "$(remote_type /$docs/aoc)" ] || { echo "[RED] the old $docs/aoc could not be removed; the DLC on the phone is unchanged. Run this again" >&2; exit 1; }
        afc mkdir /$docs/aoc
        missing=
        if [ -n "$DM_RESOURCE_AOC" ]; then
            for f in "$DM_RESOURCE_AOC"/*; do
                [ -e "$f" ] || continue
                n=$(basename "$f"); afc put -r -f "$f" "/$docs/aoc/$n" > /dev/null
                [ -n "$(remote_type "/$docs/aoc/$n")" ] || missing="$missing $n"
            done
        fi
        [ "$(remote_type /$docs/aoc)" = S_IFDIR ] && [ -z "$missing" ] || { echo "[RED] the DLC did not all reach $docs/aoc (missing:${missing:- the folder}). Run this again" >&2; exit 1; }
        echo "DLC on the phone: $id"
    elif [ -n "$DM_RESOURCE_AOC" ]; then
        echo "[RED] the DLC was not copied: devicectl's --remove-existing-content empties the whole app container, saves included, so it needs afcclient (brew install libimobiledevice). The game files were copied" >&2
        exit 1
    else echo "no DLC in this build; $docs/aoc left as it is (afcclient would empty it)"; fi
fi
echo "game files on the phone: $id"
exit
}
