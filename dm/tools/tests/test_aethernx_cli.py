"""The aethernx command-line tool (scripts/aethernx_cli.py) on synthetic libraries and archives; no game files, keys or network.
scan: a game package dropped at the top of a library folder hides none of the game folders in it, a single game's folder with its update in a subfolder is one game, a
folder that cannot be read is an error beside the other folders' games, a game's Mac apps are only those built from it (DMTitleID), and the unpack hint names the archive.
unpack: a compressed tar comes out whole whatever 7-Zip is on the Mac, archives that give nothing a build takes are kept, --delete-archives deletes every volume, and an
encrypted archive fails at once. doctor checks the Metal compiler the shaders were tested with. setup installs the versions CI pins and imports each module it installed
(installing one that does not import again, once), and ios-slim keeps the extracted files. gather puts each game's base, updates and DLC in one folder of the
library (moved on one disk, copied with --copy, checked after), removes a second copy of the same file and the folders left empty, leaves what it does not
recognize and another file of the same name, never puts another game in a game's own folder, and a dry run moves nothing."""
import contextlib
import importlib
import io
import json
import os
import plistlib
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / 'scripts'))
cli = importlib.import_module('aethernx_cli')
device_install = importlib.import_module('device_install')
SEVEN_ZIP = shutil.which('7zz') or shutil.which('7z') or ''   # a real 7-Zip, to make the volumes and the encrypted archive that unpack is given


def nsp(path, size=68):   # a PFS0 header with no entries: the scan takes the title ID from the [title ID] in the name, as for a package with no ticket
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b'PFS0' + struct.pack('<II', 0, 0) + os.urandom(size))


def app(path, title_id=None):
    (path / 'Contents').mkdir(parents=True)
    info = {'CFBundleIdentifier': f'com.example.{path.stem.lower()}'}
    if title_id: info['DMTitleID'] = title_id
    with open(path / 'Contents/Info.plist', 'wb') as f: plistlib.dump(info, f)


def ipa(path, title_id):   # an IPA as the build makes it: Payload/<name>.app/Info.plist with DMTitleID
    with zipfile.ZipFile(path, 'w') as z:
        z.writestr(f'Payload/{path.stem}.app/Info.plist', plistlib.dumps({'CFBundleIdentifier': f'com.example.{path.stem.lower()}', 'DMTitleID': title_id}))
        z.writestr(f'Payload/{path.stem}.app/main', b'x' * 1000)


def run(*argv):   # (exit code, stdout, stderr) of the tool, in this process
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err): code = cli.main(list(argv))
    return code, out.getvalue(), err.getvalue()


def scan(*folders):
    import json
    code, out, err = run('scan', '--json', *map(str, folders))
    if code: raise AssertionError(f'scan exited {code}: {err}')
    d = json.loads(out)
    return {g['name']: g for g in d['games']}, d['errors']


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name).resolve()


class Scan(Base):
    def test_a_package_at_the_top_of_a_library_hides_no_game(self):
        lib = self.root / 'lib'
        nsp(lib / 'GameA/GameA [0100000000110000][v0].nsp'); nsp(lib / 'GameB/GameB [0100000000220000][v0].nsp')
        games, errors = scan(lib)
        self.assertEqual((sorted(games), errors), (['GameA', 'GameB'], []))
        nsp(lib / 'Stray [0100000000330000][v0].nsp')   # it used to make the library one game of three: no game listed, one error
        games, errors = scan(lib)
        self.assertEqual(sorted(games), ['GameA', 'GameB'])
        self.assertEqual([e['folder'] for e in errors], [str(lib)])
        self.assertIn('more than one game in the folder', errors[0]['message']); self.assertIn('listed on their own', errors[0]['message'])

    def test_a_cartridge_dump_without_a_title_id_is_the_base_of_the_update_beside_it(self):
        game = self.root / 'Hyrule'
        game.mkdir()
        (game / 'Hyrule Warriors (USA, Europe) (En,Ja).xci').write_bytes(bytes(0x100) + b'HEAD' + os.urandom(60))   # a No-Intro name: no [title ID]
        nsp(game / 'Hyrule Warriors [01002B00111A2800] v327680.nsp')   # a bare version, as the file it stands for
        games, errors = scan(game)
        self.assertEqual(errors, [])
        g = next(iter(games.values()))
        self.assertEqual((g['title_id'], [u['version'] for u in g['updates']]), ('01002B00111A2000', [327680]))
        (game / 'Other [0100000000550800][v65536].nsp').write_bytes(b'PFS0' + struct.pack('<II', 0, 0) + os.urandom(68))   # two games' updates: whose base it is cannot be told
        games, errors = scan(game)
        self.assertEqual(len(errors), 1)

    def test_a_game_the_nextendo_guide_opens_gets_its_version_from_its_profile(self):   # docs/online.md, Games and versions: the client names no game
        lib = self.root / 'lib'
        nsp(lib / 'MKW/MKW [0400C3F00006E000][v0].nsp'); nsp(lib / 'TotK/TotK [0100F2C0115B6000][v0].nsp'); nsp(lib / 'Other/Other [0100000000110000][v0].nsp')
        games, errors = scan(lib)
        self.assertEqual(errors, [])
        self.assertEqual({g['title_id']: g['nextendo_version'] for g in games.values()}, {'0400C3F00006E000': '1.8.0', '0100F2C0115B6000': None, '0100000000110000': None})

    def test_a_single_games_folder_with_its_update_in_a_subfolder_is_one_game(self):
        single = self.root / 'Single'
        nsp(single / 'Single [0100000000440000][v0].nsp'); nsp(single / 'Update/Single [0100000000440800][v65536].nsp')
        games, errors = scan(single)
        self.assertEqual((list(games), errors), (['Single'], []))
        self.assertEqual((games['Single']['folder'], [u['version'] for u in games['Single']['updates']]), (str(single), [65536]))

    @unittest.skipIf(os.geteuid() == 0, 'root reads any folder')
    def test_a_folder_that_cannot_be_read_is_an_error_beside_the_others(self):
        lib, locked = self.root / 'lib', self.root / 'locked'
        nsp(lib / 'GameA/GameA [0100000000110000][v0].nsp'); locked.mkdir(); locked.chmod(0)
        self.addCleanup(locked.chmod, 0o755)
        games, errors = scan(lib, locked)   # it was a traceback and exit 1: Studio showed the whole library failing
        self.assertEqual(list(games), ['GameA'])
        self.assertEqual([(e['folder'], e['message']) for e in errors], [(str(locked), 'cannot be read (Permission denied)')])

    def test_a_games_mac_apps_are_only_those_built_from_it(self):
        game = self.root / 'lib/GameA'
        nsp(game / 'GameA [0100000000110000][v0].nsp')
        app(game / 'GameA.app', '0100000000110000'); app(game / 'Another.app'); app(game / 'OtherGame.app', '0100000000770000')
        (game / 'Broken.app/Contents').mkdir(parents=True); (game / 'Broken.app/Contents/Info.plist').write_text('<plist><dict><key>')
        games, _ = scan(self.root / 'lib')
        self.assertEqual(games['GameA']['mac_apps'], [str(game / 'GameA.app')])   # Studio plays the first, and the Danger Zone removes them with their settings

    def test_the_unpack_hint_names_the_archive_quoted(self):
        lib = self.root / 'lib'; nsp(lib / 'GameA/GameA [0100000000110000][v0].nsp')
        archive = lib / "Loose Game's.zip"; archive.write_bytes(b'PK\x05\x06' + bytes(18))
        code, out, _ = run('scan', str(lib))
        self.assertEqual(code, 0)
        self.assertIn(f'run ./aethernx unpack {shlex.quote(str(archive))}', out)   # not the library folder, every archive of which unpack would extract into it

    def test_an_empty_folder_holds_no_game(self):   # tests.yml's Studio job checks the same through ./aethernx
        empty = self.root / 'empty'; empty.mkdir()
        self.assertEqual(scan(empty), ({}, []))


def fake_seven(folder):   # a 7-Zip that fails whatever it is asked: what reaches it is not extracted
    seven = folder / '7zz'; seven.write_text('#!/bin/sh\necho "7-Zip was asked" >&2\nexit 2\n'); seven.chmod(0o755)
    return str(seven)


class Unpack(Base):
    def tar_gz(self, name, members):
        path = self.root / name
        with tarfile.open(path, 'w:gz') as t:
            for m in members: t.add(m, arcname=m.name)
        return path

    def test_a_compressed_tar_comes_out_whole_with_7zip_installed(self):
        game = self.root / 'src/Game [0100000000550000][v0].nsp'; nsp(game, 4000)
        archive = self.tar_gz('Game.tar.gz', [game])
        seven = fake_seven(self.root)
        with mock.patch.object(cli.shutil, 'which', side_effect=lambda n, *a, **k: seven if n in ('7zz', '7z') else None):
            code, _, err = run('unpack', str(archive))   # 7-Zip took off the gzip layer only: Game.tar and no package
        self.assertEqual(code, 0, err)
        self.assertEqual((self.root / 'Game' / game.name).read_bytes(), game.read_bytes())

    def test_archives_that_give_no_game_are_kept(self):
        notes = self.root / 'src/readme.txt'; notes.parent.mkdir(); notes.write_text('notes')
        archive = self.tar_gz('Notes.tar.gz', [notes])
        code, _, err = run('unpack', str(archive), '--delete-archives')
        self.assertEqual(code, 1)
        self.assertIn('no game package', err); self.assertIn('the archives are kept', err)
        self.assertTrue(archive.is_file())

    def test_volumes_of_one_archive(self):
        for n in ('Game.part1.rar', 'Game.part2.rar', 'Game.part10.rar', 'Other.part1.rar', 'X.rar', 'X.r00', 'X.r01', 'Y.r00', 'A.7z.001', 'A.7z.002', 'B.7z.001', 'Plain.zip'):
            (self.root / n).write_bytes(b'')
        names = lambda arc: [p.name for p in cli.archive_volumes(self.root / arc)]
        self.assertEqual(names('Game.part1.rar'), ['Game.part1.rar', 'Game.part10.rar', 'Game.part2.rar'])
        self.assertEqual(names('X.rar'), ['X.r00', 'X.r01', 'X.rar'])
        self.assertEqual(names('A.7z.001'), ['A.7z.001', 'A.7z.002'])
        self.assertEqual(names('Plain.zip'), ['Plain.zip'])

    @unittest.skipUnless(SEVEN_ZIP, 'needs 7-Zip to make a multi-volume archive')
    def test_delete_archives_removes_every_volume(self):
        game = self.root / 'src/Game [0100000000550000][v0].nsp'; nsp(game, 6000)   # random bytes: more than one 2 KB volume
        subprocess.run([SEVEN_ZIP, 'a', '-v2k', '-mx0', '-bso0', '-bsp0', str(self.root / 'Vol.7z'), str(game)], check=True)
        volumes = sorted(self.root.glob('Vol.7z.0*'))
        self.assertGreater(len(volumes), 1)
        code, _, err = run('unpack', str(volumes[0]), '--delete-archives')
        self.assertEqual(code, 0, err)
        self.assertEqual(list(self.root.glob('Vol.7z.0*')), [])   # only the first one went before
        self.assertTrue(any(p.name == game.name for p in self.root.rglob('*.nsp') if 'src' not in p.parts))

    @unittest.skipUnless(SEVEN_ZIP, 'needs 7-Zip to make an encrypted archive')
    def test_an_encrypted_archive_fails_at_once(self):
        secret = self.root / 'secret.txt'; secret.write_text('x')
        subprocess.run([SEVEN_ZIP, 'a', '-pSECRET', '-mem=AES256', '-bso0', '-bsp0', str(self.root / 'Enc.zip'), str(secret)], check=True)
        # stdin an open pipe nobody writes to, as a terminal nobody types in: the password prompt waited there for good, unseen behind the captured output
        with tempfile.TemporaryFile('w+') as log:
            r = subprocess.Popen([str(REPO / 'aethernx'), 'unpack', str(self.root / 'Enc.zip')], stdin=subprocess.PIPE, stdout=log, stderr=log, text=True)
            try: code = r.wait(timeout=30)
            except subprocess.TimeoutExpired: r.kill(); r.wait(); code = None
            finally:
                if r.stdin: r.stdin.close()
            log.seek(0); text = log.read()
        self.assertEqual(code, 1, text or 'unpack waited for a password'); self.assertIn('could not extract Enc.zip (it is encrypted', text)


class Doctor(unittest.TestCase):
    def test_the_metal_compiler_of_the_tested_shaders_is_checked(self):
        for answer, ok in (((1, 'Another Metal compiler: install Xcode 27.2'), False), ((0, ''), True)):
            def run_out(cmd, timeout=20, answer=answer):
                if cmd[0] == 'xcodebuild': return 0, 'Xcode 27.2'
                if any(str(c).endswith('own_compilers.py') for c in cmd): return answer
                return 0, ''
            with self.subTest(ok=ok), mock.patch.object(cli, 'run_out', run_out):
                c = next(c for c in cli.doctor()['checks'] if c['name'].startswith('Metal compiler of the tested shaders'))
                self.assertEqual((c['ok'], c['required'], c['fix']), (ok, True, '' if ok else 'Another Metal compiler: install Xcode 27.2'))


class Pins(unittest.TestCase):
    def pins(self, path):   # {package: version} of a requirements file's name==version lines (an environment marker after ';' is left out)
        out = {}
        for line in path.read_text().splitlines():
            line = line.split('#', 1)[0].split(';', 1)[0].strip()
            if not line: continue
            m = re.fullmatch(r'([A-Za-z0-9_.-]+)==([0-9][A-Za-z0-9.]*)', line)
            self.assertIsNotNone(m, f'{path.name}: {line!r} is not pinned with ==')
            if m: out[m[1].lower()] = m[2]
        return out

    def test_setup_installs_the_versions_ci_tests(self):
        ci = self.pins(REPO / '.github/requirements/tools.txt')
        for name in ('requirements.txt', 'requirements-tools.txt'):
            mine = self.pins(REPO / 'scripts' / name)
            self.assertEqual({k: v for k, v in mine.items() if k in ci}, {k: ci[k] for k in mine if k in ci}, f'scripts/{name} and .github/requirements/tools.txt')
        self.assertEqual(set(self.pins(REPO / 'scripts/requirements.txt')) - set(ci), {'backports.zstd'})   # only Pythons before 3.14 need it, which CI does not run


class SetupCheck(Base):
    """./aethernx setup checks what pip installed by importing it, and installs again what does not import; the doctor counts a module only when it imports"""

    def setup(self, answers):
        """cmd_setup with pip and the import check faked: answers are the import check's results in turn. The commands it ran, as lists of words."""
        venv_py = self.root / '.venv/bin/python3'
        venv_py.parent.mkdir(parents=True); venv_py.touch()
        (self.root / 'scripts').mkdir()
        (self.root / 'scripts/requirements.txt').write_text((REPO / 'scripts/requirements.txt').read_text())
        calls, answers = [], list(answers)

        def fake_run(cmd, **_):
            calls.append([str(c) for c in cmd])
            if '-c' in cmd: return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps(answers.pop(0)), stderr='')
            return subprocess.CompletedProcess(cmd, 0)
        with mock.patch.object(cli, 'ROOT', self.root), mock.patch.object(cli.subprocess, 'run', fake_run), contextlib.redirect_stdout(io.StringIO()), \
                contextlib.redirect_stderr(io.StringIO()):
            try: return cli.cmd_setup(mock.Mock(tools=False)), calls
            except cli.CliError as e: return str(e), calls

    def test_everything_imports(self):
        result, calls = self.setup([{}])
        self.assertEqual(result, 0)
        self.assertEqual(len(calls), 2)   # pip, then the import check: nothing installed again
        self.assertEqual(json.loads(calls[1][-1]), cli.BUILD_MODULES)

    def test_a_module_that_does_not_import_is_installed_again_once(self):
        result, calls = self.setup([{'zbic': 'ImportError: dlopen failed'}, {}])
        self.assertEqual(result, 0)
        again = calls[2]
        self.assertEqual(again[again.index('install'):], ['install', '--disable-pip-version-check', '--force-reinstall', '--no-deps', cli.pinned_requirement('zbic')])
        self.assertRegex(cli.pinned_requirement('zbic'), r'^zbic==')

    def test_still_broken_after_the_second_install_is_an_error(self):
        result, calls = self.setup([{'zbic': 'ImportError: dlopen failed'}, {'zbic': 'ImportError: dlopen failed'}])
        self.assertEqual(result, 'installed, but these do not import: zbic (ImportError: dlopen failed)')
        self.assertEqual(sum('--force-reinstall' in c for c in calls), 1)

    def test_every_build_module_has_its_requirement(self):
        for name in cli.BUILD_MODULES:
            with self.subTest(name=name):
                self.assertTrue(cli.pinned_requirement(name), name)
        self.assertEqual(cli.pinned_requirement('backports.zstd').split(';')[1].strip(), 'python_version < "3.14"')

    def test_the_doctor_counts_a_module_only_when_it_imports(self):
        broken = self.root / 'mods/aethernx_broken_module'
        broken.mkdir(parents=True)
        (broken / '__init__.py').write_text('raise ImportError("built for another Python")\n')
        sys.path.insert(0, str(broken.parent)); self.addCleanup(sys.path.remove, str(broken.parent))
        self.assertTrue(cli.importable('aethernx_broken_module'))   # found
        self.assertFalse(cli.imports('aethernx_broken_module'))     # and broken
        self.assertTrue(cli.imports('json'))


class Targets(unittest.TestCase):
    def test_ios_slim_keeps_the_extracted_files(self):   # the build refuses --romfs separate without them: the image stays for the copy to the phone
        self.assertEqual(cli.TARGETS['ios-slim'][-1], '--keep-extracted')


class Devices(Base):
    """./aethernx devices and install: what the tool itself does before scripts/device_install.py takes over (dm/tools/tests/test_device_install.py has the rest)"""

    def game(self):
        folder = self.root / 'Stray'
        nsp(folder / 'Stray [0100000000990000][v0].nsp')
        return folder

    def test_a_scan_tells_the_last_install_on_a_device(self):
        folder = self.game()
        games, _ = scan(self.root)
        self.assertIsNone(games['Stray']['device_install'])
        record = folder / '0100000000990000_build/xcode/install.json'; record.parent.mkdir(parents=True)
        record.write_text('{"team": "A1B2C3D4E5", "bundle_id": "io.example.stray", "device": "U1", "device_name": "Phone", "installed": "2026-11-12T10:30:00Z", "other": 3}')
        games, _ = scan(self.root)
        self.assertEqual(games['Stray']['device_install'], {'team': 'A1B2C3D4E5', 'bundle_id': 'io.example.stray', 'device': 'U1', 'device_name': 'Phone',
                                                            'installed': '2026-11-12T10:30:00Z'})
        record.write_text('not JSON')   # a damaged record is no record, and no failed scan
        games, errors = scan(self.root)
        self.assertIsNone(games['Stray']['device_install']); self.assertEqual(errors, [])

    def test_install_hands_the_build_folder_and_the_options_over(self):
        folder = self.game()
        with mock.patch.object(device_install, 'install', return_value=0) as install:
            code, _, err = run('install', str(folder), '--device', 'Phone', '--team', 'A1B2C3D4E5', '--files', 'separate', '--launch', '--progress', 'json',
                               '-k', str(self.root / 'prod.keys'), '--language', 'it', '--allow-damaged')
        self.assertEqual(code, 0, err)
        (game_folder, work), options = install.call_args.args, install.call_args.kwargs
        self.assertEqual((game_folder, work), (folder, folder / '0100000000990000_build'))
        self.assertEqual(options['build_args'], ['--language', 'it', '--allow-damaged'])   # what the tool does not know goes to the packing script
        self.assertEqual((options['device'], options['team'], options['files'], options['launch'], options['as_json']), ('Phone', 'A1B2C3D4E5', 'separate', True, True))
        self.assertEqual(options['keys'], self.root / 'prod.keys')
        with mock.patch.object(device_install, 'install', return_value=0) as install:   # the build folder the packing script is told to use
            run('install', str(folder), '--work-dir', str(self.root / 'elsewhere'))
        self.assertEqual(install.call_args.args[1], self.root / 'elsewhere')

    def test_install_says_why_it_cannot_start(self):
        code, _, err = run('install', str(self.root / 'missing'))
        self.assertEqual(code, 1); self.assertIn('no such folder', err)
        (self.root / 'empty').mkdir()
        code, _, err = run('install', str(self.root / 'empty'))
        self.assertEqual(code, 1); self.assertIn('no game in', err)
        folder = self.game()
        with mock.patch.object(device_install, 'install', side_effect=device_install.InstallError('no iPhone or iPad is connected')):
            code, out, err = run('install', str(folder), '--progress', 'json')
        self.assertEqual(code, 1); self.assertIn('no iPhone or iPad is connected', err)
        import json
        self.assertEqual(json.loads(out)['msg'], '[RED] no iPhone or iPad is connected')   # a front end reads the reason as the build's own failures

    def test_devices_lists_devices_and_teams(self):
        phone = {'udid': 'U1', 'identifier': 'I1', 'name': 'Phone', 'model': 'iPhone 17 Pro', 'kind': 'iPhone', 'os': '27.2', 'connection': 'cable', 'paired': True, 'developer_mode': False}
        team = {'id': 'A1B2C3D4E5', 'name': 'Jane Doe', 'identity': 'Apple Development: Jane Doe (Z9Y8X7W6V5)'}
        with mock.patch.object(device_install, 'list_devices', return_value=[phone]), mock.patch.object(device_install, 'signing_teams', return_value=[team]):
            code, out, _ = run('devices')
            self.assertEqual(code, 0)
            self.assertIn('Phone: iPhone 17 Pro, 27.2, connected by cable, Developer Mode off  [U1]', out); self.assertIn('team A1B2C3D4E5: Jane Doe', out)
            import json
            code, out, _ = run('devices', '--json')
            self.assertEqual(json.loads(out), {'version': 1, 'devices': [phone], 'teams': [team]})
        with mock.patch.object(device_install, 'list_devices', side_effect=device_install.InstallError('devicectl could not list the devices')):
            code, _, err = run('devices')
        self.assertEqual(code, 1); self.assertIn('devicectl', err)


if __name__ == '__main__':
    unittest.main()


class Gather(Base):   # gather: a game's base, updates and DLC in one folder per game in a library folder (Studio's Add Folder), and nothing moved by a dry run
    A, B, C = '0100000000110000', '0100000000220000', '0100000000330000'

    def gather(self, *argv):
        code, out, err = run('gather', *map(str, argv))
        self.assertEqual(code, 0, err)
        return out

    def plan(self, *argv):
        return json.loads(self.gather('--dry-run', '--json', *argv))

    def listing(self, folder):
        return sorted(str(p.relative_to(folder)) for p in folder.rglob('*') if p.is_file())

    def test_an_update_and_a_dlc_beside_the_game_join_its_folder(self):
        lib = self.root / 'lib'
        nsp(lib / f'Game A/Game A [{self.A}][v0].nsp'); nsp(lib / 'Game A Update/Game A [0100000000110800][v65536].nsp')
        nsp(lib / 'Game A DLC/Game A Costume [0100000000111001][v0].nsp'); nsp(lib / f'Game B/Game B [{self.B}][v0].nsp')
        before = self.listing(lib)
        plan = self.plan(lib)
        self.assertEqual(self.listing(lib), before)   # a dry run moves nothing
        a = next(g for g in plan['games'] if g['title_id'] == self.A)
        self.assertEqual((a['name'], a['folder'], a['new_folder']), ('Game A', str(lib / 'Game A'), False))
        self.assertEqual([(r['kind'], r['action']) for r in a['parts']], [('base', 'stays'), ('update', 'move'), ('dlc', 'move')])
        self.assertEqual([r['action'] for g in plan['games'] if g['title_id'] == self.B for r in g['parts']], ['stays'])
        _, errors = scan(lib)
        self.assertEqual([e['folder'] for e in errors], [str(lib / 'Game A DLC'), str(lib / 'Game A Update')])   # before: an update and a DLC with no base, beside a game without them
        (lib / 'Game A DLC/.DS_Store').write_bytes(b'\0' * 16)   # Finder's: the folder counts as empty
        code, out, err = run('gather', str(lib), '--progress', 'json')
        self.assertEqual(code, 0, err)
        events = [json.loads(line) for line in out.splitlines()]
        self.assertEqual([e['name'] for e in events if e['ev'] == 'stage'], ['gather the packages', 'check every game folder'])
        self.assertTrue(all(e['ok'] for e in events if e['ev'] == 'stage_end'))
        self.assertEqual(self.listing(lib / 'Game A'), sorted(['Game A Costume [0100000000111001][v0].nsp', 'Game A [0100000000110800][v65536].nsp', f'Game A [{self.A}][v0].nsp']))
        self.assertEqual(sorted(p.name for p in lib.iterdir()), ['Game A', 'Game B'])   # the folders the moves left empty are removed
        self.assertEqual(events[-1]['msg'], f'2 games in {lib}, 2 packages gathered, 2 empty folders removed')
        games, errors = scan(lib)
        self.assertEqual((sorted(games), errors), (['Game A', 'Game B'], []))
        self.assertEqual([u['version'] for u in games['Game A']['updates']], [65536])

    def test_the_loose_packages_of_several_games_get_a_folder_each(self):
        lib = self.root / 'lib'
        nsp(lib / f'Game B [{self.B}][v0].nsp'); nsp(lib / 'Game B [0100000000220800][v131072].nsp'); nsp(lib / f'Game C [{self.C}][v0].nsp')
        nsp(lib / 'Mystery.nsp'); (lib / 'notes.txt').write_text('x')   # no title ID: left where it is
        plan = self.plan(lib)
        self.assertEqual([u['reason'] for u in plan['unknown']], ['no-title-id'])
        self.assertEqual([(g['name'], g['folder'], g['new_folder']) for g in plan['games']], [('Game B', str(lib / 'Game B'), True), ('Game C', str(lib / 'Game C'), True)])
        self.assertEqual([u['path'] for u in plan['unknown']], [str(lib / 'Mystery.nsp')])
        self.assertIn(f'[RED] the top of {lib} still holds Mystery.nsp', self.gather(lib))
        self.assertEqual(self.listing(lib), sorted(['Game B/Game B [0100000000220800][v131072].nsp', f'Game B/Game B [{self.B}][v0].nsp', f'Game C/Game C [{self.C}][v0].nsp', 'Mystery.nsp', 'notes.txt']))
        games, _ = scan(lib / 'Game B', lib / 'Game C')
        self.assertEqual(sorted(games), ['Game B', 'Game C'])

    def test_a_profile_names_the_new_folder_without_a_colon(self):
        lib, totk = self.root / 'lib', '0100F2C0115B6000'
        nsp(self.root / f'Downloads/totk [{totk}][v0].nsp')
        plan = self.plan(self.root / 'Downloads', '--into', lib)   # a library folder that is not there yet
        self.assertEqual(plan['games'][0]['folder'], str(lib / 'The Legend of Zelda - Tears of the Kingdom'))
        nsp(lib / 'The Legend of Zelda - Tears of the Kingdom/other.nsp')   # that name is another folder's
        plan = self.plan(self.root / 'Downloads', '--into', lib)
        self.assertEqual(plan['games'][0]['folder'], str(lib / f'The Legend of Zelda - Tears of the Kingdom [{totk}]'))

    def test_packages_from_elsewhere_join_the_librarys_folder_of_their_game(self):
        lib, downloads = self.root / 'lib', self.root / 'Downloads'
        nsp(lib / f'Game A/Game A [{self.A}][v0].nsp'); nsp(downloads / 'Game A [0100000000110800][v65536].nsp'); nsp(downloads / 'Game A [0100000000111002][v0].nsp')
        plan = self.plan(downloads, '--into', lib, '--copy')
        self.assertEqual([(g['folder'], [r['action'] for r in g['parts']]) for g in plan['games']], [(str(lib / 'Game A'), ['copy', 'copy'])])
        self.assertEqual(plan['games'][0]['name'], 'Game A')   # no base among them: the name of the base in the game's folder
        update = (downloads / 'Game A [0100000000110800][v65536].nsp').read_bytes()
        self.gather(downloads, '--into', lib, '--copy')
        self.assertEqual(len(self.listing(downloads)), 2)   # copied: the originals stay
        self.assertEqual((lib / 'Game A/Game A [0100000000110800][v65536].nsp').read_bytes(), update)
        self.assertFalse(any(p.suffix == '.partial' for p in lib.rglob('*')))
        plan = self.plan(downloads, '--into', lib, '--copy')   # now the same files are there: copying leaves them
        self.assertEqual([r['action'] for r in plan['games'][0]['parts']], ['there', 'there'])
        (downloads / 'Game A [0100000000111002][v0].nsp').write_bytes(b'PFS0' + bytes(200))   # another file of that name
        (lib / 'Game A/Game A [0100000000111002][v0].nsp').write_bytes(b'PFS0' + bytes(199) + b'x')   # and one of the same size, not the same bytes
        plan = self.plan(downloads, '--into', lib)   # moving: a second copy of the same file is removed
        self.assertEqual([r['action'] for r in plan['games'][0]['parts']], ['drop', 'conflict'])
        code, out, err = run('gather', str(downloads), '--into', str(lib))
        self.assertEqual(code, 0, err); self.assertIn('[RED] left as it is', out)
        self.assertEqual(self.listing(downloads), ['Game A [0100000000111002][v0].nsp'])   # the folder given stays
        self.assertEqual((lib / 'Game A/Game A [0100000000110800][v65536].nsp').read_bytes(), update)
        self.assertEqual(len(self.listing(lib / 'Game A')), 3)
        self.assertIn(f'1 game in {lib}, 0 packages gathered', out)

    def test_one_games_packages_at_the_top_of_a_library_get_a_folder(self):   # the scan reads that top as one game with the folders in it: no game listed
        lib = self.root / 'lib'
        nsp(lib / f'Game A/Game A [{self.A}][v0].nsp'); nsp(lib / f'Game B [{self.B}][v0].nsp'); nsp(lib / 'Game B [0100000000220800][v65536].nsp')
        plan = self.plan(lib)
        b = next(g for g in plan['games'] if g['title_id'] == self.B)
        self.assertEqual((b['folder'], b['new_folder'], [r['action'] for r in b['parts']]), (str(lib / 'Game B'), True, ['move', 'move']))
        self.gather(lib)
        games, errors = scan(lib)
        self.assertEqual((sorted(games), errors), (['Game A', 'Game B'], []))

    def test_a_single_games_folder_keeps_its_subfolders_and_takes_no_other_game(self):
        game, downloads = self.root / 'Game A', self.root / 'Downloads'
        nsp(game / f'Game A [{self.A}][v0].nsp'); nsp(game / 'Update/Game A [0100000000110800][v65536].nsp'); nsp(game / 'DLC/Game A Costume [0100000000111001][v0].nsp')
        nsp(downloads / 'Game A [0100000000110800][v131072].nsp'); nsp(downloads / f'Game B [{self.B}][v0].nsp')
        plan = self.plan(game)
        self.assertEqual([r['action'] for g in plan['games'] for r in g['parts']], ['stays'] * 3)   # its subfolders are its own
        plan = self.plan(downloads, '--into', game)   # a game's own folder: another game's folder in it would hide both
        self.assertEqual([(g['folder'], [r['action'] for r in g['parts']]) for g in plan['games']], [(str(game), ['move'])])
        self.assertEqual([u['reason'] for u in plan['unknown']], ['other-game'])

    def test_a_tidy_library_has_nothing_to_gather(self):
        lib = self.root / 'lib'
        nsp(lib / f'Game A/Game A [{self.A}][v0].nsp'); nsp(lib / 'Game A/Update/Game A [0100000000110800][v65536].nsp'); nsp(lib / f'Game B/Game B [{self.B}][v0].nsp')
        plan = self.plan(lib)
        self.assertEqual({r['action'] for g in plan['games'] for r in g['parts']}, {'stays'})
        self.assertEqual([g['folder'] for g in plan['games']], [str(lib / 'Game A'), str(lib / 'Game B')])   # Game A's folder, not its Update subfolder
        self.assertIn('0 packages gathered', self.gather(lib))

    def test_a_copy_that_cannot_finish_leaves_the_original_and_no_partial_file(self):
        lib, downloads = self.root / 'lib', self.root / 'Downloads'
        nsp(lib / f'Game A/Game A [{self.A}][v0].nsp'); nsp(downloads / 'Game A [0100000000110800][v65536].nsp')
        with mock.patch.object(cli.shutil, 'copystat', side_effect=OSError(28, 'No space left on device')):
            code, _, err = run('gather', str(downloads), '--into', str(lib), '--copy')
        self.assertEqual(code, 1); self.assertIn('No space left on device', err)
        self.assertTrue((downloads / 'Game A [0100000000110800][v65536].nsp').is_file())
        self.assertEqual(self.listing(lib), [f'Game A/Game A [{self.A}][v0].nsp'])

    def test_a_switch_2_nup_and_a_missing_path_are_left_as_they_are(self):
        nup = self.root / 'Game.nup'; nup.write_bytes(b'x' * 64)
        plan = self.plan(nup, self.root / 'gone', '--into', self.root / 'lib')
        self.assertEqual([(u['path'], u['reason'], u['why']) for u in plan['unknown']], [(str(nup), 'nup', 'a Switch 2 NUP holds the whole game already'), (str(self.root / 'gone'), 'missing', 'not there')])
        self.assertEqual(plan['games'], [])
        code, _, err = run('gather', str(nup), str(self.root / 'gone'))
        self.assertEqual(code, 1); self.assertIn('--into', err)   # two places and no library folder named


class Builds(Base):   # a builds folder (AETHERNX_BUILDS, Studio's Settings → Storage): where builds go, the record of where each is, move-build
    TID = '0100000000990000'

    def setUp(self):
        super().setUp()
        self.folder = self.root / 'Games' / 'My: Game'   # a name with a character a network share refuses
        nsp(self.folder / f'My Game [{self.TID}][v0].nsp')
        self.drive = self.root / 'Drive' / 'AetherNX'
        self.env = mock.patch.dict(os.environ, {'AETHERNX_BUILDS': str(self.drive)}); self.env.start(); self.addCleanup(self.env.stop)

    def game(self):
        games, errors = scan(self.folder)
        self.assertEqual(errors, [])
        return next(iter(games.values()))

    def built_here(self):   # a build beside the game, and its Mac app
        work = self.folder / f'{self.TID}_build'
        (work / 'extract/v0').mkdir(parents=True); (work / 'extract/v0/RomFS.img').write_bytes(os.urandom(300_000))
        (work / 'logs').mkdir(); os.symlink('../extract', work / 'logs/link')
        app(self.folder / 'My Game.app', self.TID); (self.folder / 'My Game.app/Contents/MacOS').mkdir(); (self.folder / 'My Game.app/Contents/MacOS/host').write_bytes(b'x' * 5000)
        return work

    def test_move_build_takes_only_this_games_ipas(self):   # a library folder can hold the IPAs of other games beside this one's packages
        work = self.folder / f'{self.TID}_build'
        (work / 'extract/v0').mkdir(parents=True); (work / 'extract/v0/RomFS.img').write_bytes(os.urandom(1000))
        ipa(self.folder / 'MyGame.ipa', self.TID); ipa(self.folder / 'OtherGame.ipa', '0100000000AA0000'); (self.folder / 'Broken.ipa').write_bytes(b'not a zip')
        self.assertEqual((cli.ipa_title(self.folder / 'MyGame.ipa'), cli.ipa_title(self.folder / 'Broken.ipa')), (self.TID, ''))
        code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 0, err)
        self.assertTrue((self.drive / 'My_ Game' / 'MyGame.ipa').is_file()); self.assertFalse((self.folder / 'MyGame.ipa').exists())
        self.assertTrue((self.folder / 'OtherGame.ipa').is_file()); self.assertTrue((self.folder / 'Broken.ipa').is_file())
        self.assertFalse((self.drive / 'My_ Game' / 'OtherGame.ipa').exists())

    def test_a_new_build_goes_to_the_builds_folder(self):
        g = self.game()
        self.assertEqual(g['work_dir'], str(self.drive / 'My_ Game' / f'{self.TID}_build'))
        self.assertEqual((g['work_reachable'], g['work_moves_to']), (True, None))
        with mock.patch.object(cli.os, 'execv') as execv:   # the build script is told where
            cli.main(['build', str(self.folder)])
        cmd = execv.call_args.args[1]
        self.assertEqual(cmd[cmd.index('--work-dir') + 1], g['work_dir'])
        self.assertEqual((self.folder / cli.BUILD_POINTER).read_text().strip(), g['work_dir'])   # recorded, so a later change of the setting keeps finding it

    def test_a_build_beside_the_game_stays_in_use_until_it_is_moved(self):
        work = self.built_here()
        g = self.game()
        self.assertEqual((g['work_dir'], g['work_moves_to']), (str(work), str(self.drive / 'My_ Game' / f'{self.TID}_build')))
        with mock.patch.object(device_install, 'install', return_value=0) as install:
            run('install', str(self.folder))
        self.assertEqual(install.call_args.args[1], work)
        self.assertNotIn('--work-dir', install.call_args.kwargs['build_args'])

    def test_move_build_takes_the_build_and_its_app_to_the_drive_and_back(self):
        work = self.built_here()
        before = cli.tree_listing(work)
        code, out, err = run('move-build', str(self.folder), '--progress', 'json')
        self.assertEqual(code, 0, err)
        events = [json.loads(line) for line in out.splitlines()]
        self.assertEqual([e['name'] for e in events if e['ev'] == 'stage'], ['copy the build to ' + str(self.drive / 'My_ Game'), 'check the copy', 'remove the original'])
        there = self.drive / 'My_ Game' / f'{self.TID}_build'
        self.assertFalse(work.exists()); self.assertFalse((self.folder / 'My Game.app').exists())
        self.assertEqual(cli.tree_listing(there), before)
        self.assertTrue(os.path.islink(there / 'logs/link'))
        g = self.game()
        self.assertEqual((g['work_dir'], g['mac_apps'], g['work_moves_to']), (str(there), [str(self.drive / 'My_ Game' / 'My Game.app')], None))
        with mock.patch.dict(os.environ, {'AETHERNX_BUILDS': ''}):   # the setting off: the recorded build is still the game's, and can come back
            g = self.game()
            self.assertEqual((g['work_dir'], g['work_moves_to']), (str(there), str(work)))
            code, _, err = run('move-build', str(self.folder), '--here')
            self.assertEqual(code, 0, err)
            self.assertEqual(cli.tree_listing(work), before)
            self.assertFalse((self.folder / cli.BUILD_POINTER).exists())
            self.assertFalse((self.drive / 'My_ Game').exists())   # the game's folder on the drive goes with the last of it
            self.assertEqual(self.game()['mac_apps'], [str(self.folder / 'My Game.app')])

    def test_a_move_that_cannot_finish_leaves_the_original(self):
        work = self.built_here()
        there = self.drive / 'My_ Game' / f'{self.TID}_build'
        (self.drive / 'My_ Game' / 'My Game.app').mkdir(parents=True)   # something in the way
        code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 1); self.assertIn('is there already', err)
        self.assertTrue(work.is_dir()); self.assertFalse(there.exists())
        shutil.rmtree(self.drive / 'My_ Game')
        with mock.patch.object(cli, 'copy_file', side_effect=OSError(28, 'No space left on device')):
            code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 1); self.assertIn('No space left on device', err); self.assertIn('the original is unchanged', err)
        self.assertTrue(work.is_dir()); self.assertFalse(there.exists())   # the partial copy is removed, the original kept
        self.assertFalse((self.drive / 'My_ Game').exists())   # and the game's folder the move made there
        with mock.patch.object(cli, 'keeps_links', return_value=False):   # a share that does not keep the build's link
            code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 1); self.assertIn('does not keep symbolic links', err); self.assertTrue(work.is_dir())

    def test_a_build_on_a_disk_that_is_not_connected(self):
        gone = Path('/Volumes/AetherNX test drive that is not there/My Game/' + f'{self.TID}_build')
        (self.folder / cli.BUILD_POINTER).write_text(f'{gone}\n')
        g = self.game()
        self.assertEqual((g['work_dir'], g['work_reachable'], g['work_moves_to']), (str(gone), False, None))
        code, _, err = run('install', str(self.folder))
        self.assertEqual(code, 1); self.assertIn('which is not connected', err)
        (self.folder / cli.BUILD_POINTER).write_text(f'{self.drive}/deleted/{self.TID}_build\n')   # a recorded build that was deleted: the next one goes where the setting says
        self.assertEqual(self.game()['work_dir'], str(self.drive / 'My_ Game' / f'{self.TID}_build'))
