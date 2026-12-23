"""The verified-games database (scripts/verified_games.tsv, scripts/verified_games.py): its format holds (columns, title IDs, levels, platforms, dates, version
numbers, main builds, sources on GitHub and on no blocklisted repository, one row per title, engine and version); every engine it names is in the catalog or is
one of the projects it records only for coverage; the records this repository made are the two it made; reading a source's words gives the level, frame
rate, versions and builds they state; and the scan's capabilities carry the recommendation for each platform, additive to scan version 1."""
import importlib
import json
import os
import re
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / 'scripts'))
vg = importlib.import_module('verified_games')
ea = importlib.import_module('engine_adapters')


class Format(unittest.TestCase):
    def test_the_file_holds_its_format(self):
        self.assertEqual(vg.check(), [])
        lines = vg.DB.read_text(encoding='utf-8').splitlines()
        self.assertTrue(lines[0].startswith('# ') and 'never edit by hand' in lines[0])
        self.assertEqual(lines[1].split('\t'), list(vg.COLUMNS))

    def test_what_it_covers(self):
        rows = vg.read()
        titles = {r['title_id'] for r in rows}
        self.assertGreaterEqual(len(titles), 694)   # the report's 687 titles of integrable engines, and 7 more verified only by projects AetherNX does not drive
        engines = {r['engine'] for r in rows}
        others = {o[2] for o in vg.OTHER_RECORDS}
        self.assertEqual(sorted(e for e in engines if ea.record(e) is None and e not in others), [])
        self.assertEqual(sorted((r['title_id'], r['version']) for r in rows if r['by'] == 'this repository'), [('01002DA013484000', '1.0.1'), ('0100F2C0115B6000', '1.4.3')])
        sshd = next(r for r in rows if r['engine'] == 'horizonnative' and r['title_id'] == '01002DA013484000')
        self.assertEqual((sshd['version_number'], sshd['main_build'], sshd['fps'], sshd['level']), ('65536', '5441af3c89f97e1d25a8ccf14c742bf8', '59.4', 'gameplay'))
        oot = {r['engine'] for r in rows if r['title_id'] == '0400486024DEC000'}
        self.assertEqual(oot, {'macnativegames', 'bowshot', 'nxnative', 'nx18', 'hooklink-engine', 'nativenavi', 'kid-with-sword-remake', 'nxkit'})
        self.assertFalse(any('rl-nxnative-a16' in r['source'] for r in rows))   # a blocklisted repository's record is left out
        for r in rows:
            if r['main_build'] and len(r['main_build']) == 32 and r['engine'] != 'nxnative':   # (nxnative's come from its own profiles: refresh)
                with self.subTest(row=(r['title_id'], r['engine'], r['version'])):   # a full main build comes from a profile row of that version
                    self.assertIn(r['main_build'], [m for _, _, m in vg.profile_builds(r['title_id'])])

    def test_a_malformed_file_is_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / 'v.tsv'
            row = {k: '' for k in vg.COLUMNS}
            row.update(title_id='0100ABCD1234000', engine='Not An Id', level='great', platform='tv', date='19-12-2026', fps='fast', by='me', source='http://x')
            text = '#\n' + '\t'.join(vg.COLUMNS) + '\n' + '\t'.join(row[k] for k in vg.COLUMNS) + '\n'
            bad.write_text(text + text.split('\n', 2)[2])
            problems = ' '.join(vg.check(bad))
            for what in ('title ID', 'engine', 'level', 'platform', 'date', 'fps', 'by', 'source', 'a second row'):
                with self.subTest(what=what): self.assertIn(what, problems)


class Inherited(unittest.TestCase):
    def test_horizonnative_holds_the_nxnative_records_its_profiles_cover(self):
        rows = vg.with_inherited(vg.read())
        inherited = [r for r in rows if r['inherited_from']]
        self.assertTrue(inherited and all(r['engine'] == 'horizonnative' and r['inherited_from'] == 'nxnative' and r['by'] == 'source project' for r in inherited))
        self.assertTrue(all(r['inherited_from'] == '' for r in rows if not r['engine'] == 'horizonnative'))
        for r in inherited:
            with self.subTest(title=r['title_id'], version=r['version']):
                self.assertTrue(vg.has_profile(r['title_id']))
                if r['main_build']: self.assertTrue(any(m.startswith(r['main_build']) for _, _, m in vg.profile_builds(r['title_id'])))
        key = lambda r: (r['title_id'], r['version'], r['main_build'])
        own = {key(r) for r in rows if r['engine'] == 'nxnative'}
        self.assertTrue({key(r) for r in inherited} <= own)
        oot = [r for r in rows if r['title_id'] == '0400486024DEC000' and r['engine'] == 'horizonnative']
        self.assertEqual([r['version'] for r in oot], ['1.1.1', '1.1.3'])   # the profile names 1.1.3 (b2881798) since the 2026-12 sync, so HorizonNative holds that record too
        self.assertTrue(any(r['title_id'] == '01004890117B2000' for r in inherited))   # A Short Hike's profile came with the 2026-12 sync: its nxnative record is inherited


class Reading(unittest.TestCase):
    def test_a_sources_words(self):
        for words, level, fps in (('tested (per game note)', 'gameplay', ''), ('provisional Mac profile', 'compiled', ''), ('Mac boot only', 'launched', ''),
                                  ('README note only', 'declared', ''), ('partial: in game, 3D picture black (compat/matrix.json)', 'first frame', ''),
                                  ('M2 Pro: 1P 56->60 fps, 4P split 21->30 fps', 'gameplay', '60'), ('50-52 fps, M2 Max, Kokiri Forest', 'gameplay', '50-52'),
                                  ('community port, early', 'launched', ''), ('experimental, not played through', 'launched', ''),
                                  ('title + a Tartarus room ~60 presents/s (docs/titles.md)', 'gameplay', '60'), ('experimental Mac build', 'compiled', '')):
            with self.subTest(words=words): self.assertEqual((vg.level_of(words), vg.fps_of(words)), (level, fps))
        self.assertEqual(vg.versions_of('1.1.1, 1.1.3 [b2881798]'), [('1.1.1', '', ''), ('1.1.3', '', 'b2881798')])
        self.assertEqual(vg.versions_of('1.1.1 (v131072); 1.0.0 (v0) [e0f3ccfa; 33fa6c2c]'), [('1.1.1', '131072', 'e0f3ccfa'), ('1.0.0', '0', '33fa6c2c')])
        self.assertEqual(vg.versions_of('1.0.0 (v0) [D824D4B1 (nup build)]'), [('1.0.0', '0', '')])   # a NUP's build ID is not the main module's
        self.assertEqual(vg.versions_of('n/s'), [('', '', '')])
        self.assertEqual(vg.platform_of('mac + iPhone 18 Pro Max'), ('mac+ios', 'iPhone 18 Pro Max'))
        self.assertEqual(vg.platform_of('see game note'), ('', ''))
        self.assertEqual(vg.platform_of('iOS (Mac not hand-run)')[0], 'ios')


TABLE = """| Game | Title ID | Build | SDK |
| [Two Builds](0400486024DEC000/README.md) | `0400486024DEC000` | 1.1.1, 1.1.3 (Switch 2) | 20 |
| [One Number](0100D0B00FB74000/README.md) | `0100D0B00FB74000` | 1.0.3 (`v131072`) (Mac) | 20 |
| [Update Only](0400A58024718000/README.md) | `0400A58024718000` | v0 (Switch 2) | 20 |
| [Provisional](01007B5017A12000/README.md) | `01007B5017A12000` | v393216 (provisional Mac profile) | 20 |
| [Boot](0100000000010000/README.md) | `0100000000010000` | 1.2.0 (Mac boot only) | 20 |
| [Plain](010097F018538000/README.md) | `010097F018538000` | 1.0.6.1267 (base) | 20 |
"""
README = """- [Two Builds](dm/games/0400486024DEC000/README.md) — up to 120 fps
- [Only Here](dm/games/0400965017338001/README.md)
"""


class Refresh(unittest.TestCase):   # verified_games.py refresh, on an engine's list as nxnative writes it: no network
    def rows(self):
        builds = {'0400486024DEC000': vg.builds_in('build\tv131072\t1.1.1\tmain=' + 'E0' * 16 + '\nbuild\tv0\t1.1.3\tmain=' + 'b2' * 16 + '\n'),
                  '0100D0B00FB74000': [('131072', '1.0.3', 'c3' * 16)], '0400A58024718000': [('0', '?', 'd4' * 16)], '010097F018538000': [('3080192', 'v1.0.6.1267', 'f7' * 16)]}
        dates = vg.note_dates('\x012026-12-20\n\ndm/games/0400486024DEC000/README.md\n\x012026-12-01\n\ndm/games/0400486024DEC000/README.md\ndm/games/0100000000010000/README.md\n')
        return vg.nxnative_rows(TABLE, README, builds, dates, 'a' * 40)

    def test_each_version_of_the_table_is_a_record_with_its_number_and_build(self):   # "1.1.1, 1.1.3" as one version matched neither game
        got = {(r['title_id'], r['version']): r for r in self.rows()}
        self.assertEqual([(v, got[('0400486024DEC000', v)]['version_number'], got[('0400486024DEC000', v)]['main_build'][:4]) for v in ('1.1.1', '1.1.3')],
                         [('1.1.1', '131072', 'e0e0'), ('1.1.3', '0', 'b2b2')])
        self.assertEqual({k: (r['version_number'], r['main_build'][:4], r['platform'], r['level'], r['fps']) for k, r in got.items() if k[0] != '0400486024DEC000'},
                         {('0100D0B00FB74000', '1.0.3'): ('131072', 'c3c3', 'mac', 'gameplay', ''), ('0400A58024718000', 'v0'): ('0', 'd4d4', '', 'gameplay', ''),
                          ('01007B5017A12000', 'v393216'): ('393216', '', 'mac', 'compiled', ''), ('0100000000010000', '1.2.0'): ('', '', 'mac', 'launched', ''),
                          ('010097F018538000', '1.0.6.1267'): ('3080192', 'f7f7', '', 'gameplay', ''), ('0400965017338001', ''): ('', '', 'mac', 'gameplay', '')})   # in the README's list only
        both = [got[('0400486024DEC000', v)] for v in ('1.1.1', '1.1.3')]
        self.assertTrue(all((r['platform'], r['fps'], r['date']) == ('mac', '120', '2026-12-20') and r['source'].endswith('a/README.md') for r in both))   # what the README adds
        self.assertEqual(vg.enrich('0400A58024718000', 'v0', '0', '')[0], 'v0')   # a profile that does not know the display version ("?") names none

    def test_a_test_of_an_earlier_build_stays(self):
        new = self.rows()
        old = [{**new[0], 'version': '1.0.9', 'main_build': m} for m in ('9f' * 16, 'e0' * 4, '77' * 16)]
        builds = {'0400486024DEC000': [('5', '1.0.9', '9f' * 16), ('131072', '1.1.1', 'e0' * 16)]}
        self.assertEqual([r['main_build'] for r in vg.still_built(old, new, builds)], ['9f' * 16])   # not the one read again, nor one its profile dropped

    def test_a_manifest_raises_no_level(self):   # it says which game a release sets up, never that it ran
        old = [r for r in vg.read() if r['engine'] == 'skywardrecomp']
        manifest = {'name': 'X', 'inputs': [{'label': 'the 1.0.0 game', 'check': {'ids': ['01002DA013484000', '0100AAAA00000000']}}, {'id': 'keys'}]}
        got = vg.recomp_rows(manifest, 'o/r', 'b' * 40, 'skywardrecomp', 'recomplauncher.json', '2026-12-23', old)
        self.assertEqual(got[:1], old)
        self.assertEqual([(r['title_id'], r['level'], r['version']) for r in got[1:]], [('0100AAAA00000000', 'compiled', '1.0.0')])


class MainBuild(unittest.TestCase):
    def test_another_main_build_is_another_game_whatever_its_version(self):   # docs/engines.md: the main build decides when both name one
        row = {**{k: '' for k in vg.COLUMNS}, 'title_id': '0100AAAA00000000', 'name': 'G', 'engine': 'nxnative', 'version': '1.1.0', 'version_number': '131072',
               'main_build': '1111111111111111', 'platform': 'mac', 'date': '2026-12-01', 'level': 'gameplay', 'result': 'played', 'by': 'source project',
               'source': 'https://github.com/x/y'}
        other = '2222222222222222'
        for number, display in (('131072', ''), ('', '1.1.0'), ('', '')):
            with self.subTest(number=number, display=display): self.assertEqual(vg.version_match(row, number, display, other), 0)
        self.assertEqual(vg.version_match(row, '', '', '11111111' + '0' * 24), 0)   # the same first 8 digits, then another build
        self.assertEqual(vg.version_match(row, '65536', '', '1111111111111111' + 'ab' * 8), 3)   # the record's build, fuller: its version number does not count
        with mock.patch.object(vg, 'rows', return_value=[row]), mock.patch.object(vg, 'profile_builds', return_value=[]):
            r = vg.recommend('0100AAAA00000000', 'mac', '131072', '', other, offer=lambda e: (True, None, False))
        self.assertEqual((r['engine'], r['candidates']), ('horizonnative', []))


class ScanCapabilities(unittest.TestCase):
    def test_the_recommendation_is_additive_to_capabilities(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.dict(os.environ, {'AETHERNX_ENGINES': tmp, 'HOME': tmp}), \
                mock.patch.object(ea, 'apple_silicon', return_value=True), mock.patch.object(ea, 'this_macos', return_value=(27, 2, 1)):
            caps = ea.capabilities('01002DA013484000', 'packages', True, version=65536, display_version='1.0.1')
            self.assertEqual(set(caps), {'generation', 'generation_source', 'engines', 'recommended'})
            self.assertEqual(caps['engines'], {'horizonnative': {'mac': True, 'ios': True, 'reason': None}})   # no engine installed: as before
            mac = caps['recommended']['mac']
            self.assertEqual((mac['engine'], mac['installed'], mac['level']), ('horizonnative', True, 'gameplay'))
            self.assertIn('59.4 fps', mac['why'])
            json.dumps(caps)
            ios = caps['recommended']['ios']   # nxnative's 1.0.1 record, main 5441af3c, is the build HorizonNative's profile names
            self.assertEqual((ios['engine'], ios['inherited_from'], ios['install']), ('horizonnative', 'nxnative', None))
            self.assertIsNone(mac['inherited_from'])   # its own record
            # What a front end shows beside why (additive): the record's version, rate, author and match, and the other engines' best records
            self.assertEqual((mac['version'], mac['fps'], mac['by'], mac['match']), ('1.0.1', '59.4', 'this repository', 'version'))   # no main build read here
            self.assertEqual(len({c['engine'] for c in mac['candidates']}), len(mac['candidates']))   # one per engine
            self.assertEqual(mac['candidates'][0]['engine'], 'horizonnative')
            nxn = next(c for c in mac['candidates'] if c['engine'] == 'nxnative')
            self.assertEqual((nxn['offered'], nxn['installed'], nxn['level'], nxn['by'], nxn['fps'], nxn['inherited_from']), (True, False, 'gameplay', 'source project', None, None))
            self.assertEqual(set(nxn), {'engine', 'name', 'offered', 'reason', 'installed', 'match', 'version', 'level', 'fps', 'date', 'by', 'inherited_from'})
            self.assertEqual(ios['by'], 'source project')
            oot = ea.capabilities('0400486024DEC000', 'dump', True, nup=True, version=131072, main_build=lambda: ('e0f3ccfaf50065ae4ea01eb5aeb13b1a', 'nso'))
            self.assertEqual(oot['recommended']['mac']['install'], ['engines', 'install', oot['recommended']['mac']['engine']])
            self.assertFalse(oot['recommended']['mac']['installed'])
            self.assertTrue(re.match(r'[a-z0-9-]+$', oot['recommended']['ios']['engine']))
            self.assertEqual(ea.capabilities(None, 'archives', False)['recommended'], {'mac': None, 'ios': None})
            # A title no engine AetherNX drives records: HorizonNative from its profile, untested, with nothing matched
            none = ea.capabilities('0100000000990000', 'packages', False, version=0)['recommended']['mac']
            self.assertEqual((none['engine'], none['match'], none['level'], none['fps'], none['candidates']), ('horizonnative', None, None, None, []))


if __name__ == '__main__':
    unittest.main()
