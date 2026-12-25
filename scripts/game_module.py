#!/usr/bin/env python3
"""A game inside AetherNX Companion (docs/companion.md, Games inside the Companion): `./aethernx install --in-companion`.

The game is built as its own app is, but linked as a dynamic library (dm/ios/tools/build_ipa.sh DM_GAME_MODULE=YES), packed as <title ID>.framework and signed with the
certificate the Companion on the device was signed with: iOS runs code from an app's Documents only when the app's own team signed it. It then goes to the Companion's
Documents/Games/<title ID>/ with the game's files, so neither the Companion nor any other game is installed again, and the game needs no App ID of its own.

Documents/Games/<title ID>/   <title ID>.framework   the game's code, tables, shader libraries, texts and icon
                              romfs.img, aoc/        its files (scripts/push_romfs.sh)
                              save/, log.txt, …      what the game writes, as its own app does in Documents
"""
import contextlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import companion_install as ci
import device_install as di
from tool_messages import T

GAMES = 'Documents/Games'
OWN_APP = 'io.github.icosisenpai.horizonnative.'   # the bundle ID of a game's own app starts so (build_ipa.sh DM_BUNDLE_ID)
# What the player made with a game, in its own app's Documents as in the Companion, beside its saves: screenshots, the SD card, Miis and amiibo (system), mods and cheats.
# Carried over once, when the Companion's copy has no save yet; removing a game in the Companion keeps the same (HeldGames.swift, isKept)
PLAYER_MADE = ('album', 'sdmc', 'system', 'Mods', 'Cheats', 'Backups')
SAVE_WORK = re.compile(r'\.(work|new|lock|sync-tmp|part|tmp|partial)$')   # what a commit or a sync writes on its way: never a save


def of_a_save(name):
    """A file or folder of the game's saves: user 1's (save), users 2 to 8 (save_user2 …), the device's (save_device), the list of users (save.users), and each one's backups
    and state of its cloud copy: everything of a save starts with its name (docs/frontends.md)"""
    return name.startswith('save') and not SAVE_WORK.search(name)


SPARE = 500_000_000   # left free after the copy: the game writes its pipelines and saves, and a full iPhone stops both


def companion_signature():
    """(bundle ID, SHA-1 of the certificate) of the Companion this Mac installed last, or (None, None): a module is signed with the same one"""
    app = ci.built_app(ci.work_root())
    try: bundle = plistlib.loads((app / 'Info.plist').read_bytes())['CFBundleIdentifier']
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException): return None, None
    with tempfile.TemporaryDirectory(prefix='aethernx-cert-') as tmp:
        code, _, _ = di.run_text(['/usr/bin/codesign', '-d', f'--extract-certificates={tmp}/c', str(app)], timeout=60)
        leaf = Path(tmp) / 'c0'
        if code or not leaf.is_file(): return bundle, None
        out = subprocess.run(['/usr/bin/shasum', '-a', '1', str(leaf)], capture_output=True, text=True, timeout=30).stdout
    return bundle, (out.split() or [''])[0].upper() or None


def pack(app, title, out):
    """The built app as the framework <title ID>.framework in the folder `out`: what a sideloading tool signs inside an IPA, and what the Companion looks for"""
    dst = Path(out) / f'{title}.framework'
    shutil.rmtree(dst, ignore_errors=True); dst.parent.mkdir(parents=True, exist_ok=True)
    if sys.platform == 'darwin': subprocess.run(['/bin/cp', '-cR', str(app), str(dst)], check=True)   # a clone: no second copy on the disk
    else: shutil.copytree(app, dst, symlinks=True)   # the portable checks
    for name in ('_CodeSignature', 'embedded.mobileprovision', 'PkgInfo'):
        p = dst / name
        if p.is_dir(): shutil.rmtree(p)
        else: p.unlink(missing_ok=True)
    plist = dst / 'Info.plist'; info = plistlib.loads(plist.read_bytes())
    info['CFBundlePackageType'] = 'FMWK'
    for key in ('CFBundleURLTypes', 'UIApplicationSceneManifest', 'UILaunchScreen'): info.pop(key, None)   # an app's, which only the Companion is
    plist.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
    return dst


def takes(dev, title=None, there=None):
    """Whether `install --place auto` puts a game inside the Companion on this device: ('', '') when it does, else (own app, why), where the reason is empty on a device
    this Mac never put the Companion on: nothing is expected there, so nothing is said"""
    if not any(r.get('device') == dev['udid'] for r in ci.records(ci.read_record(ci.work_root()))): return 'app', ''
    if title:
        import build_ipa_from_nsp as builder   # it is large: imported only here
        if builder.profile_programs(int(title, 16)): return 'app', T('companion.game_programs')
    if not shutil.which('afcclient'): return 'app', T('companion.game_own_app', device=dev['name'], reason=T('companion.game_no_afc'))
    bundle_id, certificate = companion_signature()
    if not certificate or (there or Device(dev, bundle_id or ci.BUNDLE_ID)).kind('/Documents') != 'S_IFDIR':
        return 'app', T('companion.game_own_app', device=dev['name'], reason=T('companion.game_no_companion', device=dev['name']))
    return '', ''


def remember(work, dev, title):   # the bundle ID of the game's own app is kept: it may still be there, on this device or on another
    """The record of this install, beside the module's project: `scan --json` gives the later of it and of the own app's as the game's device_install"""
    path, own = Path(work) / 'xcode-module' / 'install.json', di.remembered(work).get('bundle_id')
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix('.tmp')
    tmp.write_text(json.dumps({'device': dev['udid'], 'device_name': dev['name'], 'title_id': title, 'in_companion': True, **({'bundle_id': own} if isinstance(own, str) else {}),
                               'installed': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())}, indent=1) + '\n')
    tmp.replace(path)


def is_library(binary):
    """The Mach-O file is a dynamic library (MH_DYLIB): an app's executable cannot be loaded into another process"""
    with open(binary, 'rb') as f: head = f.read(16)
    return head[:4] == b'\xcf\xfa\xed\xfe' and int.from_bytes(head[12:16], 'little') == 6


class Device:
    """The files of one app's container over AFC (afcclient): the channel push_romfs.sh streams a game's files through"""

    def __init__(self, dev, bundle_id, run=None):
        self.dev, self.bundle_id, self.run = dev, bundle_id, run or di.run_text

    def afc(self, *args, timeout=600):
        net = ['-n'] if self.dev['connection'] == 'network' else []
        return self.run(['afcclient', '-u', self.dev['udid'], '--container', self.bundle_id, *net, '--', *args], timeout=timeout)

    def kind(self, path):   # 'S_IFDIR', 'S_IFREG', or '' when it is not there
        m = re.search(r'"st_ifmt":\s*"(\w+)"', self.afc('info', path, timeout=60)[1])
        return m[1] if m else ''

    def listing(self, path):
        return [n for n in self.afc('ls', path, timeout=60)[1].splitlines() if n not in ('', '.', '..')] if self.kind(path) == 'S_IFDIR' else []

    def size(self, path):
        m = re.search(r'"st_size":\s*(\d+)', self.afc('info', path, timeout=60)[1])
        return int(m[1]) if m else -1

    def sizes(self, path):
        """{relative path: bytes} of every file under a folder on the device: one listing a folder. afcclient exits 0 whatever happened, so only this says what arrived"""
        found = {}
        for line in self.afc('ls', '-l', path, timeout=120)[1].splitlines():
            m = re.match(r'(\S)\S*\s+\d+\s+\S+\s+\S+\s+(\d+)\s+\d+ \w+ \d+ [\d:]+ (.+)$', line)
            if not m or m[3] in ('.', '..'): continue
            if m[1] == 'd': found.update({f'{m[3]}/{rel}': size for rel, size in self.sizes(f'{path}/{m[3]}').items()})
            else: found[m[3]] = int(m[2])
        return found

    def free(self):   # bytes free on the device, or -1 when it does not say
        m = re.search(r'"FSFreeBytes":\s*(\d+)', self.afc('devinfo', timeout=60)[1])
        return int(m[1]) if m else -1


def room(device, framework, image, folder):
    """(bytes free, bytes needed) when the device has no room for the game, else None. The module lands beside the one it replaces; an image of the same size already there is
    the one push_romfs.sh skips, and what a copy cut off left goes before the new one"""
    need = sum(p.stat().st_size for p in framework.rglob('*') if p.is_file()) + SPARE
    size = image.stat().st_size if image else 0
    if size and device.size(f'/{folder}/romfs.img') != size: need += size - max(device.size(f'/{folder}/romfs.img.part'), 0)
    free = device.free()
    return (free, need) if 0 <= free < need else None


def local_sizes(folder): return {p.relative_to(folder).as_posix(): p.stat().st_size for p in Path(folder).rglob('*') if p.is_file()}


def push_module(device, framework, folder):
    """The framework into the game's folder: copied beside the one there, every file checked, then put in its place, so a copy cut off leaves the game as it was. Returns why
    it could not, '' when it did"""
    part, final, old = f'/{folder}/module.part', f'/{folder}/{framework.name}', f'/{folder}/module.old'
    for path in ('/' + '/'.join(folder.split('/')[:i + 1]) for i in range(1, len(folder.split('/')))):
        if not device.kind(path): device.afc('mkdir', path)
    if device.kind(old):   # a swap cut off between its two renames: the module there before is whole
        if device.kind(final): device.afc('rm', '-rf', old)
        else: device.afc('mv', old, final)
    if device.kind(part): device.afc('rm', '-rf', part)
    device.afc('put', '-r', '-f', str(framework), part, timeout=3600)
    there = device.sizes(part)
    missing = [rel for rel, size in local_sizes(framework).items() if there.get(rel) != size]
    if missing: return f'{missing[0]} did not reach the device whole'
    if device.kind(final): device.afc('mv', final, old)
    device.afc('mv', part, final)
    if device.kind(final) != 'S_IFDIR':
        if device.kind(old): device.afc('mv', old, final)
        return 'the new copy could not take the place of the old one'
    if device.kind(old): device.afc('rm', '-rf', old)
    return ''


def carry_player_files(dev, title, companion, folder, bundle_id=None):
    """What the player made in the game's own app on this device into the Companion's copy, once: only when that copy has no save. The app keeps its own, untouched. Returns the
    names carried. Each is copied beside its place, compared with the app's own and only then put there, the save last: a copy cut off is no save, and the next install
    starts again. Raises InstallError then. bundle_id: the one the app was signed under, when the team could not have the usual one (install.json)"""
    app = Device(dev, OWN_APP + title.lower(), companion.run)
    if bundle_id and bundle_id != app.bundle_id and not app.listing('/Documents'): app = Device(dev, bundle_id, companion.run)
    names = app.listing('/Documents')
    saves = [n for n in names if of_a_save(n)]
    if companion.listing(f'/{folder}/save') or not any(app.listing(f'/Documents/{n}') for n in saves): return []
    # the pipelines the game asked for (pso_user.tsv) spare its first minutes; user 1's save goes last: with it there, the carry is done
    wanted_names = [*(n for n in (*PLAYER_MADE, 'pso_user.tsv') if n in names), *(n for n in saves if n != 'save'), *(['save'] if 'save' in saves else [])]
    done = []
    with tempfile.TemporaryDirectory(prefix='aethernx-save-') as tmp:
        for name in wanted_names:
            kind = app.kind(f'/Documents/{name}')
            if not kind or companion.size(f'/{folder}/{name}') > 0 and companion.kind(f'/{folder}/{name}') == 'S_IFREG' or companion.sizes(f'/{folder}/{name}'): continue   # the Companion's own stays
            local, there, part = Path(tmp) / name, f'/{folder}/{name}', f'/{folder}/{name}.part'
            is_dir = kind == 'S_IFDIR'; rec = ['-r'] if is_dir else []
            app.afc('get', *rec, f'/Documents/{name}', str(local), timeout=3600)
            if is_dir: local.mkdir(exist_ok=True)   # an empty folder may not come
            wanted = app.sizes(f'/Documents/{name}') if is_dir else {'': app.size(f'/Documents/{name}')}
            here = local_sizes(local) if is_dir else {'': local.stat().st_size if local.exists() else -1}
            if here == wanted and (here or not is_dir):
                if companion.kind(part): companion.afc('rm', '-rf', part)
                companion.afc('put', *rec, '-f', str(local), part, timeout=3600)
                here = companion.sizes(part) if is_dir else {'': companion.size(part)}
            if here != wanted: raise di.InstallError(T('companion.game_save_failed', device=dev['name'], file=name))
            if not wanted: continue   # nothing in it
            if companion.kind(there): companion.afc('rm', '-rf', there)
            companion.afc('mv', part, there)
            if companion.kind(there): done.append(name)
    return done


def build(folder, work, report, *, build_args, keys=None, certificate=None, python=sys.executable, environ=None):
    """The game in `folder` as a signed framework in <work>/module (unsigned without a certificate, for an IPA a sideloading tool signs). Returns (exit code, framework, title ID,
    the project's folder)"""
    environ, work = dict(os.environ if environ is None else environ), Path(work)
    logs = work / 'logs'; logs.mkdir(parents=True, exist_ok=True)
    # the project of the module, beside the one of the game's own app
    cmd = [python, str(di.BUILD_SCRIPT), str(folder), *(['-k', str(keys)] if keys else []), '--prepare-xcode', '--companion-module', '--keep-extracted', '--romfs', 'separate',
           '--progress', 'json', *build_args]
    code, _ = di.stream(cmd, report.build_line, env=environ)
    if code: return code, None, '', None
    project = work / 'xcode-module' / 'DmIOS.xcodeproj'
    if not project.is_dir(): raise di.InstallError(T('install.no_project', project=project))
    facts = di.project_facts(project)
    title = plistlib.loads((project.parent / 'Gen' / 'Info.plist').read_bytes())['DMTitleID']

    report.stage(di.SIGN)
    report.step(T('install.step_starting'))
    code, output = di.stream(['xcodebuild', '-project', str(project), '-scheme', facts['scheme'], '-configuration', 'Release', '-destination', 'generic/platform=iOS',
                              '-derivedDataPath', str(facts['output']), 'CODE_SIGNING_ALLOWED=NO', 'build'],
                             lambda ln: (s := di.xcode_step(ln)) and report.step(s), log=logs / 'module_build.log')
    app = facts['output'] / 'Build' / 'Products' / 'Release-iphoneos' / 'DmIOS.app'
    why = '' if code == 0 else next((ln.strip() for ln in output.splitlines() if ' error: ' in ln), '') or T('install.xcodebuild_exit', status=str(code))
    if not why and not is_library(app / 'DmIOS'): why = f'{app / "DmIOS"} is not a dynamic library'
    framework = None
    if not why:
        framework = pack(app, title, work / 'module')
        if certificate:
            code, _, err = di.run_text(['/usr/bin/codesign', '--force', '--sign', certificate, '--timestamp=none', str(framework)], timeout=300)
            if code: why = err.strip().splitlines()[-1] if err.strip() else 'codesign failed'
    if why:
        report.end(False, why)
        report.say(di.messages.wrap('[RED] ', T('install.sign_failed', device='AetherNX Companion', reason=why, log=logs / 'module_build.log')))
        return 1, None, title, None
    report.end(True)
    return 0, framework, title, project.parent


def install(folder, work, *, build_args, keys=None, device=None, launch=False, as_json=False, python=sys.executable, environ=None):
    """Build the game in `folder` as a module, sign it as the Companion is and copy it with its files into the Companion on the device. Returns the exit code"""
    environ, work = dict(os.environ if environ is None else environ), Path(work)
    dev = di.pick_device(di.list_devices(), device)
    if not shutil.which('afcclient'): raise di.InstallError(T('companion.game_no_afc'))
    bundle_id, certificate = companion_signature()
    there = Device(dev, bundle_id or ci.BUNDLE_ID)
    if not certificate or there.kind('/Documents') != 'S_IFDIR':
        raise di.InstallError(T('companion.game_no_companion', device=dev['name']))
    report = di.Report(as_json, 3)
    logs = work / 'logs'
    code, framework, title, project = build(folder, work, report, build_args=build_args, keys=keys, certificate=certificate, python=python, environ=environ)
    if code or framework is None or project is None: return code or 1

    # into the Companion
    report.stage(di.INSTALL)
    place = f'{GAMES}/{title}'
    short = room(there, framework, di.local_image(work), place)
    if short:
        free, need = short; gb = 10 ** 9
        said = T('companion.game_no_room', device=dev['name'], free=str(free // gb), need=str(-(-need // gb)), more=str(-(-(need - free) // gb)))
        report.end(False, said); report.say(di.messages.wrap('[RED] ', said))
        return 1
    why = push_module(there, framework, place)
    if why:
        if there.kind('/Documents') != 'S_IFDIR': why = T('install.not_reachable', device=dev['name'])   # it locked, or left the network, while the copy went on
        report.end(False, why); report.say(di.messages.wrap('[RED] ', T('companion.game_copy_failed', device=dev['name'], reason=why)))
        return 1
    own = di.remembered(work)
    if any(of_a_save(n) for n in carry_player_files(dev, title, there, place, own.get('bundle_id') if own.get('device') == dev['udid'] else None)): report.say(T('companion.game_save_carried'))
    report.end(True)

    # the game's files, once
    report.stage(di.COPY)
    def copy_line(ln):
        frac = di.percent_in(ln)
        if frac is not None: report.progress(frac)
        elif ln.strip(): report.step(ln.strip()[:120])
    code, output = di.stream(['bash', str(di.PUSH_SCRIPT), dev['udid'], there.bundle_id, str(project / 'Gen' / 'resources.env')], copy_line,
                             log=logs / 'module_copy.log', env={**environ, 'PUSH_FOLDER': place})
    if code:
        why = next((ln.strip() for ln in reversed(output.splitlines()) if '[RED]' in ln), '') or T('install.push_exit', status=str(code))
        report.end(False, why); report.say(di.messages.wrap('[RED] ', T('install.files_failed', device=dev['name'], reason=str(why).replace('[RED] ', ''))))
        return 1
    report.end(True)
    remember(work, dev, title)
    if launch:   # the Companion's own link starts the game; a game already running in it goes on, since one process runs one game
        code, _, err = di.run_text(['xcrun', 'devicectl', 'device', 'process', 'launch', '--device', dev['udid'], '--payload-url', f'aethernx-companion://game/{title}/play',
                                    there.bundle_id], timeout=90)
        if code: report.say(T('install.not_opened', reason=err.strip().splitlines()[-1] if err.strip() else T('install.no_reason')))
    report.say(T('companion.game_done', game=report.game.get('name') or title, device=dev['name']))
    return 0


def ipa(folders, out=None, *, files='bundle', keys=None, as_json=False):
    """An unsigned IPA of the Companion with these games inside, for a sideloading tool, which signs the app and its Frameworks together: one app and one App ID for every
    game. Returns the exit code"""
    import aethernx_cli as cli
    report, games = di.Report(as_json, 2), []
    for given in folders:
        folder = Path(given).expanduser().resolve()
        if not folder.is_dir(): raise di.InstallError(T('cli.no_such_folder', folder=folder))
        with contextlib.redirect_stdout(sys.stderr): g = cli.scan_game(folder, keys)
        if not g or g['kind'] == 'archives': raise di.InstallError(T('cli.no_game', folder=folder))
        work = Path(g['work_dir']); cli.prepare_work(folder, g['title_id'], work)
        report.another_build()
        code, framework, title, _ = build(folder, work, report, build_args=['--work-dir', str(work)], keys=Path(keys).expanduser() if keys else cli.default_keys())
        if code or framework is None: return code or 1
        if any(fw.name == framework.name for fw, _ in games): continue   # the same game in two folders: once
        image = di.local_image(work)
        if files == 'bundle' and image is None: raise di.InstallError(T('companion.game_no_image', folder=work))
        games.append((framework, image if files == 'bundle' else None))
    ci.build_ipa(out, as_json=as_json, games=games, report=report)
    return 0
