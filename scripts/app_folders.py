"""The Mac's folders of AetherNX's games: ~/Library/Application Support/AetherNX (saves, env.txt), ~/Library/Logs/AetherNX and ~/Pictures/AetherNX (screenshots).

They were named HorizonNative until AetherNX 2.5. `adopt` gives each one its name and leaves a link under the old one, so the game apps built before, which know only
that name, keep finding their saves. The game apps' launcher (dm/mac/launcher.c) and Studio (AppFolders.swift) have the same rule: whichever starts first does it."""
import os
import sys
from pathlib import Path

NAME, OLD = 'AetherNX', 'HorizonNative'
PLACES = ('Library/Application Support', 'Library/Logs', 'Pictures')


def adopt(home=None):
    """Never over a file, never a deletion of one: where both folders hold the same game's, both stay as they are"""
    for place in PLACES:
        base = Path(home or Path.home()) / place
        old, new = base / OLD, base / NAME
        try:
            if old.is_symlink() or not old.is_dir(): continue
            if os.path.lexists(new):
                for entry in sorted(old.iterdir()):
                    if not os.path.lexists(new / entry.name): entry.rename(new / entry.name)
                (old / '.DS_Store').unlink(missing_ok=True)
                stay = sorted(e.name for e in old.iterdir())
                if stay:   # said, never decided here: which of two saves to keep is the player's choice
                    print(f'[RED] {old} and {new} both hold {", ".join(stay)}: AetherNX uses the second; the first stays as it is', file=sys.stderr)
                    continue
                old.rmdir()
            else: old.rename(new)
            old.symlink_to(NAME)
        except OSError: continue
