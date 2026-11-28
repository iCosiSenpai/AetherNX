"""The license map in LICENSE: every path it names exists, and the license texts it points to are there."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[3]
LICENSE = ROOT / 'LICENSE'

# A path line of LICENSE's sections 1, 3 and 4: three spaces, a repository path (a folder ends with /),
# then the end of the line or a column of spaces before its description. Prose lines have single spaces.
PATH_LINE = re.compile(r'^   ([A-Za-z0-9_.][A-Za-z0-9_./-]*[A-Za-z0-9_/])(?: {2,}\S.*)?$')


def section_paths(text, number):
    """The paths listed in section `number` of LICENSE."""
    start = text.index(f'\n{number}. ')
    nxt = text.find(f'\n{number + 1}. ', start + 1)
    body = text[start:nxt if nxt >= 0 else len(text)]
    paths = []
    for line in body.splitlines()[1:]:
        m = PATH_LINE.match(line)
        if m:
            paths.append(m.group(1))
    return paths


class LicenseMap(unittest.TestCase):
    def setUp(self):
        self.text = LICENSE.read_text(encoding='utf-8')

    def test_named_paths_exist(self):
        for number in (1, 3, 4):
            paths = section_paths(self.text, number)
            self.assertTrue(paths, f'section {number} names no path')
            for p in paths:
                with self.subTest(section=number, path=p):
                    self.assertTrue((ROOT / p).exists(), f'LICENSE section {number} names {p}, which is not in the repository')

    def test_license_texts(self):
        for name in ('LICENSES/PolyForm-Strict-1.0.0.md', 'LICENSES/MIT.txt', 'LICENSES/MIT-NX2Apple.txt', 'TRADEMARKS.md'):
            with self.subTest(name=name):
                self.assertIn(name, self.text)
                self.assertTrue((ROOT / name).is_file(), name)
        mit = (ROOT / 'LICENSES/MIT.txt').read_text(encoding='utf-8')
        self.assertIn('Copyright (c) 2026 seedds', mit)
        self.assertIn('Copyright (c) 2026 Alessio Cosi (iCosiSenpai)', mit)
        strict = (ROOT / 'LICENSES/PolyForm-Strict-1.0.0.md').read_text(encoding='utf-8')
        self.assertTrue(strict.startswith('# PolyForm Strict License 1.0.0'))
        self.assertIn('other than distributing the software or making changes or new works based on the software', strict)


if __name__ == '__main__':
    unittest.main()
