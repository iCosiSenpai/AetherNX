"""A game inside AetherNX Companion (scripts/game_module.py): how the module is packed, that a copy cut off leaves the game there as it was, that a save is carried over once
and never over another, and the IPA with games inside. No device, no Xcode and no game file: a folder stands for the app's container."""
import contextlib
import importlib
import io
import json
from pathlib import Path
import plistlib
import re
import shutil
import sys
import tempfile
import unittest
from unittest import mock
import zipfile

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / 'scripts'))
ci, di, gm = (importlib.import_module(n) for n in ('companion_install', 'device_install', 'game_module'))

TITLE = '0100A1B2C3D40000'
DYLIB = b'\xcf\xfa\xed\xfe' + bytes(8) + (6).to_bytes(4, 'little') + bytes(64)
DEV = {'udid': '00008150-0000000000000001', 'name': 'Fixture iPhone', 'connection': 'cable'}


def built_app(folder):   # what Xcode leaves of a module: an app's folder whose executable is a library
    app = Path(folder) / 'DmIOS.app'
    (app / 'dm').mkdir(parents=True); (app / '_CodeSignature').mkdir()
    (app / 'DmIOS').write_bytes(DYLIB); (app / 'dm' / 'launcher.json').write_text('{}'); (app / 'embedded.mobileprovision').write_text('a profile')
    (app / 'Info.plist').write_bytes(plistlib.dumps({'DMTitleID': TITLE, 'CFBundleExecutable': 'DmIOS', 'CFBundlePackageType': 'APPL', 'CFBundleURLTypes': [{}],
                                                     'UIApplicationSceneManifest': {}, 'UISupportedInterfaceOrientations': ['UIInterfaceOrientationLandscapeLeft']}))
    return app


class Container:
    """afcclient's commands on folders: <root>/<bundle ID>/Documents/…"""

    def __init__(self, root): self.root, self.cut, self.said, self.free = Path(root), '', [], 10 ** 12

    def __call__(self, cmd, timeout=None):
        bundle, args = cmd[cmd.index('--container') + 1], cmd[cmd.index('--') + 1:]
        self.said.append((bundle, *args))
        name, flags, paths = args[0], [a for a in args[1:] if a.startswith('-')], [a for a in args[1:] if not a.startswith('-')]
        there = lambda p: self.root / bundle / p.lstrip('/')   # noqa: E731
        out = ''
        if name == 'info' and there(paths[0]).exists():
            p = there(paths[0]); out = json.dumps({'st_size': p.stat().st_size, 'st_ifmt': 'S_IFDIR' if p.is_dir() else 'S_IFREG'}, indent=1)
        elif name == 'devinfo': out = json.dumps({'FSTotalBytes': 10 ** 12, 'FSFreeBytes': self.free}, indent=1)
        elif name == 'ls' and '-l' in flags and there(paths[0]).is_dir():
            out = '\n'.join(f"{'d' if p.is_dir() else '-'}rwxr-xr-x    1 mobile mobile {p.stat().st_size:10} 25 Dec 2026 00:58:08 {p.name}" for p in sorted(there(paths[0]).iterdir()))
        elif name == 'ls' and there(paths[0]).is_dir(): out = '\n'.join(['.', '..', *sorted(p.name for p in there(paths[0]).iterdir())])
        elif name == 'mkdir': there(paths[0]).mkdir(parents=True)
        elif name == 'rm': shutil.rmtree(there(paths[0])) if '-rf' in flags else there(paths[0]).unlink()
        elif name == 'mv': there(paths[0]).rename(there(paths[1]))
        elif name in ('put', 'get'):
            src, dst = (Path(paths[0]), there(paths[1])) if name == 'put' else (there(paths[0]), Path(paths[1]))
            if src.is_dir(): shutil.copytree(src, dst, dirs_exist_ok=True)
            else: shutil.copy(src, dst)
            if self.cut and dst.is_dir() and (dst / self.cut).is_file(): (dst / self.cut).write_bytes(b'')   # either way: the copy ended early
        return 0, out, ''   # afcclient exits 0 whatever happened


class Module(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(self.enterContext(tempfile.TemporaryDirectory(prefix='aethernx-module-')))
        self.box = Container(self.tmp / 'device')
        (self.tmp / 'device' / ci.BUNDLE_ID / 'Documents').mkdir(parents=True)
        self.there = gm.Device(DEV, ci.BUNDLE_ID, self.box)
        self.place = f'{gm.GAMES}/{TITLE}'
        self.home = self.tmp / 'device' / ci.BUNDLE_ID / self.place

    def framework(self): return gm.pack(built_app(self.tmp / 'build'), TITLE, self.tmp / 'module')

    def test_the_built_app_becomes_a_framework_with_nobodys_signature(self):
        fw = self.framework()
        self.assertEqual(fw.name, f'{TITLE}.framework')
        self.assertFalse((fw / '_CodeSignature').exists() or (fw / 'embedded.mobileprovision').exists())
        info = plistlib.loads((fw / 'Info.plist').read_bytes())
        self.assertEqual(info['CFBundlePackageType'], 'FMWK')
        self.assertNotIn('CFBundleURLTypes', info); self.assertNotIn('UIApplicationSceneManifest', info)
        self.assertIn('UISupportedInterfaceOrientations', info)   # the game reads its orientations there (front_ios.m plist_orientations)

    def test_only_a_library_is_a_module(self):
        lib, app = self.tmp / 'lib', self.tmp / 'app'
        lib.write_bytes(DYLIB); app.write_bytes(DYLIB[:12] + (2).to_bytes(4, 'little'))
        self.assertTrue(gm.is_library(lib)); self.assertFalse(gm.is_library(app))

    def test_a_game_goes_into_a_folder_of_its_own_and_replaces_its_old_copy(self):
        fw = self.framework()
        self.assertEqual(gm.push_module(self.there, fw, self.place), '')
        (self.home / 'save').mkdir(); (self.home / fw.name / 'old').write_text('from the build before')
        self.assertEqual(gm.push_module(self.there, fw, self.place), '')
        self.assertEqual(sorted(p.name for p in self.home.iterdir()), [fw.name, 'save'])
        self.assertFalse((self.home / fw.name / 'old').exists())

    def test_a_copy_cut_off_leaves_the_game_as_it_was(self):
        fw = self.framework(); gm.push_module(self.there, fw, self.place)
        (self.home / fw.name / 'mark').write_text('the copy that works')
        self.box.cut = 'DmIOS'
        self.assertNotEqual(gm.push_module(self.there, fw, self.place), '')
        self.assertTrue((self.home / fw.name / 'mark').is_file())
        self.assertEqual((self.home / fw.name / 'DmIOS').read_bytes(), DYLIB)
        self.box.cut = 'Info.plist'   # a small file cut short is no whole game either: the Companion would not list it
        self.assertIn('Info.plist', gm.push_module(self.there, fw, self.place)); self.assertTrue((self.home / fw.name / 'mark').is_file())

    def test_a_swap_that_stops_half_way_never_loses_the_module(self):
        fw = self.framework(); gm.push_module(self.there, fw, self.place); (self.home / fw.name / 'mark').write_text('before')
        said = self.box
        class Stops(Container):   # the second rename does not happen: afcclient says nothing of it
            def __call__(self, cmd, timeout=None):
                if cmd[-3] == 'mv' and cmd[-2].endswith('module.part'): return 0, '', ''
                return said(cmd, timeout)
        there = gm.Device(DEV, ci.BUNDLE_ID, Stops(self.tmp / 'device'))
        self.assertNotEqual(gm.push_module(there, fw, self.place), '')
        self.assertTrue((self.home / fw.name / 'mark').is_file())
        (self.home / fw.name).rename(self.home / 'module.old')   # the cable came out between the two renames: the next install starts from the module kept aside
        self.assertEqual(gm.push_module(self.there, fw, self.place), '')
        self.assertEqual([p.name for p in self.home.iterdir()], [fw.name])

    def test_the_save_of_the_games_own_app_is_carried_once_and_never_over_another(self):
        app = self.tmp / 'device' / (gm.OWN_APP + TITLE.lower()) / 'Documents'
        (app / 'save').mkdir(parents=True); (app / 'save' / 'slot').write_text('played in the app'); (app / 'pso_user.tsv').write_text('list')
        self.home.mkdir(parents=True)
        self.assertEqual(gm.carry_player_files(DEV, TITLE, self.there, self.place), ['pso_user.tsv', 'save'])
        self.assertEqual((self.home / 'save' / 'slot').read_text(), 'played in the app')
        (self.home / 'save' / 'slot').write_text('played in the Companion')
        self.assertEqual(gm.carry_player_files(DEV, TITLE, self.there, self.place), [])
        self.assertEqual((self.home / 'save' / 'slot').read_text(), 'played in the Companion')
        self.assertEqual((app / 'save' / 'slot').read_text(), 'played in the app')
        self.assertFalse([s for s in self.box.said if s[0].startswith(gm.OWN_APP) and s[1] not in ('info', 'ls', 'get')])   # the app is only read

    def test_what_the_player_made_comes_along_and_only_whole(self):
        app = self.tmp / 'device' / 'TEAM.io.example.game' / 'Documents'   # signed under the team's own bundle ID
        for name in ('save', 'system/mii', 'sdmc'): (app / name).mkdir(parents=True)
        (app / 'save' / 'slot').write_text('progress'); (app / 'system' / 'mii' / 'db').write_text('miis'); (app / 'save.sync').write_text('state'); (app / 'log.txt').write_text('no')
        for name in ('save_user2', 'save.work'): (app / name).mkdir()
        (app / 'save_user2' / 'slot').write_text('the other player'); (app / 'save.users').write_text('names'); (app / 'save.work' / 'half').write_text('no')
        (self.home / 'Mods').mkdir(parents=True); (self.home / 'Mods' / 'mine').write_text('here'); (app / 'Mods').mkdir(); (app / 'Mods' / 'theirs').write_text('there')
        carry = lambda: gm.carry_player_files(DEV, TITLE, self.there, self.place, 'TEAM.io.example.game')   # noqa: E731
        self.box.cut = 'last'; (app / 'save' / 'last').write_text('whole')
        with self.assertRaises(di.InstallError) as e: carry()
        self.assertEqual(e.exception.args[0].code, 'companion.game_save_failed'); self.assertFalse((self.home / 'save').exists())   # no save rather than half of one
        self.box.cut = ''
        self.assertEqual(carry(), ['save'])   # the rest came the first time, and stays
        self.assertEqual((self.home / 'save_user2' / 'slot').read_text(), 'the other player'); self.assertEqual((self.home / 'save.users').read_text(), 'names')
        self.assertFalse((self.home / 'save.work').exists())
        self.assertEqual(((self.home / 'save' / 'slot').read_text(), (self.home / 'system' / 'mii' / 'db').read_text(), (self.home / 'save.sync').read_text()), ('progress', 'miis', 'state'))
        self.assertEqual([p.name for p in (self.home / 'Mods').iterdir()], ['mine']); self.assertFalse((self.home / 'log.txt').exists())

    def test_a_second_player_alone_is_carried_too(self):
        app = self.tmp / 'device' / (gm.OWN_APP + TITLE.lower()) / 'Documents'; (app / 'save').mkdir(parents=True); (app / 'save_user3').mkdir()
        (app / 'save_user3' / 'slot').write_text('theirs'); self.home.mkdir(parents=True)
        self.assertEqual(gm.carry_player_files(DEV, TITLE, self.there, self.place), ['save_user3'])

    def test_the_companion_keeps_what_the_mac_carries(self):
        swift = (REPO / 'companion/Sources/Core/HeldGames.swift').read_text()
        kept = re.search(r'playerMade: Set<String> = \[([^\]]*)\]', swift)
        self.assertEqual(set(re.findall(r'"([^"]+)"', kept[1] if kept else '')), set(gm.PLAYER_MADE))
        self.assertIn('name.hasPrefix("save")', swift)   # and everything of a save (of_a_save)

    def test_two_games_in_one_ipa_count_their_stages_on(self):
        report = di.Report(True, 2)
        with contextlib.redirect_stdout(io.StringIO()) as out:
            for _ in range(2):
                report.another_build()
                for k in (1, 2, 3): report.build_line(json.dumps({'ev': 'stage', 'k': k, 'n': 3, 'name': 'x'})); report.build_line(json.dumps({'ev': 'stage_end', 'k': k, 'ok': True}))
                report.stage('pack'); report.end(True)
        told = [json.loads(ln) for ln in out.getvalue().splitlines()]
        self.assertEqual([e['k'] for e in told if e['ev'] == 'stage'], list(range(1, 9)))
        self.assertTrue(all(e['n'] >= e['k'] for e in told if e['ev'] == 'stage')); self.assertEqual([e['k'] for e in told if e['ev'] == 'stage_end'], list(range(1, 9)))

    def test_a_device_without_room_is_told_before_anything_is_copied(self):
        fw = self.tmp / f'{TITLE}.framework'; fw.mkdir(); (fw / 'DmIOS').write_bytes(bytes(1000))
        image = self.tmp / 'RomFS.img'; image.write_bytes(bytes(5000))
        ask = lambda: gm.room(self.there, fw, image, self.place)   # noqa: E731
        self.box.free = gm.SPARE + 5999
        self.assertEqual(ask(), (gm.SPARE + 5999, gm.SPARE + 6000))
        self.box.free += 1; self.assertIsNone(ask())
        self.home.mkdir(parents=True); self.box.free = gm.SPARE + 1000
        (self.home / 'romfs.img.part').write_bytes(bytes(4999)); self.assertEqual(ask(), (gm.SPARE + 1000, gm.SPARE + 1001))   # what a copy cut off left goes first
        (self.home / 'romfs.img').write_bytes(bytes(5000)); self.assertIsNone(ask())   # the files are there: only the module goes
        self.assertFalse([s for s in self.box.said if s[1] in ('put', 'mkdir', 'rm', 'mv')])

    def test_a_game_goes_inside_only_where_this_mac_put_the_companion_and_it_can_run_there(self):
        work = self.tmp / 'companion'
        ask = lambda title=TITLE: gm.takes(DEV, title, self.there)   # noqa: E731
        with (mock.patch.object(gm.ci, 'work_root', return_value=work), mock.patch.object(gm.shutil, 'which', return_value='/usr/bin/true') as which,
              mock.patch.object(gm, 'companion_signature', return_value=(ci.BUNDLE_ID, 'AB')) as signed):
            self.assertEqual(ask(), ('app', ''))   # never put there: nothing to say
            ci.write_record(work, device='another device'); self.assertEqual(ask(), ('app', ''))
            ci.write_record(work, device=DEV['udid']); self.assertEqual(ask(), ('', ''))
            with mock.patch.object(importlib.import_module('build_ipa_from_nsp'), 'profile_programs', return_value={1, 2}): own, why = ask()
            self.assertEqual((own, why.code), ('app', 'companion.game_programs'))
            which.return_value = None; self.assertEqual(ask()[1].code, 'companion.game_own_app'); which.return_value = '/usr/bin/true'
            signed.return_value = (None, None); own, why = ask()
            self.assertEqual((own, why.code), ('app', 'companion.game_own_app')); self.assertIn(DEV['name'], why)
            signed.return_value = (ci.BUNDLE_ID, 'AB'); shutil.rmtree(self.tmp / 'device' / ci.BUNDLE_ID)   # the person deleted it from the device
            self.assertEqual(ask()[0], 'app')

    def test_a_device_that_goes_away_during_the_copy_is_named_as_the_reason(self):
        made = self.framework(); documents = self.tmp / 'device' / ci.BUNDLE_ID / 'Documents'
        def leaves(device, framework, folder): shutil.rmtree(documents); return 'DmIOS did not reach the device whole'
        with (mock.patch.object(di, 'list_devices', return_value=[{**DEV, 'identifier': 'X', 'developer_mode': True}]), mock.patch.object(gm.shutil, 'which', return_value='/usr/bin/true'),
              mock.patch.object(gm, 'companion_signature', return_value=(ci.BUNDLE_ID, 'AB')), mock.patch.object(gm, 'Device', lambda dev, bundle, run=None: self.there),
              mock.patch.object(gm, 'build', return_value=(0, made, TITLE, self.tmp)), mock.patch.object(gm, 'push_module', leaves), contextlib.redirect_stdout(io.StringIO()) as out):
            self.assertEqual(gm.install(self.tmp, self.tmp / 'w', build_args=[], as_json=True), 1)
        self.assertIn('install.not_reachable', out.getvalue()); self.assertFalse((self.tmp / 'w' / 'xcode-module').exists())   # nothing recorded

    def test_the_later_of_the_two_installs_is_the_games_last_one(self):
        cli, work = importlib.import_module('aethernx_cli'), self.tmp / 'build'
        self.assertIsNone(cli.device_install_record(work))
        gm.remember(work, DEV, TITLE); rec = cli.device_install_record(work)
        self.assertEqual((rec['in_companion'], rec['device'], rec['device_name']), (True, DEV['udid'], DEV['name'])); self.assertNotIn('bundle_id', rec)
        (work / 'xcode').mkdir()
        for when, inside in (('2020-01-01T00:00:00Z', True), ('2999-01-01T00:00:00Z', False)):
            (work / 'xcode' / 'install.json').write_text(json.dumps({'bundle_id': 'io.example', 'device': DEV['udid'], 'installed': when}))
            self.assertEqual(cli.device_install_record(work)['in_companion'], inside)

    def test_the_command_puts_the_game_where_it_is_asked(self):
        cli = importlib.import_module('aethernx_cli')
        def run(*words, own=('', '')):
            with (mock.patch.object(gm, 'install', return_value=0) as inside, mock.patch.object(di, 'install', return_value=0) as app, mock.patch.object(gm, 'takes', return_value=own),
                  mock.patch.object(di, 'list_devices', return_value=[{**DEV, 'identifier': 'X', 'developer_mode': True}]), contextlib.redirect_stdout(io.StringIO()) as out):
                self.assertEqual(cli.main(['install', str(self.tmp), '--work-dir', str(self.tmp / 'w'), *words]), 0)
            return ('inside' if inside.called else 'app' if app.called else ''), out.getvalue()
        self.assertEqual(run()[0], 'app')
        self.assertEqual(run('--in-companion')[0], 'inside'); self.assertEqual(run('--place', 'companion')[0], 'inside')
        self.assertEqual(run('--place', 'auto'), ('inside', ''))
        self.assertEqual(run('--place', 'auto', own=('app', 'why not'), ), ('app', 'why not\n'))

    def test_no_app_of_the_game_means_nothing_to_carry(self):
        self.assertEqual(gm.carry_player_files(DEV, TITLE, self.there, self.place), [])

    def test_the_ipa_holds_the_games_in_frameworks_and_asks_for_the_memory(self):
        app = self.tmp / 'derived' / ci.APP_NAME
        (app / 'PlugIns' / 'W.appex').mkdir(parents=True); (app / 'AetherNXCompanion').write_bytes(b'app')
        fw = self.framework(); (fw / '_CodeSignature').mkdir(); (fw / '_CodeSignature' / 'CodeResources').write_text('mine')
        image = self.tmp / 'RomFS.img'; image.write_bytes(b'files' * 1000)
        ran = []
        with mock.patch.object(ci, 'generate_project'), mock.patch.object(di, 'stream', return_value=(0, '')), mock.patch.object(ci, 'built_app', return_value=app), \
             mock.patch.object(ci, 'work_root', return_value=self.tmp / 'work'), mock.patch.object(ci, 'run', side_effect=lambda cmd, timeout=0: ran.append(cmd) or (0, '', '')), \
             mock.patch.object(ci, 'STORED', 1000), contextlib.redirect_stdout(io.StringIO()):
            out = ci.build_ipa(self.tmp / 'out.ipa', games=[(fw, image)])
        with zipfile.ZipFile(out) as z:
            top = f'Payload/{ci.APP_NAME}/Frameworks/{TITLE}.framework/'
            names = [n for n in z.namelist() if n.startswith(top)]
            self.assertEqual(sorted(n[len(top):] for n in names), ['DmIOS', 'Info.plist', 'dm/launcher.json', 'romfs.img'])
            self.assertEqual(z.read(top + 'romfs.img'), image.read_bytes())
            self.assertEqual(z.getinfo(top + 'romfs.img').compress_type, zipfile.ZIP_STORED)
        self.assertTrue(any('--entitlements' in c and str(ci.ENTITLEMENTS / 'Memory.entitlements') in c for c in ran))


if __name__ == '__main__':
    unittest.main()
