"""The aethernx tool's messages by code (scripts/tool_messages.py), checked as test_messages.py checks the engine's: every code a source names is in the
catalog with its arguments, every code is used, the ledger scripts/tool_codes.tsv holds each code to its arguments, the English tables are the
catalog's, the two catalogs share no code, and the English literals left in message sites only go down. Also what the scan, the setup check, the
engines list and gather's plan carry for a front end."""
import importlib
import json
from pathlib import Path
import sys
import unittest

REPO = Path(__file__).resolve().parents[3]
sys.path[:0] = [str(REPO / 'dm' / 'tools'), str(REPO / 'scripts'), str(Path(__file__).resolve().parent)]
import messages   # noqa: E402
import test_messages   # noqa: E402
tool_messages = importlib.import_module('tool_messages')

RATCHET = {   # as test_messages.RATCHET: English message sites per file, only ever lower
    'scripts/aethernx_cli.py': 0,
    'scripts/device_install.py': 0,
    'scripts/engine_adapters.py': 54,
    'scripts/engine_sources.py': 80,
    'scripts/engine_updates.py': 2,
    'scripts/verified_games.py': 3,
    'scripts/compatibility.py': 0,
    'scripts/diagnosis.py': 1,
}


class Tools(test_messages.Catalog, unittest.TestCase):
    catalog = tool_messages.T
    ledger = tool_messages.LEDGER
    sources = [REPO / 'scripts' / n for n in ('aethernx_cli.py', 'engine_adapters.py', 'device_install.py', 'engine_sources.py',
                                         'engine_updates.py', 'verified_games.py', 'companion_install.py', 'game_module.py', 'compatibility.py', 'diagnosis.py')]
    names = {'T'}
    script = 'scripts/tool_messages.py'

    def test_no_code_in_both_catalogs(self):
        self.assertEqual(sorted(set(tool_messages.TEXTS) & set(messages.ENGINE_TEXTS)), [], 'a code names one message, in one table')

    def test_the_english_left_in_message_sites_only_goes_down(self):
        for rel, most in RATCHET.items():
            with self.subTest(file=rel):
                n = len(test_messages.english_sites(REPO / rel))
                self.assertLessEqual(n, most, f'{rel}: a new message written as English: give it a code (T(…)) instead')
                self.assertEqual(n, most, f'{rel}: {n} English message sites now, fewer than RATCHET says: lower it to {n}')


class Output(unittest.TestCase):
    """The JSON a front end reads: the English as it was, its code beside it"""
    def test_scan_errors_and_notes(self):
        cli = importlib.import_module('aethernx_cli')
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            lib = Path(tmp)
            (lib / 'Game.zip').write_bytes(b'PK')
            games, errors = cli.scan_library([lib, lib / 'missing'])
            out = json.loads(json.dumps(messages.annotate({'games': games, 'errors': errors})))
        self.assertEqual(out['errors'][0]['message'], 'not a folder')
        self.assertEqual(out['errors'][0]['message_i18n'], {'code': 'scan.not_a_folder', 'args': {}})
        archived = out['games'][0]
        self.assertEqual(archived['notes'], ['The game is still in an archive: unpack it first.'])
        self.assertEqual(archived['notes_i18n'], [{'code': 'scan.archived', 'args': {}}])
        self.assertEqual(archived['capabilities']['engines']['horizonnative']['reason_i18n']['code'], 'engines.archived')

    def test_the_setup_checks(self):
        cli = importlib.import_module('aethernx_cli')
        rep = json.loads(json.dumps(messages.annotate(cli.doctor())))
        keys = {c['key']: c for c in rep['checks']}
        self.assertEqual(keys['xcode-select']['name_i18n'], {'code': 'doctor.name_xcode_select', 'args': {}})
        self.assertEqual(keys['xcode-select']['group_i18n']['code'], 'doctor.group_xcode')
        self.assertEqual(keys['keys']['fix_i18n']['code'], 'doctor.fix_keys')
        self.assertNotIn('name_i18n', keys['git'])   # a product's name is no message
        for c in rep['checks']: self.assertIn('group_i18n', c, c['key'])

    def test_gather_why(self):
        cli = importlib.import_module('aethernx_cli')
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / 'notes.txt').write_text('x')
            plan = json.loads(json.dumps(messages.annotate(cli.gather_plan([Path(tmp) / 'notes.txt', Path(tmp) / 'gone.nsp'], Path(tmp)))))
        self.assertEqual([(u['reason'], u['why_i18n']['code']) for u in plan['unknown']], [('not-a-package', 'gather.why_not_a_package'), ('missing', 'gather.why_missing')])

    def test_a_stop_says_its_code(self):
        engine_adapters = importlib.import_module('engine_adapters')
        import signal
        stop = engine_adapters.STOP_TEXT[signal.SIGTERM]
        self.assertEqual(stop, '[RED] stopped (SIGTERM)')
        self.assertEqual(messages.i18n(stop), {'code': 'run.stopped', 'args': {'signal': 'SIGTERM'}})


if __name__ == '__main__':
    unittest.main()
