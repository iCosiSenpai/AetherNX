"""Compile AetherNX Studio's sources as a library and run studio_check.swift against them: the Danger Zone's removal plan, the folders it
never removes whole, the build command, commands the app waits for, the release archives its updater unpacks, and the check a downloaded
AetherNX passes before it is moved into place (on small local Git repositories); and check that every string the app shows has its Italian,
and that the snapshot tool compiles. Synthetic folders, archives and repositories only: no window, network or game files."""
import json
from pathlib import Path
import plistlib
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile
import zlib

STUDIO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(STUDIO.parent / 'dm/tools'))
import l10n_check   # noqa: E402 (every language's tables: their keys, arguments and plural forms)
TITLE = '0100000000990000'
TARGET = 'arm64-apple-macos26.0'   # studio/build.sh's
# The live link's wire format and transport, and the tools' messages by code (ToolText.swift), which Studio shares with the companion, and the Nextendo client, which it shares with the game apps (studio/build.sh compiles them too)
SHARED_LINK = [str(STUDIO.parent / 'companion/Sources/Core' / name) for name in ('LinkWire.swift', 'LinkTransport.swift', 'ToolText.swift', 'WhatsNewPolicy.swift')] + [str(STUDIO.parent / 'dm/ios/Sources/Nextendo.swift')]


def write_plist(path, values):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, 'wb') as f:
        plistlib.dump(values, f)


def make_library(dz):
    """A game whose packages lie at the top of a library folder, beside the app of another game, an archive and an IPA."""
    lib = dz / 'lib'
    lib.mkdir(parents=True)
    (lib / f'Stray [{TITLE}].nsp').write_bytes(b'NSP0')
    (lib / 'Game.nup').write_bytes(b'NUP0')
    (lib / 'Cart.XCI').write_bytes(b'HEAD')
    (lib / 'Cart (Initial Area).bin').write_bytes(b'cart area')
    (lib / 'Another Cart (Initial Area).bin').write_bytes(b'unrelated')
    (lib / 'random.zip').write_bytes(b'PK')
    write_plist(lib / 'Game.app/Contents/Info.plist', {'CFBundleIdentifier': f'io.github.icosisenpai.horizonnative.{TITLE}', 'DMTitleID': TITLE})
    (lib / 'Game.app.key').write_text('key\n')
    (lib / 'Game.app.key.partial').write_text('partial key\n')
    write_plist(lib / 'Game.app.old/Contents/Info.plist', {'DMTitleID': TITLE})
    write_plist(lib / 'Other.app.partial/Contents/Info.plist', {'DMTitleID': '0100000000880000'})
    write_plist(lib / 'Other.app/Contents/Info.plist', {'CFBundleIdentifier': 'com.example.otherapp', 'DMTitleID': '0100000000880000'})
    (lib / 'some.ipa').write_bytes(b'PK')
    (lib / f'{TITLE}-work').mkdir()
    (lib / '.aethernx-build').write_text(f'/Volumes/Test/Builds/{TITLE}_build\n')
    (dz / 'save' / TITLE).mkdir(parents=True)
    (dz / 'logs').mkdir()
    (dz / 'logs' / f'{TITLE}.log').write_text('log\n')
    (dz / 'logs' / f'{TITLE}.prev.log').write_text('previous log\n')
    (dz / 'link-to-lib').symlink_to(lib)


def make_volumes(parts):
    parts.mkdir()
    for name in ['Big.part1.rar', 'Big.part2.rar', 'Big.part10.rar', 'Bigger.part1.rar', 'Old.rar', 'Old.r00', 'Old.r01', 'Set.7z.001', 'Set.7z.002',
                 'Set2.7z.001', 'Single.zip']:
        (parts / name).write_bytes(b'x')


def local_header(name, data, method=0, flags=0, crc=None, packed=None, size=None):
    """One local file header and its data, sizes in the header."""
    crc = zlib.crc32(data) if crc is None else crc
    return struct.pack('<IHHHHHIIIHH', 0x04034b50, 20, flags, method, 0, 0x21, crc, len(data) if packed is None else packed,
                       len(data) if size is None else size, len(name), 0) + name + data


def central_record(name, data, offset, method=0, crc=None, packed=None, size=None, mode=0o100644):
    crc = zlib.crc32(data) if crc is None else crc
    return struct.pack('<IHHHHHHIIIHHHHHII', 0x02014b50, 0x0314, 20, 0, method, 0, 0x21, crc, len(data) if packed is None else packed,
                       len(data) if size is None else size, len(name), 0, 0, 0, 0, mode << 16, offset) + name


def end_record(count, directory_size, directory_offset):
    return struct.pack('<IHHHHIIH', 0x06054b50, 0, 0, count, count, directory_size, directory_offset, 0)


def deflate(data):
    packer = zlib.compressobj(9, zlib.DEFLATED, -15)
    return packer.compress(data) + packer.flush()


def make_archives(folder):
    """good-*.zip must be accepted and bad-*.zip refused."""
    folder.mkdir()
    app = folder / 'src/AetherNX.app'
    write_plist(app / 'Contents/Info.plist', {'CFBundleIdentifier': 'io.github.icosisenpai.aethernx', 'CFBundleShortVersionString': '9.9.9'})
    (app / 'Contents/MacOS').mkdir(parents=True)
    (app / 'Contents/MacOS/AetherNX').write_bytes(b'#!/bin/sh\n' * 50)
    (app / 'Contents/MacOS/AetherNX').chmod(0o755)
    (app / 'Contents/Resources').mkdir()
    (app / 'Contents/Resources/empty').write_bytes(b'')
    subprocess.run(['xattr', '-w', 'com.example.note', 'x', str(app / 'Contents/Info.plist')], check=True)   # metadata ditto puts under __MACOSX
    # The release format (studio/release.sh): data descriptors, deflate, empty files stored
    subprocess.run(['ditto', '-c', '-k', '--sequesterRsrc', '--keepParent', str(app), str(folder / 'good-ditto.zip')], check=True)
    release = (folder / 'good-ditto.zip').read_bytes()

    def write(name, entries, comment=b''):
        with zipfile.ZipFile(folder / name, 'w', zipfile.ZIP_DEFLATED) as z:
            z.comment = comment
            for entry in entries:
                if isinstance(entry, tuple):
                    info = zipfile.ZipInfo(entry[0])
                    info.create_system = 3
                    info.external_attr = entry[1] << 16
                    z.writestr(info, entry[2])
                else:
                    z.writestr(entry, b'data')

    # Mods (ModInstaller.isSafeModArchive): mod-good-*.zip accepted, mod-bad-*.zip refused
    write('mod-good-romfs.zip', [('Mod/', stat.S_IFDIR | 0o755, b''), 'Mod/romfs/Data/file.bin'])
    write('mod-bad-dotdot.zip', ['romfs/ok.bin', 'romfs/../../../escape.bin'])
    write('mod-bad-absolute.zip', ['/tmp/escape.bin'])
    write('mod-bad-link.zip', [('romfs/link', stat.S_IFLNK | 0o777, b'/etc')])
    write('good-python.zip', [('AetherNX.app/', stat.S_IFDIR | 0o755, b''), 'AetherNX.app/Contents/Info.plist', '__MACOSX/AetherNX.app/._x'], comment=b'a comment')
    write('bad-dotdot.zip', ['AetherNX.app/ok', 'AetherNX.app/../../escape'])
    write('bad-absolute.zip', ['/tmp/escape'])
    write('bad-dot.zip', ['AetherNX.app/./x'])
    write('bad-empty-part.zip', ['AetherNX.app//x'])
    write('bad-backslash.zip', ['AetherNX.app\\..\\..\\escape'])
    write('bad-outside.zip', ['AetherNX.app/ok', 'Other/thing'])
    write('bad-symlink.zip', [('AetherNX.app/link', stat.S_IFLNK | 0o755, b'/tmp'), 'AetherNX.app/link/escape'])
    write('bad-no-entries.zip', [])
    with zipfile.ZipFile(folder / 'bad-zip64.zip', 'w') as z:
        with z.open('AetherNX.app/big', 'w', force_zip64=True) as f:
            f.write(b'data')
    (folder / 'bad-truncated.zip').write_bytes(release[:-10])
    (folder / 'bad-trailing.zip').write_bytes(release + b'junk')
    (folder / 'bad-not-a-zip.zip').write_bytes(b'not an archive at all, but longer than an end record')

    # The central directory names one file, the local header another of the same length: ditto names the entry from the local header
    first = local_header(b'AetherNX.app/../../escape', b'evil')
    directory = central_record(b'AetherNX.app/' + b'x' * 12, b'evil', 0)
    (folder / 'bad-name-mismatch.zip').write_bytes(first + directory + end_record(1, len(directory), len(first)))

    # A local entry the central directory leaves out: ditto unpacks it anyway
    ok = local_header(b'AetherNX.app/ok', b'ok')
    hidden = local_header(b'AetherNX.app/../../escape', b'evil')
    directory = central_record(b'AetherNX.app/ok', b'ok', 0)
    body = ok + hidden
    (folder / 'bad-hidden-entry.zip').write_bytes(body + directory + end_record(1, len(directory), len(body)))

    # A deflate stream that ends before its record's compressed size, a local header hidden in the rest: a reader that finds the end by
    # inflating reads that header next
    stream = deflate(b'ok') + local_header(b'AetherNX.app/../../escape', b'evil')
    early = local_header(b'AetherNX.app/ok', stream, method=8, crc=zlib.crc32(b'ok'), size=2)
    directory = central_record(b'AetherNX.app/ok', stream, 0, method=8, crc=zlib.crc32(b'ok'), size=2)
    (folder / 'bad-deflate-ends-early.zip').write_bytes(early + directory + end_record(1, len(directory), len(early)))

    # The same layout with a stream that does end on its last byte is fine
    stream = deflate(b'ok')
    exact = local_header(b'AetherNX.app/ok', stream, method=8, crc=zlib.crc32(b'ok'), size=2)
    directory = central_record(b'AetherNX.app/ok', stream, 0, method=8, crc=zlib.crc32(b'ok'), size=2)
    (folder / 'good-hand-made.zip').write_bytes(exact + directory + end_record(1, len(directory), len(exact)))

    # A local header whose sizes are not its record's
    wrong = local_header(b'AetherNX.app/ok', b'ok', packed=1)
    directory = central_record(b'AetherNX.app/ok', b'ok', 0)
    (folder / 'bad-size-mismatch.zip').write_bytes(wrong + directory + end_record(1, len(directory), len(wrong)))


def strings_keys(path):
    """The keys of a .strings file, in file order, as written (a key given twice: the later one wins, and the earlier translation is never shown)."""
    return [m.group(1) for m in re.finditer(r'^"((?:[^"\\]|\\.)*)"\s*=', path.read_text(encoding='utf-8'), re.M)]


@unittest.skipUnless(sys.platform == 'darwin' and shutil.which('xcrun') and shutil.which('ditto'), 'needs macOS and its Swift toolchain')
class StudioTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        """The app's sources compiled once as a testable library, with the keys of every localizable string the compiler finds (.stringsdata, as Xcode reads them)."""
        cls.tmp = tempfile.TemporaryDirectory()
        tmp = Path(cls.tmp.name)
        cls.library, cls.strings = tmp / 'library', tmp / 'strings'
        cls.library.mkdir(); cls.strings.mkdir()
        cls.cache = ['-module-cache-path', str(tmp / 'module-cache')]
        cls.built = subprocess.run(['xcrun', 'swiftc', '-emit-library', '-enable-testing', '-parse-as-library', '-swift-version', '5', '-target', TARGET, *cls.cache,
                                    '-module-name', 'AetherNXStudio', '-emit-module', '-emit-module-path', str(cls.library / 'AetherNXStudio.swiftmodule'),
                                    '-emit-localized-strings', '-emit-localized-strings-path', str(cls.strings),
                                    *sorted(map(str, (STUDIO / 'Sources').rglob('*.swift'))), str(STUDIO.parent / 'dm/ios/Sources/CloudFolders.swift'), *SHARED_LINK, '-o', str(cls.library / 'libAetherNXStudio.dylib')],
                                   capture_output=True, text=True, timeout=900)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        self.assertEqual(self.built.returncode, 0, self.built.stdout + self.built.stderr)

    def test_studio_logic(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            fixtures = tmp / 'fixtures'
            make_library(fixtures / 'dz')
            make_volumes(fixtures / 'parts')
            make_archives(fixtures / 'archives')
            for table in (STUDIO / 'Resources').glob('*.lproj'):   # the app's own string tables: the names it gives a game folder's note
                shutil.copytree(table, fixtures / 'strings' / table.name)
            library = self.library
            check = tmp / 'studio_check'
            result = subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-target', TARGET, *self.cache, '-I', str(library), '-L', str(library), '-lAetherNXStudio',
                                     '-Xlinker', '-rpath', '-Xlinker', str(library), str(Path(__file__).with_name('studio_check.swift')), '-o', str(check)],
                                    capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            result = subprocess.run([str(check), str(fixtures)], capture_output=True, text=True, timeout=120)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('studio check: 0 failed', result.stdout)

    def test_features_logic(self):
        """The features of 2026-12-22 (features_check.swift): play statistics across midnight, time zones and daylight saving, the captures
        listing, the space report's offers, and the studio:// links read from hostile input. Synthetic folders in a temporary folder."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            check = tmp / 'features_check'
            result = subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-target', TARGET, *self.cache, '-I', str(self.library), '-L', str(self.library), '-lAetherNXStudio',
                                     '-Xlinker', '-rpath', '-Xlinker', str(self.library), str(Path(__file__).with_name('features_check.swift')), '-o', str(check)],
                                    capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            result = subprocess.run([str(check), str(tmp)], capture_output=True, text=True, timeout=120)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('features check: 0 failed', result.stdout)

    def test_snapshot_tool_compiles(self):
        """studio/tools/snapshots.swift, compiled against the same library and not run: it draws with this Mac's own settings and library, and
        snapshots.sh is its only other builder."""
        with tempfile.TemporaryDirectory() as tmp:
            result = subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-target', TARGET, *self.cache, '-I', str(self.library), '-L', str(self.library),
                                     '-lAetherNXStudio', '-Xlinker', '-rpath', '-Xlinker', str(self.library), str(STUDIO / 'tools/snapshots.swift'),
                                     '-o', str(Path(tmp) / 'snapshots')], capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_panel_messages_are_one_short_line(self):
        """An open panel draws its message on one line and widens itself to it: a long message made the Add Games panel wider than the
        window (G01). Every panel goes through StudioPanel, and its message, in English and in Italian, is one line of at most
        StudioPanel.maxMessageLength characters with each argument as 24 characters; the rest goes in its detail note."""
        sources = STUDIO / 'Sources'
        raw = [f for f in sources.rglob('*.swift') if re.search(r'\bpanel\.message\s*=|NSOpenPanel\(\)|NSSavePanel\(\)', f.read_text()) and f.name != 'StudioPanels.swift']
        self.assertEqual(raw, [], 'panels made without StudioPanel (their message is not checked)')
        sites = set()
        for f in sources.rglob('*.swift'):
            lines = f.read_text().split('\n')
            for i, line in enumerate(lines, 1):
                if re.search(r'(StudioPanel\.(open|save)|chooseFolder)\(\s*message:', line):
                    sites.add((f.name, i))
                elif re.search(r'chooseFolder\(\s*$', line):   # the message on the next line
                    sites.add((f.name, i + 1))
        keys = []
        for data in self.strings.glob('*.stringsdata'):
            d = json.loads(data.read_text())
            for entries in d['tables'].values():
                for e in entries:
                    if (Path(d['source']).name, e['location']['startingLine']) in sites:
                        keys.append(e['key'])
        self.assertGreaterEqual(len(keys), 12, 'the panel messages were found')
        italian = json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(STUDIO / 'Resources/it.lproj/Localizable.strings')],
                                            capture_output=True, text=True, check=True).stdout)
        limit = int(re.search(r'maxMessageLength = (\d+)', (sources / 'UI/System/StudioPanels.swift').read_text()).group(1))
        filled = lambda text: re.sub(r'%(\d+\$)?(@|lld|ld|d)', 'x' * 24, text)
        long = [f'{text!r} ({len(filled(text))})' for key in keys for text in (key, italian.get(key, key))
                if '\n' in text or len(filled(text)) > limit]
        self.assertEqual(long, [], f'panel messages longer than one line of {limit} characters')

    def test_every_string_has_its_italian(self):
        # A key with no Italian shows in English; a key given twice shows only its later translation (the Settings tab "Building" read "In compilazione",
        # the status of a running build); a key nothing uses is one a source change left behind
        used = {}
        for data in self.strings.glob('*.stringsdata'):
            d = json.loads(data.read_text())
            for table, entries in d['tables'].items():
                for e in entries:
                    if e['key']: used.setdefault((table, e['key']), f"{Path(d['source']).name}:{e['location']['startingLine']}")
        self.assertTrue(used, 'the compiler gave no localizable strings')
        self.assertEqual({table for table, _ in used}, {'Localizable'})
        italian = STUDIO / 'Resources/it.lproj/Localizable.strings'
        written = strings_keys(italian)
        self.assertEqual(sorted(k for k in set(written) if written.count(k) > 1), [], 'keys given twice')
        keys = set(json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(italian)], capture_output=True, text=True, check=True).stdout))
        self.assertEqual(len(keys), len(written), 'every key the file has is read back')
        keys |= set(l10n_check.stringsdict(italian.with_suffix('.stringsdict')))   # the counted texts, with their plural forms
        self.assertEqual(sorted(f'{k!r} ({where})' for (_, k), where in used.items() if k not in keys), [], 'strings with no Italian')
        self.assertEqual(sorted(k for k in keys if ('Localizable', k) not in used), [], 'Italian strings no source uses')


class StringTables(unittest.TestCase):
    """Every language's tables of the app (dm/tools/l10n_check.py): Localizable and InfoPlist, keyed by the sources' English, and Tools, the aethernx
    tool's messages by code. A language the app ships (Info.plist CFBundleLocalizations) has every key the Italian table has (the test above holds that
    one to the compiler's keys) and every message code, with the same arguments and complete plural forms; a draft language has only correct entries."""
    def test_every_language(self):
        shipped = l10n_check.shipped(STUDIO / 'Info.plist')
        folder = STUDIO / 'Resources'
        problems = []
        for table, kind in (('Localizable', 'printf'), ('InfoPlist', 'printf'), ('Tools', 'fields')):
            ref, counted = l10n_check.reference(folder, table, kind)
            for code in l10n_check.LANGUAGES:
                if code == 'en' and kind == 'printf': continue   # the sources' own (its plurals: dm/tools/tests/test_l10n.py)
                strings, plurals = l10n_check.files_of(folder, table, code)
                problems += [f'{code}: {p}' for p in l10n_check.check(code, kind, table, ref, counted, strings, plurals, complete=code in shipped)]
        self.assertEqual(problems, [])


if __name__ == '__main__':
    unittest.main()
