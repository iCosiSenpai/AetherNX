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
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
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


def tik_nsp(path, title_id, size=100):   # a PFS0 with one ticket, <title ID><16 zeros>.tik: the title ID and the kind come from it, whatever the file is called
    name = (title_id + '0' * 16 + '.tik').encode() + b'\0'
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b'PFS0' + struct.pack('<III', 1, len(name), 0) + struct.pack('<QQII', 0, 0, 0, 0) + name + os.urandom(size))


def running(pid):   # whether pid is a live process (a zombie is not)
    stat = subprocess.run(['ps', '-o', 'stat=', '-p', str(pid)], capture_output=True, text=True).stdout.strip()
    return bool(stat) and not stat.startswith('Z')


def kill_if_running(pid):
    with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(pid, signal.SIGKILL)


def signal_self_when(condition, sig, timeout=30.0):   # a thread that sends sig to this process once condition() holds; → [the monotonic time it was sent]
    sent = []
    def go():
        end = time.monotonic() + timeout
        while not condition():
            if time.monotonic() > end: return
            time.sleep(0.01)
        sent.append(time.monotonic()); os.kill(os.getpid(), sig)
    t = threading.Thread(target=go, daemon=True); t.start()
    return t, sent



class KeyedContents(unittest.TestCase):
    """A package that names its game neither by a ticket nor by a [title ID] (a base game NSP in standard crypto) is read with the player's prod.keys, as the build reads
    it; the others are not opened with the keys. No real keys: the packing script's reader is a stand-in"""
    def builder(self, answer):   # answer: what every package reads as, or {file name: what it reads as}, or an exception
        calls = []
        class BuildError(Exception): pass
        class Reader:
            @staticmethod
            def contents(paths):
                calls.append([Path(x).name for x in paths])
                if isinstance(answer, Exception): raise BuildError(str(answer))
                return {x: answer[Path(x).name] if isinstance(answer, dict) else answer for x in paths}
        @contextlib.contextmanager
        def package_reader(repo, keys, env):
            yield Reader
        b = type('Builder', (), {'BuildError': BuildError, 'package_reader': staticmethod(package_reader)})
        return b, calls

    def test_unnamed_package_is_read_with_the_keys(self):
        with tempfile.TemporaryDirectory() as t:
            d = Path(t); base, update, keys = d / 'Game.nsp', d / 'Game update [v0].nsp', d / 'prod.keys'
            nsp(base); tik_nsp(update, '0100000000AB0800'); keys.write_text('header_key = 00\n')
            b, calls = self.builder([('Application', 0x0100000000AB0000, 0)])
            out = cli.keyed_contents(b, keys)([base, update])
            self.assertEqual(out[base], [('Application', 0x0100000000AB0000, 0)])
            self.assertEqual(out[update], [('Patch', 0x0100000000AB0800, 0)])
            self.assertEqual(calls, [['Game.nsp']], 'only the package that names nothing is opened with the keys')

    def test_an_update_whose_name_gives_no_version_is_read_with_the_keys(self):   # else version 0: the scan's version and recommendation would be the base game's
        with tempfile.TemporaryDirectory() as t:
            d = Path(t); update, named, keys = d / 'Game update.nsp', d / 'Game update 2 [v65536].nsp', d / 'prod.keys'
            tik_nsp(update, '0100000000AB0800'); tik_nsp(named, '0100000000AB0800'); keys.write_text('header_key = 00\n')
            b, calls = self.builder({'Game update.nsp': [('Patch', 0x0100000000AB0800, 196608)]})
            out = cli.keyed_contents(b, keys)([update, named])
            self.assertEqual(out[update], [('Patch', 0x0100000000AB0800, 196608)])
            self.assertEqual(out[named], [('Patch', 0x0100000000AB0800, 65536)])
            self.assertEqual(calls, [['Game update.nsp']], 'a package whose name gives its version is not opened')
            self.assertEqual(cli.keyed_contents(b, None)([update])[update], [('Patch', 0x0100000000AB0800, 0)])   # without keys: its keyless reading
            b, _ = self.builder(RuntimeError('the keys lack master key 13'))
            self.assertEqual(cli.keyed_contents(b, keys)([update])[update], [('Patch', 0x0100000000AB0800, 0)])   # keys that cannot open it: the same

    def test_every_scan_of_a_build_or_install_gets_the_keys_given(self):   # -k, not only $AETHERNX_KEYS or ~/.switch/prod.keys
        with tempfile.TemporaryDirectory() as t:
            d = Path(t); folder, keys = d / 'Some Game', d / 'mine' / 'prod.keys'
            folder.mkdir(); keys.parent.mkdir(); keys.write_text('x\n')
            for argv in (['build', folder, '-k', keys, '--engine', 'nxnative', '--progress', 'json'], ['build', folder, '-k', keys, '--engine', 'auto'],
                         ['build', folder, '-k', keys, '--engine', 'nxkit'], ['install', folder, '-k', keys, '--engine', 'nxnative'],
                         ['install', folder, '-k', keys], ['build', folder, '-k', keys]):
                seen = []
                def scan_game(f, k=None, seen=seen, argv=argv):
                    seen.append(k)
                    if argv == ['build', folder, '-k', keys]: raise cli.CliError('stop here')   # the HorizonNative build's scan, before os.execv
                    return None
                with self.subTest(argv=argv[2:]), mock.patch.object(cli, 'scan_game', scan_game), mock.patch.object(cli.os, 'execv', side_effect=SystemExit(0)), \
                        mock.patch.dict(os.environ, {'AETHERNX_KEYS': ''}):
                    try: run(*map(str, argv))
                    except SystemExit: pass
                    self.assertEqual(seen, [keys])

    def test_without_keys_the_package_keeps_its_reason(self):
        with tempfile.TemporaryDirectory() as t:
            d = Path(t); base = d / 'Game.nsp'; nsp(base)
            b, calls = self.builder([('Application', 0x0100000000AB0000, 0)])
            out = cli.keyed_contents(b, None)([base])
            self.assertIsInstance(out[base], str); self.assertIn('no ticket', out[base]); self.assertEqual(calls, [])
            out = cli.keyed_contents(b, d / 'missing.keys')([base])
            self.assertIsInstance(out[base], str); self.assertEqual(calls, [])

    def test_keys_that_cannot_open_it_say_so(self):
        with tempfile.TemporaryDirectory() as t:
            d = Path(t); base, keys = d / 'Game.nsp', d / 'prod.keys'
            nsp(base); keys.write_text('header_key = 00\n')
            b, _ = self.builder(RuntimeError('the keys lack master key 13'))
            out = cli.keyed_contents(b, keys)([base])
            self.assertIsInstance(out[base], str)
            self.assertIn('no ticket', out[base]); self.assertIn('read with prod.keys: the keys lack master key 13', out[base])

class Signals(unittest.TestCase):   # a SIGTERM or SIGHUP the command under test does not handle must not end the test run: it is swallowed here, and the test fails instead
    def setUp(self):
        super().setUp()
        guard = {s: signal.signal(s, lambda *a: None) for s in (signal.SIGTERM, signal.SIGHUP)}
        self.addCleanup(lambda: [signal.signal(s, h) for s, h in guard.items()])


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

    def test_an_archive_that_gave_nothing_is_kept_whatever_the_folder_held(self):
        there = self.root / 'lib'; there.mkdir(); nsp(there / 'Old [0100000000440000][v0].nsp', 4000)
        notes = self.root / 'src/readme.txt'; notes.parent.mkdir(); notes.write_text('notes')
        archive = self.tar_gz('lib/Notes.tar.gz', [notes])
        code, _, err = run('unpack', str(archive), '--out', str(there), '--delete-archives')
        self.assertEqual(code, 1); self.assertTrue(archive.is_file()); self.assertIn('the archives are kept', err)
        game = self.root / 'src/Game [0100000000550000][v0].nsp'; nsp(game, 4000)
        good = self.tar_gz('lib/Game.tar.gz', [game])
        code, _, err = run('unpack', str(there), '--delete-archives')   # two archives: the one that gave its game goes, the other stays
        self.assertEqual(code, 0, err); self.assertFalse(good.is_file()); self.assertTrue(archive.is_file()); self.assertIn('Notes.tar.gz is kept', err)

    def test_an_unpack_that_stops_among_its_moves_leaves_the_folder_as_it_was(self):
        game = self.root / 'src/Game [0100000000550000][v0].nsp'; nsp(game, 4000); notes = self.root / 'src/a.txt'; notes.write_text('a')
        archive = self.tar_gz('Game.tar.gz', [notes, game]); there = self.root / 'lib'; there.mkdir()
        real, calls = cli.rename_no_replace, []
        def fails(src, dst):
            calls.append(dst)
            if len(calls) == 2: raise OSError(28, 'No space left on device')
            return real(src, dst)
        with mock.patch.object(cli, 'rename_no_replace', fails): code, _, _ = run('unpack', str(archive), '--out', str(there))
        self.assertEqual(code, 1); self.assertEqual(list(there.iterdir()), []); self.assertTrue(archive.is_file())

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
                                                            'installed': '2026-11-12T10:30:00Z', 'in_companion': False})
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


class GatherIdentity(Base):   # audit 2026-12-17, findings 1 and 2: gather never removes or replaces the only copy of a package
    A, gather, plan = Gather.A, Gather.gather, Gather.plan

    def test_a_path_in_another_letter_case_is_the_same_folder_and_nothing_is_removed(self):
        games = self.root / 'Games'
        tik_nsp(games / 'Zelda/Zelda.nsp', '0100000000AB0000', 4000); tik_nsp(games / 'Zelda/Zelda Update.nsp', '0100000000AB0800', 3000)
        before = {p.name: p.read_bytes() for p in (games / 'Zelda').iterdir()}
        alias = self.root / 'games' / 'Zelda'   # typed in another case: the same folder on a case-insensitive disk
        if not alias.exists(): alias = Path('/System/Volumes/Data' + str(games / 'Zelda'))   # else the same folder through the data volume's own path
        self.assertTrue(os.path.samefile(alias, games / 'Zelda'))
        plan = self.plan(alias, '--into', games)
        self.assertEqual([r['action'] for g in plan['games'] for r in g['parts']], ['stays', 'stays'])
        self.gather(alias, '--into', games)
        self.assertEqual({p.name: p.read_bytes() for p in (games / 'Zelda').iterdir()}, before)

    def test_two_packages_of_one_name_never_replace_each_other(self):
        lib = self.root / 'lib'; lib.mkdir()
        base, update, other = self.root / 'src/Base/Game.nsp', self.root / 'src/Update/Game.nsp', self.root / 'src/Case/GAME.nsp'
        tik_nsp(base, '0100000000AB0000', 4000); tik_nsp(update, '0100000000AB0800', 3000); tik_nsp(other, '0100000000AB1001', 2000)   # its DLC, a name in another case
        data = {p: p.read_bytes() for p in (base, update, other)}
        plan = self.plan(base.parent, update.parent, other.parent, '--into', lib)
        self.assertEqual([(r['kind'], r['action']) for r in plan['games'][0]['parts']], [('base', 'move'), ('update', 'conflict'), ('dlc', 'conflict')])
        code, out, err = run('gather', str(base.parent), str(update.parent), str(other.parent), '--into', str(lib))
        self.assertEqual(code, 0, err); self.assertIn('[RED] left as it is', out)
        self.assertEqual((lib / 'Game/Game.nsp').read_bytes(), data[base])
        self.assertEqual((update.read_bytes(), other.read_bytes()), (data[update], data[other]))

    def test_a_move_never_replaces_a_file_that_appeared_since_the_plan(self):
        lib, downloads = self.root / 'lib', self.root / 'Downloads'
        nsp(lib / f'Game A/Game A [{self.A}][v0].nsp'); nsp(downloads / 'Game A [0100000000110800][v65536].nsp', 300)
        update = (downloads / 'Game A [0100000000110800][v65536].nsp').read_bytes()
        planned = cli.gather_plan
        def plan_then_a_file_appears(*a, **k):
            plan = planned(*a, **k)
            for g in plan['games']:
                for r in g['parts']:
                    if r['action'] == 'move': (Path(g['folder']) / r['name']).write_bytes(b'written meanwhile')
            return plan
        with mock.patch.object(cli, 'gather_plan', plan_then_a_file_appears):
            code, out, err = run('gather', str(downloads), '--into', str(lib))
        self.assertEqual(code, 0, err); self.assertIn('[RED] left as it is', out)
        self.assertEqual((downloads / 'Game A [0100000000110800][v65536].nsp').read_bytes(), update)
        self.assertEqual((lib / 'Game A/Game A [0100000000110800][v65536].nsp').read_bytes(), b'written meanwhile')


def stalling_seven(folder, pid_file, rc=0, seconds=8):   # a 7-Zip that writes part of a package into its -o folder, then works (at most `seconds`), then exits rc
    seven = folder / '7zz'
    seven.write_text('#!/bin/sh\nfor a in "$@"; do case "$a" in -o*) d="${a#-o}";; esac; done\n'
                     f'echo $$ > "{pid_file}"\nprintf PFS0partial > "$d/Game [0100000000550000][v0].nsp"\n'
                     + ('echo "ERROR: CRC Failed : Game [0100000000550000][v0].nsp" >&2\n' if rc else '')
                     + f'i=0; while [ $i -lt {int(seconds * 10)} ]; do sleep 0.1; i=$((i+1)); done\nexit {rc}\n')
    seven.chmod(0o755)
    return str(seven)


class UnpackSafety(Signals, Base):   # audit 2026-12-17, findings 3, 11 and 12
    def which(self, seven):
        return mock.patch.object(cli.shutil, 'which', side_effect=lambda n, *a, **k: seven if n in ('7zz', '7z') else None)

    def test_an_archive_never_replaces_a_file_already_there(self):
        game = self.root / 'Game'; nsp(game / 'Game.nsp', 5000); base = (game / 'Game.nsp').read_bytes()
        other = self.root / 'mk/Game.nsp'; nsp(other, 100)
        with zipfile.ZipFile(game / 'Update.zip', 'w') as z: z.write(other, 'Game.nsp'); z.writestr('Readme.txt', 'notes')
        code, out, err = run('unpack', str(game), '--json')
        self.assertEqual(code, 0, err)
        self.assertEqual((game / 'Game.nsp').read_bytes(), base)
        self.assertEqual((game / 'Game (2).nsp').read_bytes(), other.read_bytes())
        self.assertEqual(json.loads(out)['renamed'], [{'from': str(game / 'Game.nsp'), 'to': str(game / 'Game (2).nsp')}])
        self.assertIn('Game (2).nsp', err)
        code, out, err = run('unpack', str(game), '--json')   # the same archive again: the same files are there, nothing is added
        self.assertEqual(code, 0, err)
        self.assertEqual(sorted(p.name for p in game.iterdir()), ['Game (2).nsp', 'Game.nsp', 'Readme.txt', 'Update.zip'])
        self.assertEqual(json.loads(out)['renamed'], [])

    def test_a_failed_extraction_leaves_nothing_behind(self):
        arc = self.root / 'Game.zip'; arc.write_bytes(b'PK\x03\x04 damaged')
        with self.which(stalling_seven(self.root, self.root / 'seven.pid', rc=2, seconds=0)):
            code, _, err = run('unpack', str(arc))
        self.assertEqual(code, 1); self.assertIn('CRC Failed', err)
        self.assertFalse((self.root / 'Game').exists())   # no damaged package where the scan would list it as a game
        self.assertTrue(arc.is_file())
        game = self.root / 'Kept'; nsp(game / 'Kept [0100000000660000][v0].nsp'); shutil.copy(arc, game / 'More.zip')   # into a folder that holds a game already
        with self.which(stalling_seven(self.root, self.root / 'seven.pid', rc=2, seconds=0)):
            code, _, _ = run('unpack', str(game))
        self.assertEqual(code, 1)
        self.assertEqual(sorted(p.name for p in game.iterdir()), ['Kept [0100000000660000][v0].nsp', 'More.zip'])

    def test_a_stop_ends_the_extractor_and_removes_its_output(self):
        for sig, status in ((signal.SIGTERM, 143), (signal.SIGHUP, 129)):
            with self.subTest(signal=sig):
                pid_file = self.root / f'seven-{sig}.pid'
                arc = self.root / f'Game{sig}.zip'; arc.write_bytes(b'PK\x03\x04')
                with self.which(stalling_seven(self.root, pid_file)):
                    signal_self_when(lambda p=pid_file: p.is_file() and p.read_text().strip(), sig)
                    code, _, err = run('unpack', str(arc))
                pid = int(pid_file.read_text()); self.addCleanup(kill_if_running, pid)
                self.assertEqual(code, status, err)
                self.assertFalse(running(pid))   # the extractor is stopped with aethernx
                self.assertFalse((self.root / f'Game{sig}').exists())
                self.assertTrue(arc.is_file())


def fake_ditto(folder, script):   # a stand-in for /usr/bin/ditto (subprocess.Popen is pointed at it whoever starts ditto)
    ditto = folder / 'ditto'; ditto.write_text(script); ditto.chmod(0o755)
    popen = subprocess.Popen
    def redirect(args, *a, **k):
        if isinstance(args, (list, tuple)) and args and str(args[0]) == '/usr/bin/ditto': args = [str(ditto), *map(str, args[1:])]
        return popen(args, *a, **k)
    return mock.patch.object(subprocess, 'Popen', redirect)


class MoveBuildSafety(Signals, Base):   # audit 2026-12-17, findings 6 to 10 and 13
    TID, game = Builds.TID, Builds.game

    def setUp(self):   # as Builds: a game folder whose name a share refuses, and a builds folder
        super().setUp()
        self.folder = self.root / 'Games' / 'My: Game'
        nsp(self.folder / f'My Game [{self.TID}][v0].nsp')
        self.drive = self.root / 'Drive' / 'AetherNX'
        env = mock.patch.dict(os.environ, {'AETHERNX_BUILDS': str(self.drive)}); env.start(); self.addCleanup(env.stop)

    def test_a_stopped_move_does_not_wait_for_the_rest_of_the_copy(self):
        work = self.folder / f'{self.TID}_build'
        (work / 'shader').mkdir(parents=True)
        for i in range(800): (work / f'shader/{i:04}.bin').write_bytes(b'q' * 100)
        real, copied = cli.copy_file, []
        def slow(src, dst, on_bytes):   # a file over a network share costs round trips: 50 ms each here
            time.sleep(0.05); real(src, dst, on_bytes); copied.append(dst)
        there = self.drive / 'My_ Game'
        for sig, status in ((signal.SIGTERM, 143), (signal.SIGHUP, 129)):
            with self.subTest(signal=sig):
                copied.clear()
                with mock.patch.object(cli, 'copy_file', slow):
                    _, sent = signal_self_when(lambda: len(copied) >= 16, sig)
                    code, _, err = run('move-build', str(self.folder))
                    stopped_after = time.monotonic() - sent[0]
                self.assertEqual(code, status, err)
                self.assertLess(stopped_after, 1.5)   # the rest of the copy (about 5 s here) is not made first
                self.assertFalse(there.exists())
                self.assertEqual(len(list((work / 'shader').iterdir())), 800)

    def test_a_stopped_move_ends_ditto_and_removes_its_copy(self):
        work = self.folder / f'{self.TID}_build'; (work / 'logs').mkdir(parents=True)
        app(self.folder / 'My Game.app', self.TID)
        pid_file = self.root / 'ditto.pid'
        script = (f'#!/bin/sh\necho $$ > "{pid_file}"\nmkdir -p "$2"\n'
                  'i=0; while [ $i -lt 300 ]; do echo x > "$2/f$i"; sleep 0.03; i=$((i+1)); done\n')
        with fake_ditto(self.root, script):
            signal_self_when(lambda: pid_file.is_file() and pid_file.read_text().strip(), signal.SIGTERM)
            code, _, err = run('move-build', str(self.folder))
        pid = int(pid_file.read_text()); self.addCleanup(kill_if_running, pid)
        self.assertEqual(code, 143, err)
        self.assertFalse(running(pid))
        self.assertFalse((self.drive / 'My_ Game').exists())
        self.assertTrue((self.folder / 'My Game.app/Contents/Info.plist').is_file()); self.assertTrue(work.is_dir())

    def test_ditto_that_writes_much_to_stderr_does_not_hang_the_move(self):
        src = self.root / 'Big.app'; app(src, self.TID)
        for rc in (0, 1):
            with self.subTest(exit=rc):
                dst = self.root / f'copy{rc}/Big.app'; dst.parent.mkdir()
                pid_file = self.root / f'ditto{rc}.pid'
                script = (f'#!{sys.executable}\nimport os, shutil, sys\nopen({str(pid_file)!r}, "w").write(str(os.getpid()))\n'
                          'sys.stderr.write("ditto: a file it cannot read: Permission denied\\n" * 25000)\n'
                          f'shutil.copytree(sys.argv[1], sys.argv[2])\nsys.exit({rc})\n')
                result = {}
                def copy(dst=dst, result=result):
                    try: cli.copy_bundle(src, dst, lambda n: None); result['ok'] = True
                    except cli.CliError as e: result['error'] = str(e)
                with fake_ditto(self.root, script):
                    t = threading.Thread(target=copy, daemon=True); t.start(); t.join(20)
                if pid_file.is_file(): self.addCleanup(kill_if_running, int(pid_file.read_text()))
                self.assertFalse(t.is_alive(), 'copy_bundle still waits for a ditto blocked on its error output')
                if rc == 0: self.assertEqual(result, {'ok': True})
                else: self.assertIn('Permission denied', result.get('error', ''))

    def test_a_pointer_to_a_folder_that_is_not_this_games_build_is_ignored(self):
        victim = self.root / 'Documents'; (victim / 'notes').mkdir(parents=True); (victim / 'notes/todo.txt').write_text('mine')
        (self.folder / cli.BUILD_POINTER).write_text(f'{victim}\n')
        g = self.game()
        self.assertEqual(g['work_dir'], str(self.drive / 'My_ Game' / f'{self.TID}_build'))
        self.assertTrue(any(str(victim) in n and 'ignored' in n for n in g['notes']), g['notes'])
        code, _, err = run('move-build', str(self.folder), '--to', str(self.root / 'Elsewhere'))
        self.assertEqual(code, 1); self.assertIn('has no build to move yet', err)
        self.assertEqual((victim / 'notes/todo.txt').read_text(), 'mine')

    def test_an_open_app_whose_name_has_regex_characters_is_seen(self):
        work = self.folder / f'{self.TID}_build'; (work / 'logs').mkdir(parents=True)
        bundle = self.folder / 'Mario + Rabbids (Kingdom) [Battle].app'; app(bundle, self.TID)
        exe = bundle / 'Contents/MacOS/HorizonNative'; exe.parent.mkdir()
        # a real executable inside the bundle, as a running game's is, built here: a copied Python whose libpython is found through its own folder exits at once on
        # GitHub's runners (the test then saw no open app), and macOS refuses to run a copy of /bin/sleep
        subprocess.run(['cc', '-x', 'c', '-o', str(exe), '-'], input=b'#include <unistd.h>\nint main(void) { sleep(60); return 0; }\n', check=True)
        proc = subprocess.Popen([str(exe)])
        self.addCleanup(proc.wait); self.addCleanup(proc.kill)
        time.sleep(0.2); self.assertIsNone(proc.poll(), 'the stand-in game did not stay running')
        code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 1, err); self.assertIn('is open', err)
        self.assertTrue(exe.is_file()); self.assertTrue(work.is_dir())

    def test_report_finds_the_build_where_the_scan_does(self):
        work = self.drive / 'My_ Game' / f'{self.TID}_build'; (work / 'logs').mkdir(parents=True); (work / 'logs/build.log').write_text('a step\n')
        with mock.patch.object(cli.os, 'execv') as execv:
            run('report', str(self.folder), '--out', str(self.root / 'r.zip'))
        cmd = execv.call_args.args[1]
        self.assertEqual(cmd[2], str(work))   # the build in the builds folder, which bug_report takes as the game's
        br = importlib.import_module('bug_report')
        self.assertEqual(br.resolve(cmd[2])['build'], work)
        shutil.rmtree(work)
        with mock.patch.object(cli.os, 'execv') as execv:   # not built yet: its title ID, whose logs a report still takes
            run('report', str(self.folder))
        self.assertEqual(execv.call_args.args[1][2], self.TID)


class InstallArguments(Base):   # audit 2026-12-17, findings 22 and 23
    game = Devices.game

    def test_install_finds_the_work_dir_in_every_form_the_build_script_takes(self):
        folder = self.game()
        other = self.root / 'elsewhere'
        for argv in (['--work-dir', str(other)], [f'--work-dir={other}'], ['--work', str(other)], [f'--work={other}']):
            with self.subTest(argv=argv), mock.patch.object(device_install, 'install', return_value=0) as install:
                code, _, err = run('install', str(folder), *argv)
                self.assertEqual(code, 0, err)
                self.assertEqual(install.call_args.args[1], other)
                self.assertEqual(install.call_args.kwargs['build_args'], argv)

    def test_a_stopped_install_exits_as_the_build_script_does(self):
        folder = self.game()
        for sig, status in ((signal.SIGTERM, 143), (signal.SIGHUP, 129), (signal.SIGINT, 130)):
            with self.subTest(signal=sig), mock.patch.object(device_install, 'install', side_effect=device_install.Stopped(sig)):
                self.assertEqual(run('install', str(folder))[0], status)


def exfat(fn):
    """fn (copy_file, or rename_no_replace) on a disk without extended attributes of its own, as an exFAT drive: macOS keeps those of x in "._x" beside it, makes that file with
    x and moves it with x"""
    def one(src, dst, *a):
        moving = not a
        beside = Path(src).with_name(f'._{Path(src).name}')
        carried = moving and beside.exists()
        fn(src, dst, *a)
        if Path(dst).name.startswith('._'): return
        if carried: beside.unlink()
        if carried or not moving: Path(dst).with_name(f'._{Path(dst).name}').write_bytes(b'attributes')
    return one


def holding(folder):   # another process that holds the lock of a build folder, as a build of the game does; → the process, once it has it
    code = f"import sys; sys.path[:0] = [{str(REPO / 'scripts')!r}, {str(REPO / 'dm/tools')!r}, {str(REPO / 'dm/games')!r}]\n" \
           f"import build_ipa_from_nsp as b, pathlib\nwith b.build_lock(pathlib.Path({str(folder)!r})): print('held', flush=True); sys.stdin.read()"
    p = subprocess.Popen([sys.executable, '-B', '-c', code], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    assert p.stdout and p.stdout.readline() == 'held\n'
    return p


class SecondRead(Signals, Base):
    """audit 2026-12-22: what move-build deletes is what it copied, and the scan finds it after; drives without extended attributes; copies and links of gather; a setup that was
    stopped; errors that end in a sentence, in JSON too"""
    TID, UPDATE, game = Builds.TID, '0100000000990800', Builds.game

    def setUp(self):
        super().setUp()
        self.folder = self.root / 'Games' / 'My Game'
        nsp(self.folder / f'My Game [{self.TID}][v0].nsp')
        self.work = self.folder / f'{self.TID}_build'
        (self.work / 'extract/v0').mkdir(parents=True); (self.work / 'extract/v0/RomFS.img').write_bytes(os.urandom(3000))
        self.drive = self.root / 'Drive'
        self.there = self.drive / 'My Game' / f'{self.TID}_build'
        env = mock.patch.dict(os.environ, {'AETHERNX_BUILDS': str(self.drive)}); env.start(); self.addCleanup(env.stop)

    def test_a_build_moves_to_a_drive_without_extended_attributes_and_back(self):
        before = cli.tree_listing(self.work)
        with mock.patch.object(cli, 'copy_file', exfat(cli.copy_file)):
            code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 0, err)   # "the copy differs from the original (._RomFS.img)", after copying all of it, for every build
        self.assertFalse(self.work.exists()); self.assertEqual(cli.tree_listing(self.there), before)
        self.assertTrue((self.there / 'extract/v0/._RomFS.img').is_file())
        code, _, err = run('move-build', str(self.folder), '--here')
        self.assertEqual(code, 0, err)
        self.assertEqual(sorted(p.name for p in (self.work / 'extract/v0').iterdir()), ['RomFS.img'])   # the drive's attribute files stay with the drive

    def test_a_name_composed_another_way_is_the_same_name(self):   # HFS+ and exFAT give "é" back as "e" and an accent
        a, b = self.root / 'a', self.root / 'b'
        for d, name in ((a, 'Caf\u00e9'), (b, 'Cafe\u0301')): (d / name).mkdir(parents=True); (d / name / 'x.html').write_text('x')
        self.assertEqual(cli.tree_listing(a), cli.tree_listing(b))

    def test_what_is_written_during_a_move_is_not_deleted_with_the_original(self):
        key = self.work / 'extract/v0/extract.key'; key.write_text('a' * 64)
        real = cli.copy_tree
        for name, write in (('a new file', lambda: (self.work / 'new.key').write_text('x')), ('the same size', lambda: key.write_text('b' * 64))):
            with self.subTest(name=name):
                def during(src, dst, on_bytes): real(src, dst, on_bytes); write()   # noqa: B023
                with mock.patch.object(cli, 'copy_tree', during):
                    code, _, err = run('move-build', str(self.folder))
                self.assertEqual(code, 1); self.assertIn('the original is unchanged', err)
                self.assertTrue(key.is_file()); self.assertFalse((self.drive / 'My Game').exists())
                (self.work / 'new.key').unlink(missing_ok=True)

    def test_an_app_that_appears_at_the_destination_meanwhile_is_not_removed(self):
        app(self.folder / 'My Game.app', self.TID)
        real, theirs = cli.copy_tree, self.drive / 'My Game/My Game.app/Contents/Info.plist'
        def during(src, dst, on_bytes): real(src, dst, on_bytes); theirs.parent.mkdir(parents=True); theirs.write_text('another build')
        with mock.patch.object(cli, 'copy_tree', during):
            code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 1); self.assertIn('is there already', err)
        self.assertEqual(theirs.read_text(), 'another build'); self.assertTrue(self.work.is_dir()); self.assertFalse(self.there.exists())

    def test_what_a_killed_move_leaves_is_no_build_and_does_not_block_the_next(self):   # or a drive pulled out on the way: "... is there already: remove it"
        for i in range(60): (self.work / f'{i:02}.bin').write_bytes(b'x')
        code = f"import sys, time; sys.path.insert(0, {str(REPO / 'scripts')!r})\nimport aethernx_cli as cli\nreal = cli.copy_file\n" \
               "def slow(*a):\n    real(*a); print('copied', flush=True); time.sleep(.2)\ncli.copy_file = slow\n" \
               f"cli.main(['move-build', {str(self.folder)!r}])"
        with subprocess.Popen([sys.executable, '-B', '-c', code], stdout=subprocess.PIPE, text=True) as p:
            assert p.stdout
            for line in p.stdout:
                if line == 'copied\n': p.kill(); break
            p.stdout.read()
        self.assertFalse(self.there.exists()); self.assertEqual([x.name for x in (self.drive / 'My Game').iterdir()], [f'{self.TID}_build.partial'])
        self.assertEqual(self.game()['work_dir'], str(self.work))
        code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 0, err)
        self.assertEqual([x.name for x in (self.drive / 'My Game').iterdir()], [f'{self.TID}_build']); self.assertEqual(len(list(self.there.glob('*.bin'))), 60)

    def test_a_folder_that_cannot_be_listed_stops_the_move(self):   # os.walk passes over it: the check found both sides without it, and "every item matches"
        shut = self.work / 'shader'; shut.mkdir(); (shut / 'lib').write_bytes(b'x'); shut.chmod(0); self.addCleanup(shut.chmod, 0o755)
        code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 1); self.assertIn('Permission denied', err)
        self.assertTrue(self.work.is_dir()); self.assertFalse(self.there.exists())

    def test_a_record_that_cannot_be_written(self):   # the Mac's disk is full: often why the build is moved
        real, full = Path.write_text, [True]
        def write(path, *a, **k):
            if path.name.startswith(cli.BUILD_POINTER) and full[0]: raise OSError(28, 'No space left on device')
            return real(path, *a, **k)
        rmtree = cli.builder().rmtree
        def room(p):
            rmtree(p)
            if p == self.work: full[0] = False
        with mock.patch.object(Path, 'write_text', write), mock.patch.dict(os.environ, {'AETHERNX_BUILDS': ''}):
            code, _, err = run('move-build', str(self.folder), '--to', str(self.drive))   # nothing else would say where the build went: it stays
            self.assertEqual(code, 1); self.assertIn('No space left on device', err)
            self.assertTrue((self.work / 'extract/v0/RomFS.img').is_file()); self.assertFalse(self.there.exists())
            self.assertEqual(self.game()['work_dir'], str(self.work))
        with mock.patch.object(Path, 'write_text', write), mock.patch.object(cli.builder(), 'rmtree', room):   # the builds folder names the copy: moved, and recorded once there is room
            code, _, err = run('move-build', str(self.folder))
        self.assertEqual(code, 0, err)
        self.assertEqual((self.folder / cli.BUILD_POINTER).read_text().strip(), str(self.there))
        self.assertEqual([p.name for p in self.folder.iterdir() if p.name.endswith('.tmp')], [])

    def test_a_stop_while_the_original_is_removed_does_not_cut_it_short(self):
        for i in range(300): (self.work / f'{i}.bin').write_bytes(b'x')
        code = f"import sys, time, os; sys.path.insert(0, {str(REPO / 'scripts')!r})\nimport aethernx_cli as cli\nn = cli.builder(); real = n.rmtree\n" \
               f"def slow(p):\n    if str(p) == {str(self.work)!r}: print('removing', flush=True); time.sleep(1)\n    real(p)\nn.rmtree = slow\n" \
               f"sys.exit(cli.main(['move-build', {str(self.folder)!r}]))"
        p = subprocess.Popen([sys.executable, '-B', '-c', code], stdout=subprocess.PIPE, text=True)
        assert p.stdout
        for line in p.stdout:
            if line == 'removing\n': p.send_signal(signal.SIGTERM); break
        out = p.stdout.read(); p.stdout.close()
        self.assertEqual(p.wait(30), 0, out)   # the copy is whole and recorded: the move ends, and says so
        self.assertFalse(self.work.exists()); self.assertIn('is now in', out); self.assertEqual(self.game()['work_dir'], str(self.there))

    def test_a_build_and_a_move_do_not_share_a_build_folder(self):
        p = holding(self.work); self.addCleanup(p.communicate)
        code, out, err = run('move-build', str(self.folder), '--progress', 'json')
        self.assertEqual(code, 1); self.assertIn('is in use by another build', err)
        self.assertEqual(json.loads(out.splitlines()[-1])['msg_i18n']['code'], 'build.in_use')
        self.assertTrue(self.work.is_dir()); self.assertFalse(self.there.exists())

    def test_the_room_a_move_asks_for_is_the_room_it_needs(self):
        usage = shutil.disk_usage(self.root)
        with mock.patch.object(cli.shutil, 'disk_usage', return_value=usage._replace(free=10 ** 9)):
            _, out, _ = run('move-build', str(self.folder), '--progress', 'json')
        said = json.loads(out.splitlines()[-1])['msg_i18n']['args']
        self.assertGreater(said['need_bytes'], said['free_bytes']); self.assertTrue(said['disk'])   # "1.0 GB free; … need 0.0 GB", on a disk with no name

    def test_attribute_files_are_no_games_and_no_ipas(self):
        lib = self.root / 'lib'; lib.mkdir()
        (lib / 'Zipped.zip').write_bytes(b'PK'); (lib / '._Zipped.zip').write_bytes(b'\0\5\x16\7')
        nsp(lib / 'Other/Other [0100000000AA0000][v0].nsp'); ipa(lib / 'Other/Other.ipa', '0100000000AA0000'); (lib / 'Other/._Other.ipa').write_bytes(b'\0\5\x16\7')
        games, errors = scan(lib)
        self.assertEqual((sorted(games), errors), (['Other', 'Zipped'], []))
        self.assertEqual(games['Other']['ipas'], [str(lib / 'Other/Other.ipa')])

    def test_an_archive_unpacks_on_a_drive_that_moves_attribute_files_by_itself(self):
        arc = self.root / 'Set.zip'
        with zipfile.ZipFile(arc, 'w') as z:
            for name in ('(USA) Game.nsp', 'Game.nsp'): z.writestr(name, b'PFS0' + bytes(12)); z.writestr(f'._{name}', b'attributes')
        with mock.patch.object(cli, 'rename_no_replace', exfat(cli.rename_no_replace)):
            code, out, err = run('unpack', str(arc), '--json')   # "(" sorts before ".": its attribute file was gone when its turn came
        self.assertEqual(code, 0, err)
        self.assertEqual(([Path(p).name for p in json.loads(out)['packages']], json.loads(out)['renamed']), (['(USA) Game.nsp', 'Game.nsp'], []))

    def test_an_unpack_that_cannot_start_says_why(self):
        for name in ('Game.nsp', 'Shut/Game.nsp'):
            (self.root / name).parent.mkdir(exist_ok=True)
            with zipfile.ZipFile(self.root / f'{name}.zip', 'w') as z: z.writestr('Game.nsp', b'PFS0' + bytes(12))
        (self.root / 'Game.nsp').write_bytes(b'PFS0')   # the package beside its own archive
        (self.root / 'Shut').chmod(0o555); self.addCleanup((self.root / 'Shut').chmod, 0o755)
        for name, why in (('Game.nsp', 'File exists'), ('Shut/Game.nsp', 'Permission denied')):
            with self.subTest(name=name):
                code, _, err = run('unpack', str(self.root / f'{name}.zip'))
                self.assertEqual((code, err), (1, f'aethernx: cannot make {self.root / name}: {why}\n'))

    def test_a_copy_is_written_under_a_name_of_its_own(self):
        lib, name = self.root / 'lib', f'My Game [{self.UPDATE}][v65536].nsp'
        nsp(lib / 'My Game' / f'My Game [{self.TID}][v0].nsp'); nsp(self.root / 'dl' / name)
        theirs = lib / 'My Game' / f'{name}.partial'; theirs.write_text('a download that is not finished')
        dead = lib / 'My Game' / '.aethernx-gather-99999999-abc.partial'; dead.write_bytes(b'x')   # what a gather killed on the way left
        code, _, err = run('gather', '--copy', str(self.root / 'dl'), '--into', str(lib))
        self.assertEqual(code, 0, err)
        self.assertEqual(theirs.read_text(), 'a download that is not finished')
        self.assertEqual(sorted(p.name for p in (lib / 'My Game').iterdir()), sorted([f'My Game [{self.TID}][v0].nsp', name, theirs.name]))
        long = 'G' * (255 - len(f' [{self.UPDATE}].nsp')) + f' [{self.UPDATE}].nsp'; nsp(self.root / 'long' / long)   # as long as a name can be
        code, _, err = run('gather', '--copy', str(self.root / 'long'), '--into', str(lib))
        self.assertEqual(code, 0, err); self.assertTrue((lib / 'My Game' / long).is_file())

    def test_a_relative_link_to_a_package_still_names_it_after_a_move(self):
        lib, store = self.root / 'lib', self.root / 'store' / f'My Game [{self.TID}][v0].nsp'
        nsp(store); (lib / 'inbox/new').mkdir(parents=True); nsp(lib / 'inbox/new/Other [0100000000AA0000][v0].nsp')
        os.symlink(f'../../../store/{store.name}', lib / 'inbox/new' / store.name)
        code, _, err = run('gather', str(lib / 'inbox'), '--into', str(lib))
        self.assertEqual(code, 0, err)
        self.assertTrue((lib / 'My Game' / store.name).samefile(store)); self.assertTrue(store.is_file())

    def test_a_setup_that_was_stopped_or_lost_its_python_starts_again(self):
        for name in ('no pip', 'no python'):
            with self.subTest(name=name):
                root = self.root / name; (root / 'scripts').mkdir(parents=True); (root / 'scripts/requirements.txt').write_text('')
                subprocess.run([sys.executable, '-m', 'venv', '--without-pip', str(root / '.venv')], check=True)   # stopped before its pip was there
                if name == 'no python':   # made with a Homebrew Python an update removed
                    for p in (root / '.venv/bin').glob('python*'): p.unlink(); p.symlink_to('/nonexistent/python3.12')
                real, installs = subprocess.run, []
                def fake(cmd, **k):   # the environments are real ones; pip installs nothing (no network), and answers only where it is
                    if 'install' not in cmd: return real(cmd, **k)   # noqa: B023
                    installs.append(real([cmd[0], '-m', 'pip', '--version'], capture_output=True).returncode)   # noqa: B023
                    return subprocess.CompletedProcess(cmd, installs[-1])   # noqa: B023
                with mock.patch.object(cli, 'ROOT', root), mock.patch.object(cli.subprocess, 'run', fake), mock.patch.object(cli, 'broken_modules', return_value={}):
                    code, _, err = run('setup')
                self.assertEqual((code, installs[-1]), (0, 0), err)

    def test_a_build_or_an_install_refused_before_it_starts_says_so_in_json(self):
        (self.folder / cli.BUILD_POINTER).write_text(f'/Volumes/AetherNX no such drive/{self.TID}_build\n')
        for argv in (['build', str(self.folder), '--progress', 'json'], ['build', str(self.root / 'gone'), '--progress=json'], ['install', str(self.folder), '--progress', 'json']):
            with self.subTest(argv=argv):
                code, out, _ = run(*argv)
                last = json.loads(out.splitlines()[-1])
                self.assertEqual((code, last['ev'], last['msg'].startswith('[RED] ')), (1, 'say', True)); self.assertIn('msg_i18n', last)
        (self.folder / cli.BUILD_POINTER).unlink()
        with mock.patch.object(device_install, 'install', side_effect=device_install.InstallError('no device')):   # said once
            _, out, _ = run('install', str(self.folder), '--progress', 'json')
        self.assertEqual([json.loads(line)['msg'] for line in out.splitlines()], ['[RED] no device'])


class Audit1223(Base):   # audit 2026-12-23, the command line
    TID = '0100000000990000'

    def setUp(self):
        super().setUp()
        self.folder = self.root / 'Games' / 'Stray'
        nsp(self.folder / f'Stray [{self.TID}][v0].nsp')
        self.keys = self.root / 'prod.keys'; self.keys.write_text('')

    def test_an_old_name_of_a_target_takes_the_keys_before_the_folder(self):   # build-mac -k KEYS FOLDER: the folder was taken to be the next word, and -k lost its keys
        for argv in (['build-mac', '-k', str(self.keys), str(self.folder)], ['build-mac', str(self.folder), '-k', str(self.keys)]):
            with self.subTest(argv=argv), mock.patch.object(cli.os, 'execv') as execv:
                cli.main(argv)
            cmd = execv.call_args.args[1]
            self.assertEqual((cmd[cmd.index('--platform') + 1], cmd[cmd.index('-k') + 1]), ('mac-app', str(self.keys)))
        with mock.patch.object(cli.os, 'execv') as execv: cli.main(['build-mac', str(self.folder), '--target', 'ios'])   # an explicit target after it still wins
        self.assertEqual(execv.call_args.args[1][execv.call_args.args[1].index('--platform') + 1], 'ios')

    def test_a_build_folder_is_not_moved_into_itself(self):   # the copy went on, nested deeper each time, until the path was too long
        work = self.folder / f'{self.TID}_build'
        (work / 'extract/v0').mkdir(parents=True); (work / 'extract/v0/RomFS.img').write_bytes(os.urandom(1000))
        before = cli.tree_listing(work)
        for to in (work, work / 'extract', self.folder / 'Stray.app'):
            app(self.folder / 'Stray.app', self.TID) if to.name == 'Stray.app' and not to.exists() else None
            with self.subTest(to=to):
                code, _, err = run('move-build', str(self.folder), '--to', str(to))
                self.assertEqual(code, 1); self.assertIn('is inside', err)
                self.assertEqual(cli.tree_listing(work), before)
        self.assertEqual(sorted(p.name for p in work.iterdir()), ['extract'])   # no partial copy left

    def test_a_python_too_old_for_the_packing_code_says_so_before_any_work(self):   # a TypeError out of an import, and for unpack after every archive was extracted
        with zipfile.ZipFile(self.root / 'Set.zip', 'w') as z: z.writestr(f'Stray [{self.TID}][v0].nsp', b'PFS0' + bytes(12))
        for argv in (['scan', str(self.root)], ['unpack', str(self.root / 'Set.zip'), '--out', str(self.root / 'out')], ['gather', str(self.folder)], ['move-build', str(self.folder)]):
            with self.subTest(argv=argv), mock.patch.object(cli.sys, 'version_info', (3, 9, 6, 'final', 0)):
                code, _, err = run(*argv)
            self.assertEqual(code, 1); self.assertIn('Python 3.12 or later is needed', err)
        self.assertFalse((self.root / 'out').exists())
        with mock.patch.object(cli.sys, 'version_info', (3, 9, 6, 'final', 0)):
            self.assertEqual(run('version')[0], 0)   # what needs none of it answers

    def test_decomp_init_and_lift_say_what_is_missing(self):
        code, _, err = run('decomp-init', str(self.root / 'gone'))
        self.assertEqual((code, err), (1, f'aethernx: no such folder: {self.root / "gone"}\n'))   # not "[Errno 2] No such file or directory: …"
        nxrt = self.root / 'repo/vendor/nxrt/tools'; nxrt.mkdir(parents=True); (nxrt / 'gen.py').write_text('')
        (self.folder / f'{self.TID}_build/extract/v0/ExeFS').mkdir(parents=True); (self.folder / f'{self.TID}_build/extract/v0/ExeFS/main').write_bytes(b'x')
        (self.folder / f'{self.TID}_build/extract/v0/secret').write_bytes(b'x')
        import types
        with mock.patch.object(cli, 'ROOT', self.root / 'repo'), mock.patch.dict(sys.modules, {'unicorn': types.ModuleType('unicorn')}), mock.patch.object(cli.subprocess, 'run') as run_:
            for module in ('../secret', '../../v0/secret', 'sub/main'):
                code, _, err = run('lift', str(self.folder), '--module', module)
                self.assertEqual(code, 1); self.assertIn('no module', err)
        run_.assert_not_called()

    def test_studio_says_when_its_build_fails_and_does_not_open_half_an_app(self):
        root = self.root / 'repo'; (root / 'build/AetherNX.app/Contents').mkdir(parents=True)   # what a build that stopped after its first step left
        calls = []
        def fake(cmd, **k):
            calls.append(cmd[0]); return subprocess.CompletedProcess(cmd, 1 if cmd[0] == 'bash' else 0)
        with mock.patch.object(cli, 'ROOT', root), mock.patch.object(cli.subprocess, 'run', fake):
            code, _, err = run('studio')
        self.assertEqual((code, calls), (1, ['bash'])); self.assertIn('could not be built', err); self.assertNotIn('Traceback', err)
        exe = root / 'build/AetherNX.app/Contents/MacOS/AetherNX'; exe.parent.mkdir(); exe.write_bytes(b'x')   # a whole app is opened, not built again
        calls.clear()
        with mock.patch.object(cli, 'ROOT', root), mock.patch.object(cli.subprocess, 'run', fake):
            self.assertEqual(run('studio')[0], 0)
        self.assertEqual(calls, ['open'])

    def test_the_studio_build_script_refuses_what_it_does_not_know(self):   # --sing made an ad-hoc build that looked like the signed one
        script = REPO / 'studio/build.sh'
        for argv, code in (([], None), (['--sing', 'x'], 2), (['--sign'], 1), (['--sign', 'x', 'y'], 2), (['--help'], 2)):
            if code is None: continue   # a build: the build job of tests.yml runs it
            with self.subTest(argv=argv):
                r = subprocess.run(['bash', str(script), *argv], capture_output=True, text=True, timeout=60)
                self.assertEqual(r.returncode, code, r.stderr); self.assertNotIn('Compiling', r.stdout)

    def test_every_option_of_the_companion_command_says_what_it_does(self):
        companion_install = importlib.import_module('companion_install')
        for sub in ('status', 'install', 'ipa'):
            out = io.StringIO()
            with contextlib.redirect_stdout(out), self.assertRaises(SystemExit): companion_install.main([sub, '-h'])
            for line in out.getvalue().splitlines():
                m = re.match(r'  (--[a-z-]+)', line)
                if m: self.assertTrue(out.getvalue().split(m[1], 1)[1].split('\n', 2)[0].strip() or out.getvalue().split(m[1], 1)[1].split('\n', 2)[1].strip(), f'{sub} {m[1]} has no help text')

    def test_a_push_to_main_cancels_no_workflow_run(self):   # tests.yml and lint-c.yml say why: cancelling left main with no finished run for 87 commits
        for name in ('tests', 'lint-c', 'lint-python'):
            text = (REPO / '.github/workflows' / f'{name}.yml').read_text()
            self.assertIn("cancel-in-progress: ${{ github.event_name == 'pull_request' }}", text, name)

    def test_install_with_an_engine_auto_and_no_install_downloads_nothing(self):   # the flag went to the packing script, after the engine had been downloaded and installed
        engine_sources = importlib.import_module('engine_sources')
        for engine_arg, code in (('auto', 'cli.engine_recommended_missing'), ('nxnative', 'cli.engine_not_installed')):
            with self.subTest(engine=engine_arg), mock.patch.object(cli, 'recommended_engine', return_value=('nxnative', 'a test')), \
                    mock.patch.object(cli.engine_adapters, 'is_installed', return_value=False), mock.patch.object(engine_sources, 'gate'), \
                    mock.patch.object(cli.engine_adapters, 'install_with_events') as download, mock.patch.object(device_install, 'install') as install:
                c, out, err = run('install', str(self.folder), '--engine', engine_arg, '--no-install', '--progress', 'json')
            self.assertEqual(c, 1); download.assert_not_called(); install.assert_not_called()
            last = json.loads(out.splitlines()[-1])
            self.assertEqual((last['ev'], last['msg'].startswith('[RED] '), last['msg_i18n']['code']), ('say', True, code))
            self.assertIn('./aethernx engines install nxnative', err)
        with mock.patch.object(cli, 'recommended_engine', return_value=('horizonnative', 'a test')), mock.patch.object(device_install, 'install', return_value=0) as install:
            self.assertEqual(run('install', str(self.folder), '--engine', 'auto', '--no-install')[0], 0)
        self.assertNotIn('--no-install', install.call_args.kwargs['build_args'])

    def test_an_api_key_option_that_cannot_work_is_said_before_the_device_is_asked(self):   # the certificate was asked for first, and the install said "no certificate" for a mistyped option
        with mock.patch.object(device_install, 'list_devices', side_effect=AssertionError('the device was asked')) as devices:
            for argv, why in ((['--api-key-id', 'X'], '--api-key'), (['--api-key', str(self.root / 'AuthKey_ABC.p8')], 'no such API key')):
                code, _, err = run('install', str(self.folder), *argv)
                self.assertEqual(code, 1); self.assertIn(why, err)
        devices.assert_not_called()

    def test_a_link_to_a_game_folder_in_its_own_library_is_not_a_second_game(self):   # Studio listed it twice, each with the one build folder
        (self.root / 'Games' / 'Alias').symlink_to(self.folder)
        other = self.root / 'Elsewhere' / 'Far'; nsp(other / 'Far [0100000000AA0000][v0].nsp')
        (self.root / 'Games' / 'FarLink').symlink_to(other)   # a link to a folder outside the library is its one entry, under the library's name for it
        games, errors = scan(self.root / 'Games')
        self.assertEqual((sorted(games), errors), (['Far', 'Stray'], []))
        self.assertEqual(sorted(Path(g['folder']).name for g in games.values()), ['FarLink', 'Stray'])

    def test_gather_of_a_folder_that_is_not_there_says_so(self):
        code, _, err = run('gather', str(self.root / 'gone'))
        self.assertEqual((code, err), (1, f'aethernx: no such file or folder: {self.root / "gone"}\n'))
        code, _, err = run('gather', str(self.folder / f'Stray [{self.TID}][v0].nsp'))   # a package alone has no library folder to gather into
        self.assertEqual(code, 1); self.assertIn('--into', err)
