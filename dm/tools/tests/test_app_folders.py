"""The Mac's folders of the games take AetherNX's name (scripts/app_folders.py; the game apps' launcher, dm/mac/launcher.c adopt_folder, is held to the same cases)"""
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / 'scripts'))
import app_folders   # noqa: E402  # pyright: ignore[reportMissingImports]

SUPPORT = 'Library/Application Support'


def launcher_adopt(home):
    """launcher.c's own function, compiled alone"""
    text = (REPO / 'dm/mac/launcher.c').read_text(encoding='utf-8')
    m = re.search(r'^static void adopt_folder\(.*?^}\n^static void adopt_folders\(.*?^}\n', text, re.M | re.S)
    assert m, 'launcher.c: adopt_folder not found'
    with tempfile.TemporaryDirectory() as tmp:
        src, exe = Path(tmp) / 'a.c', Path(tmp) / 'a'
        src.write_text('#include <dirent.h>\n#include <limits.h>\n#include <stdio.h>\n#include <string.h>\n#include <sys/stat.h>\n#include <unistd.h>\n'
                       + m[0] + 'int main(int c, char **v) { (void)c; adopt_folders(v[1]); return 0; }\n', encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-Wall', '-Werror', '-o', str(exe), str(src)], check=True, capture_output=True, text=True, timeout=120)
        subprocess.run([str(exe), str(home)], check=True, timeout=30)


class AppFolders(unittest.TestCase):
    ways = [('the tool', app_folders.adopt)] + ([('the launcher', launcher_adopt)] if sys.platform == 'darwin' and shutil.which('xcrun') else [])

    def each(self, make, check):
        for name, adopt in self.ways:
            with self.subTest(by=name), tempfile.TemporaryDirectory() as tmp:
                home = Path(tmp); make(home); adopt(home); check(home); adopt(home); check(home)   # a second start changes nothing

    def test_a_folder_of_the_old_name_takes_the_new_one_and_its_games_apps_still_find_it(self):
        def make(home):
            for place in app_folders.PLACES: (home / place / 'HorizonNative/0100').mkdir(parents=True); (home / place / 'HorizonNative/0100/save').write_text(place)

        def check(home):
            for place in app_folders.PLACES:
                old, new = home / place / 'HorizonNative', home / place / 'AetherNX'
                self.assertTrue(old.is_symlink() and not new.is_symlink())
                self.assertEqual(os.readlink(old), 'AetherNX')
                self.assertEqual([(old / '0100/save').read_text(), (new / '0100/save').read_text()], [place, place])
        self.each(make, check)

    def test_two_folders_become_one(self):
        def make(home):
            (home / SUPPORT / 'HorizonNative/0100').mkdir(parents=True); (home / SUPPORT / 'HorizonNative/.DS_Store').write_text(''); (home / SUPPORT / 'AetherNX/0200').mkdir(parents=True)

        def check(home):
            self.assertEqual(sorted(p.name for p in (home / SUPPORT / 'AetherNX').iterdir() if p.name != '.DS_Store'), ['0100', '0200'])
            self.assertTrue((home / SUPPORT / 'HorizonNative').is_symlink())
        self.each(make, check)

    def test_a_game_in_both_stays_in_both(self):
        def make(home):
            for name in ('HorizonNative', 'AetherNX'): (home / SUPPORT / name / '0100').mkdir(parents=True); (home / SUPPORT / name / '0100/save').write_text(name)

        def check(home):
            for name in ('HorizonNative', 'AetherNX'): self.assertEqual((home / SUPPORT / name / '0100/save').read_text(), name)
        self.each(make, check)

    def test_a_mac_without_the_old_folder_is_left_alone(self):
        self.each(lambda home: None, lambda home: self.assertEqual(list(home.iterdir()), []))


class OldName(unittest.TestCase):
    """HorizonNative, the engine's name until 2.5, is not to come back (AGENTS.md)"""
    KEPT = re.compile(r'io[.~]github[.~]icosisenpai[.~]horizonnative|\bhorizonnative\b')   # bundle IDs, the iCloud container, the engine's ID
    FILES = {'AGENTS.md', 'docs/foundation.md', 'CHANGELOG.md', 'scripts/app_folders.py', 'scripts/build_ipa_from_nsp.py', 'studio/Sources/AppFolders.swift', 'dm/mac/launcher.c', 'dm/host/save_sync.c',
             'dm/ios/Sources/CloudFolders.swift', 'dm/tools/tests/test_app_folders.py', 'studio/tests/studio_check.swift'}   # they say what was renamed, or find it

    def test_no_text_or_name_has_it(self):
        r = subprocess.run(['git', 'grep', '-iIn', '-E', r'horizon[ _-]?native'], cwd=REPO, capture_output=True, text=True, timeout=60)
        if r.returncode > 1: self.skipTest('not a git checkout')
        left = []
        for line in r.stdout.splitlines():
            path, _, text = line.split(':', 2)
            if path not in self.FILES and re.search(r'horizon[ _-]?native', self.KEPT.sub('', text), re.I): left.append(line[:200])
        self.assertEqual(left, [])


if __name__ == '__main__':
    unittest.main()
