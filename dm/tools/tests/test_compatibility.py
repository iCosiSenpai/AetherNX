"""What is known of a game (scripts/compatibility.py, `aethernx compatibility`, `compatibility` of the scan), on synthetic records and folders: a record of this version, of
another one, of an engine AetherNX cannot use, one that names no platform, version or device; a profile, a compiled build or a promise is never a verification; whose
profile a record shares; the problems recorded; the note's open points; and what this Mac has. The records of the repository are checked for what they may claim."""
import contextlib
import importlib
import io
import json
import plistlib
import re
import struct
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[3]
sys.path[:0] = [str(REPO / 'dm' / 'tools'), str(REPO / 'scripts')]
compatibility = importlib.import_module('compatibility')
diagnosis = importlib.import_module('diagnosis')
cli = importlib.import_module('aethernx_cli')
messages = importlib.import_module('messages')
vg = importlib.import_module('verified_games')
TID = '0100000000990000'


def record(engine='nxnative', version='1.2.1', level='gameplay', platform='mac', **more):
    return {'title_id': TID, 'name': 'Stray', 'engine': engine, 'engine_version': '173427ead3b0', 'version': version, 'version_number': '', 'main_build': '', 'platform': platform,
            'device': '', 'date': '2026-12-18', 'level': level, 'fps': '', 'errors': '', 'result': 'as the source says', 'by': 'source project',
            'source': 'https://github.com/seedds/nxnative/blob/173427ead3b0/README.md', **more}


@contextlib.contextmanager
def records(*rows, profile=None):   # these records only, and this profile of the title: None (none), else its build rows
    with mock.patch.object(vg, 'rows', return_value=list(rows)), mock.patch.object(vg, 'has_profile', return_value=profile is not None), \
         mock.patch.object(vg, 'profile_builds', return_value=profile or []), mock.patch.object(compatibility, 'here', return_value={'mac': {}, 'apps': [], 'last_run': None}), \
         mock.patch.object(compatibility.ea, 'apple_silicon', return_value=True), mock.patch.object(compatibility.ea, 'this_macos', return_value=(27, 0)):   # a Mac that runs every engine, whatever runs the tests
        yield


def card(*rows, profile=None, display: str | None = '1.2.1', tid=TID, **more):
    with records(*rows, profile=profile): return compatibility.card(tid, display=display, **more)


class Card(unittest.TestCase):
    def test_this_version_was_played(self):
        c = card(record(device='M4 Pro', fps='60'), profile=[('65536', '1.2.1', '')])
        mac = c['mac']
        self.assertEqual((mac['state'], mac['level'], mac['engine'], mac['headline'].code), ('verified', 'gameplay', 'nxnative', 'card.played'))
        r = mac['records'][0]
        self.assertEqual((r['device'], r['fps'], r['by'], r['match'], r['engine_version'], r['shared']), ('M4 Pro', '60', 'project', 'version', '173427ead3b0', True))
        self.assertTrue(r['source'].startswith('https://github.com/'))
        self.assertEqual(c['ios']['state'], 'not_tried', 'a record of a Mac says nothing of an iPhone')
        self.assertEqual(c['ios']['records'], [])

    def test_how_far_it_went(self):
        self.assertEqual(card(record(level='first frame'))['mac']['headline'].code, 'card.first_frame')
        self.assertEqual(card(record(level='launched'))['mac']['headline'].code, 'card.launched')

    def test_what_a_record_does_not_say_is_said(self):
        self.assertIsNone(card(record())['mac']['records'][0]['device'])
        c = card(record(platform=''))
        self.assertEqual((c['mac']['headline'].code, c['ios']['headline'].code), ('card.no_platform', 'card.no_platform'))
        self.assertEqual(c['mac']['records'][0]['platforms'], [])
        self.assertEqual(card(record(version=''))['mac']['headline'].code, 'card.no_version')

    def test_an_unknown_version_of_the_players_is_not_a_record_that_names_none(self):   # it said "the record does not say with which version" of records that name 1.4.3
        c = card(record(version='1.0.0', date='2026-12-20'), record(version='1.4.3'), record(version='1.5.0', level='launched'), display=None)
        self.assertEqual((c['mac']['state'], c['mac']['headline']), ('other_version', 'Verified with 1.4.3; which version you have is not known'))
        self.assertEqual({r['match'] for r in c['mac']['records']}, {'other version'})
        self.assertEqual(card(record(version=''), display=None)['mac']['headline'].code, 'card.no_version')

    def test_an_iphone_is_not_a_macs_device(self):
        c = card(record(platform='mac+ios', device='iPhone 14; iPad A16'))
        self.assertIsNone(c['mac']['records'][0]['device'])
        self.assertEqual(c['ios']['records'][0]['device'], 'iPhone 14, iPad A16')

    def test_another_version_is_another_version(self):
        c = card(record(version='1.2.1'), display='1.3.0')
        self.assertEqual((c['mac']['state'], c['mac']['headline']), ('other_version', 'Verified with 1.2.1, you have 1.3.0'))
        self.assertEqual(c['mac']['records'][0]['match'], 'other version')
        near = card(record(version='1.0.0', fps='60'), record(version='1.2.1'), record(version='1.4.3'), display='1.3.0')
        self.assertIn('1.2.1', near['mac']['headline'], 'the nearest version, whichever has a frame rate')
        self.assertEqual(card(record(version='1.2.1'), display=None, version=0)['mac']['headline'], 'Verified with 1.2.1, you have the base game')
        further = card(record(version='1.2.9', level='launched'), record(version='1.0.0'), display='1.3.0')
        self.assertIn('1.0.0', further['mac']['headline'], 'the one that went furthest')

    def test_never_compatible_without_a_run(self):
        """A profile, a compiled build and a promise are no verification"""
        for c, code in [(card(), 'card.provisional'), (card(profile=[('65536', '1.2.1', '')]), 'card.has_profile'), (card(profile=[('0', '1.0.0', '')]), 'card.other_profile'),
                        (card(record(level='compiled')), 'card.only_built'), (card(record(level='declared')), 'card.only_declared')]:
            with self.subTest(code=code):
                self.assertEqual((c['mac']['state'], c['mac']['level'], c['mac']['headline'], c['mac']['detail'].code), ('not_tried', None, 'Not tried yet', code))

    def test_only_an_engine_that_cannot_be_used(self):
        c = card(record(engine='s2arm'))
        self.assertEqual((c['mac']['state'], c['mac']['engine']), ('elsewhere', 's2arm'))
        self.assertIsNotNone(c['mac']['detail'], 'why it cannot')
        self.assertEqual(card(record(engine='s2arm'), record(level='launched'))['mac']['state'], 'verified', 'one that can is what counts')

    def test_a_switch_2_game_on_an_iphone(self):
        c = card(tid='0400000000990000')
        self.assertEqual((c['ios']['state'], c['ios']['detail'].code), ('not_possible', 'engines.switch2_mac_only'))
        self.assertEqual(c['mac']['state'], 'not_tried')

    def test_who_recorded_it(self):
        ours = record(engine='horizonnative', engine_version='', by='this repository', source=f'https://github.com/iCosiSenpai/AetherNX/blob/main/dm/games/{TID}/validated.tsv')
        with mock.patch.object(compatibility, 'validated', return_value={'2026-12-18': 'Mac17,3, macOS 27.2.1', '2026-12-19': 'Mac17,3, macOS 27.2.1'}):
            c = card(ours, record())
        self.assertEqual((c['mac']['detail'].code, c['mac']['records'][0]['by'], c['mac']['records'][0]['device']), ('card.by_repository', 'repository', 'Mac17,3'))
        with mock.patch.object(compatibility, 'validated', return_value={'2026-12-18': 'Mac17,3', '2026-12-19': 'Mac16,7'}):
            self.assertIsNone(card(ours)['mac']['records'][0]['device'], 'two Macs: the record does not say which')
        self.assertEqual(card(record())['mac']['detail'].code, 'card.by_project')

    def test_the_problems_recorded(self):
        self.assertEqual(card(record(errors='3D picture black'))['mac']['records'][0]['problem'].code, 'card.problem_black')
        self.assertEqual(card(record(errors='flickers in the rain'))['mac']['records'][0]['problem'], 'flickers in the rain')
        self.assertIsNone(card(record())['mac']['records'][0]['problem'])

    def test_the_notes_open_points(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(compatibility, 'ROOT', Path(tmp)):
            note = Path(tmp) / 'dm' / 'games' / '0100000000980000'; note.mkdir(parents=True)
            (note / 'README.md').write_text('# X\n\n## Open\n- **Battles** and the [last level](x.md#y)\n  are untested.\n- `DM_X=1` is unset.\n- A shader fails.\n- ' + 'long ' * 90 + '\n\n## Sound\n- Fine.\n')
            compatibility.open_points.cache_clear()
            self.assertEqual(compatibility.open_points('0100000000980000'), ('Battles and the last level are untested.',))
            self.assertEqual(compatibility.open_points('0100000000970000'), ())

    def test_the_repositorys_records(self):
        """What the file may claim: every record of a run has a level the card has a sentence for, its problems have their texts, and no title reads as verified on records
        that were only compiled or declared"""
        seen = {r['errors'] for r in vg.read() if r['errors']}
        self.assertEqual({e for e in seen if not isinstance(compatibility.problem_of(e), messages.Message)}, set())
        for tid in sorted({r['title_id'] for r in vg.read()}):
            rows = [r for r in vg.read() if r['title_id'] == tid]
            if any(r['level'] in compatibility.TRIED for r in rows): continue
            with mock.patch.object(diagnosis, 'last_run', return_value=None): c = compatibility.card(tid)
            self.assertIn(c['mac']['state'], ('not_tried', 'not_possible'), tid)


class Here(unittest.TestCase):
    def test_the_apps_and_the_last_run(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp) / 'Stray.app'; (app / 'Contents').mkdir(parents=True)
            (app / 'Contents' / 'Info.plist').write_bytes(plistlib.dumps({'DMTitleID': TID, 'CFBundleShortVersionString': '1.2.1', 'DMCommit': 'abc', 'DMChain': '00aa'}))
            other = Path(tmp) / 'Stray (nxnative).app'; (other / 'Contents').mkdir(parents=True)
            (other / 'Contents' / 'Info.plist').write_bytes(plistlib.dumps({'DMTitleID': TID}))
            logs = Path(tmp) / 'Logs' / 'HorizonNative'; logs.mkdir(parents=True)
            (logs / f'{TID}.log').write_text(f'launcher: Stray ({TID}), host /x\n[dm] x\nlauncher: the host exited with 139\n')
            h = compatibility.here(TID, [str(app), str(other)], {'nxnative': {'apps': [str(other)]}}, logs.parent)
        self.assertEqual([(a['engine'], a['version'], a['commit'], a['chain']) for a in h['apps']], [('horizonnative', '1.2.1', 'abc', '00aa'), ('nxnative', None, None, None)])
        self.assertRegex(h['apps'][0]['made'], r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$')
        self.assertEqual(h['last_run']['outcome'], 'crash')
        self.assertEqual(set(h['mac']), {'model', 'chip', 'macos'})


class Command(unittest.TestCase):
    def test_the_scan_and_the_command_agree(self):
        with tempfile.TemporaryDirectory() as tmp:
            game = Path(tmp) / 'Stray'; game.mkdir()
            (game / f'Stray [{TID}][v0].nsp').write_bytes(b'PFS0' + struct.pack('<II', 0, 0) + b'x' * 68)
            out = io.StringIO()
            with contextlib.redirect_stdout(out): self.assertEqual(cli.main(['compatibility', str(game), '--json']), 0)
            c = json.loads(out.getvalue())
            scanned = json.loads(json.dumps(messages.annotate(cli.scan_game(game))))['compatibility']
            self.assertEqual(c, scanned)
            self.assertEqual((c['schema'], c['title_id'], c['version_number'], c['profile'], c['mac']['state'], c['mac']['headline_i18n']['code']),
                             (1, TID, '0', 'none', 'not_tried', 'card.not_tried'))
            out = io.StringIO()
            with contextlib.redirect_stdout(out): cli.main(['compatibility', str(game)])
            self.assertRegex(out.getvalue(), r'Mac: Not tried yet\n')
            self.assertNotRegex(out.getvalue(), re.compile('compatible', re.I))

    def test_a_title_id_and_a_folder_with_no_game(self):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err), tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(cli.main(['compatibility', '01002DA013484000', '--version', '1.0.1', '--json']), 0)
            self.assertEqual(cli.main(['compatibility', tmp]), 1)
        self.assertEqual(json.loads(out.getvalue())['mac']['state'], 'verified')
        self.assertIn('no game in', err.getvalue())


if __name__ == '__main__':
    unittest.main()
