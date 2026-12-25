#!/usr/bin/env python3
"""AetherNX command-line tool (run through ./aethernx).

  scan [folders...] [--json]          list the games in your library folders
  unpack <archive|folder> [--out DIR] extract .zip / .rar / .7z / .tar archives of game packages
  build <game folder> [--target T]    build a game: mac (default), ios, ios-slim or xcode; other options go to build_ipa_from_nsp.py
                                      (--engine nxkit: a Mac app with an installed nxkit, docs/engines.md)
  engines [--json]                    the engines a game can be built with; engines install|verify nxkit, engines link <variant> (scripts/engine_adapters.py)
  devices [--json]                    the iPhones and iPads paired with this Mac, and the Apple teams it can sign with
  install <game folder> [--device D]  build a game, sign it with your Apple team and install it on a paired iPhone or iPad
  move-build <game folder> [--to DIR | --here]  move a game's build folder and Mac apps to the builds folder ($AETHERNX_BUILDS), or back beside the game
  gather <folders|packages> [--into DIR]  put each game's base, updates and DLC together, one folder per game in a library folder (--copy, --dry-run)
  companion status|install|ipa        AetherNX Companion on an iPhone or iPad (scripts/companion_install.py, docs/companion.md)
  decomp-init <game folder>           function and symbol tables of an extracted game, with a C++ starter project
  lift <game folder>                  translate an extracted module to C with nxrt (vendor/nxrt)
  compatibility <folder|title ID>     what is known of a game: who recorded it running, with which version, engine and device (scripts/compatibility.py)
  diagnose [folder|title ID]          why its last build or run failed, in plain words, and what to do (scripts/diagnosis.py)
  report <game folder|title ID>       a zip for a bug report: logs, versions and settings, never game data (scripts/bug_report.py)
  setup [--tools]                     create .venv and install the Python packages the build needs
  doctor [--json]                     check the tools and files a build needs
  studio [--rebuild]                  build (once) and open AetherNX Studio
  version

The build itself is scripts/build_ipa_from_nsp.py; this tool only finds games, prepares folders and starts it.
"""
import argparse
import contextlib
import ctypes
import datetime
import errno
import filecmp
import json
import os
import platform
import plistlib
import re
import shlex
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unicodedata
import zipfile
from pathlib import Path
from xml.parsers.expat import ExpatError

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / 'scripts'), str(ROOT / 'dm' / 'tools'), str(ROOT / 'dm' / 'games')]
import messages   # dm/tools: a message's code and arguments beside its English text (docs/frontends.md, Messages in the player's language)
from tool_messages import T   # this tool's messages, by code
import app_folders   # the games' folders on this Mac, under their name
import compatibility   # what is known of a game's version, and what this Mac has of it
import diagnosis   # why a build or a run failed: the rules and their evidence
import engine_adapters   # other engines: their records, nxkit's install and build, the scan's capabilities (small, standard library only)
import proc_group   # a tool in a process group of its own, stopped whole (dm/tools)

VERSION = (ROOT / 'VERSION').read_text().strip() if (ROOT / 'VERSION').is_file() else '0.0.0'
PACKAGE_SUFFIXES = ('.nsp', '.xci', '.nsz', '.xcz')
ARCHIVE_SUFFIXES = ('.zip', '.rar', '.7z', '.tar', '.tar.gz', '.tgz', '.tar.xz', '.txz', '.tar.zst', '.001')
TARGETS = {
    'mac': ['--platform', 'mac-app'],
    'ios': ['--platform', 'ios'],
    'ios-slim': ['--platform', 'ios', '--romfs', 'separate', '--keep-extracted'],   # the image stays for the one-time copy to the phone (the build refuses --romfs separate without it)
    'xcode': ['--prepare-xcode', '--keep-extracted'],
}
NEEDS_PYTHON_312 = ('scan', 'unpack', 'build', 'install', 'move-build', 'gather', 'decomp-init', 'lift', 'engines')
ALIASES = {'build-mac': 'mac', 'build-ios': 'ios', 'build-ios-slim': 'ios-slim', 'prepare-xcode': 'xcode'}
GAME_SUPPORT = Path.home() / 'Library' / 'Application Support' / 'AetherNX'
GAME_LOGS = Path.home() / 'Library' / 'Logs' / 'AetherNX'


class CliError(Exception):
    said = False   # whether a --progress json command wrote it as its last say already


def cli_text(e):
    """An exception's text, as its Message when it was raised with one (a code and arguments for a front end beside the English)"""
    return e.args[0] if len(e.args) == 1 and isinstance(e.args[0], str) else str(e)


def builder():   # the packing script, imported only by the commands that read game packages (it is large)
    import build_ipa_from_nsp
    return build_ipa_from_nsp


def default_library():
    env = os.environ.get('AETHERNX_LIBRARY')
    if env: return [Path(p).expanduser() for p in env.split(':') if p]
    home = Path.home() / 'Games'
    return [home] if home.is_dir() else []


def default_keys():
    env = os.environ.get('AETHERNX_KEYS')
    if env: return Path(env).expanduser()
    p = Path.home() / '.switch' / 'prod.keys'
    return p if p.is_file() else None


def keys_given(args):   # the prod.keys -k names, or None: then the scan and the build take default_keys() ($AETHERNX_KEYS, else ~/.switch/prod.keys)
    return Path(args.keys).expanduser() if getattr(args, 'keys', None) else None


def size_of(p):
    try: return p.stat().st_size if p.is_file() else sum(f.stat().st_size for f in p.rglob('*') if f.is_file())
    except OSError: return 0


def file_entry(p):
    return {'name': p.name, 'path': str(p), 'size': size_of(p)}


# ---- files: identity and renames that replace nothing ----

def same_place(a, b):   # whether two paths name the same file or folder on disk (another letter case, the data volume's own path, a hard link)
    try: return os.path.samefile(a, b)
    except OSError: return False


def without_doubles(names):
    """names (one folder's) without the "._x" beside each x: where a disk without extended attributes of its own (exFAT, FAT, some shares) keeps x's. macOS makes, moves
    and removes it with x, so it is no file of the player's or of a build"""
    have = set(names)
    return [n for n in names if not (n.startswith('._') and n[2:] in have)]


def name_key(path):   # a path as a case-insensitive disk compares names: Unicode composed the same way, letter case ignored
    return unicodedata.normalize('NFC', str(path)).casefold()


_LIBC = ctypes.CDLL(None, use_errno=True) if sys.platform == 'darwin' else None
RENAME_EXCL = 0x00000004   # renamex_np: fail with EEXIST rather than replace what is at the new name


def rename_no_replace(src, dst):
    """src renamed to dst, never over a file or folder at dst (FileExistsError): in one step where the disk can (renamex_np with RENAME_EXCL, APFS and HFS+), else
    checked just before the rename. Another disk is EXDEV, as for os.rename"""
    fn = getattr(_LIBC, 'renamex_np', None) if _LIBC is not None else None
    if fn is not None:
        fn.argtypes, fn.restype = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint], ctypes.c_int
        if fn(os.fsencode(str(src)), os.fsencode(str(dst)), RENAME_EXCL) == 0: return
        e = ctypes.get_errno()
        if e == errno.EEXIST: raise FileExistsError(e, os.strerror(e), str(dst))
        if e not in (errno.ENOTSUP, errno.EOPNOTSUPP, errno.EINVAL, errno.ENOSYS): raise OSError(e, os.strerror(e), str(src))
    if os.path.lexists(dst): raise FileExistsError(errno.EEXIST, os.strerror(errno.EEXIST), str(dst))
    os.rename(src, dst)


@contextlib.contextmanager
def signals_held():   # SIGTERM, SIGHUP and SIGINT ignored while a cleanup runs: a second stop must not cut short the removal of what the first one left
    old = {s: signal.signal(s, signal.SIG_IGN) for s in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT)}
    try: yield
    finally:
        for s, h in old.items(): signal.signal(s, h)


# ---- scan ----

def is_archive(p):
    low = p.name.lower()
    if not low.endswith(ARCHIVE_SUFFIXES) or low.startswith('._'): return False   # "._Game.zip" is where an exFAT drive keeps the attributes of Game.zip
    part = re.search(r'\.part(\d+)\.rar$', low) or re.search(r'\.(\d{3})$', low)
    return not (part and int(part.group(1)) > 1) and not re.search(r'\.r\d{2}$', low)


def archive_stem(p):   # the folder unpack extracts an archive into: its name without the archive suffixes ("Game.part1.rar" → "Game")
    stem = re.sub(r'\.(tar\.(gz|xz|zst)|zip|rar|7z|tgz|txz|tar|001)$', '', p.name, flags=re.I)
    return re.sub(r'\.part\d+$', '', stem, flags=re.I).strip() or p.stem


def archives_in(folder, depth=0):
    out = []
    try: entries = sorted(folder.iterdir())
    except OSError: return out
    for p in entries:
        if p.name.startswith('.'): continue
        if p.is_dir() and not p.is_symlink() and depth < 2 and not p.name.endswith(('_build', '_survey', '.app')):
            out += archives_in(p, depth + 1)
        elif p.is_file() and is_archive(p):
            out.append(p)
    return out


def is_game_file(path):
    return not path.name.startswith('._') and path.suffix.lower() in (*PACKAGE_SUFFIXES, '.nup') and path.is_file()


def ipa_title(path):
    """The title ID an IPA was built from: DMTitleID in its app's Info.plist (dm/ios/project.yml writes it), or '' when it has none or cannot be read"""
    try:
        with zipfile.ZipFile(path) as z:
            name = next((n for n in z.namelist() if re.fullmatch(r'Payload/[^/]+\.app/Info\.plist', n)), None)
            info = plistlib.loads(z.read(name)) if name else None
    except (OSError, ValueError, zipfile.BadZipFile, ExpatError): return ''
    return str(info.get('DMTitleID', '')).upper() if isinstance(info, dict) else ''


def built_apps(folder, tid):
    """The Mac apps built from the game in folder: app bundles whose Info.plist names its title ID (DMTitleID, which dm/mac/pack_app.py writes). Any other app there (one
    downloaded into the same folder) is not the game's: Studio would open it with Play and the Danger Zone would remove it and its settings"""
    out = []
    for p in sorted(folder.glob('*.app')):
        try:
            with open(p / 'Contents' / 'Info.plist', 'rb') as f: info = plistlib.load(f)
        except (OSError, ValueError, ExpatError): continue   # no Info.plist, or a damaged one (plistlib.InvalidFileException is a ValueError)
        if isinstance(info, dict) and str(info.get('DMTitleID', '')).upper() == tid: out.append(str(p))
    return out


# ---- where builds live ----
# A game's build folder is <game folder>/<title ID>_build unless a builds folder is set (AETHERNX_BUILDS, Studio's Settings → Storage): there each game gets
# <builds folder>/<game folder's name>/<title ID>_build, and its Mac app is written beside it, so a drive or a network share holds what a build makes instead of the
# Mac. Where a game's build is goes into BUILD_POINTER in its folder whenever it is not beside the game, so the scan still finds it after the setting changed and
# says the build is on a disk that is not connected instead of building again from scratch on the Mac.
BUILD_POINTER = '.aethernx-build'


def builds_root():   # the builds folder, or None: beside each game
    v = os.environ.get('AETHERNX_BUILDS', '').strip()
    return Path(v).expanduser().absolute() if v else None


def safe_name(name):   # a folder name a network share or an exFAT drive takes too (they refuse : \ * ? " < > | that APFS allows)
    return re.sub(r'[\x00-\x1f/:\\*?"<>|]', '_', name).strip(' .') or 'game'


def volume_of(path):   # the mount point holding path: /Volumes/<name> for a drive or a share, / for the Mac's own disk
    parts = Path(path).absolute().parts
    return Path('/', parts[1], parts[2]) if len(parts) > 2 and parts[1] == 'Volumes' else Path('/')


def disk_name(path):   # the disk's name as Finder shows it: the Mac's own is the entry of /Volumes that leads to / (Macintosh HD), whose mount point has no name
    v = volume_of(path)
    if v.name: return v.name
    with contextlib.suppress(OSError):
        for d in sorted(Path('/Volumes').iterdir()):
            if d.is_symlink() and os.path.realpath(d) == '/': return d.name
    return '/'


def reachable(path):   # whether the disk that holds path is there: an unplugged drive or a share not connected leaves no mount at /Volumes/<name>
    v = volume_of(path)
    return v == Path('/') or os.path.ismount(v)


def pointer_target(folder):   # the absolute path BUILD_POINTER names, or None
    try: text = (folder / BUILD_POINTER).read_text(encoding='utf-8').strip()
    except (OSError, UnicodeDecodeError): return None
    p = Path(text) if text else None
    return p if p and p.is_absolute() else None


def recorded_work(folder, tid):
    """The build folder BUILD_POINTER names, when it is this game's (a folder named <title ID>_build: a pointer copied with a game folder, or written by anything
    else, can name any folder, which move-build would move and a removal would delete) and it exists or is on a disk that is not there now"""
    p = pointer_target(folder)
    if not p or name_key(p.name) != name_key(f'{tid}_build'): return None
    return p if p.exists() or not reachable(p) else None


def wanted_work(folder, tid, root=None):   # where a new build of the game goes: the builds folder's, else beside the game
    root = root or builds_root()
    return root / safe_name(folder.name) / f'{tid}_build' if root else folder / f'{tid}_build'


def work_folder(folder, tid):
    """The game's build folder: the recorded one, else the one beside the game when it is there, else where a new build goes. A build beside the game stays in
    use after a builds folder is set, until move-build moves it: changing the setting never makes a game build again from the start"""
    if (w := recorded_work(folder, tid)): return w
    here = folder / f'{tid}_build'
    return here if here.exists() else wanted_work(folder, tid)


def record_work(folder, tid, work):
    """BUILD_POINTER names the build folder when it is not beside the game, and goes away when it is. Written whole or not at all (on a full disk the record there stays).
    → None, or the error that kept it from being written"""
    pointer = folder / BUILD_POINTER
    tmp = pointer.with_name(f'{BUILD_POINTER}.{os.getpid()}.tmp')
    try:
        if work == folder / f'{tid}_build': pointer.unlink(missing_ok=True); return None
        tmp.write_text(f'{work}\n', encoding='utf-8')
        os.replace(tmp, pointer)
    except OSError as e:
        with contextlib.suppress(OSError): tmp.unlink()
        return e
    return None


def prepare_work(folder, tid, work):   # a build folder that is not beside the game: its disk must be there, and its folder made and recorded
    if work == folder / f'{tid}_build': return
    if not reachable(work): raise CliError(T('cli.build_disk_not_connected', folder=work, disk=disk_name(work)))
    try: work.parent.mkdir(parents=True, exist_ok=True)
    except OSError as e: raise CliError(T('cli.cannot_make_folder', folder=work.parent, reason=e.strerror)) from e
    record_work(folder, tid, work)


def package_contents(paths):
    """A keyless stand-in for the packing script's content-meta reader (package_reader, which needs prod.keys and builds nx_extract), enough to list a library: a package's
    title IDs from its tickets' names (an NSP or NSZ lists `<rights ID>.tik`, whose first 16 digits are the title ID), else from a [<title ID>] tag in its file name; its version
    from a [v<N>] tag, else 0. {path: [(type, title ID, version)]}, or {path: why} for one that tells neither. The build reads the content metas themselves"""
    out = {}
    for p in paths:
        tids = []
        try:
            with open(p, 'rb') as f:
                head = f.read(16)
                if len(head) == 16 and head[:4] == b'PFS0':
                    n, table = struct.unpack_from('<II', head, 4)
                    if n <= 4096 and table <= 1 << 20:
                        body = f.read(n * 24 + table); names = body[n * 24:]
                        for i in range(n if len(body) == n * 24 + table else 0):
                            at = struct.unpack_from('<I', body, i * 24 + 16)[0]
                            end = names.find(b'\0', at)
                            name = names[at:end if end >= 0 else len(names)].decode('ascii', 'replace')
                            if re.fullmatch(r'[0-9a-fA-F]{32}\.tik', name): tids.append(int(name[:16], 16))
        except OSError as e:
            out[p] = T('packages.cannot_read', reason=e.strerror); continue
        if not tids and (m := re.search(r'\[([0-9A-Fa-f]{16})\]', p.name)): tids.append(int(m[1], 16))
        if not tids: out[p] = T('packages.no_title_id'); continue
        m = version_tag(p)
        v = int(m[1]) if m else 0
        out[p] = [('Application' if t & 0xFFF == 0 else 'Patch' if t & 0xFFF == 0x800 else 'AddOnContent', t, v) for t in dict.fromkeys(tids)]
    # A cartridge dump (XCI / XCZ) has no ticket, and No-Intro names ("Game (USA, Europe) (En,Ja,...).xci") carry no title ID. Beside the update or DLC of one game it is
    # that game's base: the build reads its content meta with prod.keys and stops if it is not (Hyrule Warriors: Age of Calamity, an XCI and its v327680 update NSP)
    apps = {t & ~0xFFF if t & 0xFFF in (0, 0x800) else (t & ~0xFFF) - 0x1000 for m in out.values() if not isinstance(m, str) for _, t, _ in m}
    for p, m in out.items():
        if isinstance(m, str) and len(apps) == 1 and is_cartridge(p): out[p] = [('Application', next(iter(apps)), 0)]
    return out


def version_tag(path):   # the version a package's name gives: [v327680], else a bare v327680 (versions are 0 or multiples of 65536); None when it gives none
    return re.search(r'\[v(\d+)\]', path.name) or re.search(r'(?<![0-9A-Za-z])v(\d{5,}|0)(?![0-9])(?!\.\d)', path.name)


def keyed_contents(b, keys):
    """package_contents, and with the player's prod.keys the content metas, as the build reads them (package_reader: nx_extract --contents), of each package it
    cannot name (an NSP with no ticket and no [title ID] in its name, as a base game in standard crypto is) and of each update whose name gives no version (a
    ticketed update NSP without [v<N>]: else version 0, and the scan's version and recommendation would be the base game's). Without keys, or when they cannot
    open a package, an unnamed one keeps its keyless reason, with the keys' answer after it, and an update its keyless reading"""
    def contents_of(paths):
        out = package_contents(paths)
        unnamed = [p for p, m in out.items() if isinstance(m, str) and getattr(m, 'code', None) != 'packages.cannot_read']
        unversioned = [p for p, m in out.items() if not isinstance(m, str) and any(t == 'Patch' for t, _, _ in m) and not version_tag(p)]
        if not (unnamed or unversioned) or not keys or not Path(keys).is_file(): return out
        try:
            with b.package_reader(ROOT, str(keys), os.environ.copy()) as reader: read = reader.contents([*unnamed, *unversioned])
        except b.BuildError as e:
            first = (str(e).splitlines() or [type(e).__name__])[0]
            if isinstance(e.args[0] if e.args else None, messages.Message) and '\n' not in e.args[0]: first = e.args[0]
            for p in unnamed: out[p] = T('packages.with_keys', why=out[p], answer=first)
            return out
        for p in unnamed:
            m = read.get(p)
            out[p] = m if m and not isinstance(m, str) else T('packages.with_keys', why=out[p], answer=m or T('packages.no_content_meta'))
        for p in unversioned:
            if (m := read.get(p)) and not isinstance(m, str): out[p] = m   # what its content metas say; else its keyless reading stands
        return out
    return contents_of


def is_cartridge(path):   # an XCI / XCZ: the card header's magic at 0x100 (is_package in the packing script)
    try:
        with open(path, 'rb') as f: f.seek(0x100); return f.read(4) == b'HEAD'
    except OSError: return False


def device_install_record(work):
    """The last install of a game from this Mac: as an app of its own (xcode/) or inside AetherNX Companion (xcode-module/, scripts/game_module.py), the later one"""
    found = []
    for place in ('xcode', 'xcode-module'):
        try:
            with open(work / place / 'install.json') as f: rec = json.load(f)
        except (OSError, ValueError): continue
        if not isinstance(rec, dict): continue
        kept = {k: str(rec[k]) for k in ('team', 'bundle_id', 'device', 'device_name', 'installed') if isinstance(rec.get(k), str)}
        if kept: found.append({**kept, 'in_companion': place == 'xcode-module'})
    return max(found, key=lambda r: r.get('installed', '')) if found else None   # ISO 8601, UTC: the text's order is the time's


def nup_listing(b, path, fam, app):
    import nacp
    n, base = fam['nup'], fam['base']
    with n:
        updates, dlc = fam['updates'], fam['dlc']
        latest = updates[-1][1] if updates else base
        metadata = b.pack_nup.app_package(n).meta()
        metadata.update(latest.meta())
        control = metadata.get(b.pack_nup.T_NACP, b'')
        dlc_base = (n.aoc_base if n.aoc_base is not None else app + 0x1000) if dlc else 0   # pack_nup.scan's add-on content base ID, as pack_dlc names the images

        def package(k):
            return {'name': k.name, 'path': str(path), 'size': n.tree_bytes(k.root)}

        return {
            'container': file_entry(path),
            'build_input_size': n.tree_bytes(b.pack_nup.romfs_of(latest, base)),
            'base': package(base) if base else None,
            'updates': [dict(package(k), version=v) for v, k in updates],
            'dlc': [dict(package(k), title_id=f'{t:016X}', index=t - dlc_base) for t, _, k in dlc],
        }, nacp.name_from_bytes(control), nacp.version_data(control) or None


def scan_game(folder, keys=None):
    """One game folder as a dict, or None when the folder holds no game. Raises CliError with the reason when it holds an unreadable one. keys: the player's prod.keys
    (default: $AETHERNX_KEYS, else ~/.switch/prod.keys), used only for the packages that do not name their game by themselves"""
    keys = keys or default_keys()
    b = builder()
    import game as profiles
    notes = []
    b.say = lambda msg: notes.append(msg if isinstance(msg, messages.Message) else re.sub(r'^\[[0-9:]+\] ', '', msg))   # the packing script's messages, kept as the game's notes instead of printed
    archives = archives_in(folder)
    kind = 'packages'
    nup_fields, nup_name, display_version = {}, '', None
    try:
        if nup := b.nup_file(folder):
            app, fam = b.scan_nup(nup); kind = 'dump'
            nup_fields, nup_name, display_version = nup_listing(b, nup, fam, app)
        elif b.dump_folder(folder):
            app, fam = b.scan_dump(folder); kind = 'dump'
        elif b.package_files(folder):
            app, fam = b.scan_nsps(folder, keyed_contents(b, keys))   # without keys for what the packages tell by themselves; with the player's prod.keys for the rest
        elif invalid := b.files_with_suffix(folder, '.nup'):
            raise CliError(T('scan.nup_unreadable', files=[p.name for p in invalid]))
        elif archives:
            return {'id': str(folder), 'kind': 'archives', 'title_id': None, 'name': folder.name, 'folder': str(folder), 'profile': False,
                    'archives': [file_entry(p) for p in archives], 'notes': [T('scan.archived')],
                    'capabilities': engine_adapters.capabilities(None, 'archives', False)}
        else:
            return None
    except (b.BuildError, b.pack_nup.Error) as e:
        raise CliError(e.args[0] if e.args and isinstance(e.args[0], str) else str(e)) from e   # its Message, when the packing script gave one
    tid = f'{app:016X}'
    prof = profiles.by_title(app)
    base = fam['base']
    name = (prof.get('name') if prof else None) or nup_name or (re.sub(r'\s*[\[(].*$', '', base.stem).strip() if base and kind == 'packages' else folder.name)
    work = work_folder(folder, tid)
    if (p := pointer_target(folder)) and name_key(p.name) != name_key(f'{tid}_build'):
        notes.append(T('scan.pointer_ignored', pointer=BUILD_POINTER, folder=p, expected=f'{tid}_build'))
    online = reachable(work)
    wanted = wanted_work(folder, tid)
    extracted = sorted((d.name for d in (work / 'extract').glob('v*') if (d / 'ExeFS').is_dir() and d.name[1:].isdigit()), key=lambda v: int(v[1:])) if (work / 'extract').is_dir() else []
    newest = work / 'extract' / extracted[-1] if extracted else None
    if newest and (newest / 'control.nacp').is_file():
        import nacp
        with contextlib.suppress(Exception): display_version = nacp.version(str(newest / 'control.nacp')) or display_version
    decomp = work / 'decomp'
    lifted = decomp / 'lifted'
    packages = nup_fields or {
        'base': file_entry(base) if base else None,
        'updates': [dict(file_entry(p), version=v or 0) for v, p in sorted(fam['updates'], key=lambda u: u[0] or 0)],
        'dlc': [dict(file_entry(p), title_id=f'{t:016X}', index=t - app - 0x1000) for t, _, p in sorted(fam['dlc'], key=lambda d: d[0])],
    }
    latest = max((u[0] or 0 for u in fam['updates']), default=0)   # the version a build packs
    mac_apps = built_apps(folder, tid) + (built_apps(work.parent, tid) if work.parent != folder and online else [])   # a build elsewhere writes its app beside it
    # What each installed engine can make of it (docs/engines.md): the generation, per engine mac, ios and why not, and the engine recommended for each platform
    # (scripts/verified_games.tsv). The main build ID is read only when an installed variant or a verified game names this title's builds: from a dump's newest
    # main module or an extraction's, else the profile's row of that version
    def main_build(): return engine_adapters.main_build_of(tid, main_modules(work, fam, latest), latest)
    capabilities = engine_adapters.capabilities(tid, kind, prof is not None, nup=bool(nup_fields), main_build=main_build, version=latest, display_version=display_version)
    return {
        'id': str(folder),
        'kind': kind,
        'title_id': tid,
        'name': name,
        'folder': str(folder),
        'profile': prof is not None,
        **packages,
        'compressed': [str(p) for p in b.package_files(folder) if p.suffix.lower() in ('.nsz', '.xcz')] if kind == 'packages' else [],
        'archives': [file_entry(p) for p in archives],
        'work_dir': str(work),
        'work_reachable': online,   # false: the build is on a drive or a share that is not connected now
        'work_moves_to': str(wanted) if online and work.exists() and wanted != work else None,   # where move-build would put it (the builds folder, or back beside the game)
        'extracted_versions': extracted,
        'display_version': display_version,
        'nextendo_version': (prof.get('nextendo_version', '') or None) if prof else None,   # the version Nextendo's guide opens a game its catalog does not list at (dm/games/README.md)
        'icon': str(newest / 'icon.jpg') if newest and (newest / 'icon.jpg').is_file() else None,
        'mac_apps': mac_apps,
        'ipas': [str(p) for d in dict.fromkeys([folder, work.parent]) if d == folder or online for p in sorted(d.glob('*.ipa')) if p.is_file() and not p.name.startswith('._')],
        'device_install': device_install_record(work),   # the last ./aethernx install: the device, the team and the bundle ID it was signed with
        'save_dir': str(GAME_SUPPORT / tid),
        'log_file': str(GAME_LOGS / f'{tid}.log'),
        'decomp_dir': str(decomp) if (decomp / 'manifest.json').is_file() else None,
        'lifted_files': len(list(lifted.rglob('*.c'))) if lifted.is_dir() else 0,
        'notes': notes,
        'capabilities': capabilities,
        # Who recorded this version running, how far, on what, and what this Mac has of it (docs/frontends.md, What is known of a game)
        'compatibility': compatibility.card(tid, kind, bool(nup_fields), latest, display_version, main_build()[0] if compatibility.names_builds(tid) else None,
                                            prof is not None, mac_apps, capabilities['engines']),
    }


def main_modules(work, fam, latest):   # the main modules whose header names the build of a game folder: a dump's, newest version first, then its extraction's
    out = [Path(d) / 'exefs' / 'main' for _, d in sorted(fam['updates'], key=lambda u: u[0] or 0, reverse=True)] if fam.get('dump') else []
    if fam.get('dump') and fam.get('base'): out.append(Path(fam['base']) / 'exefs' / 'main')
    return [*out, work / 'extract' / f'v{latest}' / 'ExeFS' / 'main']


def scan_library(roots, keys=None):
    """Each library folder's games. A folder that is one game's own (its packages or a dump at its top: a single game's folder added as a library folder) is that game;
    otherwise each folder in it is a game, and an archive at its top a game still to unpack. A folder that cannot be read, and one game that does not read, is an error
    beside the others' games, never the end of the scan"""
    b = builder()
    games, errors, seen = [], [], set()
    for root in roots:
        root = root.expanduser().resolve()
        if not root.is_dir():
            errors.append({'folder': str(root), 'message': T('scan.not_a_folder')}); continue
        try:
            entries = sorted(root.iterdir())
            own = any(is_game_file(p) for p in entries) or (root / 'base').is_dir() or b.dump_folder(root)
        except OSError as e:   # one that macOS's privacy settings or its permissions keep from this process
            errors.append({'folder': str(root), 'message': T('scan.cannot_read', reason=e.strerror or e)}); continue
        subdirs = [d for d in entries if d.is_dir() and not d.name.startswith('.') and not d.name.endswith(('_build', '_survey', '.app'))]
        if own and root not in seen:
            seen.add(root)
            try: g = scan_game(root, keys)
            except Exception as e:   # CliError, or an unexpected failure: reported, and the game folders in it still listed
                why = cli_text(e) if isinstance(e, CliError) else f'{type(e).__name__}: {e}'
                if not subdirs: errors.append({'folder': str(root), 'message': why}); continue
                # Packages dropped at the top of a library of game folders: the build reads the folder with its subfolders, so it is no one game. It used to take
                # the whole library down with it (one error, no game listed); the games in its folders are listed as always
                errors.append({'folder': str(root), 'message': T('scan.top_is_no_game', reason=why)})
            else:
                if g: games.append(g); continue
                # no game at its top after all (a folder named base that is not a dump's): the folders in it are the games
        elif own: continue   # the same game folder named twice
        # an archive straight in the library folder is a game still to unpack, unless unpack already made its folder
        games += [{'id': str(a), 'kind': 'archives', 'title_id': None, 'name': re.sub(r'\s*[\[(].*$', '', archive_stem(a)).strip() or a.name, 'folder': str(root),
                   'profile': False, 'archives': [file_entry(a)], 'notes': [T('scan.archived')],
                   'capabilities': engine_adapters.capabilities(None, 'archives', False)}
                  for a in entries if a.is_file() and is_archive(a) and not (root / archive_stem(a)).is_dir()]
        for folder in sorted(subdirs, key=lambda d: d.is_symlink()):   # the folder itself before a link to it
            real = folder.resolve()   # a link to a game's folder, in the library that holds the folder itself, is not a second game
            if folder in seen or real in seen: continue
            seen.add(folder); seen.add(real)
            try: g = scan_game(folder, keys)
            except CliError as e: errors.append({'folder': str(folder), 'message': cli_text(e)}); continue
            except Exception as e:   # an unexpected failure in one folder must not hide the others
                errors.append({'folder': str(folder), 'message': f'{type(e).__name__}: {e}'}); continue
            if g: games.append(g)
    games.sort(key=lambda g: g['name'].lower())
    return games, errors


def cmd_scan(args):
    roots = [Path(d) for d in args.folders] or default_library()
    if not roots: raise CliError(T('scan.no_library'))
    with contextlib.redirect_stdout(sys.stderr):   # nothing but the result goes to stdout
        games, errors = scan_library(roots, Path(args.keys).expanduser() if args.keys else None)
    if args.json:
        print(json.dumps(messages.annotate({'version': 1, 'games': games, 'errors': errors}), ensure_ascii=False, indent=1))
        return 0
    for g in games:
        if g['kind'] == 'archives':
            print(f"{g['name']}: archived ({len(g['archives'])} archive(s)), run ./aethernx unpack {shlex.quote(g['id'])}"); continue   # the archive itself when it lies at the top of a library folder (unpacking that folder would extract every archive of the library into it)
        upd = f"update v{g['updates'][-1]['version']}" if g['updates'] else 'no update'
        built = 'Mac app built' if g['mac_apps'] else 'not built'
        prof = 'profile available' if g['profile'] else 'no profile (best effort)'
        print(f"{g['name']} [{g['title_id']}]: {upd}, {len(g['dlc'])} DLC, {prof}, {built}")
    for e in errors: print(f"! {e['folder']}: {e['message']}", file=sys.stderr)
    if not games and not errors: print('No games found.')
    return 0


# ---- unpack ----

TAR_SUFFIXES = ('.tar', '.tar.gz', '.tgz', '.tar.xz', '.txz', '.tar.zst')


def extract_archive(arc, dest):
    """arc extracted into dest (a staging folder: an extractor replaces what has the name it writes). The extractor runs in a process group of its own, stopped
    whole by an interrupt or by SIGTERM / SIGHUP turned into one (cmd_unpack); its output goes to files, so no pipe can fill and hold it"""
    dest.mkdir(parents=True, exist_ok=True)
    seven, unar = shutil.which('7zz') or shutil.which('7z'), shutil.which('unar')
    low = arc.name.lower()
    # A tar, compressed or not, goes to bsdtar, which reads it whole: 7-Zip takes off one layer only, so Game.tar.gz gave Game.tar and no package
    if low.endswith(TAR_SUFFIXES): cmd = ['tar', '-xf', str(arc), '-C', str(dest)]
    elif seven: cmd = [seven, 'x', '-y', f'-o{dest}', str(arc)]
    elif unar and not low.endswith('.zip'): cmd = [unar, '-q', '-f', '-o', str(dest), str(arc)]
    elif low.endswith('.zip'): cmd = ['ditto', '-x', '-k', str(arc), str(dest)]
    else: cmd = ['tar', '-xf', str(arc), '-C', str(dest)]   # bsdtar reads tar, 7z and older RAR archives
    # No terminal for a password prompt: an encrypted archive fails at once instead of waiting, unseen, for a password (the output is captured)
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        with proc_group.Group(cmd, stdin=subprocess.DEVNULL, stdout=out, stderr=err) as g: rc = g.finish()
        out.seek(0); err.seek(0)
        text = (err.read() or out.read()).decode(errors='replace').strip()
    if rc:
        code = 'unpack.failed' if seven or unar or low.endswith(TAR_SUFFIXES) else 'unpack.failed_rar5'
        if 'password' in text.lower() or 'Break signaled' in text: code = 'unpack.failed_encrypted'   # 7-Zip's answer to a password it could not ask for
        raise CliError(T(code, archive=arc.name, output=text[-400:]))


def archive_volumes(arc):
    """An archive and the rest of its volumes, as Studio's Danger Zone takes them (archiveParts): Game.part1.rar → Game.part2.rar …, Game.rar → Game.r00 …,
    Game.7z.001 → Game.7z.002 …"""
    name = arc.name
    if m := re.fullmatch(r'(.*)\.part\d+\.rar', name, re.I): pattern = re.compile(re.escape(m[1]) + r'\.part\d+\.rar', re.I)
    elif m := re.fullmatch(r'(.*)\.\d{3}', name): pattern = re.compile(re.escape(m[1]) + r'\.\d{3}')
    elif m := re.fullmatch(r'(.*)\.rar', name, re.I): pattern = re.compile(re.escape(m[1]) + r'\.r(ar|\d{2})', re.I)
    else: return [arc]
    try: return sorted(p for p in arc.parent.iterdir() if p.is_file() and pattern.fullmatch(p.name))
    except OSError: return [arc]


UNPACK_STAGE = '.aethernx-unpack-'   # <dest>/.aethernx-unpack-<pid>-<random>: what the extractors write, moved into dest once every archive came out whole


def free_name(path, n):   # "Game [v0].nsp" → "Game [v0] (2).nsp": a name beside path for another file that has its name
    suffix = path.suffix if path.suffix and len(path.suffix) <= 8 else ''
    return path.with_name(f'{path.name[:len(path.name) - len(suffix)] if suffix else path.name} ({n}){suffix}')


def merge_into(src, dst, renamed, moved):
    """Each entry of the folder src moved into the folder dst, replacing nothing: a folder of the same name is merged, a file that is there already with the same
    bytes is not added again, and another one goes in beside it as "<name> (2)" (each such move listed in renamed). A "._x" beside x goes with it (without_doubles). moved: every (from, to) done, for a run that stops half way to take back"""
    for entry in [src / n for n in sorted(without_doubles(os.listdir(src)))]:
        there = dst / entry.name
        if entry.is_dir() and not entry.is_symlink() and there.is_dir() and not there.is_symlink():
            merge_into(entry, there, renamed, moved); continue
        n = 1
        while True:
            to = there if n == 1 else free_name(there, n)
            if to.is_file() and entry.is_file() and not entry.is_symlink() and same_file(entry, to, whole=True): entry.unlink(); break   # it is there already
            try: rename_no_replace(entry, to)
            except FileExistsError: n += 1; continue
            moved.append((entry, to))
            if to != there: renamed.append({'from': str(there), 'to': str(to)})
            break


def leftovers(folder, prefix):
    """The <prefix><pid>-<random> entries in folder of a command that did not end (its process is gone) go: what an unpack staged (UNPACK_STAGE), the copy a gather was
    writing (GATHER_PARTIAL). Neither ever became one of the player's files"""
    with contextlib.suppress(OSError):
        for d in folder.iterdir():
            m = re.fullmatch(re.escape(prefix) + r'(\d+)-\w+(?:\.partial)?', d.name)
            if not m or d.is_symlink(): continue
            try: os.kill(int(m[1]), 0)
            except ProcessLookupError:
                if d.is_dir(): shutil.rmtree(d, ignore_errors=True)
                else:
                    with contextlib.suppress(OSError): d.unlink()
            except PermissionError: pass


def games_in(folder):
    """(packages, dump folders) of what a build takes in folder and its subfolders"""
    b = builder()
    packages = [str(p) for p in b.package_files(folder)]
    folders = [folder, *sorted(p for p in folder.iterdir() if p.is_dir())]
    dumps = [str(d) for d in folders if b.dump_folder(d)]
    for sub in folders:
        with contextlib.suppress(b.BuildError):
            if nup := b.nup_file(sub):
                _, family = b.scan_nup(nup)
                family['nup'].close()
                packages.append(str(nup))
    return packages, dumps


def cmd_unpack(args):
    """Extracts the archives into a staging folder in dest, and moves what came out into dest only once every archive came out whole: a damaged archive, a full
    disk or a stop (SIGTERM, SIGHUP, an interrupt: the extractor stopped with it) leaves dest as it was. Nothing in dest is replaced (merge_into)"""
    target = Path(args.target).expanduser().resolve()
    if not target.exists(): raise CliError(T('cli.no_such_path', path=target))
    if target.is_file():
        if not is_archive(target): raise CliError(T('unpack.not_an_archive', name=target.name))
        dest, todo = Path(args.out).expanduser() if args.out else target.parent / archive_stem(target), [target]
    else:
        dest, todo = Path(args.out).expanduser() if args.out else target, archives_in(target)
        if not todo: raise CliError(T('unpack.no_archives', folder=target))
    made = not dest.exists()
    try: dest.mkdir(parents=True, exist_ok=True)
    except OSError as e: raise CliError(T('cli.cannot_make_folder', folder=dest, reason=e.strerror or str(e))) from e   # a file of that name (Game.nsp beside Game.nsp.zip), a read-only disk
    leftovers(dest, UNPACK_STAGE)
    stage, renamed, moved, gave, arc = None, [], [], [], todo[0]
    try:
        with engine_adapters.stop_on_signals():
            stage = Path(tempfile.mkdtemp(prefix=f'{UNPACK_STAGE}{os.getpid()}-', dir=dest))
            for i, arc in enumerate(todo):
                print(f'extracting {arc.name} → {dest}', file=sys.stderr)
                extract_archive(arc, stage / str(i))
            if args.delete_archives: gave = [arc for i, arc in enumerate(todo) if (stage / str(i)).is_dir() and any(games_in(stage / str(i)))]   # before they mix with what dest holds
            for i, arc in enumerate(todo): merge_into(stage / str(i), dest, renamed, moved)
    except BaseException as e:
        with signals_held():
            for was, now in reversed(moved):   # stopped among the moves: dest is as it was, and the archives have it all
                with contextlib.suppress(OSError): os.rename(now, was)
            if stage: shutil.rmtree(stage, ignore_errors=True)
            if made:
                with contextlib.suppress(OSError): dest.rmdir()   # the folder made for this unpack, empty again
        if isinstance(e, OSError): raise CliError(T('unpack.failed', archive=arc.name, output=e.strerror or str(e))) from e   # the disk is full, read-only or gone
        raise
    shutil.rmtree(stage, ignore_errors=True)
    for r in renamed: print(f'{Path(r["from"]).name} is in {dest} already, and is another file: this one is {Path(r["to"]).name}', file=sys.stderr)
    packages, dumps = games_in(dest)
    # Nothing a build takes came out (an archive of something else, or one an extractor only partly opened): the archives stay, whatever --delete-archives says. What dest
    # held before is no reason to delete one
    if not packages and not dumps or args.delete_archives and not gave:
        raise CliError(T('unpack.no_game_kept' if args.delete_archives else 'unpack.no_game', count=len(todo), folder=dest))
    if args.delete_archives:   # every volume of a multi-part archive, not only its first
        for arc in todo:
            if arc not in gave: print(f'{arc.name} is kept: no game came out of it', file=sys.stderr); continue
            for part in archive_volumes(arc): part.unlink(missing_ok=True)
    if args.json: print(json.dumps({'folder': str(dest), 'archives': [str(a) for a in todo], 'packages': packages, 'dumps': dumps, 'renamed': renamed}, ensure_ascii=False))
    else: print(f'{len(todo)} archive(s) extracted to {dest}: {len(packages)} game package(s) and {len(dumps)} dump folder(s) there')
    return 0


# ---- build ----

def work_dir_option(rest):
    """The --work-dir the build script reads from rest, in every form its parser takes (--work-dir X, --work-dir=X, a shortening such as --work X; its only option
    beginning --w), the last one winning; None when rest names none"""
    ap = argparse.ArgumentParser(add_help=False, allow_abbrev=True, exit_on_error=False)
    ap.add_argument('--work-dir')
    try: known, _ = ap.parse_known_args(rest)
    except argparse.ArgumentError as e: raise CliError(T('cli.work_dir_needs_folder')) from e
    return known.work_dir


def with_work_dir(folder, rest, keys=None):   # the build script's arguments with --work-dir when the game's build folder is not beside it (a builds folder, a recorded one)
    if work_dir_option(rest) is not None: return rest
    with contextlib.redirect_stdout(sys.stderr):
        try: g = scan_game(folder, keys)
        except CliError: return rest   # the build script says what is wrong with the folder
    if not g or not g.get('title_id'): return rest
    work = Path(g['work_dir'])
    prepare_work(folder, g['title_id'], work)
    return rest if work == folder / f"{g['title_id']}_build" else ['--work-dir', str(work), *rest]


def cmd_build(args, rest):
    if args.engine == 'auto': return build_auto(args, rest)
    if args.engine == 'nxkit': return build_with_nxkit(args, rest)
    if args.engine != 'horizonnative': return build_with_engine(args, rest, args.engine)
    folder = Path(args.folder).expanduser().resolve()
    if not folder.is_dir(): raise CliError(T('cli.no_such_folder', folder=folder))
    keys = []
    if args.keys: keys = ['-k', str(Path(args.keys).expanduser())]
    elif (k := default_keys()) is not None: keys = ['-k', str(k)]
    rest = with_work_dir(folder, rest, keys_given(args))
    cmd = [sys.executable, str(ROOT / 'scripts' / 'build_ipa_from_nsp.py'), str(folder), *keys, *TARGETS[args.target], *rest]
    sys.stdout.flush()
    os.execv(sys.executable, cmd)


def build_with_nxkit(args, rest):
    """build --engine nxkit (docs/engines.md): a Mac app with the installed nxkit, written as <Game> (nxkit).app with its work folder <title ID>_nxkit beside the
    game, or in the game's folder of the builds folder (AETHERNX_BUILDS) as AetherNX's are. With --progress json, a refusal is a say starting with [RED] too"""
    opts = engine_adapters.nxkit_options(rest, args.target)   # a usage error exits 2 here, before any event
    ev = engine_adapters.Events(opts.progress == 'json')
    try:
        with engine_adapters.stop_on_signals():   # a stop before nxb starts ends here as one while it runs does (nxb's run forwards them instead)
            folder = Path(args.folder).expanduser().resolve()
            if not folder.is_dir(): raise CliError(T('cli.no_such_folder', folder=folder))
            with contextlib.redirect_stdout(sys.stderr): g = scan_game(folder, keys_given(args))
            if not g or g['kind'] == 'archives': raise CliError(T('cli.no_game_archived' if g else 'cli.no_game', folder=folder))
            place = wanted_work(folder, g['title_id']).parent
            if not reachable(place): raise CliError(T('cli.not_connected', place=place, disk=disk_name(place)))
            keys = Path(args.keys).expanduser() if args.keys else default_keys()
            if keys and not keys.is_file() and g['kind'] == 'packages': raise CliError(T('cli.keys_not_a_file'))
            return engine_adapters.build_nxkit(g, place, keys, opts, ev)
    except (CliError, engine_adapters.EngineError) as e:
        if ev.as_json: ev.say(messages.wrap('[RED] ', cli_text(e)))
        print(f'aethernx: {e}', file=sys.stderr)
        return 1
    except (engine_adapters.Stopped, KeyboardInterrupt) as e:
        signum = e.signum if isinstance(e, engine_adapters.Stopped) else signal.SIGINT
        if ev.as_json: ev.say(engine_adapters.STOP_TEXT[signum])
        return engine_adapters.STOP_CODES[signum]


def game_for(args):   # (game folder, its scan, where an engine's app and work folder go): refused for a folder with no game or one on a disk not connected
    folder = Path(args.folder).expanduser().resolve()
    if not folder.is_dir(): raise CliError(T('cli.no_such_folder', folder=folder))
    with contextlib.redirect_stdout(sys.stderr): g = scan_game(folder, keys_given(args))
    if not g or g['kind'] == 'archives': raise CliError(T('cli.no_game_archived' if g else 'cli.no_game', folder=folder))
    place = wanted_work(folder, g['title_id']).parent
    if not reachable(place): raise CliError(T('cli.not_connected', place=place, disk=disk_name(place)))
    return folder, g, place


def target_platform(target): return 'mac' if target == 'mac' else 'ios'


def progress_json(rest):   # whether the arguments passed on ask for --progress json
    return '--progress=json' in rest or any(a == '--progress' and b == 'json' for a, b in zip(rest, rest[1:]))


def scan_main_build(g):   # the main build ID of a scanned game folder (a dump's newest main module, else its extraction's, else the profile's row), or None
    latest = max((u.get('version') or 0 for u in g.get('updates', [])), default=0)
    dump = g['kind'] == 'dump' and not g.get('container')
    fam = {'dump': dump, 'base': (g.get('base') or {}).get('path'), 'updates': [(u.get('version'), u.get('path')) for u in g.get('updates', [])]}
    return engine_adapters.main_build_of(g['title_id'], main_modules(Path(g['work_dir']), fam, latest), latest)[0]


def recommended_engine(g, platform):   # (engine id, why) of the scan's recommendation for that platform, else AetherNX
    rec = ((g.get('capabilities') or {}).get('recommended') or {}).get(platform)
    return (rec['engine'], rec['why']) if rec else ('horizonnative', T('cli.no_engine_recommended'))


def build_auto(args, rest):
    """build --engine auto (docs/engines.md, Recommending an engine): the engine recommended for this game's version and the target's platform; installed first
    when it is missing (downloaded, verified, installed: its stages come before the build's), unless --no-install, which ends with the command that installs it"""
    no_install = '--no-install' in rest
    rest = [a for a in rest if a != '--no-install']
    ev = engine_adapters.Events(progress_json(rest), n=3)
    try:
        _, g, _ = game_for(args)
    except CliError as e:
        if ev.as_json: ev.say(messages.wrap('[RED] ', cli_text(e)))
        print(f'aethernx: {e}', file=sys.stderr); return 1
    engine, why = recommended_engine(g, target_platform(args.target))
    ev.say(T('cli.engine_choice', engine=engine, why=why))
    if engine == 'horizonnative':
        args.engine = 'horizonnative'
        return cmd_build(args, rest)
    if not engine_adapters.is_installed(engine):
        if no_install:
            msg = T('cli.engine_recommended_missing', engine=engine)
            if ev.as_json: ev.say(messages.wrap('[RED] ', msg))
            print(f'aethernx: {msg}', file=sys.stderr); return 1
        code = engine_adapters.install_with_events(engine, ev)
        if code != 0: return code
    args.engine = engine
    return cmd_build(args, rest)


def build_with_engine(args, rest, engine):
    """build --engine <id> with an engine aethernx installed (engine_sources.py): its app or IPA and work folder beside the game (or in the builds folder), its
    events in this tool's stream. With --progress json, a refusal is a say starting with [RED] too"""
    import engine_sources
    opts = engine_sources.build_options(engine, rest, args.target)   # a usage error exits 2 here, before any event
    ev = engine_adapters.Events(opts.progress == 'json')
    try:
        with engine_adapters.stop_on_signals():
            _, g, place = game_for(args)
            keys = Path(args.keys).expanduser() if args.keys else default_keys()
            if keys and not keys.is_file() and g['kind'] == 'packages': raise CliError(T('cli.keys_not_a_file'))
            if (engine_adapters.record(engine) or {}).get('allowlist'): g['main_build'] = scan_main_build(g)
            return engine_sources.build(engine, g, place, keys, opts, ev, args.target)
    except (CliError, engine_adapters.EngineError) as e:
        if ev.as_json: ev.say(messages.wrap('[RED] ', cli_text(e)))
        print(f'aethernx: {e}', file=sys.stderr)
        return 1
    except (engine_adapters.Stopped, KeyboardInterrupt) as e:
        signum = e.signum if isinstance(e, engine_adapters.Stopped) else signal.SIGINT
        if ev.as_json: ev.say(engine_adapters.STOP_TEXT[signum])
        return engine_adapters.STOP_CODES[signum]


# ---- devices, install ----

def cmd_devices(args):
    import device_install as di
    try: devices, teams = di.list_devices(), di.signing_teams()
    except di.InstallError as e: raise CliError(cli_text(e)) from e
    if args.json:
        print(json.dumps({'version': 1, 'devices': devices, 'teams': teams}, ensure_ascii=False, indent=1)); return 0
    how = {'cable': 'connected by cable', 'network': 'on the network', 'none': 'not reachable now'}
    for d in devices:
        mode = '' if d['developer_mode'] is not False else ', Developer Mode off'
        print(f"{d['name']}: {d['model'] or d['kind']}, {d['os']}, {how[d['connection']]}{mode}  [{d['udid']}]")
    if not devices: print('No paired iPhone or iPad. Connect one with a cable, unlock it and choose Trust.')
    print()
    for t in teams: print(f"team {t['id']}: {t['name']} ({t['identity']})")
    if not teams: print('No Apple development certificate on this Mac: sign in with your Apple ID in Xcode › Settings › Apple Accounts, then Manage Certificates › + › Apple Development.')
    return 0


def cmd_install(args, rest):
    import device_install as di
    folder = Path(args.folder).expanduser().resolve()
    if not folder.is_dir(): raise CliError(T('cli.no_such_folder', folder=folder))
    if args.engine != 'horizonnative': return install_with_engine(args, rest, folder)
    title = None
    if (given := work_dir_option(rest)) is not None:   # the build folder is the one the packing script is told to use
        work = Path(given).expanduser().resolve()
    else:
        with contextlib.redirect_stdout(sys.stderr):
            g = scan_game(folder, keys_given(args))
        if not g or g['kind'] == 'archives': raise CliError(T('cli.no_game', folder=folder))
        work, title = Path(g['work_dir']), g['title_id']
        prepare_work(folder, title, work)
        if work != folder / f"{title}_build": rest = ['--work-dir', str(work), *rest]   # device_install hands rest to the build script
    keys = Path(args.keys).expanduser() if args.keys else default_keys()
    try:
        import game_module
        place, device = args.place, args.device
        if place == 'auto':
            dev = di.pick_device(di.list_devices(), device)
            device = dev['udid']
            if title is None:   # a build folder named by hand: the game is still looked at, for one of several programs
                with contextlib.redirect_stdout(sys.stderr): title = (scan_game(folder, keys_given(args)) or {}).get('title_id')
            own, why = game_module.takes(dev, title)
            place = own or 'companion'
            if why: di.Report(args.progress == 'json', 0).say(why)
        if place == 'companion':
            return game_module.install(folder, work, build_args=rest, keys=keys, device=device, launch=args.launch, as_json=args.progress == 'json')
        return di.install(folder, work, build_args=rest, keys=keys, device=device, team=args.team, files=args.files, icloud_container=args.icloud_container or '',
                          launch=args.launch, as_json=args.progress == 'json', api_key=args.api_key, api_key_id=args.api_key_id, api_issuer=args.api_issuer)
    except di.InstallError as e:
        if args.progress == 'json': print(json.dumps(messages.annotate({'ev': 'say', 't': round(time.time(), 3), 'msg': messages.wrap('[RED] ', cli_text(e))}), ensure_ascii=False), flush=True)
        err = CliError(cli_text(e)); err.said = True
        raise err from e


def install_with_engine(args, rest, folder):
    """install --engine auto|<nxnative-family id>: the game built with that engine's own build script (its --prepare-xcode), signed and installed as AetherNX's
    install does it, in its own work folder <title ID>_<engine>; the engine installed first when --engine auto recommends one that is missing. Only an
    nxnative-family engine makes the Xcode project this install signs"""
    import device_install as di
    import engine_sources
    no_install = '--no-install' in rest   # as build --engine auto takes it: it is this tool's, and the packing script would refuse it
    rest = [a for a in rest if a != '--no-install']
    as_json = args.progress == 'json'
    ev = engine_adapters.Events(as_json, n=3)
    with contextlib.redirect_stdout(sys.stderr): g = scan_game(folder, keys_given(args))
    if not g or g['kind'] == 'archives': raise CliError(T('cli.no_game', folder=folder))
    engine = args.engine
    if engine == 'auto':
        engine, why = recommended_engine(g, 'ios')
        ev.say(T('cli.engine_choice', engine=engine, why=why))
        if engine == 'horizonnative':
            args.engine = 'horizonnative'
            return cmd_install(args, rest)
    if args.place == 'companion': raise CliError(T('companion.game_engine', engine=engine))
    src = engine_sources.SOURCES.get(engine)
    if not src or src['adapter'] != 'nxnative':
        raise CliError(T('cli.engine_no_xcode_project', engine=engine))
    g['main_build'] = scan_main_build(g)
    try: engine_sources.gate(engine, g)   # a gated variant only for its title and main build, before anything is downloaded
    except engine_adapters.EngineError as e: raise CliError(cli_text(e)) from e
    if not engine_adapters.is_installed(engine):
        if no_install:   # it would download and install what the person said not to
            msg = T('cli.engine_recommended_missing' if args.engine == 'auto' else 'cli.engine_not_installed', engine=engine)
            if as_json: ev.say(messages.wrap('[RED] ', msg))
            print(f'aethernx: {msg}', file=sys.stderr); return 1
        code = engine_adapters.install_with_events(engine, ev)
        if code != 0: return code
    place = wanted_work(folder, g['title_id']).parent
    checkout = engine_sources.payload(engine)
    if checkout is None: raise CliError(T('cli.engine_not_installed', engine=engine))
    rec = engine_adapters.record(engine) or {}
    work = place / f"{g['title_id']}{rec.get('work_suffix') or '_' + engine}"
    work.mkdir(parents=True, exist_ok=True)
    keys = Path(args.keys).expanduser() if args.keys else default_keys()
    try:
        return di.install(folder, work, build_args=['--work-dir', str(work), *rest], keys=keys, device=args.device, team=args.team, files=args.files,
                          icloud_container=args.icloud_container or '', launch=args.launch, as_json=as_json, api_key=args.api_key, api_key_id=args.api_key_id,
                          api_issuer=args.api_issuer, script=checkout / 'scripts' / 'build_ipa_from_nsp.py', environ=engine_sources.run_env(engine))
    except di.InstallError as e:
        if as_json: print(json.dumps(messages.annotate({'ev': 'say', 't': round(time.time(), 3), 'msg': messages.wrap('[RED] ', cli_text(e))}), ensure_ascii=False), flush=True)
        err = CliError(cli_text(e)); err.said = as_json
        raise err from e


# ---- move-build ----

class MoveReport:   # move-build's events: --progress json as the build script writes them (docs/frontends.md), else plain lines
    def __init__(self, as_json, n):
        self.as_json, self.n, self.k, self.name, self.t0, self.last = as_json, n, 0, '', time.time(), 0.0

    def emit(self, ev, **fields): print(json.dumps(messages.annotate({'ev': ev, 't': round(time.time(), 3), **fields}), ensure_ascii=False), flush=True)   # <field>_i18n beside each Message

    def say(self, msg):
        if self.as_json: self.emit('say', msg=msg)
        else: print(msg, flush=True)

    def stage(self, name, step=''):
        self.k += 1; self.name, self.t0, self.last = name, time.time(), 0.0
        if self.as_json: self.emit('stage', k=self.k, n=self.n, name=name, step=step)
        else: print(f'[{self.k}/{self.n}] {name}', flush=True)

    def progress(self, done, total, step, force=False):
        now = time.time()
        if not force and now - self.last < 0.5: return
        self.last = now
        elapsed = now - self.t0
        eta = (total - done) * elapsed / done if done and total and elapsed > 2 else None
        if self.as_json:
            self.emit('progress', k=self.k, name=self.name, step=step, done=done, total=total, unit='B', est=False, note='',
                      frac=min(done / total, 0.99) if total else None, eta=round(eta) if eta is not None else None, elapsed=round(elapsed, 1))

    def end(self, ok, summary=''):
        if self.as_json: self.emit('stage_end', k=self.k, name=self.name, ok=ok, summary=summary, elapsed=round(time.time() - self.t0, 1))
        elif summary: print(f'      {summary}', flush=True)


def walk_whole(root):
    """os.walk of a folder to be moved: a folder that cannot be listed is an error (os.walk passes over it, and a copy without it would look whole), and the "._x" an exFAT
    drive or a share keeps beside each x is left out (without_doubles)"""
    def stop(e): raise e
    for d, dirs, files in os.walk(root, onerror=stop):
        both = set(without_doubles(dirs + files))
        files[:] = [n for n in files if n in both]
        yield d, dirs, files


def tree_listing(root, times=False):
    """{relative path: size of a file, or 'link:<target>', or 'dir'} of a folder, a bundle or one file; times: a file's (size, modification time), to see whether anything
    wrote there meanwhile. Names compare as the disks compare them, whichever way each composes its accents (HFS+ and exFAT give "é" back as two characters)"""
    root = Path(root)
    def file(p): st = p.stat(); return (st.st_size, st.st_mtime_ns) if times else st.st_size
    if root.is_symlink() or root.is_file(): return {'.': f'link:{os.readlink(root)}' if root.is_symlink() else file(root)}
    out: dict[str, int | str | tuple[int, int]] = {'.': 'dir'}
    for d, dirs, files in walk_whole(root):
        for name in dirs + files:
            p = Path(d) / name
            rel = unicodedata.normalize('NFC', str(p.relative_to(root)))
            if p.is_symlink(): out[rel] = f'link:{os.readlink(p)}'
            elif p.is_dir(): out[rel] = 'dir'
            else: out[rel] = file(p)
    return out


def compare_trees(name, got, want):   # move-build's check: two tree_listings are the same, else a CliError naming the first differences
    if got == want: return
    diff = sorted(set(got.items()) ^ set(want.items()), key=lambda kv: kv[0])[:3]
    raise CliError(T('move.differs', name=name, diff=', '.join(f'{k}: {v[0] if isinstance(v, tuple) else v}' for k, v in diff)))


def copy_file(src, dst, on_bytes):   # one file, its data in 8 MB pieces so a large one (a game's RomFS image) reports its progress; then its mode and times
    with open(src, 'rb') as f, open(dst, 'wb') as g:
        while chunk := f.read(8 << 20):
            g.write(chunk); on_bytes(len(chunk))
    with contextlib.suppress(OSError): shutil.copystat(src, dst)   # a network share may refuse some of it; the data is what counts


def network_share(path):   # whether path is on a network share (smbfs, afpfs, nfs, webdav), from mount's list
    v = str(volume_of(path))
    if v == '/': return False
    try: out = subprocess.run(['/sbin/mount'], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError): return False
    return any(re.search(rf' on {re.escape(v)} \((smbfs|afpfs|nfs|webdav)', line) for line in out.splitlines())


def keeps_links(folder):
    """Whether a disk keeps symbolic links. Not a network share: on an SMB share (macOS smbfs) a link read back right after it was made, and a few seconds
    later, with other files written beside it, lstat still called it a link and readlink refused it (EINVAL). The builds AetherNX makes have none"""
    if network_share(folder): return False
    t = Path(folder) / f'.aethernx-link-test-{os.getpid()}'
    try:
        os.symlink('aethernx', t)
        return os.readlink(t) == 'aethernx'
    except OSError: return False
    finally:
        with contextlib.suppress(OSError): t.unlink()


def tree_bytes(root):   # the bytes in a folder being written by another process: a file that goes away while it is counted (ditto's .BC.T_ temporaries) counts 0
    total = 0
    for d, _, files in os.walk(root):
        for name in files:
            with contextlib.suppress(OSError): total += os.lstat(os.path.join(d, name)).st_size
    return total


def copy_tree(src, dst, on_bytes, jobs=8):
    """A folder, keeping its links as links: the folders and links first, then the files, several at a time (on a network share each file costs round
    trips, and a build folder holds thousands: 2,000 shader files one by one took most of five minutes over SMB)"""
    if src.is_symlink(): os.symlink(os.readlink(src), dst); return
    if src.is_file(): copy_file(src, dst, on_bytes); return
    import concurrent.futures
    lock, stop = threading.Lock(), threading.Event()

    class Stopping(Exception): pass

    def counted(n):   # each 8 MB piece: a stopped move ends a running copy here
        if stop.is_set(): raise Stopping()
        with lock: on_bytes(n)

    def one(a, b):
        if not stop.is_set(): copy_file(a, b, counted)
    dst.mkdir()
    todo, links = [], []
    for d, dirs, files in walk_whole(src):
        here = dst / Path(d).relative_to(src)
        for name in dirs + files:
            q = Path(d) / name
            if q.is_symlink(): links.append((os.readlink(q), here / name))
            elif q.is_dir(): (here / name).mkdir()
            else: todo.append((q, here / name))
        dirs[:] = [n for n in dirs if not (Path(d) / n).is_symlink()]
    pool = concurrent.futures.ThreadPoolExecutor(jobs)
    try:
        for f in [pool.submit(one, a, b) for a, b in todo]: f.result()   # the first failure stops the move
    except BaseException:   # a failure or a stop: the queued copies are dropped and the running ones end at their next piece, not the whole copy made first
        with signals_held():
            stop.set(); pool.shutdown(wait=True, cancel_futures=True)
        raise
    pool.shutdown(wait=True)
    # The links last, one at a time, each read back: on an SMB share (macOS smbfs) a link made while other writes run stayed a stub that lstat calls a
    # link and readlink refuses (EINVAL), 2,000 parallel file copies beside it; made alone afterwards, it holds
    for target, path in links:
        os.symlink(target, path)
        if os.readlink(path) != target: raise OSError(errno.EIO, f'the link {path.name} does not read back')


DITTO = '/usr/bin/ditto'


def copy_bundle(src, dst, on_bytes):
    """An app with ditto, which keeps all of a signed bundle; its progress from the size copied so far. ditto runs in a process group of its own, which a stop or a
    failure here stops and reaps before the caller removes the copy (a ditto left running wrote on into the copy being removed); its messages go to a file (with a
    pipe read only at the end, a ditto with much to say filled it and waited for good)"""
    seen = 0
    with tempfile.TemporaryFile() as err:
        with proc_group.Group([DITTO, str(src), str(dst)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=err) as g:
            while True:
                try: g.p.wait(timeout=1); break
                except subprocess.TimeoutExpired: pass
                now = tree_bytes(dst) if dst.exists() else 0
                if now > seen: on_bytes(now - seen); seen = now
            rc = g.finish()
        if rc or g.stragglers:
            err.seek(0, os.SEEK_END); err.seek(max(0, err.tell() - 4096))
            said = err.read().decode(errors='replace').strip()[-300:]
            raise CliError(T('move.ditto_failed', name=src.name, reason=said) if said else T('move.ditto_exit', name=src.name, status=str(rc)))
    total = tree_bytes(dst)
    if total > seen: on_bytes(total - seen)


_LIBPROC = ctypes.CDLL('/usr/lib/libproc.dylib', use_errno=True) if sys.platform == 'darwin' else None


def processes_inside(bundle):
    """[(pid, executable)] of the running processes whose executable is inside bundle: the path each one was started from (libproc), compared as the disk compares
    names. A path is no pattern: pgrep -f took "+", "(" and "[" in a game's name as regular expression syntax and found no running app"""
    root = name_key(os.path.realpath(bundle)).rstrip('/') + '/'
    if _LIBPROC is None:   # another system: the command lines, with the path escaped
        r = subprocess.run(['pgrep', '-f', re.escape(str(bundle))], capture_output=True, text=True)
        return [(int(x), str(bundle)) for x in r.stdout.split()]
    lib = _LIBPROC
    lib.proc_listallpids.argtypes, lib.proc_listallpids.restype = [ctypes.c_void_p, ctypes.c_int], ctypes.c_int
    lib.proc_pidpath.argtypes, lib.proc_pidpath.restype = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32], ctypes.c_int
    n = lib.proc_listallpids(None, 0)
    if n <= 0: return []
    pids = (ctypes.c_int * (n + 256))()
    n = lib.proc_listallpids(pids, ctypes.sizeof(pids))
    path, out = ctypes.create_string_buffer(4096), []
    for pid in pids[:max(n, 0)]:
        if pid > 0 and lib.proc_pidpath(pid, path, 4096) > 0 and name_key(os.fsdecode(path.value)).startswith(root): out.append((pid, os.fsdecode(path.value)))
    return out


def cmd_move_build(args):
    """Moves a game's build folder, and the Mac apps and IPAs beside it, to the builds folder (--to, else AETHERNX_BUILDS), or back beside the game (--here).
    Copies, compares the copy with the original file by file, records where the build is (BUILD_POINTER), then deletes the original. Stopped or failed, the
    copy is removed and the original stays as it was: also when something wrote to the original meanwhile. A build of the game keeps its folder from being moved, and
    a move from being built in (the packing script's build_lock)"""
    nsp = builder()
    rep = MoveReport(args.progress == 'json', 3)
    folder = Path(args.folder).expanduser().resolve()
    if not folder.is_dir(): raise CliError(T('cli.no_such_folder', folder=folder))
    with contextlib.redirect_stdout(sys.stderr): g = scan_game(folder)
    if not g or not g.get('title_id'): raise CliError(T('cli.no_game', folder=folder))
    tid, src = g['title_id'], Path(g['work_dir'])
    if not g['work_reachable']: raise CliError(T('move.not_connected', game=g['name'], disk=disk_name(src)))
    if not src.is_dir(): raise CliError(T('move.nothing_yet', game=g['name'], folder=wanted_work(folder, tid)))
    if args.here: dst = folder / f'{tid}_build'
    else:
        root = Path(args.to).expanduser().absolute() if args.to else builds_root()
        if not root: raise CliError(T('move.no_builds_folder'))
        dst = wanted_work(folder, tid, root)
    if dst == src:
        rep.say(T('move.there_already', game=g['name'], folder=dst)); return 0
    if not reachable(dst): raise CliError(T('move.disk_not_connected', disk=disk_name(dst)))
    # The apps and IPAs built from this game: a library folder can hold IPAs of other games beside its packages (the scan lists every one there)
    beside = [Path(a) for a in g['mac_apps'] if Path(a).parent == src.parent] + [Path(a) for a in g['ipas'] if Path(a).parent == src.parent and ipa_title(a) == tid]
    moves = [(src, dst)] + [(a, dst.parent / a.name) for a in beside]
    for a, b in moves:
        if b.exists() or b.is_symlink(): raise CliError(T('move.in_the_way', path=b))
        if under(b, a): raise CliError(T('move.inside_itself', folder=b.parent, path=a))   # a copy of a folder into itself goes on until the path is too long
    for a in beside:
        if a.suffix == '.app' and processes_inside(a): raise CliError(T('move.app_open', app=a.name))
    try:
        with nsp.build_lock(src): return move_build(rep, nsp, g, folder, src, dst, moves, args.here)
    except nsp.BuildError as e: raise CliError(cli_text(e)) from e   # another command holds the build folder


def move_build(rep, nsp, g, folder, src, dst, moves, here):   # cmd_move_build's work, the build folder locked and the destination known to be free
    tid = g['title_id']
    try: before = {a: tree_listing(a, times=True) for a, _ in moves}
    except OSError as e: raise CliError(T('move.copy_stopped', disk=disk_name(dst), reason=f'{e.filename}: {e.strerror}' if e.filename else e.strerror or str(e))) from e
    listings = {a: {k: v[0] if isinstance(v, tuple) else v for k, v in lst.items()} for a, lst in before.items()}
    total = sum(v for lst in listings.values() for v in lst.values() if isinstance(v, int))
    base = dst.parent
    while not base.exists(): base = base.parent
    free = shutil.disk_usage(base).free
    if free < total + (1 << 30): raise CliError(T('move.no_room', disk=disk_name(dst), free_bytes=free, need_bytes=total + (1 << 30)))
    new_parent = not dst.parent.exists()
    try: dst.parent.mkdir(parents=True, exist_ok=True)
    except OSError as e: raise CliError(T('cli.cannot_make_folder', folder=dst.parent, reason=e.strerror or str(e))) from e   # a drive this Mac can only read (NTFS)
    links = sum(1 for lst in listings.values() for v in lst.values() if isinstance(v, str) and v.startswith('link:'))
    if links and not keeps_links(dst.parent):
        if new_parent:
            with contextlib.suppress(OSError): dst.parent.rmdir()
        raise CliError(T('move.no_links', disk=disk_name(dst), links=links))
    # Each copy is <name>.partial until all of it is there and checked: no scan and no build takes that name for a build or an app, so what a drive pulled out on the way (or a
    # kill) leaves half written is no build either, and the next move clears it
    made = []
    def undo():   # by now no copying process is left (copy_bundle and copy_tree end theirs first)
        with signals_held():
            for b in made:
                with contextlib.suppress(OSError): nsp.rmtree(b)
            if new_parent:
                with contextlib.suppress(OSError): dst.parent.rmdir()   # the game's folder on that disk, made for this move and empty again
    try:
        with engine_adapters.stop_on_signals():   # SIGTERM (a front end's cancel) and SIGHUP stop it as an interrupt does: the copy goes, the original stays
            rep.stage(T('move.stage_copy_beside') if here else T('move.stage_copy_to', folder=dst.parent), step=T('move.size', size_bytes=total))
            done = 0
            def on_bytes(n):
                nonlocal done
                done += n; rep.progress(done, total, T('move.copying'))
            for a, b in moves:
                part = b.with_name(b.name + '.partial'); nsp.rmtree(part)
                made.append(part)
                (copy_bundle if a.suffix == '.app' else copy_tree)(a, part, on_bytes)
            rep.progress(total, total, T('move.copied'), force=True)
            rep.end(True, T('move.size', size_bytes=total))
            rep.stage(T('move.stage_check'), step=T('move.step_check'))
            for (a, _), part in zip(moves, made):
                compare_trees(a.name, tree_listing(part), listings[a])
                compare_trees(a.name, tree_listing(a, times=True), before[a])   # what was written there since (a program that takes no lock) is not in the copy, and would go with the original
            for i, (_, b) in enumerate(moves):
                try: rename_no_replace(made[i], b); made[i] = b
                except FileExistsError as e: raise CliError(T('move.in_the_way', path=b)) from e   # it came there meanwhile, and is not this move's to replace or remove
            rep.end(True, T('move.items_match', count=sum(len(lst) for lst in listings.values())))
    except BaseException as e:
        undo()
        if isinstance(e, OSError): raise CliError(T('move.copy_stopped', disk=disk_name(dst), reason=e.strerror or e)) from e
        raise
    left = []
    with signals_held():   # the copy is whole: a stop now would leave half of the original and no word of where the build is
        # From here the scan finds the copy, whatever the removal leaves. A record that cannot be written (the Mac's disk is full, which may be why the build is moved) is
        # tried again once the original's room is free, when the builds folder names the copy by itself; else the scan would find neither, and the original stays
        unrecorded = record_work(folder, tid, dst)
        if unrecorded and wanted_work(folder, tid) != dst:
            undo()
            raise CliError(T('cli.cannot_make_folder', folder=folder / BUILD_POINTER, reason=unrecorded.strerror or str(unrecorded)))
        rep.stage(T('move.stage_remove'))
        for a, _ in moves:
            try: nsp.rmtree(a)
            except OSError as e: left.append(f'{a} ({e.strerror})')
        if unrecorded: record_work(folder, tid, dst)
        if not left and src.parent != folder:
            with contextlib.suppress(OSError): src.parent.rmdir()   # the game's folder on the disk it left, empty now
    rep.end(not left, T('move.removed') if not left else T('move.not_all_removed', paths='; '.join(left)))
    if left: rep.say(messages.wrap('[RED] ', T('move.moved_with_leftovers', folder=dst, paths='; '.join(left)))); return 1
    rep.say(T('move.moved', game=g['name'], folder=dst))
    return 0


# ---- gather ----
# A game's base, its updates and its DLC kept in different folders (an "Update" folder beside the game's), or the packages of several games loose in one folder,
# become one folder per game in a library folder: the scan and the build read one game's folder with its subfolders. Each package's game comes from
# package_contents (its tickets, else a [title ID] in its name). A game whose base already sits in a folder of its own in the library keeps that folder; else the
# library's folder of that game, else a new folder named after it. On the same disk a package moves (a rename: nothing is copied, nothing can be half written); from
# another disk it is copied and the original stays; --copy always copies. A copy is written under a name of its own (GATHER_PARTIAL), checked by size and only then renamed. A package
# whose very bytes are in its game's folder already is removed where a move would take it (it is a second copy), and left where it is when copying. A folder the
# moves leave empty (but for Finder's .DS_Store) is removed, up to the folders given and the library folder, which stay

def app_of(tid):   # the base game's title ID of a base, an update (base | 0x800) or a DLC (base + 0x1000 + n), as package_contents counts them
    return tid & ~0xFFF if tid & 0xFFF in (0, 0x800) else (tid & ~0xFFF) - 0x1000


def under(path, folder):   # whether path is folder or inside it, by the disk's identity of the folders too (another letter case, another path to the same folder)
    if folder == path or folder in path.parents: return True
    try: want = folder.stat()
    except OSError: return False
    for d in (path, *path.parents):
        try: st = d.stat()
        except OSError: continue
        if (st.st_dev, st.st_ino) == (want.st_dev, want.st_ino): return True
    return False


def apps_in(b, folder):   # (the games whose packages a folder and its subfolders hold, the first base package there or None): as the scan reads a game's folder
    contents = package_contents(b.package_files(folder))
    apps, base = set(), None
    for p, m in contents.items():
        if isinstance(m, str): continue
        apps |= {app_of(t) for _, t, _ in m}
        if base is None and any(kind == 'Application' for kind, _, _ in m): base = p
    return apps, base


def bare_name(package):   # "Game A [0100000000110000][v0].nsp" → "Game A"
    return re.sub(r'\s*[\[(].*$', '', package.stem).strip()


def same_file(a, b, whole=False):   # the same bytes: the same size, then the first and last 4 MB (a plan), or every byte (before a second copy is removed)
    try:
        n = a.stat().st_size
        if n != b.stat().st_size: return False
        if whole: return filecmp.cmp(a, b, shallow=False)
        k = 4 << 20
        with open(a, 'rb') as fa, open(b, 'rb') as fb:
            if fa.read(k) != fb.read(k): return False
            if n <= k: return True
            fa.seek(max(k, n - k)); fb.seek(max(k, n - k))
            return fa.read(k) == fb.read(k)
    except OSError: return False


def remove_emptied(folders, stops):   # the folders that moves left empty (but for Finder's .DS_Store), and the folders above them, up to (not including) a folder of stops
    removed = []
    for d in sorted(folders, key=lambda x: len(x.parts), reverse=True):
        while d not in stops and any(s in d.parents for s in stops):
            try:
                names = os.listdir(d)
                if set(names) - {'.DS_Store'}: break
                if names: os.unlink(d / '.DS_Store')
                os.rmdir(d)
            except OSError: break
            removed.append(d); d = d.parent
    return removed


GATHER_PARTIAL = '.aethernx-gather-'   # <game's folder>/.aethernx-gather-<pid>-<random>.partial: a copy being written, no other command's and no file of the player's


def move_package(src, dst):
    """src renamed to dst on its disk: nothing copied, nothing replaced (FileExistsError). A relative symbolic link names its package from the folder it is in, and moved as
    it is it would name nothing: the link made at dst names the same file by its full path"""
    if not src.is_symlink() or os.path.isabs(os.readlink(src)): rename_no_replace(src, dst); return
    os.symlink(os.path.realpath(src), dst)
    src.unlink()


def folder_name(name):   # "The Legend of Zelda: Tears of the Kingdom" → "The Legend of Zelda - Tears of the Kingdom", a name any disk takes
    return safe_name(re.sub(r'\s*:\s+', ' - ', name))


def gather_plan(paths, into, copy=False):
    """What gather would do: {'version', 'library', 'games': [{title_id, name, folder, new_folder, parts: [{path, name, kind, version, size, action}]}],
    'unknown': [{path, reason, why}]}. action: move, copy, stays (in the game's folder already), drop (the same file is in the game's folder: this second copy is
    removed, as a move would take it), there (the same file is there, and this one is left where it is: it is on another disk, or the gather copies) or
    conflict (a different file has that name there, or another package of the plan takes it: left where it is). Which is which goes by the disk's identity of
    files and folders, not by how their paths are written. reason: missing, not-a-package, nup, unreadable, no-title-id, two-games or other-game"""
    b = builder()
    import game as profiles
    found, unknown = [], []
    for raw in paths:
        p = Path(raw).expanduser().resolve()
        if p.is_dir(): found += b.package_files(p)
        elif p.is_file() and p.suffix.lower() in PACKAGE_SUFFIXES: found.append(p)
        elif p.is_file() and p.suffix.lower() == '.nup': unknown.append({'path': str(p), 'reason': 'nup', 'why': T('gather.why_nup')})
        elif p.is_file(): unknown.append({'path': str(p), 'reason': 'not-a-package', 'why': T('gather.why_not_a_package')})
        else: unknown.append({'path': str(p), 'reason': 'missing', 'why': T('gather.why_missing')})
    games = {}
    for p, m in package_contents(list(dict.fromkeys(found))).items():
        if isinstance(m, str): unknown.append({'path': str(p), 'reason': 'unreadable' if m.startswith('cannot be read') else 'no-title-id', 'why': m}); continue
        apps = {app_of(t) for _, t, _ in m}
        if len(apps) > 1: unknown.append({'path': str(p), 'reason': 'two-games', 'why': T('gather.why_two_games')}); continue
        kinds = [kind for kind, _, _ in m]
        kind = 'base' if 'Application' in kinds else 'update' if 'Patch' in kinds else 'dlc'
        games.setdefault(apps.pop(), []).append((p, kind, max(v for _, _, v in m)))
    # The library's folders of one game each, a folder with a base first. The scan reads a library folder with a game's files at its top as that one game with
    # its subfolders: such a folder holding one game is that game's folder, and another game's packages have no place in it. One with the packages of several
    # games at its top is a library whose loose packages each get a folder in it
    own, into_game = {}, None
    if into.is_dir():
        whole, whole_base = apps_in(b, into)
        try: entries = sorted(into.iterdir())
        except OSError: entries = []
        if len(whole) <= 1 and (any(is_game_file(x) for x in entries) or b.dump_folder(into)):
            into_game = next(iter(whole), -1)
            if whole: own[into_game] = (into, whole_base)
        else:
            for d in (d for d in entries if d.is_dir() and not d.is_symlink() and not d.name.startswith('.') and not d.name.endswith(('_build', '_survey', '.app'))):
                apps, has_base = apps_in(b, d)
                if len(apps) == 1:
                    app = next(iter(apps))
                    if app not in own or (has_base and not own[app][1]): own[app] = (d, has_base)
    disk_of = lambda q: next(x for x in [q, *q.parents] if x.exists()).stat().st_dev   # noqa: E731
    out, claimed = [], set()   # claimed: the destinations a move or copy of this plan takes, as the disk compares names (two packages of one name: the second waits)
    for app, parts in sorted(games.items(), key=lambda kv: kv[0]):
        if into_game is not None and app != into_game:
            unknown += [{'path': str(p), 'reason': 'other-game', 'why': T('gather.why_other_game', folder=into)} for p, _, _ in parts]
            continue
        prof = profiles.by_title(app)
        base = next((p for p, kind, _ in parts if kind == 'base'), None)
        update = next((p for p, kind, _ in parts if kind == 'update'), None)
        # The game's name: its profile's, else its base's file name, the one in its library folder, an update's, and its title ID last (a DLC's names the DLC)
        name = next((n for n in ((prof or {}).get('name'), base and bare_name(base), app in own and own[app][1] and bare_name(own[app][1]), update and bare_name(update)) if n), f'{app:016X}')
        target = into if into_game == app else None
        if not target and base and under(base, into) and not same_place(base.parent, into):   # the base's own folder in the library, as high up as it stays this game's alone
            c = base.parent
            if apps_in(b, c)[0] == {app}:
                while not same_place(c.parent, into) and c.parent != c and apps_in(b, c.parent)[0] == {app}: c = c.parent
                target = c
        if not target and app in own and (own[app][1] or not base): target = own[app][0]   # a folder of the game's updates alone does not become its folder when its base comes
        new_folder = target is None
        if new_folder:
            target = into / folder_name(name)
            if target.exists(): target = into / folder_name(f'{name} [{app:016X}]')
        rows = []
        for p, kind, version in sorted(parts, key=lambda x: (('base', 'update', 'dlc').index(x[1]), x[2], x[0].name)):
            dest = target / p.name
            copies = copy or disk_of(p) != disk_of(target)
            if under(p, target) or same_place(p, dest): action = 'stays'   # in its place already, however its path was written
            elif name_key(dest) in claimed: action = 'conflict'   # another package of this plan takes that name
            elif dest.exists(): action = ('there' if copies else 'drop') if dest.is_file() and same_file(p, dest) else 'conflict'
            else: action = 'copy' if copies else 'move'
            if action in ('move', 'copy'): claimed.add(name_key(dest))
            rows.append({'path': str(p), 'name': p.name, 'kind': kind, 'version': version, 'size': size_of(p), 'action': action})
        out.append({'title_id': f'{app:016X}', 'name': name, 'folder': str(target), 'new_folder': new_folder, 'profile': prof is not None, 'parts': rows})
    return {'version': 1, 'library': str(into), 'games': out, 'unknown': unknown}


def cmd_gather(args):
    paths = [Path(x).expanduser().resolve() for x in args.paths]
    if args.into: into = Path(args.into).expanduser().resolve()
    elif len(paths) == 1 and paths[0].is_dir(): into = paths[0]
    elif len(paths) == 1 and not paths[0].exists(): raise CliError(T('cli.no_such_path', path=paths[0]))   # a mistyped folder, not a missing --into
    else: raise CliError(T('gather.no_into'))
    with contextlib.redirect_stdout(sys.stderr): plan = gather_plan(paths, into, args.copy)
    if args.dry_run:
        if args.json: print(json.dumps(messages.annotate(plan), ensure_ascii=False, indent=1)); return 0
        for g in plan['games']:
            print(f"{g['name']} [{g['title_id']}] → {g['folder']}{' (new)' if g['new_folder'] else ''}")
            for r in g['parts']: print(f"  {r['action']:8} {r['kind']:6} {r['name']}")
        for u in plan['unknown']: print(f"  ? {u['path']}: {u['why']}")
        return 0
    rep = MoveReport(args.progress == 'json', 2)
    todo = [(Path(r['path']), Path(g['folder']) / r['name'], r['action'], r['size']) for g in plan['games'] for r in g['parts'] if r['action'] in ('move', 'copy', 'drop')]
    copying = sum(size for _, _, action, size in todo if action == 'copy')
    if copying:
        free = shutil.disk_usage(next(x for x in [into, *into.parents] if x.exists())).free
        if free < copying + (1 << 30): raise CliError(T('gather.no_room', folder=into, free_bytes=free, need_bytes=copying + (1 << 30)))
    for u in plan['unknown']: rep.say(T('gather.left_unknown', path=u['path'], why=u['why']))
    for g in plan['games']:
        for r in g['parts']:
            if r['action'] == 'conflict': rep.say(messages.wrap('[RED] ', T('gather.left_conflict', path=r['path'], folder=g['folder'])))
    partial, emptied, dropped, left = None, set(), 0, set()   # left: rows a file that appeared since the plan kept from their place
    def leave(src, dst, why):
        left.add(dst); rep.say(messages.wrap('[RED] ', T('gather.left', path=src, why=why)))
    try:
        with engine_adapters.stop_on_signals():   # SIGTERM and SIGHUP stop it as an interrupt does: the partial file goes, what was moved stays moved
            moves, copies = (sum(1 for _, _, action, _ in todo if action == a) for a in ('move', 'copy'))
            rep.stage(T('gather.stage_gather'), step=T('gather.step_plan', moves=moves, copies=copies, size_bytes=copying))
            done = 0
            for src, dst, action, size in todo:
                if action == 'drop':   # a second copy of a package in its game's folder: removed only once every byte is seen to be the same, and never the file itself
                    if same_place(src, dst): leave(src, dst, T('gather.why_itself'))
                    elif same_file(src, dst, whole=True): src.unlink(); emptied.add(src.parent); dropped += 1
                    else: leave(src, dst, T('gather.why_not_same', path=dst))
                    continue
                dst.parent.mkdir(parents=True, exist_ok=True)
                if action == 'move':
                    try: move_package(src, dst); emptied.add(src.parent)   # the same disk: a new name, nothing copied, nothing replaced
                    except FileExistsError: leave(src, dst, T('gather.why_appeared', path=dst)); continue
                    except OSError as e:
                        if e.errno != errno.EXDEV: raise
                        action = 'copy'   # a folder on another disk mounted inside this one
                if action == 'copy':
                    leftovers(dst.parent, GATHER_PARTIAL)
                    fd, name = tempfile.mkstemp(prefix=f'{GATHER_PARTIAL}{os.getpid()}-', suffix='.partial', dir=dst.parent); partial = Path(name)
                    with open(fd, 'wb') as fo, open(src, 'rb') as fi:
                        while chunk := fi.read(8 << 20):
                            fo.write(chunk); done += len(chunk); rep.progress(done, copying, T('gather.step_copying', name=src.name))
                    if partial.stat().st_size != src.stat().st_size: raise CliError(T('gather.wrong_size', name=src.name))
                    shutil.copystat(src, partial)
                    try: rename_no_replace(partial, dst)
                    except FileExistsError: partial.unlink(); leave(src, dst, T('gather.why_appeared', path=dst))
                    partial = None
            packages = T('gather.packages', count=len(todo) - dropped - len(left))
            rep.end(True, T('gather.packages_dropped', packages=packages, dropped=T('gather.second_copies_removed', count=dropped)) if dropped else packages)
    except BaseException as e:
        if partial:
            with signals_held(), contextlib.suppress(OSError): partial.unlink()
        if isinstance(e, OSError): raise CliError(T('gather.stopped', reason=e.strerror or e)) from e
        raise
    # The second check: every package is in its game's folder at its size, and each game's folder holds that game alone
    rep.stage(T('gather.stage_check'))
    wrong = [f'{dst.name} ({dst.stat().st_size if dst.exists() else "missing"})' for _, dst, _, size in todo
             if dst not in left and (not dst.is_file() or dst.stat().st_size != size)]
    b = builder()
    mixed = sorted({g['folder'] for g in plan['games'] if apps_in(b, Path(g['folder']))[0] - {int(g['title_id'], 16)}})
    rep.end(not wrong and not mixed, T('gather.all_in_place') if not wrong and not mixed else '')
    if wrong: raise CliError(T('gather.not_in_place', items=wrong))
    if mixed: raise CliError(T('gather.mixed', folders=mixed))
    with contextlib.suppress(OSError):
        loose = [x.name for x in sorted(into.iterdir()) if is_game_file(x)]
        if loose and len(apps_in(b, into)[0]) > 1:   # the packages gather left there (not recognized, or with a name taken): the scan reads that top as one game
            rep.say(messages.wrap('[RED] ', T('gather.loose_left', folder=into, files=loose)))
    removed = remove_emptied(emptied, {into, *(p for p in paths if p.is_dir())})
    games, gathered = T('gather.games', count=len(plan['games'])), T('gather.packages_gathered', count=len(todo) - dropped - len(left))
    rep.say(T('gather.done_emptied', games=games, folder=into, packages=gathered, folders=T('gather.empty_folders_removed', count=len(removed))) if removed
            else T('gather.done', games=games, folder=into, packages=gathered))
    return 0


# ---- decomp-init ----

def eh_functions(img):   # {offset: size} of the functions an NSO image's .eh_frame_hdr lists (MOD0 → eh_frame_hdr, the table the compiler writes for unwinding)
    if len(img) < 0x20: return {}
    m0 = struct.unpack_from('<I', img, 4)[0]
    if m0 + 24 > len(img) or img[m0:m0 + 4] != b'MOD0': return {}
    rel = struct.unpack_from('<i', img, m0 + 16)[0]
    hdr = m0 + rel
    if not rel or hdr + 12 > len(img) or tuple(img[hdr + 1:hdr + 4]) != (0x1B, 0x03, 0x3B): return {}
    out = {}
    for i in range(struct.unpack_from('<I', img, hdr + 8)[0]):
        e = hdr + 12 + i * 8
        if e + 8 > len(img): break
        loc, fde = (x + hdr for x in struct.unpack_from('<ii', img, e))
        if loc < 0 or fde + 16 > len(img): continue
        if fde + 8 + struct.unpack_from('<i', img, fde + 8)[0] != loc: continue
        out[loc] = max(out.get(loc, 0), struct.unpack_from('<I', img, fde + 12)[0])
    return out


def demangle(names):
    mangled = [n for n in names if n.startswith('_Z')]
    if not mangled: return {}
    try: r = subprocess.run(['c++filt', '-n'], input='\n'.join(mangled), capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.SubprocessError): return {}
    return dict(zip(mangled, r.stdout.splitlines()))


def extracted_exefs(folder):
    if not folder.is_dir(): raise CliError(T('cli.no_such_folder', folder=folder))   # not "[Errno 2] No such file or directory: …"
    with contextlib.redirect_stdout(sys.stderr):
        g = scan_game(folder)
    if not g or g['kind'] == 'archives': raise CliError(T('cli.no_game', folder=folder))
    if not g['extracted_versions']:
        raise CliError(T('decomp.not_extracted', game=g['name']))
    ver = g['extracted_versions'][-1]
    return g, ver, Path(g['work_dir']) / 'extract' / ver / 'ExeFS'


def cmd_decomp_init(args):
    import nso
    import nso_syms
    g, ver, exefs = extracted_exefs(Path(args.folder).expanduser().resolve())
    out = Path(g['work_dir']) / 'decomp'
    for sub in ('functions', 'symbols', 'src'): (out / sub).mkdir(parents=True, exist_ok=True)
    modules = []
    for path in sorted(p for p in exefs.iterdir() if p.is_file() and p.name != 'main.npdm' and not p.name.startswith('.')):
        try: mod = nso.read(str(path))
        except Exception as e:   # a file of ExeFS that is not an NSO module
            print(f'skipping {path.name}: {e}', file=sys.stderr); continue
        img = bytes(mod.image)
        (text_off, text_size), (_, ro_size), (_, data_size) = mod.segments
        try: dyn, defined = nso_syms.dynsyms(img), nso_syms.defined(img)
        except Exception: dyn, defined = [], {}
        names = demangle([s for s, _, _ in dyn])
        rows = ['symbol\tdemangled\tdefined\toffset\tsize']
        for s, is_def, _ in dyn:
            off, size = defined.get(s, (0, 0))
            rows.append(f'{s}\t{names.get(s, s)}\t{int(bool(is_def))}\t0x{off:08x}\t0x{size:x}')
        (out / 'symbols' / f'{path.name}.tsv').write_text('\n'.join(rows) + '\n')
        fns = eh_functions(img)
        at = {off: s for s, (off, size) in defined.items() if text_off <= off < text_off + text_size}
        for off, s in at.items():   # exported functions the unwind table does not list
            if off not in fns and defined[s][1]: fns[off] = defined[s][1]
        rows = ['offset\tsize\tsymbol\tdemangled']
        for off in sorted(fns):
            s = at.get(off, f'sub_{off:08x}')
            rows.append(f'0x{off:08x}\t0x{fns[off]:x}\t{s}\t{names.get(s, s)}')
        (out / 'functions' / f'{path.name}.tsv').write_text('\n'.join(rows) + '\n')
        modules.append({'module': path.name, 'build_id': mod.build_id[:16].hex(), 'text_size': text_size, 'rodata_size': ro_size, 'data_size': data_size,
                        'bss_size': mod.bss, 'functions': len(fns), 'symbols': len(dyn), 'imports': sum(1 for _, d, _ in dyn if not d)})
    if not modules: raise CliError(T('decomp.no_modules', folder=exefs))
    (out / 'CMakeLists.txt').write_text(
        'cmake_minimum_required(VERSION 3.22)\n'
        f'project(decomp_{g["title_id"]} LANGUAGES CXX)\n'
        'set(CMAKE_CXX_STANDARD 20)\n'
        f'set(AETHERNX "{ROOT}")\n'
        '# Nintendo SDK and sead headers: git submodule update --init vendor/nnheaders vendor/sead\n'
        'include_directories("${AETHERNX}/vendor/nnheaders/include" "${AETHERNX}/vendor/sead/include")\n'
        'file(GLOB SOURCES src/*.cpp)\n'
        'if(SOURCES)\n  add_library(decomp STATIC ${SOURCES})\nendif()\n')
    manifest = {'generated': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'title_id': g['title_id'], 'name': g['name'], 'version': ver, 'modules': modules}
    (out / 'manifest.json').write_text(json.dumps(manifest, indent=1, ensure_ascii=False) + '\n')
    lines = [f'# {g["name"]} ({g["title_id"]}, {ver})', '', 'Made by `./aethernx decomp-init` from your own extracted game files. Keep this folder private: it describes the game\'s code.', '',
             '| Module | Build ID | Functions | Symbols | Imports | .text |', '|---|---|---|---|---|---|']
    lines += [f'| `{m["module"]}` | `{m["build_id"]}` | {m["functions"]:,} | {m["symbols"]:,} | {m["imports"]:,} | {m["text_size"] / 2**20:.1f} MiB |' for m in modules]
    lines += ['', '- `functions/<module>.tsv`: start offset, size and symbol of every function', '- `symbols/<module>.tsv`: the dynamic symbols, demangled', '- `CMakeLists.txt`, `src/`: an empty C++ project with the SDK headers on its include path']
    (out / 'README.md').write_text('\n'.join(lines) + '\n')
    if args.json: print(json.dumps(dict(manifest, folder=str(out)), ensure_ascii=False))
    else: print(f'{g["name"]}: {len(modules)} modules, {sum(m["functions"] for m in modules):,} functions → {out}')
    return 0


# ---- lift ----

def cmd_lift(args):
    gen = ROOT / 'vendor' / 'nxrt' / 'tools' / 'gen.py'
    if not gen.is_file(): raise CliError(T('decomp.no_nxrt'))
    try: import unicorn  # noqa: F401  # pyright: ignore[reportMissingImports]  # optional: nxrt resolves jump tables with it
    except ImportError: raise CliError(T('decomp.no_unicorn', python=sys.executable)) from None
    g, _, exefs = extracted_exefs(Path(args.folder).expanduser().resolve())
    nso_path = exefs / args.module
    if Path(args.module).name != args.module or not nso_path.is_file(): raise CliError(T('decomp.no_module', module=args.module, folder=exefs))
    out = Path(g['work_dir']) / 'decomp' / 'lifted' / args.module
    out.mkdir(parents=True, exist_ok=True)
    base = '0x7000000000' if args.module == 'rtld' else '0x7100000000'
    cmd = [sys.executable, str(gen), args.module, str(nso_path), base, str(out), '--hle', str(ROOT / 'vendor' / 'nxrt' / 'runtime' / 'hle' / 'hle_symbols.txt')]
    if args.limit: cmd += ['--limit', str(args.limit)]
    env = dict(os.environ, PYTHONPATH=str(gen.parent))
    r = subprocess.run(cmd, env=env, stdout=sys.stderr if args.json else None)
    if r.returncode: raise CliError(T('decomp.nxrt_exit', status=str(r.returncode)))
    files = len(list(out.glob('*.c')))
    if args.json: print(json.dumps({'module': args.module, 'folder': str(out), 'files': files}))
    else: print(f'{g["name"]}: {args.module} → {files} C files in {out}')
    return 0


# ---- report ----

def report_target(target):
    """What bug_report is given: for a game folder, its build folder where the scan finds it (beside it, in the builds folder or a recorded one), else its title ID
    (a game not built yet: its Mac app's logs still make a report); a title ID, an app or a build folder as given"""
    p = Path(target).expanduser()
    if not p.is_dir() or p.suffix == '.app' or re.fullmatch(r'(?i)[0-9a-f]{16}_build', p.name): return target
    try:
        with contextlib.redirect_stdout(sys.stderr): g = scan_game(p.resolve())
    except Exception: return target   # bug_report says what it cannot take
    if not g or not g.get('title_id'): return target
    work = Path(g['work_dir'])
    return str(work) if work.is_dir() else g['title_id']


def cmd_report(args):
    cmd = [sys.executable, str(ROOT / 'scripts' / 'bug_report.py'), report_target(args.target)]
    if args.ios_log: cmd += ['--ios-log', args.ios_log]
    if args.out: cmd += ['--out', args.out]
    sys.stdout.flush()
    os.execv(sys.executable, cmd)


# ---- compatibility, diagnose ----

def cmd_compatibility(args):
    target = Path(args.target).expanduser()
    if not target.is_dir() and re.fullmatch(r'(?i)[0-9a-f]{16}', args.target):
        v = args.version or ''
        number, display = (v.lstrip('v'), None) if re.fullmatch(r'v?\d+', v) else (None, v or None)
        c, name = compatibility.card(args.target, version=number, display=display), None
    else:
        if not target.is_dir(): raise CliError(T('cli.no_such_folder', folder=target))
        with contextlib.redirect_stdout(sys.stderr): g = scan_game(target.resolve(), keys_given(args))
        if not g or g['kind'] == 'archives': raise CliError(T('cli.no_game_archived' if g else 'cli.no_game', folder=target))
        c, name = g['compatibility'], g['name']
    print(json.dumps(messages.annotate(c), ensure_ascii=False, indent=1) if args.json else compatibility.plain(c, name))
    return 0


def cmd_diagnose(args):
    """diagnose [<game folder>|<title ID>] [--run|--build] [--job FILE] [--json]: the answer for a front end's job, else for the newer of the game's last build and last run
    that ended badly (the newer of the two when neither did). Exit code 0 whatever the answer is, 1 when the job or the game cannot be read"""
    title_id, work, apps, unread = None, None, [], None
    target = Path(args.target).expanduser() if args.target else None
    if target and target.is_dir():
        try:
            with contextlib.redirect_stdout(sys.stderr): g = scan_game(target.resolve(), keys_given(args))
            if g and g.get('title_id'): title_id, work, apps = g['title_id'], g['work_dir'], g['compatibility']['here']['apps']
            elif g: unread = T('cli.no_game_archived', folder=target)
            else: unread = T('cli.no_game', folder=target)
        except CliError as e: unread = cli_text(e)   # what keeps the folder from being read keeps it from being built too: a cause of its own
    elif args.target and re.fullmatch(r'(?i)[0-9a-f]{16}', args.target): title_id = args.target.upper()
    elif args.target and not args.job: unread = T('cli.no_such_folder', folder=target)
    elif not args.job: raise CliError(T('diagnose.no_target'))
    older = diagnosis.app_is_older(apps)
    if args.job:
        try:
            raw = sys.stdin.read() if args.job == '-' else Path(args.job).expanduser().read_text(encoding='utf-8')
            evidence = diagnosis.tool_log(diagnosis.job_evidence(json.loads(raw)), work)
        except (OSError, ValueError) as e: raise CliError(T('diagnose.no_job', file=args.job, reason=e)) from e
        times = []
        for app in apps:
            if app['engine'] != evidence['engine']: continue
            with contextlib.suppress(ValueError, TypeError, AttributeError): times.append(datetime.datetime.fromisoformat(app['made'].replace('Z', '+00:00')).timestamp())   # no date: not counted
        good = max(times, default=None)
        a = diagnosis.answer(diagnosis.engine_facts(evidence, good), title_id)
    elif unread:
        a = diagnosis.answer(diagnosis.job_evidence({'what': 'build', 'failure': {'msg': str(unread), 'msg_i18n': messages.i18n(unread)}}), title_id)
    else:
        run = diagnosis.run_evidence(title_id) if title_id and not args.build else None
        build = diagnosis.last_build(work) if work and not args.run else None
        found = [run, diagnosis.tool_log(build, work) if build else None]
        answers = sorted((diagnosis.answer(e, title_id, older) for e in found if e), key=lambda x: (x['state'] == 'problem', x['ended'] or ''), reverse=True)
        a = answers[0] if answers else diagnosis.nothing(title_id)
    print(json.dumps(messages.annotate(a), ensure_ascii=False, indent=1) if args.json else diagnosis.plain(a))
    return 0


# ---- setup ----

def make_venv(venv):
    """The environment made from nothing (--clear), whatever is there: venv leaves what it finds as it is, and links to a Python that is gone (the one of Homebrew it was made
    with, removed by an update) stayed links to nothing"""
    print(f'creating {venv}', file=sys.stderr)
    if subprocess.run([sys.executable, '-m', 'venv', '--clear', str(venv)]).returncode: raise CliError(T('setup.pip_failed'))


def cmd_setup(args):
    if sys.version_info < (3, 12): raise CliError(T('setup.python_too_old', version=platform.python_version(), path=sys.executable))
    venv = ROOT / '.venv'
    py = venv / 'bin' / 'python3'
    if not py.exists(): make_venv(venv)
    pkgs = ['-r', str(ROOT / 'scripts' / 'requirements.txt')] + (['-r', str(ROOT / 'scripts' / 'requirements-tools.txt')] if args.tools else [])   # pinned: the versions the tools are tested with
    install = [str(py), '-m', 'pip', 'install', '--disable-pip-version-check', *pkgs]
    r = subprocess.run(install)
    if r.returncode and run_out([str(py), '-m', 'pip', '--version'], timeout=120)[0]:   # no pip there: a setup stopped while the environment was being made, which failed here ever after
        make_venv(venv)
        r = subprocess.run(install)
    if r.returncode: raise CliError(T('setup.pip_failed'))
    # The second check: pip's "installed" is not "works". A download cut off, or a package built for another Python or CPU, is found and then fails at its first
    # import, which a build reaches only after it has unpacked the whole game. Each module is imported in the new environment; one that fails is installed again
    # from scratch, once, and checked again
    broken = broken_modules(py)
    if broken:
        print(f'checking again: {", ".join(broken)} did not import, installing {"it" if len(broken) == 1 else "them"} again from scratch', file=sys.stderr)
        specs = [s for s in (pinned_requirement(name) for name in broken) if s]
        if specs: subprocess.run([str(py), '-m', 'pip', 'install', '--disable-pip-version-check', '--force-reinstall', '--no-deps', *specs])
        broken = broken_modules(py)
    if broken: raise CliError(T('setup.broken', modules='; '.join(f'{name} ({why})' for name, why in broken.items())))
    print(f'Python packages ready in {venv}, and each one imports. Run ./aethernx doctor to check the rest.')
    return 0


# The modules a build imports, by the requirement of scripts/requirements.txt that installs each: setup imports every one after pip, and the doctor counts one as
# there only when it imports
BUILD_MODULES = {'lz4': 'lz4.block', 'capstone': 'capstone', 'fonttools': 'fontTools', 'zbic': 'zbic', 'backports.zstd': 'backports.zstd'}

IMPORT_CHECK = '''
import importlib, json, sys
broken = {}
for name, module in json.loads(sys.argv[1]).items():
    if name == 'backports.zstd' and sys.version_info >= (3, 14): continue   # built in as compression.zstd
    try: importlib.import_module(module)
    except Exception as e: broken[name] = f'{type(e).__name__}: {e}'[:200]
print(json.dumps(broken))
'''


def broken_modules(py):
    """{requirement: why} for each build module that does not import in the Python py, run apart (this process may be another Python)"""
    r = subprocess.run([str(py), '-c', IMPORT_CHECK, json.dumps(BUILD_MODULES)], capture_output=True, text=True, errors='replace')
    try: return json.loads(r.stdout) if r.returncode == 0 else {'python': (r.stderr or r.stdout).strip()[-200:] or f'exit code {r.returncode}'}
    except ValueError: return {'python': r.stdout.strip()[-200:]}


def pinned_requirement(name):
    """The line of scripts/requirements.txt that installs name, its environment marker included, or ''"""
    for line in (ROOT / 'scripts' / 'requirements.txt').read_text().splitlines():
        line = line.split('#', 1)[0].strip()
        if re.match(rf'{re.escape(name)}\s*[=<>~!]', line, re.I): return line
    return ''


# ---- doctor ----

def run_out(cmd, timeout=20):
    try: r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, errors='replace')
    except (OSError, subprocess.SubprocessError) as e: return 1, str(e)
    return r.returncode, (r.stdout or r.stderr).strip()


def importable(name):
    import importlib.util
    try: return importlib.util.find_spec(name) is not None
    except (ImportError, ValueError): return False


def imports(name):
    """Whether a module the build needs imports, not only whether it is found (BUILD_MODULES): a package left half written or built for another Python is found"""
    import importlib
    try: importlib.import_module(name); return True
    except Exception: return False


# What each check is for, in a sentence a player reads before installing anything (Studio shows its own translation, by the check's key), and how a front end
# can install it without a terminal: "brew:<formula>", "cask:<cask>", "run:<command> <args>" (no administrator password), "open:<url>", or "" (only by hand:
# the fix says how). docs/frontends.md, The setup check.
WHY = {
    'xcode': 'Apple\'s developer app: it compiles the engine and the Metal shaders, and signs and installs the iPhone and iPad apps. Free from the App Store.',
    'xcode-select': 'The command-line tools must be Xcode\'s own, not the smaller Command Line Tools package, which has no Metal compiler and no iOS SDK.',
    'xcode-license': 'Xcode does nothing from the command line until its license is accepted and its first-launch components are installed.',
    'metal-toolchain': 'Compiles the translated shaders into Metal libraries for Apple GPUs. Xcode downloads it as a separate component.',
    'metal-compiler': 'The shaders are tested with one version of Apple\'s Metal compiler: another one could make wrong pictures, so the build checks it.',
    'ios-sdk': 'Needed only for iPhone and iPad builds: the system libraries the app is compiled against.',
    'git': 'Downloads AetherNX and its updates, and the engine\'s parts kept in other repositories. It comes with Xcode.',
    'homebrew': 'The package manager that installs the open-source tools below (Python, zstd, glslang…) with one command, and updates them.',
    'python': 'The build scripts are written in Python: it unpacks the game, rewrites its code and translates the shaders.',
    'python-arm64': 'An Intel Python runs under Rosetta and is several times slower at the long steps.',
    'lz4': 'Decompresses the code modules of the games.',
    'fonttools': 'Converts the system fonts the games ask for.',
    'capstone': 'Disassembles the game code, so the rewriter knows what it is changing.',
    'zstd-python': 'Reads and writes zstd-compressed data in the game files and the shader cache.',
    'nsz': 'Only for compressed packages (.nsz, .xcz): turns them into plain ones.',
    'zbic': 'Decrypts the files of games made with the console\'s system 22.0.0 or later; the build uses it for every game.',
    'dotnet': 'Runs the shader translator of this engine version.',
    'zstd': 'Compresses and decompresses the game data and the caches quickly.',
    'glslang': 'Checks and compiles the shaders of games that use Vulkan or OpenGL.',
    'xcodegen': 'Only for iPhone and iPad builds: writes the Xcode project the app is signed with.',
    'archives': 'Only for games kept in RAR or 7z archives: extracts them (zip and tar work without it).',
    'afcclient': 'Optional, for iPhone and iPad: copies a large game to the device over the cable at full speed, once, so later installs do not copy it again.',
    'signing': 'Optional, for iPhone and iPad: the certificate that signs the apps with your own Apple team. Xcode makes it when you sign in with your Apple ID.',
    'keys': 'Your prod.keys, dumped from your own Switch: they decrypt the game packages. Never uploaded, never put in the apps.',
    'nxrt': 'For developers: the static recompiler that translates a module to C.',
    'nnheaders': 'For developers: the SDK headers of the decompilation project.',
    'sead': 'For developers: the headers of Nintendo\'s sead library.',
    'unicorn': 'For developers: the CPU emulator nxrt uses.',
}


def doctor():
    checks = []
    def check(key, group, name, ok, detail='', fix='', required=True, install=''):
        checks.append({'key': key, 'group': group, 'name': name, 'ok': bool(ok), 'required': required, 'detail': detail, 'fix': fix,
                       'why': WHY.get(key, ''), 'install': '' if ok else install})
    brew = shutil.which('brew') or next((b for b in ('/opt/homebrew/bin/brew', '/usr/local/bin/brew') if os.access(b, os.X_OK)), None)
    def via_brew(formula, cask=False):
        return (f'cask:{formula}' if cask else f'brew:{formula}') if brew else ''

    code, out = run_out(['xcodebuild', '-version'])
    xcode = out.splitlines()[0] if code == 0 and out else ''
    xc, tools, py, devices = T('doctor.group_xcode'), T('doctor.group_tools'), T('doctor.group_python'), T('doctor.group_devices')
    select = 'sudo xcode-select -s /Applications/Xcode.app'
    check('xcode', xc, 'Xcode', code == 0, xcode or out[-200:], T('doctor.fix_xcode', version='27.3', command=select),
          install='open:macappstore://apps.apple.com/app/id497799835')
    _, selected = run_out(['xcode-select', '-p'])
    check('xcode-select', xc, T('doctor.name_xcode_select'), '.app/' in selected, selected or T('doctor.detail_none'), T('doctor.fix_xcode_select', command=select))
    if code == 0:
        lcode, lout = run_out(['xcodebuild', '-checkFirstLaunchStatus'], timeout=60)
        check('xcode-license', xc, T('doctor.name_xcode_license'), lcode == 0, '', T('doctor.fix_xcode_license', command='sudo xcodebuild -runFirstLaunch'))
    check('metal-toolchain', xc, T('doctor.name_metal_toolchain'), run_out(['xcrun', '-sdk', 'macosx', 'metal', '--version'])[0] == 0, '',
          'xcodebuild -downloadComponent MetalToolchain', install='run:xcodebuild -downloadComponent MetalToolchain')
    # The Metal compiler the shaders were tested with (dmsh_chain.lock): another one stops an NVN game's build before its shader steps, so "ready" must not be said without it.
    # own_compilers.py's own stop message is the fix: it names the Xcode to install and --allow-other-metal (DM_ALLOW_OTHER_METAL=1 here passes the check, as it passes the build)
    if code == 0:
        mcode, mout = run_out([sys.executable, str(ROOT / 'dm' / 'gfx' / 'tools' / 'own_compilers.py'), '--check-metal'], timeout=60)
        check('metal-compiler', xc, T('doctor.name_metal_compiler'), mcode == 0, '',
              '' if mcode == 0 else mout[-600:] or T('doctor.fix_metal_compiler', command='python3 dm/gfx/tools/own_compilers.py --check-metal'))
    check('ios-sdk', xc, T('doctor.name_ios_sdk'), run_out(['xcrun', '--sdk', 'iphoneos', '--show-sdk-version'])[0] == 0, '', T('doctor.fix_ios_sdk'),
          required=False, install='run:xcodebuild -downloadPlatform iOS')
    gcode, gout = run_out(['git', '--version'])
    not_found = T('doctor.detail_not_found')
    check('git', tools, 'Git', gcode == 0, gout if gcode == 0 else not_found, T('doctor.fix_git', command='xcode-select --install'))
    check('homebrew', tools, 'Homebrew', brew, brew or not_found, T('doctor.fix_homebrew', url='https://brew.sh'), required=False, install='open:https://brew.sh')

    pip = f'{sys.executable} -m pip install' if not (ROOT / '.venv').exists() else f'{ROOT}/.venv/bin/pip install'
    check('python', py, f'Python {platform.python_version()}', sys.version_info >= (3, 12), sys.executable, T('doctor.fix_python', command='brew install python', setup='./aethernx setup'),
          install=via_brew('python'))
    rosetta = run_out(['sysctl', '-n', 'sysctl.proc_translated'])[1] == '1'
    check('python-arm64', py, T('doctor.name_python_arm64'), not rosetta, platform.machine(), T('doctor.fix_python_arm64', path='/opt/homebrew/bin/python3'))
    for mod, label, key in (('lz4.block', 'lz4', 'lz4'), ('fontTools', 'fonttools', 'fonttools')):
        check(key, py, label, imports(mod), '', T('doctor.fix_setup_or', setup='./aethernx setup', command=f'{pip} {label}'), install='run:./aethernx setup')
    cap, cap_version = None, T('doctor.detail_missing')
    if imports('capstone'):
        import capstone
        cap, cap_version = capstone.cs_version()[0], capstone.__version__
    check('capstone', py, 'capstone 5', cap == 5, cap_version, f'{pip} "capstone>=5,<6"', install='run:./aethernx setup')
    check('zstd-python', py, 'zstd', imports('compression.zstd') or imports('backports.zstd'), '', f'{pip} backports.zstd', install='run:./aethernx setup')
    check('nsz', py, T('doctor.name_nsz'), importable('nsz') or shutil.which('nsz'), '', f'{pip} nsz', required=False, install='run:./aethernx setup')
    check('zbic', py, 'zbic', imports('zbic'), '', f'{pip} zbic', install='run:./aethernx setup')

    for key, tool, formula, cask, req in (('dotnet', 'dotnet', 'dotnet-sdk', True, True), ('zstd', 'zstd', 'zstd', False, True), ('glslang', 'glslangValidator', 'glslang', False, True),
                                          ('xcodegen', 'xcodegen', 'xcodegen', False, False)):
        found = shutil.which(tool)
        check(key, tools, tool, found, found or not_found, f'brew install {"--cask " if cask else ""}{formula}', required=req, install=via_brew(formula, cask))
    arch = shutil.which('7zz') or shutil.which('7z') or shutil.which('unar')
    check('archives', tools, T('doctor.name_archives'), arch, arch or T('doctor.detail_zip_tar_work'), 'brew install sevenzip', required=False, install=via_brew('sevenzip'))

    afc = shutil.which('afcclient')
    check('afcclient', devices, 'afcclient (libimobiledevice)', afc, afc or T('doctor.detail_afc_missing'),
          'brew install libimobiledevice', required=False, install=via_brew('libimobiledevice'))
    _, idents = run_out(['/usr/bin/security', 'find-identity', '-v', '-p', 'codesigning'])
    dev = re.findall(r'"((?:Apple Development|iPhone Developer)[^"]*)"', idents)
    check('signing', devices, T('doctor.name_signing'), dev, T('doctor.detail_certificates', count=len(set(dev))) if dev else T('doctor.detail_no_certificate'),
          T('doctor.fix_signing'), required=False)

    keys = default_keys()
    check('keys', T('doctor.group_keys'), 'prod.keys', keys and keys.is_file(), str(keys) if keys else T('doctor.detail_no_keys'), T('doctor.fix_keys'), required=False)

    developer = T('doctor.group_developer')
    for sub, name in (('nxrt', 'doctor.name_vendor_lift'), ('nnheaders', 'doctor.name_vendor_headers'), ('sead', 'doctor.name_vendor_headers')):
        present = any((ROOT / 'vendor' / sub).iterdir()) if (ROOT / 'vendor' / sub).is_dir() else False
        check(sub, developer, T(name, name=sub), present, '', f'git submodule update --init --depth 1 vendor/{sub}', required=False,
              install=f'run:git submodule update --init --depth 1 vendor/{sub}')
    check('unicorn', developer, T('doctor.name_unicorn'), importable('unicorn'), '', './aethernx setup --tools', required=False, install='run:./aethernx setup --tools')
    return {'version': VERSION, 'ok': all(c['ok'] for c in checks if c['required']), 'checks': checks}


def cmd_doctor(args):
    rep = doctor()
    if args.json:
        print(json.dumps(messages.annotate(rep), indent=1)); return 0 if rep['ok'] else 1
    group = None
    for c in rep['checks']:
        if c['group'] != group:
            group = c['group']; print(f'\n{group}')
        mark = '✓' if c['ok'] else ('✗' if c['required'] else '–')
        print(f'  {mark} {c["name"]}' + (f'  ({c["detail"]})' if c['detail'] and c['ok'] else ''))
        if not c['ok'] and c['why']: print(f'      why: {c["why"]}')
        if not c['ok'] and c['fix']: print(f'      fix: {c["fix"]}')
    print('\nReady to build.' if rep['ok'] else '\nSome required pieces are missing (✗).')
    return 0 if rep['ok'] else 1


# ---- studio ----

def cmd_studio(args):
    app = ROOT / 'build' / 'AetherNX.app'
    if args.rebuild or not (app / 'Contents' / 'MacOS' / 'AetherNX').is_file():   # a folder alone is no app: a build that stopped halfway leaves one
        if subprocess.run(['bash', str(ROOT / 'studio' / 'build.sh')]).returncode: raise CliError(T('cli.studio_build_failed'))   # its compiler's messages are above
    if subprocess.run(['open', str(app)]).returncode: raise CliError(T('cli.studio_open_failed', app=app))
    return 0


def engine_id(name):   # the built-in engine by its name; its ID is the one saved choices and Studio have (docs/foundation.md, Names kept from before)
    return 'horizonnative' if name == 'aethernx' else name


def engine_ids():   # the engines build --engine takes beside horizonnative and auto
    import engine_sources
    return [e for e in engine_sources.SOURCES if engine_sources.SOURCES[e]['adapter'] != 'none']


def engine_sources_adapter(e):
    import engine_sources
    return engine_sources.SOURCES[e]['adapter']


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    app_folders.adopt()
    if argv and argv[0] == 'companion':   # its own subcommands (status, install, ipa): scripts/companion_install.py, docs/companion.md
        import companion_install
        return companion_install.main(argv[1:])
    if argv and argv[0] in ALIASES: argv = ['build', '--target', ALIASES[argv[0]], *argv[1:]]   # before the rest: a later --target still wins, and -k KEYS may come first
    ap = argparse.ArgumentParser(prog='aethernx', description=f'AetherNX {VERSION}: native Mac, iPhone and iPad apps of the Switch games you own.', allow_abbrev=False,
                                 formatter_class=argparse.RawDescriptionHelpFormatter, epilog='Run ./aethernx <command> -h for the options of a command.')
    ap.add_argument('--version', action='version', version=f'AetherNX {VERSION}')
    sub = ap.add_subparsers(dest='cmd', metavar='<command>')
    p = sub.add_parser('scan', help='list the games in your library folders', allow_abbrev=False)
    p.add_argument('folders', nargs='*', help='library folders (default: $AETHERNX_LIBRARY, else ~/Games)')
    p.add_argument('-k', '--keys', help='your prod.keys, to name the packages that tell nothing by themselves (default: $AETHERNX_KEYS, else ~/.switch/prod.keys)')
    p.add_argument('--json', action='store_true')
    p = sub.add_parser('unpack', help='extract .zip / .rar / .7z / .tar archives of game packages', allow_abbrev=False)
    p.add_argument('target', help='an archive, or a folder whose archives to extract')
    p.add_argument('--out', help='where to extract (default: a folder named after the archive, or the folder itself)')
    p.add_argument('--delete-archives', action='store_true', help='delete each archive once extracted')
    p.add_argument('--json', action='store_true')
    p = sub.add_parser('build', help='build a game (other options go to scripts/build_ipa_from_nsp.py: see its --help)', allow_abbrev=False)
    p.add_argument('folder', help="the game's folder: base game, update and DLC packages")
    p.add_argument('--target', choices=TARGETS, default='mac', help='mac = a Mac app (default); ios = an IPA; ios-slim = an IPA without the game files; xcode = an Xcode project')
    p.add_argument('-k', '--keys', help='your prod.keys (default: $AETHERNX_KEYS, else ~/.switch/prod.keys)')
    p.add_argument('--engine', type=engine_id, choices=('horizonnative', 'auto', *engine_ids()), metavar='{aethernx,auto,' + ','.join(engine_ids()) + '}', default='horizonnative',
                   help='aethernx = the built-in engine (default); auto = the engine recommended for this game version (./aethernx engines recommend), '
                        'downloaded and installed first when missing (--no-install: refuse instead); nxkit or another installed engine (their own options, '
                        '--progress json, -o and what they pass on, are in docs/engines.md)')
    sub.add_parser('companion', help='AetherNX Companion on an iPhone or iPad: companion status [--json], companion install, companion ipa (docs/companion.md)', allow_abbrev=False)
    p = sub.add_parser('devices', help='the iPhones and iPads paired with this Mac, and the Apple teams it can sign with', allow_abbrev=False)
    p.add_argument('--json', action='store_true')
    p = sub.add_parser('install', help='build a game, sign it with your Apple team and install it on a paired iPhone or iPad (other options go to scripts/build_ipa_from_nsp.py)',
                       allow_abbrev=False)
    p.add_argument('folder', help="the game's folder: base game, update and DLC packages")
    p.add_argument('--device', help='the device: its UDID or its name (default: the only one connected; ./aethernx devices lists them)')
    p.add_argument('--team', help='your Apple team ID (default: $AETHERNX_TEAM, else the team this game was last signed with, else the only one with a certificate on this Mac)')
    p.add_argument('--files', choices=('auto', 'bundle', 'separate'), default='auto',
                   help='auto = separate on a cable with afcclient, else bundle (default); bundle = the game files inside the app; separate = a small app, and the files copied '
                        'to its Documents once, and not again while they are the same')
    p.add_argument('--icloud-container', help='sign with this iCloud container for automatic iCloud saves (your team must own it: iCloud.<…>); without it, choose a cloud saves folder in the app')
    p.add_argument('--launch', action='store_true', help='open the game on the device once it is installed')
    p.add_argument('--place', choices=('app', 'companion', 'auto'), default='app',
                   help='app = an app of its own (default); companion = inside AetherNX Companion, which runs it (docs/companion.md); auto = inside the Companion when this Mac '
                        'installed it on the device and it can run the game, else an app of its own')
    p.add_argument('--in-companion', action='store_const', dest='place', const='companion', help='the same as --place companion')
    p.add_argument('--progress', choices=('plain', 'json'), default='plain', help='json = one JSON event per line, as the build script writes them (docs/frontends.md)')
    p.add_argument('-k', '--keys', help='your prod.keys (default: $AETHERNX_KEYS, else ~/.switch/prod.keys)')
    p.add_argument('--api-key', help='an App Store Connect API key file (AuthKey_<ID>.p8) for signing, when Xcode has no Apple ID signed in (default: $AETHERNX_ASC_KEY)')
    p.add_argument('--api-key-id', help="the API key's ID (default: from the file's name, else $AETHERNX_ASC_KEY_ID)")
    p.add_argument('--api-issuer', help="the API key's issuer ID (default: $AETHERNX_ASC_ISSUER)")
    family = [e for e in engine_ids() if engine_sources_adapter(e) == 'nxnative']
    p.add_argument('--engine', type=engine_id, choices=('horizonnative', 'auto', *family), metavar='{aethernx,auto,' + ','.join(family) + '}', default='horizonnative',
                   help='aethernx = the built-in engine (default); auto = the engine recommended for this game version on an iPhone or iPad, installed first '
                        'when missing; or an installed nxnative-family engine')
    p = sub.add_parser('move-build', help="move a game's build folder and Mac apps to the builds folder ($AETHERNX_BUILDS), or back beside the game", allow_abbrev=False)
    p.add_argument('folder', help="the game's folder")
    p.add_argument('--to', help='the builds folder to move it to (default: $AETHERNX_BUILDS)')
    p.add_argument('--here', action='store_true', help='move it back beside the game')
    p.add_argument('--progress', choices=('plain', 'json'), default='plain', help='json = one JSON event per line, as the build script writes them (docs/frontends.md)')
    p = sub.add_parser('gather', help="put each game's base, updates and DLC together, one folder per game in a library folder", allow_abbrev=False)
    p.add_argument('paths', nargs='+', help='folders and packages (.nsp, .xci, .nsz, .xcz), anywhere')
    p.add_argument('--into', help='the library folder (default: the one folder given)')
    p.add_argument('--copy', action='store_true', help='copy every package and leave the originals (default: move on the same disk, copy from another)')
    p.add_argument('--dry-run', action='store_true', help='only say what would move, and where (with --json, as JSON)')
    p.add_argument('--json', action='store_true')
    p.add_argument('--progress', choices=('plain', 'json'), default='plain', help='json = one JSON event per line, as the build script writes them (docs/frontends.md)')
    p = sub.add_parser('decomp-init', help='function and symbol tables of an extracted game', allow_abbrev=False)
    p.add_argument('folder')
    p.add_argument('--json', action='store_true')
    p = sub.add_parser('lift', help='translate an extracted module to C with nxrt', allow_abbrev=False)
    p.add_argument('folder')
    p.add_argument('--module', default='main', help='the ExeFS module (default: main)')
    p.add_argument('--limit', type=int, default=0, help='at most this many functions (for a quick test)')
    p.add_argument('--json', action='store_true')
    compatibility.add_parser(sub)
    diagnosis.add_parser(sub)
    p = sub.add_parser('report', help='a zip for a bug report: logs, versions and settings, never game data', allow_abbrev=False)
    p.add_argument('target', help="the game's folder, its title ID or its Mac app")
    p.add_argument('--ios-log', metavar='FILE', help='log.txt from the iPhone or iPad (Files app)')
    p.add_argument('--out', metavar='FILE', help='the zip to write (default: AetherNX-report-<title ID>-<date>.zip here)')
    p = sub.add_parser('setup', help='create .venv and install the Python packages', allow_abbrev=False)
    p.add_argument('--tools', action='store_true', help='also the packages the developer tools need (unicorn, numpy: scripts/requirements-tools.txt)')
    p = sub.add_parser('doctor', help='check the tools and files a build needs', allow_abbrev=False)
    p.add_argument('--json', action='store_true')
    p = sub.add_parser('studio', help='build (once) and open AetherNX Studio', allow_abbrev=False)
    p.add_argument('--rebuild', action='store_true')
    engine_adapters.add_parser(sub)
    sub.add_parser('version', help='print the version')
    sub.add_parser('help', help='show this help')

    args, rest = ap.parse_known_args(argv)
    if rest and args.cmd not in ('build', 'install'): ap.error(f'unrecognized arguments: {" ".join(rest)}')
    if args.cmd in (None, 'help'): ap.print_help(); return 0
    if args.cmd == 'version': print(f'AetherNX {VERSION}'); return 0
    try:
        # The packing code uses what Python 3.12 has: on an older one (the python3 of Xcode is 3.9) these commands stopped on a TypeError of an import, and unpack only after
        # it had extracted every archive. setup, doctor and the rest that need none of it answer on any Python
        if args.cmd in NEEDS_PYTHON_312 and sys.version_info < (3, 12): raise CliError(T('setup.python_too_old', version=platform.python_version(), path=sys.executable))
        if args.cmd == 'build': return cmd_build(args, rest)
        if args.cmd == 'install': return cmd_install(args, rest)
        return {'devices': cmd_devices, 'report': cmd_report, 'compatibility': cmd_compatibility, 'diagnose': cmd_diagnose, 'scan': cmd_scan, 'unpack': cmd_unpack, 'decomp-init': cmd_decomp_init, 'lift': cmd_lift, 'setup': cmd_setup,
                'doctor': cmd_doctor, 'studio': cmd_studio, 'move-build': cmd_move_build, 'gather': cmd_gather, 'engines': engine_adapters.cmd_engines}[args.cmd](args)
    except (CliError, OSError) as e:   # an OSError no command turned into a sentence (a disk that went away, a folder it may not read): its text, not a traceback, on every channel
        msg = cli_text(e)
        as_json = progress_json(rest) if args.cmd == 'build' else args.cmd in ('move-build', 'gather', 'install') and args.progress == 'json'
        if as_json and not getattr(e, 'said', False):   # a build or an install refused before it starts too (no game there, its build on a disk that is not connected)
            print(json.dumps(messages.annotate({'ev': 'say', 't': round(time.time(), 3), 'msg': messages.wrap('[RED] ', msg)}), ensure_ascii=False), flush=True)
        print(f'aethernx: {msg}', file=sys.stderr)
        # A front end that runs a command without --progress json reads why it stopped from stderr: with AETHERNX_JSON_ERRORS=1, one more line, a JSON object
        # {"ev": "error", "msg", "msg_i18n"} (docs/frontends.md, Messages in the player's language)
        if os.environ.get('AETHERNX_JSON_ERRORS') == '1': print(json.dumps(messages.annotate({'ev': 'error', 'msg': msg}), ensure_ascii=False), file=sys.stderr)
        return 1
    except (engine_adapters.Stopped, KeyboardInterrupt) as e:   # as the build script: 143 for SIGTERM, 129 for SIGHUP, 130 for an interrupt (docs/frontends.md)
        signum = int(getattr(e, 'signum', signal.SIGINT))
        if args.cmd in ('move-build', 'gather') and args.progress == 'json':
            print(json.dumps({'ev': 'say', 't': round(time.time(), 3), 'msg': engine_adapters.STOP_TEXT.get(signum, '[RED] stopped')}, ensure_ascii=False), flush=True)
        return 128 + signum


if __name__ == '__main__':
    sys.exit(main())
