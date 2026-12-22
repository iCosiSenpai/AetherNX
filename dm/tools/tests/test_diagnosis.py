"""Why a build, an install or a run failed (scripts/diagnosis.py, scripts/diagnosis_rules.tsv, `aethernx diagnose`), on synthetic evidence: no game, no log of this Mac.
Every rule has evidence that triggers it, and a near miss that must not: something close to it that means something else. Also how a run's log says it ended, what a mod
that was not there may and may not explain, that nothing personal is in an answer, the record a build leaves (build_ipa_from_nsp.record_outcome), and the command itself."""
import contextlib
import importlib
import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[3]
sys.path[:0] = [str(REPO / 'dm' / 'tools'), str(REPO / 'scripts')]
diagnosis = importlib.import_module('diagnosis')
cli = importlib.import_module('aethernx_cli')
messages = importlib.import_module('messages')
tool_messages = importlib.import_module('tool_messages')
TID = '0100000000990000'
HOST = '/Games/Stray/Stray.app/Contents/MacOS/dmhost'


def job(what='build', status=1, codes=(), lines=(), facts=(), signal=None):
    return {'what': what, 'outcome': 'failed', 'status': status, 'signal': signal, 'codes': list(codes), 'lines': list(lines), 'facts': list(facts)}


def run(outcome='crash', status=None, signal=None, lines=(), facts=()):
    return {'what': 'run', 'outcome': outcome, 'status': status, 'signal': signal, 'codes': [], 'lines': list(lines), 'facts': list(facts)}


# rule → [(evidence that triggers it, evidence close to it that must not)]
CASES = {
    'keys_missing': [(job(codes=['cli.keys_not_a_file']), job(codes=['cli.no_game'])),
                     (job(codes=['build.not_given'], lines=['prod.keys not given and there is no keyboard input']), job(codes=['build.not_given'], lines=['NSP folder not given']))],
    'keys_incomplete': [(job(codes=['keys.too_old']), job(codes=['keys.no_title_key'])),
                        (job(lines=['a.nsp: prod.keys has no key_area_key_application_14 (master key 14, which came with firmware 21)']), job(lines=['the keys open all 3 packages']))],
    'no_ticket': [(job(codes=['keys.no_title_key_more']), job(codes=['keys.too_old_more'])),
                  (job(lines=['[RED] a.tik is not a common ticket; supply the title key separately']), job(lines=['a.tik is a common ticket']))],
    'no_base': [(job(codes=['build.no_base']), job(codes=['build.no_update_nsp']))],
    'no_update': [(job(codes=['build.version_missing']), job(codes=['build.no_base']))],
    'several_games': [(job(codes=['build.several_games']), job(codes=['build.no_such_title']))],
    'archived': [(job(codes=['cli.no_game_archived']), job(codes=['cli.no_game']))],
    'not_found': [(job(codes=['cli.no_such_folder']), job(codes=['cli.no_game_archived']))],
    'damaged': [(job(codes=['nup.lz4b_extent']), job(codes=['nup.unsupported_codec'])),
                (job(lines=["[RED] the NSP is damaged: a filesystem's own tables fail the NCA's hash check"]), job(lines=['every file passes the hash check of the NCA']))],
    'unreadable': [(job(codes=['build.no_readable_meta']), job(codes=['build.not_a_folder']))],
    'unsupported_file': [(job(codes=['nup.unsupported_header']), job(codes=['nup.truncated']))],
    'disk_full': [(job(codes=['build.disk_full']), job(codes=['build.no_base'])),
                  (job(lines=['OSError: [Errno 28] No space left on device']), job(lines=['checking the space left on the device: 80 GB']))],
    'disk_gone': [(job(codes=['cli.build_disk_not_connected']), job(codes=['install.not_reachable']))],
    'no_links': [(job('move', codes=['move.no_links']), job('move', codes=['move.nothing_yet']))],
    'missing_piece': [(job(codes=['build.python_modules']), job(codes=['build.metal_missing'])), (job('setup', codes=['setup.pip_failed']), job(codes=['build.no_language']))],
    'metal': [(job(codes=['build.metal_missing']), job(codes=['build.tools_missing'])),
              (job(lines=["error: cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain"]),
               job(lines=['using Metal toolchain 32023.830']))],
    'xcode': [(job(codes=['build.no_ios_sdk']), job(codes=['install.no_device'])),
              (job(lines=["xcode-select: error: tool 'xcodebuild' requires Xcode, but active developer directory is a command line tools instance"]), job(lines=['xcodebuild 17A321 found']))],
    'intel': [(job(codes=['build.intel_mac']), job(codes=['engines.needs_macos']))],
    'in_use': [(job(codes=['build.in_use']), job(codes=['move.app_open']))],
    'game_open': [(job('move', codes=['move.app_open']), job('move', codes=['build.in_use']))],
    'language': [(job(codes=['build.no_language']), job(codes=['build.no_game_name']))],
    'password': [(job('unpack', codes=['unpack.failed_encrypted']), job('unpack', codes=['unpack.failed']))],
    'github_limit': [(job('engine', codes=['updates.rate_limited']), job('engine', codes=['updates.unreachable'])),
                     (job('engine', lines=['https://api.github.com/x: the server answered 403 rate limit exceeded']), job('engine', lines=['https://github.com/x: the server answered 404 Not Found']))],
    'check_failed': [(job('engine', codes=['updates.check_failed']), job('engine', codes=['updates.up_to_date'])),
                     (job('engine', lines=['Bowshot.zip does not match the SHA-256 pinned in AetherNX (SHA-256 ab…, expected cd…): download it again']),
                      job('engine', lines=['Bowshot.zip matches the SHA-256 pinned in AetherNX']))],
    'engine_macos': [(job('engine', codes=['engines.needs_macos']), job('engine', codes=['engines.no_nup']))],
    'engine_missing': [(job(codes=['cli.engine_not_installed']), job('engine', codes=['cli.engine_not_installed']))],
    'engine_unfit': [(job(codes=['engines.titles_only']), job(codes=['engines.deferred']))],
    'no_device': [(job('install', codes=['install.no_device']), job('install', codes=['install.no_certificate']))],
    'choose_device': [(job('install', codes=['install.several_teams']), job('install', codes=['install.no_device']))],
    'developer_mode': [(job('install', codes=['install.developer_mode_off']), job('install', codes=['install.not_reachable']))],
    'signing': [(job('install', codes=['install.no_certificate']), job('install', codes=['install.no_device'])),
                (job('install', lines=['error: No Account for Team "ABCDE12345". Add a new account in Accounts settings']), job('install', lines=['Signing Identity: "Apple Development"']))],
    'mac_locked': [(job('install', codes=['install.screen_locked']), job('install', codes=['install.sign_failed']))],
    'app_limit': [(job('install', lines=['This device has reached the maximum number of installed apps using a free developer profile']), job('install', lines=['12 apps installed']))],
    'agreement': [(job('install', lines=['error: Unable to process request - PLA Update available']), job('install', lines=['the license agreement was accepted']))],
    'device_locked': [(job('install', lines=['The device is passcode protected.']), job('install', lines=['The device is ready.']))],
    'device_old': [(job('install', lines=['This app requires a newer version of iOS']), job('install', lines=['This app requires a camera']))],
    'device_full': [(job('install', lines=['Not enough storage is available on the device']), job(lines=['Not enough storage is available on the device']))],
    'device_not_ready': [(job('install', lines=['The developer disk image could not be mounted']), job('install', lines=['mounted the disk image of the game']))],
    'device_lost': [(job('install', lines=['The connection was interrupted']), job('install', lines=['The connection was made']))],
    'files_not_copied': [(job('install', codes=['install.files_failed']), job('install', codes=['install.not_opened']))],
    'disk_failed': [(job(lines=['OSError: [Errno 5] Input/output error']), job(lines=['OSError: [Errno 2] No such file or directory']))],
    'read_only': [(job(lines=['OSError: [Errno 30] Read-only file system']), job(lines=['mounting the image read-only']))],
    'not_allowed': [(job(codes=['cli.cannot_make_folder'], lines=['cannot make /x: Operation not permitted']), job(codes=['cli.cannot_make_folder'], lines=['cannot make /x: File exists'])),
                    (job(lines=['PermissionError: [Errno 13] Permission denied']), job(lines=['permissions checked']))],
    'metal_service': [(job(lines=['Compiler encountered an internal error']), job(lines=['the compiler finished without an error']))],
    'offline': [(job('engine', codes=['updates.unreachable']), job('engine', codes=['updates.kept'])),
                (job('aethernx', lines=['fatal: unable to access: Could not resolve host: github.com']), job('aethernx', lines=['fatal: Not possible to fast-forward, aborting.']))],
    'engine_updated': [(job(codes=['engines.build_exit'], facts=['engine_updated']), job(codes=['engines.build_exit']))],
    'bad_options': [(job(codes=['cli.work_dir_needs_folder']), job(codes=['cli.no_game'])),
                    (job(status=2, lines=['build_ipa_from_nsp.py: error: unrecognized arguments: --fast']), job(status=1, lines=['error: unrecognized arguments: --fast']))],
    'out_of_memory': [(job(status=137, signal=9), job(status=1))],
    'run_memory': [(run(status=86), run(status=42)),
                   (run(status=86, lines=['[dm] [RED] memory watchdog: resident 25000 MB over the limit of 24 GB (frame 900), exiting']), run(lines=['[dm] memory: resident 9000 MB']))],
    'run_disk': [(run(status=87), run(status=88)),
                 (run(lines=['[dm] [RED] [mem] guest file: 1.0 GB free on its disk (1.0 with what the system can purge), 2.0 GB of it still to be taken: under 2.0 GB left, stopping the game']),
                  run(lines=['[dm] [mem] guest file: 9.0 GB free on its disk, going on']))],
    'run_gpu': [(run(status=70), run(status=71)),
                (run(lines=['[nvn] [RED] GPU access revoked: the render command buffer was ignored']), run(lines=['[nvn] [RED] command buffer error details fence=4: a page fault']))],
    'run_app_broken': [(run(status=1, lines=['[RED] The game data inside this app is missing or incomplete (RomFS, …)']), run(status=1, lines=['launcher: no settings window']))],
    'run_mac_too_old': [(run(lines=['[nvn] FATAL the Metal device Apple Paravirtual device has no Metal 4 (…), which the NVN layer needs']), run(lines=['[nvn] the Metal device Apple M5 has Metal 4']))],
    'run_macos_old': [(run(lines=['dyld[612]: Symbol not found: _OBJC_CLASS_$_MTL4Archive']), run(lines=['[dm] symbol not found: nn::foo, a stub answers']))],
    'run_addon_old': [(run('quit', lines=['[dm] [RED] game asks to show an error: its upgrade add-on content is older than this program needs (pack …)']),
                       run('quit', lines=['[dm] [RED] game asks to show an error: 2-0123']))],
    'run_save_busy': [(run('quit', lines=['[dm] [RED] save /x/save is in use by another process: not mounted']), run('quit', lines=['[dm] save /x/save mounted']))],
    'run_save_full': [(run('quit', lines=['[dm] [RED] save commit: clonefile /x failed errno=28 (committed version unchanged)']), run('quit', lines=['[dm] save commit: 3 files']))],
    'run_save_failed': [(run('quit', lines=['[dm] [RED] save commit: atomic swap failed errno=5 (committed version unchanged)']),
                         run('quit', lines=['[dm] [RED] save commit with 2 file(s) open for writing in this transaction (2 open in all)']))],
    'run_shaders_old': [(run('quit', lines=['[nvn] [RED] shader 00aa has translation chain version b-1, but this host expects b-2']), run('quit', lines=['[nvn] [RED] shader 00aa is not in the shader map']))],
    'run_damaged': [(run(lines=['[dm] [RED] fs RomFS image /x/romfs.img: damaged files 2: they failed the NCA\'s hash check']), run(lines=['[dm] fs RomFS image /x/romfs.img: 900 files']))],
    'run_module': [(run(lines=['[dm] [RED] ro::LoadModule: no rewritten NRO with SHA-256 00aa… (40960 bytes)']), run('quit', lines=['[dm] [RED] ro::LoadModule: no rewritten NRO with SHA-256 00aa…']))],
    'run_gpu_stuck': [(run(lines=['[nvn] [RED] the host has waited 10 s for GPU work up to fence 9']), run('quit', lines=['[nvn] [RED] the host has waited 10 s for GPU work up to fence 9']))],
    'run_mods': [(run(facts=['mods_on']), run('quit', facts=['mods_on'])), (run(facts=['mods_on']), run('cut', facts=['mods_on']))],
    'run_cheats': [(run(facts=['cheats_on']), run('quit', facts=['cheats_on']))],
    'run_mod_missing': [(run('quit', lines=['[RED] launcher: mod folder /x/Mods/HD left out: it is not there (not downloaded from iCloud yet?)']),
                         run('quit', lines=['launcher: 1 mod(s) on: /x/Mods/HD']))],
    'run_forced': [(run('cut', signal=9), run('crash', signal=11)), (run('cut'), run('froze', signal=9))],
}


class Rules(unittest.TestCase):
    def test_the_rules_hold_together(self):
        self.assertEqual(diagnosis.check_rules(), [])

    def test_every_rule_has_its_cases(self):
        self.assertEqual(set(CASES), {r['rule'] for r in diagnosis.load_rules()}, 'each rule of the file needs evidence that triggers it and a near miss here')

    def test_each_rule_triggers_and_its_near_miss_does_not(self):
        for rule, cases in CASES.items():
            for i, (hit, miss) in enumerate(cases):
                with self.subTest(rule=rule, case=i):
                    self.assertIn(rule, [f['rule'] for f in diagnosis.evaluate(hit)])
                    self.assertNotIn(rule, [f['rule'] for f in diagnosis.evaluate(miss)])

    def test_every_row_is_reached(self):
        """A row no case reaches is one nobody checked: each row of the file holds for some evidence above"""
        hits = [h for cases in CASES.values() for h, _ in cases]
        for r in diagnosis.load_rules():
            with self.subTest(rule=r['rule'], codes=r['codes'][:2], pattern=r['pattern'] and r['pattern'].pattern[:40]):
                self.assertTrue(any(diagnosis.holds(r, h) for h in hits))

    def test_every_code_a_rule_names_exists(self):
        known = set(tool_messages.TEXTS) | set(messages.ENGINE_TEXTS)
        for r in diagnosis.load_rules():
            for c in r['codes']:
                with self.subTest(rule=r['rule'], code=c): self.assertTrue(any(k.startswith(c[:-1]) for k in known) if c.endswith('*') else c in known)

    def test_a_certain_cause_goes_first(self):
        found = diagnosis.evaluate(run(status=86, facts=['mods_on', 'cheats_on']))
        self.assertEqual([(f['rule'], f['certainty']) for f in found], [('run_memory', 'certain'), ('run_mods', 'likely'), ('run_cheats', 'likely')])

    def test_what_a_crash_is_not_explained_by(self):
        """A mod's folder that was not there, or a save that was busy, is told beside a crash, and is never its cause"""
        gone = '[RED] launcher: mod folder /x/HD left out: it is not there (not downloaded from iCloud yet?)'
        a = diagnosis.answer(run(signal=11, lines=[gone]), TID)
        self.assertEqual((a['rule'], a['certainty']), (None, 'unknown'))
        self.assertEqual([o['rule'] for o in a['others']], ['run_mod_missing'])
        self.assertEqual(diagnosis.answer(run('quit', lines=[gone]), TID)['rule'], 'run_mod_missing')

    def test_evaluate_reads_nothing(self):
        with mock.patch('builtins.open', side_effect=AssertionError('a file')), mock.patch('subprocess.run', side_effect=AssertionError('a process')):
            self.assertEqual(diagnosis.evaluate(run(status=70), diagnosis.load_rules())[0]['rule'], 'run_gpu')


def log(*lines, end: str | None = 'launcher: the host exited with 0', started=True):
    return '\n'.join([f'launcher: Stray ({TID}), host {HOST}', *(['[dm] build: commit abc, shader chain 00aa'] if started else []), *lines, *([end] if end else [])]) + '\n'


class Runs(unittest.TestCase):
    def test_the_engine_still_writes_what_the_rules_look_for(self):
        """The rules of a run read the log's own words: each of them is still in the source that writes it, so a reworded line cannot make a rule go quiet"""
        words = {
            'dm/mac/launcher.c': ['launcher: %s (%s), host %s', 'launcher: the host exited with %d', 'launcher: the host stopped on signal %d', '[RED] launcher: cannot start %s',
                                  'The game data inside this app is missing or incomplete', 'This app has no title ID in its Info.plist', 'launcher: %d mod(s) on: ',
                                  '[RED] launcher: mod folder %s left out: it is not there'],
            'dm/host/hle_mods.c': ['mods: %d ExeFS patch%s baked in, %d RomFS overlay%s, %d add-on content overlay%s, %d code plugin%s, %d cheat%s on'],
            'dm/host/hle_svc.c': ['[RED] [mem] guest file: ', 'stopping the game', '_exit(87)'],
            'dm/gfx/nvn/hle_nvn.c': ['[RED] memory watchdog: resident', '_exit(86)'],
            'dm/gfx/nvn/nvn_mtl.m': ['[RED] GPU access revoked', 'has no Metal 4', 'has no BC texture formats', 'has translation chain version %s, but this host expects %s',
                                     '[RED] shader library %s', 'does not exist: translation chain version', '[RED] the host has waited 10 s for GPU work'],
            'dm/host/front_mac.m': ['exit(70)'],
            'dm/host/hle_err.c': ['its upgrade add-on content is older than this program needs'],
            'dm/host/hle_fs.c': ['is in use by another process', '[RED] save commit refused', '[RED] save commit: atomic swap failed', '[RED] save commit: clonefile %s failed',
                                 'saves cannot be written this session', '[RED] fs RomFS image %s: damaged files'],
            'dm/host/hle_ro.c': ['[RED] ro::LoadModule: no rewritten NRO'],
            'dm/host/crash.c': ['[RED] freeze: no frame presented'],
        }
        for name, said in words.items():
            text = (REPO / name).read_text(encoding='utf-8', errors='replace')
            for w in said:
                with self.subTest(file=name, words=w): self.assertIn(w, text)

    def test_how_a_run_ended(self):
        for text, want in [(log(), ('quit', 0, None)), (log(end='launcher: the host exited with 143'), ('quit', 143, None)), (log(end='launcher: the host stopped on signal 15'), ('quit', None, 15)),
                           (log(end='launcher: the host exited with 139'), ('crash', 139, 11)), (log(end='launcher: the host exited with 42'), ('crash', 42, None)),
                           (log(end='launcher: the host stopped on signal 11'), ('crash', None, 11)), (log(end='launcher: the host stopped on signal 9'), ('cut', None, 9)),
                           (log(end=None), ('cut', None, None)), (log(end=None, started=False), ('quit', None, None)),
                           ('[RED] The game data inside this app is missing or incomplete\n', ('crash', 1, None))]:
            with self.subTest(text=text[-60:]): self.assertEqual(diagnosis.ended(text), want)

    def evidence(self, text):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(diagnosis, 'host_running', return_value=False):
            (Path(tmp) / 'HorizonNative').mkdir()
            (Path(tmp) / 'HorizonNative' / f'{TID}.log').write_text(text)
            return diagnosis.run_evidence(TID, tmp), diagnosis.last_run(TID, tmp)

    def test_what_was_on(self):
        listed = '[dm] mods: {} ExeFS patches baked in, {} RomFS overlays, 1 add-on content overlay, {} code plugins, {} cheats on'
        self.assertEqual(self.evidence(log(listed.format(0, 2, 0, 0)))[0]['facts'], ['mods_on'])
        self.assertEqual(self.evidence(log(listed.format(0, 0, 0, 3)))[0]['facts'], ['cheats_on'])
        self.assertEqual(self.evidence(log('[dm] mods: none (no ExeFS patch baked in, no RomFS or add-on content overlay, no code plugin, no cheat on)'))[0]['facts'], [])
        self.assertEqual(self.evidence(log(listed.format(0, 0, 0, 0)))[0]['facts'], [], 'extra content of the game is no mod')
        self.assertEqual(self.evidence(log('launcher: 1 mod(s) on: /x', started=False))[0]['facts'], ['mods_on'], 'a run that ended before the host listed them')

    def test_the_card_reads_only_how_it_ended(self):
        ev, last = self.evidence(log(end='launcher: the host exited with 139'))
        self.assertEqual((ev['outcome'], last['outcome'], last['exit'], last['signal']), ('crash', 'crash', 139, 11))
        self.assertRegex(last['ended'], r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$')

    def test_a_very_long_log(self):
        with mock.patch.object(diagnosis, 'WHOLE_LOG', 4000), mock.patch.object(diagnosis, 'LOG_HEAD', 1000), mock.patch.object(diagnosis, 'LOG_TAIL', 1000):
            ev, _ = self.evidence(log('launcher: 1 mod(s) on: /x', *(['[dm] frame'] * 2000), end='launcher: the host exited with 139'))
        self.assertEqual((ev['outcome'], ev['facts']), ('crash', ['mods_on']))
        self.assertLess(len(ev['lines']), 400)

    def test_a_game_that_is_open_has_no_ending(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / 'HorizonNative').mkdir()
            (Path(tmp) / 'HorizonNative' / f'{TID}.log').write_text(log(end=None))
            ps = mock.Mock(stdout=f'/sbin/launchd\n{HOST} /Games/Stray/Stray.app/Contents/Resources/dm\n')
            with mock.patch.object(diagnosis.subprocess, 'run', return_value=ps):
                self.assertIsNone(diagnosis.run_evidence(TID, tmp))
                self.assertIsNone(diagnosis.last_run(TID, tmp))

    def test_a_clean_run_is_fine_whatever_red_lines_it_has(self):
        a = diagnosis.answer(self.evidence(log('[nvn] [RED] shader 00aa is not in the shader map', '[dm] [RED] audren:u: RequestUpdate without an update'))[0], TID)
        self.assertEqual((a['state'], a['rule'], a['remedies'], a['lines']), ('fine', None, [], []))

    def test_what_happened(self):
        def what(text): return diagnosis.answer(self.evidence(text)[0], TID)['what'].code
        self.assertEqual(what(log(end='launcher: the host exited with 139')), 'diagnose.what_run_crash')
        self.assertEqual(what(log(end='launcher: the host exited with 134', started=False)), 'diagnose.what_run_boot')
        self.assertEqual(what(log('[dm] [RED] freeze: no frame presented for 10.0 s while focused (frames 90); dumping state', end='launcher: the host stopped on signal 9')), 'diagnose.what_run_froze')
        self.assertEqual(what(log(end=None)), 'diagnose.what_run_cut')


class Answers(unittest.TestCase):
    def test_an_unknown_cause_is_said_to_be_unknown(self):
        a = diagnosis.answer(run(status=139, signal=11, lines=['[dm] frame 1', '[dm] CRASH sig=11 addr=0x8 pc=main+0x10', 'x0=0x1 x1=0x2', '[dm] bt: main+0x10']), TID)
        self.assertEqual((a['state'], a['rule'], a['certainty'], a['cause'].code), ('problem', None, 'unknown', 'diagnose.unknown'))
        self.assertEqual(a['lines'], ['[dm] CRASH sig=11 addr=0x8 pc=main+0x10'])
        self.assertEqual([r['action'] for r in a['remedies']], ['report'], 'the bug report is what is left')

    def test_an_app_of_another_engine_version_is_worth_preparing_again(self):
        do = [r['remedy'] for r in diagnosis.answer(run(status=139, signal=11), TID, app_is_older=True)['remedies']]
        self.assertEqual(do, ['prepare_newer', 'report'])
        self.assertNotIn('prepare_newer', [r['remedy'] for r in diagnosis.answer(run(lines=['[nvn] [RED] shader 0 has translation chain version 1, but this host expects 2']), TID, True)['remedies']])

    def test_the_tools_own_message_is_the_cause_where_it_says_it(self):
        said = tool_messages.T('install.developer_mode_off', device="Marco's iPhone")
        a = diagnosis.answer(diagnosis.job_evidence({'what': 'install', 'status': 1, 'failure': {'msg': f'[RED] {said}', 'msg_i18n': said.wire()}}), TID)
        self.assertEqual((a['rule'], a['certainty'], a['cause'].code, a['said']), ('developer_mode', 'certain', 'install.developer_mode_off', None))
        self.assertNotIn('Marco', json.dumps(messages.annotate(a)))
        self.assertIn('iPhone or iPad', a['cause'])

    def test_nothing_personal_is_in_an_answer(self):
        home, person = '/Users/marco', 'Marco Rossi'
        said = messages.ENGINE('run.tool_failed', reason=messages.ENGINE('run.tool_exit', tool='nx_extract', status='6'), log=f'{home}/Games/Stray/logs/x.log')
        ev = diagnosis.job_evidence({'what': 'build', 'status': 1, 'failure': {'msg': str(said), 'msg_i18n': said.wire()},
                                     'lines': [f'error: cannot open {home}/Games/a.nsp', 'error: failed on /Volumes/Disco di Marco/x', 'error: Apple Development: Marco Rossi (ABCDE12345) failed',
                                               'error: header_key = 00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff', 'error: written by MARCO ROSSI']})
        text = json.dumps(messages.annotate(diagnosis.answer(ev, TID, home=home, person=person)), ensure_ascii=False)
        for word in (home, 'Marco', 'MARCO', 'Rossi', 'ABCDE12345', '00112233'): self.assertNotIn(word, text)
        self.assertIn('~/Games/a.nsp', text)
        self.assertIn('/Volumes/<disk>', text)

    def test_a_device_is_not_named_in_the_lines_either(self):
        said = tool_messages.T('install.install_failed', device="Marco's iPad", reason='it stopped', log='/x/y.log')
        ev = diagnosis.job_evidence({'what': 'install', 'status': 1, 'failure': {'msg': str(said), 'msg_i18n': said.wire()}, 'lines': [f'aethernx: {said}']})
        self.assertNotIn('Marco', json.dumps(messages.annotate(diagnosis.answer(ev, TID))))

    def test_a_device_and_a_team_are_not_named_by_the_tools_own_lines(self):
        """The failure names neither, an earlier line of the job names both, and with no line that speaks of an error the last lines are shown as they are"""
        T = tool_messages.T
        said = [str(T('install.installing_cable', device='Fixture’s iPhone', model='iPhone 17 Pro', os='27.2', team='A1B2C3D4E5')), 'Fixture’s iPhone: 3 stages', 'the last word']
        e = diagnosis.job_evidence({'what': 'install', 'status': 1, 'failure': {'msg': 'it stopped'}, 'lines': said})
        shown = '\n'.join(diagnosis.answer(e, TID, home='/Users/fixture', person='')['lines'])
        self.assertIn('iPhone 17 Pro', shown)
        for name in ('Fixture', 'A1B2C3D4E5'): self.assertNotIn(name, shown)

    def test_a_locked_mac_is_not_an_account_that_is_missing(self):
        """Xcode cannot read its account while the screen is locked, and says "No Accounts": the lock is the cause, and signing in again would change nothing"""
        T = tool_messages.T
        msg = T('install.sign_failed', device='x', reason=T('install.screen_locked'), log='/b/logs/device_build.log')
        lines = ['error: No Accounts: Add a new account in Accounts settings.']
        a = diagnosis.answer(diagnosis.job_evidence({'what': 'install', 'status': 1, 'failure': {'msg': str(msg), 'msg_i18n': messages.i18n(msg)}, 'lines': lines}), TID, person='')
        self.assertEqual((a['rule'], a['certainty'], a['remedies'][0]['remedy']), ('mac_locked', 'certain', 'retry'))
        msg = T('install.sign_failed', device='x', reason='no account', log='/b/logs/device_build.log')
        a = diagnosis.answer(diagnosis.job_evidence({'what': 'install', 'status': 1, 'failure': {'msg': str(msg), 'msg_i18n': messages.i18n(msg)}, 'lines': lines}), TID, person='')
        self.assertEqual(a['rule'], 'signing')

    def test_the_last_lines_that_mean_something(self):
        lines = [f'compiling shader {i}' for i in range(50)] + ['x.metal:3: error: no member', 'File "x.py", line 3', *(f'error: retry {i}' for i in range(20))]
        self.assertEqual(diagnosis.telling_lines(lines), ['x.metal:3: error: no member', 'error: retry 19'], 'the same line with another number is said once')
        self.assertEqual(diagnosis.telling_lines(['one', '', 'two']), ['one', 'two'], 'with no error in them, the last ones')
        self.assertEqual(diagnosis.telling_lines(['reading', 'LibHac.Common.HorizonResultException: ResultFsX (2002-1)', 'done']), ['LibHac.Common.HorizonResultException: ResultFsX (2002-1)'])
        self.assertEqual(len(diagnosis.telling_lines(['error: ' + 'x' * 900])[0]), diagnosis.LINE_LENGTH)

    def test_every_remedy_has_its_text_and_every_text_its_remedy(self):
        texts = {c.removeprefix('diagnose.do_') for c in tool_messages.TEXTS if c.startswith('diagnose.do_')}
        self.assertEqual(texts, set(diagnosis.REMEDIES))
        used = {d for r in diagnosis.load_rules() for d in r['do']} | {'prepare_newer', 'report', 'retry'}
        self.assertEqual(used, set(diagnosis.REMEDIES), 'a remedy no rule gives')

    def test_the_guides_exist(self):
        for page in diagnosis.GUIDES.values(): self.assertTrue((REPO / page).is_file(), page)

    def test_a_job_that_is_none(self):
        with self.assertRaises(ValueError): diagnosis.job_evidence(['x'])
        ev = diagnosis.job_evidence({'what': 'a new kind', 'status': 'x', 'failure': 3, 'lines': [1, 'a']})
        self.assertEqual((ev['what'], ev['status'], ev['codes'], ev['lines']), ('other', None, [], ['a']))
        self.assertEqual(diagnosis.answer(diagnosis.job_evidence({'what': 'build', 'status': 143}), TID)['state'], 'fine', 'a build the person stopped did not fail')

    def test_the_log_a_failure_names(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp) / 'work'; (work / 'logs').mkdir(parents=True)
            (work / 'logs' / 'x.log').write_text('reading\nOSError: [Errno 28] No space left on device\n')
            other = Path(tmp) / 'other.log'; other.write_text('OSError: [Errno 28] No space left on device\n')
            def rules(path): return [f['rule'] for f in diagnosis.evaluate(diagnosis.tool_log(diagnosis.job_evidence(
                {'what': 'build', 'status': 1, 'failure': {'msg': f'nx_extract exit code 6 (full output: {path})'}}), work))]
            self.assertEqual(rules(work / 'logs' / 'x.log'), ['disk_full'])
            self.assertEqual(rules(other), [], 'only a log of the game\'s own build folder is read')

    def test_an_engine_updated_since_the_last_good_build(self):
        es = importlib.import_module('engine_sources')
        st = {'active': '2', 'previous': '1', 'versions': {'1': {'installed': '2026-11-01T00:00:00Z'}, '2': {'installed': '2026-12-20T00:00:00Z'}}}
        ev = {'what': 'build', 'outcome': 'failed', 'status': 1, 'codes': ['engines.build_exit'], 'lines': [], 'facts': [], 'engine': 'nxnative'}
        before, after = 1764547200, 1798000000   # 2025-12-01, 2026-12-23
        with mock.patch.object(es, 'state', return_value=st):
            self.assertEqual(diagnosis.engine_facts(dict(ev), before)['facts'], ['engine_updated'])
            self.assertEqual(diagnosis.engine_facts(dict(ev), after)['facts'], [], 'the last good build was made with this version')
            self.assertEqual(diagnosis.engine_facts(dict(ev), None)['facts'], [], 'no good build to compare with')
            first = diagnosis.answer(diagnosis.engine_facts(dict(ev), before), TID)['remedies'][0]
        self.assertEqual((first['action'], first['engine']), ('rollback_engine', 'nxnative'))


class Record(unittest.TestCase):
    """What the build script leaves of how it ended (logs/outcome.json), and what diagnose makes of it"""
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.work = Path(self.tmp.name) / f'{TID}_build'
        self.build = importlib.import_module('build_ipa_from_nsp')

    def end(self, raised):
        def main(_):
            self.build.BUILD_FOLDERS.add(self.work)
            if raised: raise raised
        with mock.patch.object(self.build, 'main', main), mock.patch.object(self.build, 'parse_args', lambda a: a), contextlib.redirect_stdout(io.StringIO()):
            return self.build.cli([])

    def test_a_build_leaves_how_it_ended(self):
        self.work.mkdir()
        self.assertEqual(self.end(self.build.BuildError(messages.ENGINE('build.disk_full', gb='20', folder=self.work))), 1)
        rec = json.loads((self.work / 'logs' / 'outcome.json').read_text())
        self.assertEqual((rec['exit'], rec['msg_i18n']['code']), (1, 'build.disk_full'))
        self.assertEqual(diagnosis.answer(diagnosis.last_build(self.work), TID)['rule'], 'disk_full')
        self.assertEqual(self.end(None), 0)
        self.assertEqual(diagnosis.answer(diagnosis.last_build(self.work), TID)['state'], 'fine', 'a build that ends well replaces it')
        with self.assertRaises(ZeroDivisionError): self.end(ZeroDivisionError('x'))
        self.assertEqual(json.loads((self.work / 'logs' / 'outcome.json').read_text())['msg'], 'ZeroDivisionError: x')

    def test_no_record_where_it_is_not_this_builds(self):
        self.assertEqual(self.end(self.build.BuildError('no folder yet')), 1)
        self.assertFalse(self.work.exists(), 'the record makes no build folder')
        self.work.mkdir()
        self.end(self.build.BuildError(messages.ENGINE('build.in_use', folder=self.work)))
        self.assertEqual(list(self.work.iterdir()), [], 'the folder is another build\'s')


class Command(unittest.TestCase):
    def run_cli(self, *argv, stdin=''):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err), mock.patch.object(sys, 'stdin', io.StringIO(stdin)): code = cli.main(['diagnose', *argv])
        return code, out.getvalue(), err.getvalue()

    def test_a_front_ends_job(self):
        said = messages.ENGINE('build.no_base', folder='/x', title_id=TID)
        code, out, _ = self.run_cli('--job', '-', '--json', stdin=json.dumps({'what': 'build', 'status': 1, 'failure': {'msg': str(said), 'msg_i18n': said.wire()}}))
        a = json.loads(out)
        self.assertEqual((code, a['schema'], a['about'], a['rule'], a['cause_i18n']['code'], a['said_i18n']['code']), (0, 1, 'build', 'no_base', 'diagnose.cause_no_base', 'build.no_base'))
        self.assertEqual(a['remedies'][0]['text_i18n']['code'], 'diagnose.do_keys')
        self.assertEqual(self.run_cli('--job', '-', stdin='not JSON')[0], 1)

    def test_the_newer_failure_of_a_game(self):
        with mock.patch.object(diagnosis, 'run_evidence', return_value={**run(status=86), 'ended': '2026-12-22T10:00:00Z'}):
            code, out, _ = self.run_cli(TID)
            self.assertEqual(code, 0)
            self.assertIn('Cause: The game took more memory', out)
            self.assertIn('What to do:', out)
        with mock.patch.object(diagnosis, 'run_evidence', return_value=None):
            self.assertEqual(json.loads(self.run_cli(TID, '--json')[1])['state'], 'nothing')

    def test_a_folder_that_cannot_be_read(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(json.loads(self.run_cli(tmp, '--json')[1])['rule'], 'not_found')
            (Path(tmp) / 'Game.zip').write_bytes(b'PK')
            self.assertEqual(json.loads(self.run_cli(tmp, '--json')[1])['rule'], 'archived')
        self.assertEqual(json.loads(self.run_cli(os.path.join(tmp, 'gone'), '--json')[1])['rule'], 'not_found')
        self.assertEqual(self.run_cli()[0], 1)


if __name__ == '__main__':
    unittest.main()
