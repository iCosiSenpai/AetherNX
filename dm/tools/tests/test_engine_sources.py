"""Engines aethernx downloads (scripts/engine_sources.py, docs/engines.md, Getting an engine) on synthetic releases served by a local HTTP server and a local git
repository: no network, no real engine, no game. A release checked by SHA-256 installs (staged, then renamed in) and verifies again in place; a changed byte, a
checksum file that disagrees with the digest pinned here, a download cut short and a blocklisted repository each install nothing and leave nothing behind. A
Sparkle-signed disk image and an Ed25519-signed manifest install only with their signature. A pinned git commit installs as the blobs of its tree; a commit
whose packer cannot leave the prewarm inbox out is refused; its build runs with DM_PREWARM_UPLOAD_URL set and empty, and an app that still names an upload URL
is removed. MacNativeGames' three off files are written before anything of it runs and outlive its uninstall. build --engine auto installs the recommended
engine first (or, with --no-install, says which command does). The recommendation: the version's record, the best level, then a measured rate, then the
platform named, then the date; HorizonNative on a tie."""
import base64
import contextlib
import hashlib
import http.server
import importlib
import io
import json
import os
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / 'scripts'))
cli = importlib.import_module('aethernx_cli')
ea = importlib.import_module('engine_adapters')
es = importlib.import_module('engine_sources')
vg = importlib.import_module('verified_games')

SEED = hashlib.sha256(b'aethernx engine sources tests: a key no release is signed with').digest()
KEY = ea.ed25519_public_key(SEED)
OTHER = hashlib.sha256(b'another key').digest()
TID = '0100ABCD12340000'
GIT_ENV = {'GIT_AUTHOR_NAME': 'test', 'GIT_AUTHOR_EMAIL': 'test@example.invalid', 'GIT_COMMITTER_NAME': 'test', 'GIT_COMMITTER_EMAIL': 'test@example.invalid',
           'GIT_CONFIG_GLOBAL': os.devnull, 'GIT_CONFIG_NOSYSTEM': '1'}

FAKE_BUILD = '''#!/usr/bin/env python3
# A stand-in for an nxnative-family build_ipa_from_nsp.py, written by test_engine_sources.py: it logs its arguments and environment, writes events and an app
import json, os, plistlib, sys, time
from pathlib import Path
a = sys.argv[1:]
if '--help' in a: print('usage: build_ipa_from_nsp.py <NSP folder> (test stand-in)'); sys.exit(0)
log = os.environ.get('FAKE_ENGINE_LOG')
if log: Path(log).write_text(json.dumps({'argv': a, 'prewarm': os.environ.get('DM_PREWARM_UPLOAD_URL', 'unset')}))
def ev(**e): e['t'] = round(time.time(), 3); print(json.dumps(e), flush=True)
ev(ev='stage', k=1, n=1, name='pack', step='')
if '--prepare-xcode' in a:   # the Xcode project ./aethernx install signs: its generated Info.plist is the app's
    xcode = Path(a[a.index('--work-dir') + 1]) / 'xcode'; (xcode / 'DmIOS.xcodeproj').mkdir(parents=True, exist_ok=True); (xcode / 'Gen').mkdir(exist_ok=True)
    info = {'CFBundleIdentifier': 'org.test.game'}
    if os.environ.get('FAKE_PREWARM'): info['DMPrewarmUploadURL'] = os.environ['FAKE_PREWARM']
    with open(xcode / 'Gen/Info.plist', 'wb') as f: plistlib.dump(info, f)
    ev(ev='stage_end', k=1, name='pack', ok=True, summary='prepared', elapsed=0.1); sys.exit(0)
out = Path(a[a.index('-o') + 1])
(out / 'Contents/MacOS').mkdir(parents=True, exist_ok=True)
info = {'CFBundleIdentifier': 'org.test.game', 'CFBundleShortVersionString': '1.0'}
if os.environ.get('DM_PREWARM_UPLOAD_URL') is None and Path(__file__).parents[1].joinpath('dm/services/prewarm-inbox/endpoint.txt').is_file():
    info['DMPrewarmUploadURL'] = Path(__file__).parents[1].joinpath('dm/services/prewarm-inbox/endpoint.txt').read_text().strip()
if os.environ.get('FAKE_PREWARM'): info['DMPrewarmUploadURL'] = os.environ['FAKE_PREWARM']
with open(out / 'Contents/Info.plist', 'wb') as f: plistlib.dump(info, f)
ev(ev='stage_end', k=1, name='pack', ok=True, summary='packed', elapsed=0.1)
'''
PACK_APP = "import os\nurl = os.environ.get('DM_PREWARM_UPLOAD_URL', open('endpoint.txt').read())\n"


class Server:   # a local HTTP server: path -> (bytes, how) with how 'ok', 'cut' (half the body, then the connection closes) or 404 for a path it lacks; redirects: prefix -> prefix (301)
    def __init__(self):
        self.files, self.requests, self.redirects = {}, [], {}
        files, requests, redirects = self.files, self.requests, self.redirects

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a): pass

            def do_GET(self):
                requests.append(self.path)
                to = next((t + self.path[len(f):] for f, t in redirects.items() if self.path.startswith(f)), None)
                if to is not None:
                    self.send_response(301); self.send_header('Location', to); self.send_header('Content-Length', '0'); self.end_headers(); return
                data, how = files.get(self.path, (None, None))
                if isinstance(how, int): self.send_error(how); return   # a status the path answers with (a rate limit: 403)
                if data is None: self.send_error(404); return
                self.send_response(200)
                self.send_header('Content-Length', str(len(data)))
                self.end_headers()
                self.wfile.write(data[:len(data) // 2] if how == 'cut' else data)
                if how == 'cut': self.wfile.flush(); self.close_connection = True

        self.httpd = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
        self.base = f'http://127.0.0.1:{self.httpd.server_address[1]}'
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def put(self, path, data, how: 'str | int' = 'ok'): self.files[path] = (data, how)   # how: 'ok', 'cut', or a status code the path answers with

    def close(self): self.httpd.shutdown(); self.httpd.server_close()


def sha(b): return hashlib.sha256(b).hexdigest()


def run(*argv):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err): code = cli.main([str(a) for a in argv])
    return code, out.getvalue(), err.getvalue()


def events(text): return [json.loads(x) for x in text.splitlines() if x.strip().startswith('{')]


def make_app(folder, name='Test Engine', exe='test', version='1.0', script='#!/bin/sh\nexit 0\n'):
    app = folder / f'{name}.app'
    (app / 'Contents' / 'MacOS').mkdir(parents=True)
    (app / 'Contents' / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable': exe, 'CFBundleShortVersionString': version, 'CFBundleIdentifier': 'org.test.engine'}))
    (app / 'Contents' / 'MacOS' / exe).write_text(script); os.chmod(app / 'Contents' / 'MacOS' / exe, 0o755)
    return app


def zip_app(app, out):   # as a release ZIPs an app: ditto keeps its modes
    subprocess.run(['/usr/bin/ditto', '-c', '-k', '--keepParent', str(app), str(out)], check=True)
    return out.read_bytes()


class Base(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.home = self.root / 'home'; self.home.mkdir()
        self.srv = Server(); self.addCleanup(self.srv.close)
        env = {k: v for k, v in os.environ.items() if not k.startswith(('AETHERNX_', 'FAKE_')) and k.lower() not in ('http_proxy', 'https_proxy', 'all_proxy')}
        env.update(HOME=str(self.home), AETHERNX_ENGINES=str(self.root / 'engines'), no_proxy='*', NO_PROXY='*')   # git's requests to the local server go to it
        for p in (mock.patch.dict(os.environ, env, clear=True), mock.patch.object(es, 'GITHUB', self.srv.base), mock.patch.object(es, 'API', self.srv.base + '/api'),
                  mock.patch.object(es, 'SCHEMES', ('https', 'http')), mock.patch.object(es, 'HOSTS', es.HOSTS | {'127.0.0.1'}),
                  mock.patch.object(ea, 'apple_silicon', return_value=True), mock.patch.object(ea, 'this_macos', return_value=(27, 2, 1)),
                  mock.patch.dict(es.SOURCES, {k: dict(v) for k, v in es.SOURCES.items()})):
            p.start(); self.addCleanup(p.stop)

    def release(self, engine, version, files):   # files: {asset name: bytes} served at the engine's release URL
        tag = es.fmt(es.SOURCES[engine], version, 'tag')
        for name, data in files.items(): self.srv.put(f'/{es.SOURCES[engine]["repo"]}/releases/download/{tag}/{name}', data)

    def sha_release(self, engine='bowshot', version='9.9.9', tamper=False, pin=True, sums_digest=None, script='echo "Usage: bowshot_build.sh --build <game-folder>"\nexit 2\n'):
        """A release of a SHA-256 checked engine: its ZIP (an app holding the Bowshot build script) and checksum file, and its digest pinned in the source"""
        s = es.SOURCES[engine]
        src = self.root / f'src-{engine}-{version}'; src.mkdir()
        app = make_app(src, 'Bowshot ' + version)
        (app / 'Contents/Resources/engine/scripts').mkdir(parents=True)
        (app / 'Contents/Resources/engine/scripts/bowshot_build.sh').write_text(script)
        name = es.fmt(s, version, 'asset')
        data = zip_app(app, self.root / name)
        sums = f'{sums_digest or sha(data)}  {name}\n'.encode()
        if pin: s['pinned'] = {version: {name: sha(data)}}
        self.release(engine, version, {name: data + (b'x' if tamper else b''), es.fmt(s, version, 'sums'): sums})
        return name, data

    def install(self, engine, *extra):
        code, out, err = run('engines', 'install', engine, '--progress', 'json', *extra)
        return code, events(out), err

    def nothing_installed(self, engine):
        root = es.engine_root(engine)
        self.assertEqual([p.name for p in root.iterdir()] if root.is_dir() else [], [])   # no version, no staging, no state
        self.assertIsNone(es.installed(engine))


class Releases(Base):
    def test_a_checked_release_installs_and_verifies_again(self):
        self.sha_release()
        code, evs, err = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 0, err)
        self.assertEqual([e['name'] for e in evs if e['ev'] == 'stage'], ['download bowshot 9.9.9', 'verify bowshot 9.9.9', 'install bowshot 9.9.9'])
        self.assertTrue(all(e['ok'] for e in evs if e['ev'] == 'stage_end'))
        self.assertIn('matches the SHA-256 pinned in AetherNX', next(e['summary'] for e in evs if e['ev'] == 'stage_end' and e['k'] == 2))
        self.assertIn('Usage: bowshot_build.sh', evs[-1]['msg'])   # the check after verification
        folder = es.engine_root('bowshot') / '9.9.9'
        self.assertEqual(sorted(p.name for p in folder.iterdir()), ['Bowshot 9.9.9.app', 'aethernx-engine.json'])
        self.assertEqual(json.loads((es.engine_root('bowshot') / 'state.json').read_text())['active'], '9.9.9')
        self.assertEqual([p.name for p in es.engine_root('bowshot').iterdir() if p.name.startswith('.')], [])
        code, out, _ = run('engines', 'verify', 'bowshot', '--json')
        self.assertEqual((code, json.loads(out)['ok']), (0, True))
        (folder / 'Bowshot 9.9.9.app/Contents/Resources/engine/scripts/bowshot_build.sh').write_text('changed\n')
        code, out, _ = run('engines', 'verify', 'bowshot', '--json')
        self.assertEqual((code, json.loads(out)['checks'][-1]['key']), (1, 'hash'))
        rec = next(r for r in json.loads(run('engines', '--json')[1])['engines'] if r['id'] == 'bowshot')
        self.assertEqual((rec['status'], rec['installed']['active']), ('installed', '9.9.9'))

    def test_a_changed_byte_installs_nothing(self):
        self.sha_release(tamper=True)
        code, evs, err = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 1)
        self.assertTrue(evs[-1]['msg'].startswith('[RED] ') and 'does not match' in evs[-1]['msg'], evs[-1])
        self.nothing_installed('bowshot')

    def test_a_checksum_file_that_disagrees_with_the_pin_installs_nothing(self):
        self.sha_release(sums_digest='0' * 64)
        code, evs, _ = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 1)
        self.assertIn('another SHA-256 than the one pinned in AetherNX', evs[-1]['msg'])
        self.nothing_installed('bowshot')

    def test_a_version_not_pinned_needs_github_digest_to_agree(self):
        name, data = self.sha_release(pin=False)
        self.srv.put('/api/repos/xBritik/Bowshot/releases/tags/v9.9.9', json.dumps({'assets': [{'name': name, 'digest': 'sha256:' + '1' * 64}]}).encode())
        code, evs, _ = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 1)
        self.assertIn("GitHub's digest", evs[-1]['msg'])
        self.srv.put('/api/repos/xBritik/Bowshot/releases/tags/v9.9.9', json.dumps({'assets': [{'name': name}]}).encode())   # an older asset: no digest
        code, evs, _ = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 1)   # the checksum file alone is not the rule (docs/engines.md): both, and they agree
        self.assertEqual(evs[-1]['msg_i18n']['code'], 'engines.no_digest')
        self.nothing_installed('bowshot')
        self.srv.put('/api/repos/xBritik/Bowshot/releases/tags/v9.9.9', json.dumps({'assets': [{'name': name, 'digest': 'sha256:' + sha(data)}]}).encode())
        code, evs, err = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 0, err)
        self.assertIn("SHA256SUMS.txt and GitHub's asset digest", next(e['summary'] for e in evs if e['ev'] == 'stage_end' and e['k'] == 2))

    def test_an_interrupted_download_installs_nothing(self):
        name, data = self.sha_release()
        self.srv.put(f'/xBritik/Bowshot/releases/download/v9.9.9/{name}', data, how='cut')
        code, evs, _ = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 1)
        self.assertTrue(evs[-1]['msg'].startswith('[RED] the download of ') or 'failed' in evs[-1]['msg'], evs[-1])
        self.assertFalse(evs[-2]['ok'])   # the download stage ends failed
        self.nothing_installed('bowshot')

    def test_a_missing_release_and_a_blocklisted_repository(self):
        code, evs, _ = self.install('bowshot', '--version', '1.2.3')
        self.assertEqual(code, 1)
        self.assertIn('404', evs[-1]['msg'])
        self.nothing_installed('bowshot')
        es.SOURCES['bowshot']['repo'] = 'slavich33/nxnative'   # a fork that publishes a built commercial game
        before = len(self.srv.requests)
        code, evs, err = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 1)
        self.assertIn('blocklist', err)
        self.assertEqual(len(self.srv.requests), before)   # not one request
        with self.assertRaises(ea.EngineError) as e: es.check_url('https://github.com/SLAVICH33/NXNATIVE/releases/download/x/y.zip')
        self.assertEqual(e.exception.key, 'blocked')
        with self.assertRaises(ea.EngineError) as e: es.check_url('https://example.com/x.zip')
        self.assertEqual(e.exception.key, 'source')

    def test_a_reinstall_and_uninstall(self):
        self.sha_release()
        self.assertEqual(self.install('bowshot', '--version', '9.9.9')[0], 0)
        self.assertEqual(self.install('bowshot', '--version', '9.9.9')[0], 0)   # the same version again: swapped in whole
        code, out, _ = run('engines', 'uninstall', 'bowshot', '--json')
        self.assertEqual((code, json.loads(out)['removed']), (0, ['9.9.9']))
        self.assertFalse((es.engine_root('bowshot') / '9.9.9').exists())
        self.assertIsNone(json.loads((es.engine_root('bowshot') / 'state.json').read_text())['active'])
        self.assertEqual(run('engines', 'uninstall', 'bowshot')[0], 1)   # nothing left to remove

    def test_latest_must_name_a_version(self):   # a tag may hold a slash, which no version folder may
        self.srv.put('/api/repos/xBritik/Bowshot/releases?per_page=100', json.dumps([{'tag_name': 'v1/2', 'assets': [{'name': 'x.zip'}]}]).encode())
        code, evs, _ = self.install('bowshot', '--version', 'latest')
        self.assertEqual(code, 1)
        self.assertEqual(evs[-1]['msg_i18n']['code'], 'engines.latest_not_a_version')
        self.assertIn('v1/2', evs[-1]['msg'])
        self.nothing_installed('bowshot')

    def test_after_an_uninstall_the_newest_version_is_active(self):   # by version number: 0.10.0 is newer than 0.9.0
        root = es.engine_root('bowshot'); root.mkdir(parents=True)
        vs = ['0.9.0', '0.10.0', '0.12.0']
        for v in vs: (root / v).mkdir()
        ea.write_json(root / 'state.json', {'schema': 1, 'active': '0.12.0', 'previous': None, 'versions': {v: {} for v in vs}})
        self.assertEqual(run('engines', 'uninstall', 'bowshot', '--version', '0.12.0')[0], 0)
        self.assertEqual(es.state('bowshot')['active'], '0.10.0')
        self.assertEqual(es.newest('nxnative', {'aaaaaaaaaaaa': {'installed': '2026-12-01T00:00:00Z'}, '999999999999': {'installed': '2026-11-01T00:00:00Z'}}),
                         'aaaaaaaaaaaa')   # a git engine's labels are commits: the one installed last

    def test_a_stop_during_the_check_after_install_leaves_it_installed(self):
        self.sha_release()
        with mock.patch.object(es, 'probe', side_effect=ea.Stopped(signal.SIGTERM)):
            code, evs, err = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 0, err)
        self.assertEqual([(e['k'], e['ok']) for e in evs if e['ev'] == 'stage_end'], [(1, True), (2, True), (3, True)])   # each stage ends once, none failed
        self.assertIn('is installed', evs[-1]['msg']); self.assertTrue(evs[-1]['msg'].endswith(': stopped'), evs[-1]['msg'])
        self.assertEqual(es.installed('bowshot')[0], '9.9.9')

    def test_a_stop_as_the_version_is_renamed_in_waits_until_state_json_names_it(self):
        self.sha_release()
        real = es.swap_in
        def swap_then_stop(*a):
            real(*a); signal.raise_signal(signal.SIGTERM)   # between the rename and state.json
        with mock.patch.object(es, 'swap_in', swap_then_stop):
            code, evs, err = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 0, err)
        self.assertEqual((es.state('bowshot')['active'], es.installed('bowshot')[0]), ('9.9.9', '9.9.9'))
        self.assertEqual(len([e for e in evs if e['ev'] == 'stage_end']), 3)

    def test_a_copy_a_dead_reinstall_set_aside_is_put_back_when_it_is_the_only_one(self):
        root = es.engine_root('bowshot'); root.mkdir(parents=True)
        gone = subprocess.Popen(['/usr/bin/true']); gone.wait()   # the reinstall's process, killed between its two renames
        aside = root / f'.old-{gone.pid}-0123abcd-9.9.9'; aside.mkdir(); (aside / 'aethernx-engine.json').write_text('{}')
        (root / f'.staging-{gone.pid}-0123abcd').mkdir()
        es.leftovers(root)
        self.assertTrue((root / '9.9.9' / 'aethernx-engine.json').is_file())   # the only copy of 9.9.9, back in its place
        self.assertEqual(sorted(x.name for x in root.iterdir()), ['9.9.9'])
        aside.mkdir(); es.leftovers(root)   # with the version in place, a copy set aside is a leftover
        self.assertEqual(sorted(x.name for x in root.iterdir()), ['9.9.9'])
        self.assertRegex(ea.aside_name('9.9.9'), rf'^\.old-{os.getpid()}-[0-9a-f]+-9\.9\.9$')   # the name swap_in gives it

    def test_a_zip_whose_top_level_holds_aethernx_record_names(self):   # only the publisher could, but it must not turn verify into a git engine's
        s = es.SOURCES['bowshot']
        src = self.root / 'zipped'; src.mkdir()
        app = make_app(src, 'Bowshot 9.9.9'); (app / 'Contents/Resources/engine/scripts').mkdir(parents=True)
        (app / 'Contents/Resources/engine/scripts/bowshot_build.sh').write_text('exit 2\n')
        (src / 'aethernx-tree.tsv').write_text('100644\t' + '0' * 40 + '\tnothing\n')
        name = es.fmt(s, '9.9.9', 'asset')
        subprocess.run(['/usr/bin/ditto', '-c', '-k', str(src), str(self.root / name)], check=True)
        data = (self.root / name).read_bytes()
        s['pinned'] = {'9.9.9': {name: sha(data)}}
        self.release('bowshot', '9.9.9', {name: data, es.fmt(s, '9.9.9', 'sums'): f'{sha(data)}  {name}\n'.encode()})
        code, evs, err = self.install('bowshot', '--version', '9.9.9')
        self.assertEqual(code, 0, err)
        self.assertEqual(sorted(p.name for p in (es.engine_root('bowshot') / '9.9.9').iterdir()), ['Bowshot 9.9.9.app', 'aethernx-engine.json'])
        code, out, _ = run('engines', 'verify', 'bowshot', '--json')
        self.assertEqual((code, json.loads(out)['ok']), (0, True))

    def test_a_disk_image_that_does_not_attach_in_time_is_a_refusal_not_a_traceback(self):
        s = es.SOURCES['nativenavi']
        name, data = es.fmt(s, '9.9.9', 'asset'), b'a disk image hdiutil never finishes attaching'
        s['pinned'] = {'9.9.9': {name: sha(data)}}
        self.release('nativenavi', '9.9.9', {name: data, es.fmt(s, '9.9.9', 'sums'): f'{sha(data)}  {name}\n'.encode()})
        real = subprocess.run
        def fake_run(cmd, *a, **k):
            if list(cmd[:2]) == ['/usr/bin/hdiutil', 'attach']: raise subprocess.TimeoutExpired(cmd, k.get('timeout') or 0)
            return real(cmd, *a, **k)
        with mock.patch.object(es.subprocess, 'run', fake_run):
            code, evs, err = self.install('nativenavi', '--version', '9.9.9')
        self.assertEqual(code, 1, err)
        self.assertEqual(evs[-1]['msg_i18n']['code'], 'engines.timed_out')
        self.assertIn('600 seconds', evs[-1]['msg'])
        self.assertFalse(evs[-2]['ok'])   # the install stage ends failed
        self.nothing_installed('nativenavi')

    def test_macnativegames_off_files_come_before_anything_runs_and_stay(self):
        s = es.SOURCES['macnativegames']
        src = self.root / 'mng'; src.mkdir()
        name = es.fmt(s, '9.9.9', 'asset')
        data = zip_app(make_app(src, 'MNG Launcher'), self.root / name)
        s['pinned'] = {'9.9.9': {name: sha(data)}}
        self.release('macnativegames', '9.9.9', {name: data, es.fmt(s, '9.9.9', 'sums'): f'{sha(data)}  {name}\n'.encode()})
        off = self.home / 'Library/Application Support/MacNativeGames'
        with mock.patch.object(es, 'probe', side_effect=lambda e: [p.name for p in off.iterdir()]):   # what is there when the first program would run
            code, evs, err = self.install('macnativegames', '--version', '9.9.9')
        self.assertEqual(code, 0, err)
        self.assertIn(str(sorted(es.MNG_OFF)).strip('[]').split(', ')[0].strip("'"), evs[-1]['msg'])
        self.assertEqual({p.name: p.read_text() for p in off.iterdir()}, {n: 'off\n' for n in es.MNG_OFF})
        (off / 'usage-stats-off').unlink()
        with mock.patch.object(es.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, '', '')) as opened, contextlib.redirect_stdout(io.StringIO()) as out:
            g = {'title_id': TID, 'name': 'Game', 'folder': str(self.root)}
            opts = es.build_options('macnativegames', [], 'mac')
            self.assertEqual(es.build('macnativegames', g, self.root, None, opts, ea.Events(True)), 0)
        self.assertEqual(events(out.getvalue())[0]['ev'], 'handoff')
        self.assertTrue((off / 'usage-stats-off').is_file())   # written again before the launcher opened
        self.assertEqual(opened.call_args[0][0][:2], ['/usr/bin/open', '-n'])
        self.assertEqual(run('engines', 'uninstall', 'macnativegames')[0], 0)
        self.assertEqual(sorted(p.name for p in off.iterdir()), sorted(es.MNG_OFF))   # the opt-out outlives the engine


class RecompPrepare(Base):
    def test_a_prepare_is_one_stage_and_the_game_event_says_how_it_plays(self):
        root = es.engine_root('skywardrecomp') / '0.9.0'; root.mkdir(parents=True)
        log = self.root / 'prepare.json'
        prog = ('#!/usr/bin/env python3\nimport json, os, sys\nopen(%r, "w").write(json.dumps({"argv": sys.argv[1:], "env": {k: os.environ.get(k) for k in '
                '("LARECOMP_DATA_ROOT", "LARECOMP_NO_UPDATE_CHECK")}}))\nprint("progress 0.5 Recompiling...", flush=True)\nprint("read keys", sys.argv[-1], flush=True)\n' % str(log))
        make_app(root, 'SkywardRecomp', exe='skywardrecomp', script=prog)
        ea.write_json(root / 'aethernx-engine.json', {'id': 'skywardrecomp', 'payload': 'SkywardRecomp.app', 'files': {}})
        ea.write_json(es.engine_root('skywardrecomp') / 'state.json', {'schema': 1, 'active': '0.9.0', 'previous': None, 'versions': {'0.9.0': {}}})
        keys = self.root / 'prod.keys'; keys.write_text('not a key\n')
        folder = self.root / 'lib' / 'Sky'; folder.mkdir(parents=True)
        g = {'title_id': '01002DA013484000', 'name': 'Sky', 'folder': str(folder), 'kind': 'packages', 'base': {'path': str(folder / 'base.nsp')}}
        out = io.StringIO()
        with contextlib.redirect_stdout(out): code = es.build('skywardrecomp', g, folder, keys, es.build_options('skywardrecomp', ['--progress', 'json'], 'mac'), ea.Events(True))
        self.assertEqual(code, 0, out.getvalue())
        evs = events(out.getvalue())
        self.assertEqual([e['ev'] for e in evs if e['ev'] in ('stage', 'progress', 'stage_end', 'game')], ['stage', 'progress', 'stage_end', 'game'])
        self.assertEqual(next(e['frac'] for e in evs if e['ev'] == 'progress'), 0.5)
        seen = json.loads(log.read_text())
        work = folder / '01002DA013484000_skywardrecomp'
        self.assertEqual(seen['argv'], ['--prepare', f'--game={folder / "base.nsp"}', f'--keys={keys}'])
        self.assertEqual(seen['env'], {'LARECOMP_DATA_ROOT': str(work), 'LARECOMP_NO_UPDATE_CHECK': '1'})
        game = next(e for e in evs if e['ev'] == 'game')
        self.assertEqual((game['play']['argv'][1:], game['play']['env']['LARECOMP_DATA_ROOT']), (['--play'], str(work)))
        self.assertNotIn(str(keys), out.getvalue())   # the keys' path is in no event


class KeysPath(Base):
    def test_the_keys_path_is_in_no_plan_event_or_log(self):   # Bowshot gets it in its environment, and may print it
        root = es.engine_root('bowshot') / '0.3.1'; root.mkdir(parents=True)
        sh = make_app(root, 'Bowshot') / es.SOURCES['bowshot']['script']; sh.parent.mkdir(parents=True)
        sh.write_text('echo "reading the keys at $BOWSHOT_KEYS" >&2\nmkdir -p "$PWD/Ocarina.app/Contents"\n'
                      'echo "{\\"ev\\": \\"say\\", \\"msg\\": \\"keys: $BOWSHOT_KEYS\\"}"\necho "READY: $PWD/Ocarina.app"\n')
        ea.write_json(root / 'aethernx-engine.json', {'id': 'bowshot', 'payload': 'Bowshot.app', 'files': {}})
        ea.write_json(es.engine_root('bowshot') / 'state.json', {'schema': 1, 'active': '0.3.1', 'previous': None, 'versions': {'0.3.1': {}}})
        keys = self.root / 'secret place' / 'prod.keys'; keys.parent.mkdir(); keys.write_text('not a key\n')
        folder = self.root / 'lib' / 'Ocarina'; folder.mkdir(parents=True)
        g = {'title_id': '0400486024DEC000', 'name': 'Ocarina', 'folder': str(folder), 'kind': 'packages', 'main_build': 'e0f3ccfaf50065ae4ea01eb5aeb13b1a'}
        out = io.StringIO()
        with contextlib.redirect_stdout(out): code = es.build('bowshot', g, folder, keys, es.build_options('bowshot', ['--plan'], 'mac'), ea.Events(True))
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(out.getvalue())['env']['BOWSHOT_KEYS'], '<prod.keys>')
        self.assertNotIn(str(keys), out.getvalue())
        opts = es.build_options('bowshot', ['--progress', 'json'], 'mac')
        out = io.StringIO()
        with contextlib.redirect_stdout(out): code = es.build('bowshot', g, folder, keys, opts, ea.Events(True))
        self.assertEqual(code, 0, out.getvalue())
        self.assertIn('keys: <prod.keys>', out.getvalue())
        log = (es.out_paths('bowshot', g, folder, opts, 'mac')[1] / 'logs' / 'bowshot.log').read_text()
        self.assertIn('reading the keys at <prod.keys>', log)   # its stderr, redacted on its way to the log
        self.assertNotIn(str(keys), log + out.getvalue())


class Signatures(Base):
    def test_sparkle_signed_disk_image(self):
        s = es.SOURCES['retri']
        s['key_hex'] = KEY.hex(); s['pinned'] = {}
        src = self.root / 'retri-src'; src.mkdir()
        make_app(src, 'ReTri', exe='eowrecomp')
        dmg = self.root / 'r.dmg'
        r = subprocess.run(['/usr/bin/hdiutil', 'create', '-quiet', '-fs', 'HFS+', '-srcfolder', str(src), '-volname', 'ReTri', str(dmg)], capture_output=True, text=True)
        if r.returncode != 0: self.skipTest(f'hdiutil cannot make a disk image here: {r.stderr.strip()}')
        data = dmg.read_bytes()
        name = es.fmt(s, '9.9.9', 'asset')
        url = f'https://github.com/{s["repo"]}/releases/download/v9.9.9/{name}'.replace('https://github.com', self.srv.base)
        def appcast(sig, length=None):
            length = len(data) if length is None else length
            return (f'<?xml version="1.0"?><rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><title>v9.9.9</title>'
                    f'<sparkle:shortVersionString>9.9.9</sparkle:shortVersionString><enclosure url="{url}" length="{length}" type="application/octet-stream" '
                    f'sparkle:edSignature="{base64.b64encode(sig).decode()}"/></item></channel></rss>').encode()
        self.release('retri', '9.9.9', {name: data, 'appcast-macOS.xml': appcast(ea.ed25519_sign(OTHER, data))})
        code, evs, _ = self.install('retri', '--version', '9.9.9')
        self.assertEqual(code, 1)
        self.assertIn('Sparkle EdDSA', evs[-1]['msg'])
        self.nothing_installed('retri')
        self.release('retri', '9.9.9', {'appcast-macOS.xml': appcast(ea.ed25519_sign(SEED, data))})
        code, evs, err = self.install('retri', '--version', '9.9.9')
        self.assertEqual(code, 0, err)
        self.assertIn('signed by the update key', next(e['summary'] for e in evs if e['ev'] == 'stage_end' and e['k'] == 2))
        self.assertTrue((es.engine_root('retri') / '9.9.9' / 'ReTri.app' / 'Contents' / 'MacOS' / 'eowrecomp').is_file())

    def test_signed_manifest_and_developer_id(self):
        s = es.SOURCES['d2r-metal']
        s['keys'] = [base64.b64encode(KEY).decode()]; s['pinned'] = {}
        src = self.root / 'd2r'; src.mkdir()
        zname = 'D2R-Metal-Launcher-9.9.9.zip'
        data = zip_app(make_app(src, 'D2R Metal Launcher'), self.root / zname)
        man = json.dumps({'version': '9.9.9', 'team_id': s['team'], 'macos_min': '27.0', 'launcher': {'name': zname, 'sha256': sha(data), 'size': len(data)}}).encode()
        self.release('d2r-metal', '9.9.9', {'manifest.json': man, 'manifest.json.sig': base64.b64encode(ea.ed25519_sign(OTHER, man)) + b'\n', zname: data})
        code, evs, _ = self.install('d2r-metal', '--version', '9.9.9')
        self.assertEqual(code, 1)
        self.assertIn("release key", evs[-1]['msg'])
        self.release('d2r-metal', '9.9.9', {'manifest.json.sig': base64.b64encode(ea.ed25519_sign(SEED, man)) + b'\n', zname: data + b'!'})
        code, evs, _ = self.install('d2r-metal', '--version', '9.9.9')
        self.assertEqual(code, 1)
        self.assertIn('manifest.json gives', evs[-1]['msg'])
        self.release('d2r-metal', '9.9.9', {zname: data})
        code, evs, _ = self.install('d2r-metal', '--version', '9.9.9')   # a test app has no Developer ID: Apple's codesign refuses it
        self.assertEqual(code, 1)
        self.assertIn('Developer ID of team FK2D8X36G2', evs[-1]['msg'])
        self.nothing_installed('d2r-metal')
        with mock.patch.object(es, 'codesign_team', side_effect=lambda app, team, checks: checks.append({'key': 'developer-id', 'ok': True, 'detail': f'stand-in: {team}'})):
            code, evs, err = self.install('d2r-metal', '--version', '9.9.9')
        self.assertEqual(code, 0, err)


class GitEngines(Base):
    def setUp(self):
        super().setUp()
        self.remotes = self.root / 'remotes'
        self.patch = [mock.patch.object(es, 'GITHUB', 'file://' + str(self.remotes)), mock.patch.object(es, 'SCHEMES', ('https', 'file')),
                      mock.patch.object(es, 'HOSTS', es.HOSTS | {''})]
        for p in self.patch: p.start(); self.addCleanup(p.stop)

    def commit(self, repo='seedds/nxnative', switch=True, inbox=True, link=None):
        """A repository with one commit holding the stand-in build script, the prewarm inbox and a packer that honours (or not) DM_PREWARM_UPLOAD_URL; its SHA"""
        work = self.root / 'work' / repo.replace('/', '_')
        (work / 'scripts').mkdir(parents=True); (work / 'dm/mac').mkdir(parents=True)
        (work / 'scripts/build_ipa_from_nsp.py').write_text(FAKE_BUILD); os.chmod(work / 'scripts/build_ipa_from_nsp.py', 0o755)
        if inbox: (work / 'dm/services/prewarm-inbox').mkdir(parents=True); (work / 'dm/services/prewarm-inbox/endpoint.txt').write_text('https://example.invalid/inbox\n')
        (work / 'dm/mac/pack_app.py').write_text(PACK_APP if switch else "url = open('endpoint.txt').read()\n")
        (work / '.gitignore').write_text('__pycache__/\n')   # what a build writes into its checkout, which engines verify leaves alone
        if link: os.symlink(link, work / 'scripts/link')
        env = {**os.environ, **GIT_ENV}
        for cmd in (['git', 'init', '-q', '-b', 'main'], ['git', 'add', '-A'], ['git', 'commit', '-q', '-m', 'test']): subprocess.run(cmd, cwd=work, env=env, check=True)
        sha_ = subprocess.run(['git', 'rev-parse', 'HEAD'], cwd=work, env=env, capture_output=True, text=True, check=True).stdout.strip()
        bare = self.remotes / f'{repo}.git'
        bare.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['git', 'clone', '-q', '--bare', str(work), str(bare)], env=env, check=True)
        for key in ('uploadpack.allowAnySHA1InWant', 'uploadpack.allowFilter'): subprocess.run(['git', 'config', key, 'true'], cwd=bare, env=env, check=True)   # as GitHub
        es.SOURCES['nxnative'] = {**es.SOURCES['nxnative'], 'repo': repo, 'revision': sha_}
        return sha_

    def game(self):
        folder = self.root / 'lib' / 'Starfall'; folder.mkdir(parents=True)
        return {'title_id': TID, 'name': 'Starfall', 'folder': str(folder), 'kind': 'packages'}

    def test_a_pinned_commit_installs_as_its_tree_and_builds_without_the_inbox(self):
        rev = self.commit()
        code, evs, err = self.install('nxnative')
        self.assertEqual(code, 0, err)
        folder = es.engine_root('nxnative') / rev[:12]
        self.assertTrue((folder / 'src/scripts/build_ipa_from_nsp.py').is_file())
        self.assertFalse((folder / 'src/.git').exists())
        summary = next(e['summary'] for e in evs if e['ev'] == 'stage_end' and e['k'] == 2)
        self.assertIn('matching its git hash', summary)
        self.assertIn('every build runs with it set and empty', summary)
        self.assertIn('usage: build_ipa_from_nsp.py', evs[-1]['msg'])
        self.assertEqual(run('engines', 'verify', 'nxnative')[0], 0)
        g, log = self.game(), self.root / 'build.json'
        os.environ['FAKE_ENGINE_LOG'] = str(log)
        opts = es.build_options('nxnative', ['--progress', 'json'], 'mac')
        out = io.StringIO()
        with contextlib.redirect_stdout(out): code = es.build('nxnative', g, Path(g['folder']), None, opts, ea.Events(True))
        self.assertEqual(code, 0, out.getvalue())
        seen = json.loads(log.read_text())
        self.assertEqual(seen['prewarm'], '')   # set and empty
        app = Path(g['folder']) / 'Starfall (nxnative).app'
        self.assertEqual(seen['argv'][seen['argv'].index('-o') + 1], str(app))
        self.assertIn('--platform', seen['argv']); self.assertIn('mac-app', seen['argv'])
        self.assertEqual(seen['argv'][seen['argv'].index('--work-dir') + 1], str(Path(g['folder']) / f'{TID}_nxnative'))
        self.assertNotIn('DMPrewarmUploadURL', plistlib.loads((app / 'Contents/Info.plist').read_bytes()))
        self.assertTrue(es.recorded('nxnative', app))
        os.environ['FAKE_PREWARM'] = 'https://example.invalid/inbox'   # an engine that packs the URL anyway: its app is removed
        with contextlib.redirect_stdout(out): code = es.build('nxnative', g, Path(g['folder']), None, opts, ea.Events(True))
        self.assertEqual(code, 1)
        self.assertFalse(app.exists())
        self.assertIn('[RED]', out.getvalue().splitlines()[-1])
        (folder / 'src/scripts/build_ipa_from_nsp.py').write_text('changed')
        self.assertEqual(run('engines', 'verify', 'nxnative')[0], 1)

    def test_a_commit_whose_packer_keeps_the_inbox_is_refused(self):
        self.commit(switch=False)
        code, evs, _ = self.install('nxnative')
        self.assertEqual(code, 1)
        self.assertIn('does not install it', evs[-1]['msg'])
        self.assertFalse(any(p.name != '.git-store' and p.name != '.git-store.lock' and p.name != '.records.lock' for p in (self.root / 'engines' / 'nxnative').iterdir())
                         if (self.root / 'engines' / 'nxnative').is_dir() else False)
        self.assertIsNone(es.installed('nxnative'))

    def test_a_commit_the_repository_lacks_and_a_link_out_of_the_tree(self):
        self.commit()
        code, evs, _ = self.install('nxnative', '--version', 'f' * 40)
        self.assertEqual(code, 1)
        self.assertIsNone(es.installed('nxnative'))
        self.assertEqual(self.install('nxnative', '--version', 'main')[0], 1)   # a branch can move: refused
        shutil.rmtree(self.root / 'work'); shutil.rmtree(self.remotes)
        self.commit(repo='seedds/nxnative', link='../../../outside')
        code, evs, _ = self.install('nxnative')
        self.assertEqual(code, 1)
        self.assertIn('outside the commit', evs[-1]['msg'])

    def test_build_auto_installs_the_recommended_engine_first(self):
        self.commit()
        g = self.root / 'lib' / 'Starfall'; g.mkdir(parents=True)
        (g / f'Starfall [{TID}][v0].nsp').write_bytes(b'PFS0' + bytes(8) + os.urandom(68))
        rows = [{**{k: '' for k in vg.COLUMNS}, 'title_id': TID, 'engine': 'nxnative', 'level': 'gameplay', 'date': '2026-12-01', 'platform': 'mac', 'by': 'source project',
                 'source': 'https://github.com/seedds/nxnative'}]
        os.environ['FAKE_ENGINE_LOG'] = str(self.root / 'build.json')
        with mock.patch.object(vg, 'rows', return_value=rows):
            code, out, err = run('build', g, '--engine', 'auto', '--no-install', '--progress', 'json')
            self.assertEqual(code, 1)
            self.assertIn('./aethernx engines install nxnative', events(out)[-1]['msg'])
            code, out, err = run('build', g, '--engine', 'auto', '--progress', 'json')
        self.assertEqual(code, 0, out + err)
        evs = events(out)
        self.assertTrue(evs[0]['msg'].startswith('engine: nxnative'))
        self.assertEqual([e['name'] for e in evs if e['ev'] == 'stage'][:3], ['download nxnative ' + es.SOURCES['nxnative']['revision'][:12]] + [
            f'{w} nxnative {es.SOURCES["nxnative"]["revision"][:12]}' for w in ('verify', 'install')])
        self.assertTrue((g / 'Starfall (nxnative).app').is_dir())


    def tree_commit(self, entries, repo='seedds/nxnative'):
        """A commit of the entries given [(mode, path, bytes)], made with git's plumbing (no checkout on this Mac can hold two names that differ by case), pinned"""
        bare = self.remotes / f'{repo}.git'
        env = {**os.environ, **GIT_ENV}
        subprocess.run(['git', 'init', '-q', '--bare', str(bare)], env=env, check=True)
        def g(*a, data=None): return subprocess.run(['git', '--git-dir', str(bare), *a], input=data, capture_output=True, check=True, env=env).stdout.decode().strip()
        def tree(node):
            return g('mktree', data=''.join(f'040000 tree {tree(v)}\t{k}\n' if isinstance(v, dict) else f'{v[0]} blob {g("hash-object", "-w", "--stdin", data=v[1])}\t{k}\n'
                                            for k, v in node.items()).encode())
        top = {}
        for mode, path, data in entries:
            *folders, name = path.split('/')
            node = top
            for f in folders: node = node.setdefault(f, {})
            node[name] = (mode, data)
        rev = g('commit-tree', tree(top), '-m', 'test')
        g('update-ref', 'refs/heads/main', rev); g('config', 'uploadpack.allowAnySHA1InWant', 'true')
        es.SOURCES['nxnative'] = {**es.SOURCES['nxnative'], 'repo': repo, 'revision': rev}
        return rev

    # A link A -> . beside a folder a/: APFS takes every a/ for the top, so a/a/a/L -> ../../.. looks inside the tree and points three levels above it
    ESCAPE = [('120000', 'A', b'.'), ('120000', 'a/a/a/L', b'../../..'), ('100644', 'a/a/a/l/pwned.txt', b'written outside the install folder\n'), ('100644', 'README', b'x')]

    def test_entries_that_are_one_file_on_a_mac_are_refused(self):
        self.tree_commit(self.ESCAPE)
        code, evs, _ = self.install('nxnative')
        self.assertEqual(code, 1)
        self.assertEqual(evs[-1]['msg_i18n']['code'], 'engines.tree_collision')
        self.assertEqual(list(self.root.rglob('pwned.txt')), [])
        self.assertIsNone(es.installed('nxnative'))
        shutil.rmtree(self.remotes)
        self.tree_commit([('100644', 'caf\u00e9.txt', b'composed'), ('100644', 'cafe\u0301.txt', b'decomposed')])   # NFC and NFD: one name on APFS
        code, evs, _ = self.install('nxnative')
        self.assertEqual((code, evs[-1]['msg_i18n']['code']), (1, 'engines.tree_collision'))

    def test_a_write_through_a_link_is_refused_past_the_name_check(self):   # the second line of defence on its own: every folder checked as it is made
        (self.root / 'CaseProbe').mkdir()
        if not (self.root / 'caseprobe').exists(): self.skipTest('this disk tells letter case apart, where the collision cannot happen')
        self.tree_commit(self.ESCAPE)
        with mock.patch.object(es, 'colliding', return_value=None):
            code, evs, _ = self.install('nxnative')
        self.assertEqual((code, evs[-1]['msg_i18n']['code']), (1, 'engines.tree_unsafe'))
        self.assertEqual(list(self.root.rglob('pwned.txt')), [])

    def test_a_stop_while_a_large_blob_is_read_ends_promptly(self):   # cat-file, blocked writing the rest of the blob, is killed rather than waited for
        work = self.root / 'big'; work.mkdir()
        (work / 'big.bin').write_bytes(os.urandom(4 << 20))
        env = {**os.environ, **GIT_ENV}
        for cmd in (['git', 'init', '-q'], ['git', 'add', '-A'], ['git', 'commit', '-q', '-m', 'big']): subprocess.run(cmd, cwd=work, env=env, check=True)
        rev = subprocess.run(['git', 'rev-parse', 'HEAD'], cwd=work, env=env, capture_output=True, text=True, check=True).stdout.strip()
        store, dest = self.root / 'store.git', self.root / 'dest'
        subprocess.run(['git', 'clone', '-q', '--bare', str(work), str(store)], env=env, check=True); dest.mkdir()
        real = subprocess.Popen
        class Cut:   # cat-file's output, whose read of the blob a stop cuts short
            def __init__(self, f): self.f = f
            def __getattr__(self, n): return getattr(self.f, n)
            def read(self, n=-1):
                if n > (1 << 20): self.f.read(1 << 16); raise KeyboardInterrupt('stopped while the blob is half read')
                return self.f.read(n)
        def popen(*a, **k):
            p = real(*a, **k)
            if '--batch' in a[0]: p.stdout = Cut(p.stdout)   # pyright: ignore[reportAttributeAccessIssue]  (a stand-in with the file's methods)
            return p
        stopped = []
        def write():
            try: es.write_tree(store, rev, dest, [])
            except KeyboardInterrupt as e: stopped.append(e)
        with mock.patch.object(es.subprocess, 'Popen', popen):
            t = threading.Thread(target=write, daemon=True); t.start(); t.join(15)
        self.assertFalse(t.is_alive(), 'write_tree still waits for cat-file 15 s after the stop')
        self.assertEqual(len(stopped), 1)

    def test_a_named_commit_must_be_on_a_branch_or_tag_of_the_official_repository(self):   # GitHub serves a fork's commits through the original's URL
        pinned = self.commit()
        work, bare = self.root / 'work' / 'seedds_nxnative', self.remotes / 'seedds/nxnative.git'
        env = {**os.environ, **GIT_ENV}
        def git(*a): return subprocess.run(['git', *a], cwd=work, env=env, capture_output=True, text=True, check=True).stdout.strip()
        (work / 'README').write_text('a later commit of main\n'); git('add', '-A'); git('commit', '-q', '-m', 'later')
        later = git('rev-parse', 'HEAD'); git('push', '-q', str(bare), 'main')
        git('checkout', '-q', '--detach', pinned); (work / 'README').write_text("a fork's commit, offered to the original as a pull request\n")
        git('add', '-A'); git('commit', '-q', '-m', 'fork')
        fork = git('rev-parse', 'HEAD'); git('push', '-q', str(bare), f'{fork}:refs/pull/1/head')
        code, evs, err = self.install('nxnative', '--version', fork)
        self.assertEqual(code, 1, err)
        self.assertEqual(evs[-1]['msg_i18n']['code'], 'engines.commit_not_on_repo')
        self.assertIsNone(es.installed('nxnative'))
        code, evs, err = self.install('nxnative', '--version', later)
        self.assertEqual(code, 0, err)
        self.assertEqual(es.installed('nxnative')[0], later[:12])

    def test_verify_sees_a_file_added_to_the_checkout(self):
        self.commit()
        self.assertEqual(self.install('nxnative')[0], 0)
        src = es.payload('nxnative')
        (src / 'scripts/__pycache__').mkdir(); (src / 'scripts/__pycache__/x.cpython-315.pyc').write_bytes(b'built')   # what a run writes, which its .gitignore names
        self.assertEqual(run('engines', 'verify', 'nxnative')[0], 0)
        (src / 'scripts/json.py').write_text('raise SystemExit("planted")\n')   # the build script would import it before the standard library's
        code, out, _ = run('engines', 'verify', 'nxnative', '--json')
        self.assertEqual(code, 1)
        self.assertIn('scripts/json.py', json.loads(out)['checks'][-1]['detail'])
        (src / 'scripts/.gitignore').write_text('*\n')   # an ignore file the commit does not hold could hide anything
        code, out, _ = run('engines', 'verify', 'nxnative', '--json')
        self.assertEqual(code, 1)
        self.assertIn('scripts/.gitignore', json.loads(out)['checks'][-1]['detail'])

    def later(self, message='later'):   # one more commit on main of the official repository; its SHA
        work, bare = self.root / 'work' / 'seedds_nxnative', self.remotes / 'seedds/nxnative.git'
        env = {**os.environ, **GIT_ENV}
        def git(*a): return subprocess.run(['git', *a], cwd=work, env=env, capture_output=True, text=True, check=True).stdout.strip()
        (work / 'README').write_text(message + '\n'); git('add', '-A'); git('commit', '-q', '-m', message); git('push', '-q', str(bare), 'main')
        return git('rev-parse', 'HEAD')

    def row(self, *extra): return json.loads(run('engines', 'updates', '--json', *extra)[1])['engines'][0]

    def test_an_engine_at_an_older_pin_moves_to_the_new_one(self):   # the store holds each commit without its parents, so it cannot tell which is the later
        old = self.commit()
        self.assertEqual(self.install('nxnative')[0], 0)
        new = self.later()
        es.SOURCES['nxnative']['revision'] = new   # an AetherNX release that pins a later commit
        shutil.move(self.remotes, self.root / 'away')   # offline: it cannot be told, and nothing is guessed
        self.assertEqual((self.row()['updatable'], self.row()['key']), (False, 'unknown'))
        shutil.move(self.root / 'away', self.remotes)
        (es.ea.engines_home() / 'updates.json').unlink()   # the hour that answer is kept has passed
        self.assertEqual((self.row()['updatable'], self.row()['target']), (True, new))
        with mock.patch.object(es, 'git_history', side_effect=AssertionError('an order never changes: it is asked once')):
            code, out, err = run('engines', 'update', '--all')
        self.assertEqual(code, 0, out + err)
        self.assertEqual((es.state('nxnative')['active'], es.state('nxnative')['previous']), (new[:12], old[:12]))
        self.assertEqual(run('engines', 'rollback', 'nxnative')[0], 0)
        self.assertIn('rolled back from', self.row()['hold'])
        es.SOURCES['nxnative']['revision'] = newest = self.later('newest')
        self.assertIn('rolled back from', self.row('--refresh')['hold'])   # a later pin does not end the hold
        self.assertEqual(run('engines', 'update', 'nxnative')[0], 0)   # the person does
        self.assertEqual((es.state('nxnative')['active'], es.state('nxnative')['held_back']), (newest[:12], None))

    def test_a_commit_ahead_of_the_pin_is_kept_and_says_so(self):
        pin = self.commit(); hand = self.later()
        self.assertEqual(self.install('nxnative', '--version', hand)[0], 0)
        self.assertIn(f'{hand[:12]} is newer than {pin[:12]}', self.row()['reason'])

    def test_what_a_killed_fetch_left_does_not_stop_the_next_one(self):
        self.commit()
        store = es.git_store()
        (store / 'objects/pack').mkdir(exist_ok=True)
        (store / 'shallow.lock').write_text(''); (store / 'objects/pack/tmp_pack_AbCdEf').write_bytes(b'half a pack')
        code, _, err = self.install('nxnative')
        self.assertEqual(code, 0, err)
        self.assertEqual([p.name for p in (store / 'objects/pack').glob('tmp_*')], [])

    def test_the_shared_objects_go_with_the_last_git_engine(self):
        self.commit()
        home = es.ea.engines_home()
        es.SOURCES['nx18'] = {**es.SOURCES['nx18'], **{k: es.SOURCES['nxnative'][k] for k in ('repo', 'revision')}}
        self.assertEqual((self.install('nxnative')[0], self.install('nx18')[0]), (0, 0))
        self.assertEqual(run('engines', 'uninstall', 'nxnative')[0], 0)
        self.assertTrue((home / '.git-store').is_dir())   # NX 18 still needs them
        self.assertEqual(run('engines', 'uninstall', 'nx18')[0], 0)
        self.assertEqual(sorted(p.name for p in home.iterdir() if p.name.startswith(('.git-store', '.trash')) and p.is_dir()), [])
        self.assertEqual(self.install('nxnative')[0], 0)   # and come back with the next one

    def test_the_newest_commit_is_read_from_the_engines_own_branch(self):   # HookLink's engine is a branch of a repository whose main is older than it
        self.commit(); main = self.later()
        bare = self.remotes / 'seedds/nxnative.git'
        subprocess.run(['git', 'branch', 'hooklink', 'main~1'], cwd=bare, env={**os.environ, **GIT_ENV}, check=True)
        eu = importlib.import_module('engine_updates')
        self.assertEqual(eu.git_head(es.SOURCES['nxnative']), main)
        self.assertNotEqual(eu.git_head({**es.SOURCES['nxnative'], 'branch': 'hooklink'}), main)
        self.assertEqual(es.SOURCES['hooklink-engine']['branch'], 'hooklink')

    def test_a_prepared_xcode_project_that_names_an_upload_url_is_removed(self):   # build --target xcode, which ./aethernx install or the person signs
        self.commit()
        self.assertEqual(self.install('nxnative')[0], 0)
        g = self.game()
        opts = es.build_options('nxnative', ['--progress', 'json'], 'xcode')
        xcode = es.out_paths('nxnative', g, Path(g['folder']), opts, 'xcode')[1] / 'xcode'
        out = io.StringIO()
        with contextlib.redirect_stdout(out): code = es.build('nxnative', g, Path(g['folder']), None, opts, ea.Events(True), 'xcode')
        self.assertEqual(code, 0, out.getvalue())
        self.assertTrue((xcode / 'DmIOS.xcodeproj').is_dir())
        os.environ['FAKE_PREWARM'] = 'https://example.invalid/inbox'
        out = io.StringIO()
        with contextlib.redirect_stdout(out): code = es.build('nxnative', g, Path(g['folder']), None, opts, ea.Events(True), 'xcode')
        self.assertEqual(code, 1)
        self.assertFalse((xcode / 'DmIOS.xcodeproj').exists() or (xcode / 'Gen').exists())
        self.assertEqual(events(out.getvalue())[-1]['msg_i18n']['code'], 'engines.prewarm_url')


class GitOverHTTP(Base):
    def test_git_follows_no_redirect_and_gives_up_on_a_stalled_fetch(self):   # check_url judged the URL given; a server's redirect is not followed
        self.srv.redirects['/seedds/nxnative.git/'] = '/slavich33/nxnative.git/'   # a renamed repository's redirect, here to a blocklisted fork
        code, evs, err = self.install('nxnative')
        self.assertEqual(code, 1, err)
        self.assertTrue(any(r.startswith('/seedds/nxnative.git/') for r in self.srv.requests), self.srv.requests)
        self.assertEqual([r for r in self.srv.requests if r.startswith('/slavich33/')], [])
        self.assertIsNone(es.installed('nxnative'))
        for opt in ('http.followRedirects=false', 'http.lowSpeedLimit=1000', 'http.lowSpeedTime=60'): self.assertIn(opt, es.GIT)   # a stalled fetch ends after a minute

    def test_the_fetch_progress_is_in_bytes(self):   # git counts objects and the bytes received; the event's unit is bytes, its share the objects'
        script = 'printf "Receiving objects:  57%% (1234/2165), 12.50 MiB | 3.21 MiB/s\\r" >&2; exit 1'
        out = io.StringIO()
        with mock.patch.object(es, 'GIT', ['/bin/sh', '-c', script, 'git']), contextlib.redirect_stdout(out), self.assertRaises(ea.EngineError):
            es.git_fetch(es.SOURCES['nxnative'], 'f' * 40, ea.Events(True))
        p = next(e for e in events(out.getvalue()) if e['ev'] == 'progress')
        self.assertEqual((p['unit'], p['done'], p['total']), ('B', round(12.5 * 2 ** 20), None))
        self.assertAlmostEqual(p['frac'], 1234 / 2165)


class Recommendation(unittest.TestCase):
    def rows(self, *recs):
        return [{**{k: '' for k in vg.COLUMNS}, 'title_id': TID, 'by': 'source project', 'source': 'https://github.com/x/y', **r} for r in recs]

    def rec(self, rows, offered=('horizonnative', 'nxnative', 'nxkit', 'bowshot'), installed=('horizonnative',), **kw):
        with mock.patch.object(vg, 'rows', return_value=rows), mock.patch.object(vg, 'profile_builds', return_value=[('65536', '1.0.1', 'aa' * 16)]):
            return vg.recommend(TID, offer=lambda e: (e in offered, None if e in offered else 'not offered', e in installed), **kw)

    def test_the_rule(self):
        HN = {'engine': 'horizonnative', 'by': 'this repository'}
        same = {'level': 'gameplay', 'date': '2026-12-01', 'platform': 'mac', 'version': '1.0.1'}
        r = self.rec(self.rows({**HN, **same}, {'engine': 'nxnative', **same}), number='65536')
        self.assertEqual(r['engine'], 'horizonnative')   # a tie
        self.assertIn('tied with another engine', r['why'])
        r = self.rec(self.rows({**HN, **same}, {'engine': 'nxnative', **same, 'date': '2026-12-02'}), number='65536')
        self.assertEqual(r['engine'], 'nxnative')   # more recent
        r = self.rec(self.rows({**HN, **same, 'date': '2026-12-09'}, {'engine': 'nxnative', **same, 'fps': '60'}), number='65536')
        self.assertEqual(r['engine'], 'nxnative')   # measured beats a newer record without a rate
        r = self.rec(self.rows({**HN, **same, 'level': 'launched', 'fps': '60'}, {'engine': 'nxnative', **same}), number='65536')
        self.assertEqual(r['engine'], 'nxnative')   # a higher level beats a measured lower one
        r = self.rec(self.rows({**HN, **same}, {'engine': 'nxnative', **same, 'platform': ''}), number='65536')
        self.assertEqual(r['engine'], 'horizonnative')   # the record that names the platform
        r = self.rec(self.rows({'engine': 'nxnative', **same}, {'engine': 'nxkit', **same}), installed=('nxkit',), number='65536')
        self.assertEqual(r['engine'], 'nxkit')   # a tie without HorizonNative: the installed engine
        r = self.rec(self.rows({'engine': 'nxnative', **same, 'version': '1.0.0', 'version_number': '0'}), number='65536')
        self.assertEqual((r['engine'], r['candidates']), ('horizonnative', []))   # another version does not count
        r = self.rec(self.rows({'engine': 'nxnative', **same, 'version': '', 'main_build': 'aaaaaaaa'}), build='aa' * 16, number='65536')
        self.assertEqual((r['engine'], r['candidates'][0]['match']), ('nxnative', 'main build'))
        r = self.rec(self.rows({'engine': 'nxnative', **same, 'platform': 'ios'}), number='65536')
        self.assertEqual(r['engine'], 'horizonnative')   # another platform
        r = self.rec(self.rows({'engine': 's2arm', **same, 'fps': '60'}, {'engine': 'nxnative', **same, 'level': 'launched'}), number='65536')
        self.assertEqual(r['engine'], 'nxnative')   # an engine not offered here is passed over
        self.assertFalse(next(c for c in r['candidates'] if c['engine'] == 's2arm')['offered'])
        r = self.rec(self.rows({'engine': 'nxnative', **same, 'version': '1.0.0-1.2.0'}), display='1.0.1')
        self.assertEqual(r['engine'], 'nxnative')   # a range holds the version
        r = self.rec(self.rows(), number='65536')
        self.assertEqual(r['engine'], 'horizonnative')
        self.assertIn('no engine AetherNX can drive records 1.0.1', r['why'])

    def test_horizonnative_inherits_nxnative_where_its_profile_covers_the_record(self):
        same = {'level': 'gameplay', 'date': '2026-12-01', 'platform': 'mac', 'engine': 'nxnative'}
        def rec(rows, profile=True, **kw):
            with mock.patch.object(vg, 'has_profile', return_value=profile): return self.rec(rows, **kw)
        r = rec(self.rows({**same, 'version': '1.0.1', 'version_number': '65536', 'main_build': 'aaaaaaaa'}), number='65536')
        self.assertEqual((r['engine'], r['record']['inherited_from'], r['record']['by']), ('horizonnative', 'nxnative', 'source project'))
        self.assertIn('verified by nxnative', r['why'])
        self.assertIn('nothing is downloaded', r['why'])
        self.assertEqual(sorted((c['engine'], c['inherited_from']) for c in r['candidates']), [('horizonnative', 'nxnative'), ('nxnative', '')])
        r = rec(self.rows({**same, 'version': '1.0.1', 'version_number': '65536', 'main_build': 'bbbbbbbb'}), number='65536')
        self.assertEqual((r['engine'], r['record']['inherited_from']), ('nxnative', ''))   # a build the profile does not name: nxnative is ahead
        r = rec(self.rows({**same, 'version': '1.0.2', 'version_number': '131072'}), number='131072')
        self.assertEqual(r['engine'], 'nxnative')   # a newer version than the profile covers
        r = rec(self.rows({**same, 'version': '1.0.1'}), display='1.0.1', profile=False)
        self.assertEqual(r['engine'], 'nxnative')   # no profile here
        r = rec(self.rows({**same}))
        self.assertEqual(r['engine'], 'horizonnative')   # a record that names no version: the title's profile covers it
        r = rec(self.rows({**same, 'version': '1.0.1', 'version_number': '65536'}, {**same, 'engine': 'nxkit', 'version': '1.0.1', 'fps': '60'}), number='65536')
        self.assertEqual(r['engine'], 'nxkit')   # an inherited record ranks as nxnative's did: a measured one still beats it
        r = rec(self.rows({**same, 'version': '1.0.1', 'version_number': '65536'}), number='65536', offered=('horizonnative',))
        self.assertEqual(r['engine'], 'horizonnative')   # nxnative not even offered: the inherited record stands

    def test_the_catalog_offers_only_what_can_make_it(self):
        with mock.patch.object(ea, 'apple_silicon', return_value=True), mock.patch.object(ea, 'this_macos', return_value=(27, 2, 1)), \
                mock.patch.dict(os.environ, {'AETHERNX_ENGINES': tempfile.mkdtemp()}):
            self.assertEqual(ea.offer('horizonnative', 'ios', TID, 2)[:2], (False, 'AetherNX builds a Switch 2 game as a Mac app only'))
            self.assertTrue(ea.offer('nxnative', 'ios', TID, 2)[0])
            self.assertFalse(ea.offer('bowshot', 'mac', TID, 2)[0])   # made for Ocarina of Time only
            self.assertTrue(ea.offer('bowshot', 'mac', '0400486024DEC000', 2, build='e0f3ccfaf50065ae4ea01eb5aeb13b1a')[0])
            self.assertFalse(ea.offer('bowshot', 'mac', '0400486024DEC000', 2, build='33fa6c2c' + '0' * 24)[0])   # another build of it
            self.assertFalse(ea.offer('nxkit', 'mac', TID, 1, kind='dump')[0])   # nxkit reads no dump folder
            self.assertFalse(ea.offer('macnativegames', 'mac', '01002DA013484000', 1)[0])   # no port of that game
            self.assertTrue(ea.offer('macnativegames', 'mac', '0100F2C0115B6000', 1)[0])
            self.assertFalse(ea.offer('macnativegames', 'ios', '0100F2C0115B6000', 1)[0])   # Mac only
            self.assertFalse(ea.offer('nxnative-nobc', 'ios', '010093801237C000', 1)[0])   # device-gated, no device named
            self.assertFalse(ea.offer('s2arm', 'ios', TID, 1)[0])
            self.assertFalse(ea.offer('napple', 'mac', TID, 1)[0])
            self.assertFalse(ea.offer('klk-ios', 'mac', TID, 1)[0])
            with mock.patch.object(ea, 'this_macos', return_value=(26, 6, 0)): self.assertFalse(ea.offer('nx18', 'mac', '0400C3F00006E000', 2)[0])   # macOS 27.2


class EngineUpdates(Base):   # scripts/engine_updates.py: an update moves forward only, keeps the version it replaces until the new one passes its check, and says why not
    def setUp(self):
        super().setUp()
        self.eu = importlib.import_module('engine_updates')

    def pin(self, version, **kw):   # a SHA-256 release that the catalogue pins as bowshot's default
        es.SOURCES['bowshot']['default'] = version
        return self.sha_release(version=version, **kw)

    def listing(self, engine, *versions):   # GitHub's release list, newest first: what the upstream answer is made of
        s = es.SOURCES[engine]
        rels = [{'tag_name': es.fmt(s, v, 'tag'), 'draft': False, 'prerelease': False, 'assets': [{'name': n} for n in es.release_files(s, v)]} for v in versions]
        self.srv.put(f'/api/repos/{s["repo"]}/releases?per_page=100', json.dumps(rels).encode())

    def signed(self, version, key=SEED):   # a release of d2r-metal whose manifest is signed by key (its launcher's ZIP is the stand-in app)
        s = es.SOURCES['d2r-metal']
        s['keys'] = [base64.b64encode(KEY).decode()]; s['pinned'] = {}
        zname = f'D2R-Metal-Launcher-{version}.zip'
        src = self.root / f'd2r-{version}'; src.mkdir()
        data = zip_app(make_app(src, 'D2R Metal Launcher', version=version), self.root / zname)
        man = json.dumps({'version': version, 'team_id': s['team'], 'macos_min': '27.0', 'launcher': {'name': zname, 'sha256': sha(data), 'size': len(data)}}).encode()
        self.release('d2r-metal', version, {'manifest.json': man, 'manifest.json.sig': base64.b64encode(ea.ed25519_sign(key, man)) + b'\n', zname: data})

    def stand_in(self):   # the test app has no Developer ID, and its check is not run here: both stand in, as in the install tests
        for p in (mock.patch.object(es, 'codesign_team', side_effect=lambda app, team, checks: checks.append({'key': 'developer-id', 'ok': True, 'detail': 'stand-in'})),
                  mock.patch.object(es, 'probe_checked', return_value=(True, 'stand-in'))):
            p.start(); self.addCleanup(p.stop)

    def state(self, engine): return es.state(engine)

    def test_an_update_installs_the_newer_release_and_keeps_the_one_it_replaces(self):
        name, data = self.sha_release(version='9.9.8', pin=False)   # not pinned: the install needs GitHub's own digest of it to agree
        self.srv.put(f'/api/repos/{es.SOURCES["bowshot"]["repo"]}/releases/tags/v9.9.8',
                     json.dumps({'tag_name': 'v9.9.8', 'assets': [{'name': name, 'digest': 'sha256:' + sha(data)}]}).encode())
        self.assertEqual(self.install('bowshot', '--version', '9.9.8')[0], 0)
        self.pin('9.9.9'); self.listing('bowshot', '9.9.9', '9.9.8')
        code, out, err = run('engines', 'update', 'bowshot')
        self.assertEqual(code, 0, out + err)
        self.assertEqual((self.state('bowshot')['active'], self.state('bowshot')['previous']), ('9.9.9', '9.9.8'))
        self.assertTrue((es.engine_root('bowshot') / '9.9.8').is_dir())
        self.assertIn('updated from 9.9.8 to 9.9.9', out)
        self.assertEqual(run('engines', 'update', 'bowshot')[1].strip(), 'bowshot 9.9.9 is up to date')   # and nothing again

    def test_a_signed_release_newer_than_the_catalogue_installs_by_update(self):
        self.stand_in(); self.signed('9.9.8')
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')
        code, out, err = run('engines', 'update', 'd2r-metal')
        self.assertEqual(code, 0, out + err)
        self.assertEqual((self.state('d2r-metal')['active'], self.state('d2r-metal')['previous']), ('9.9.9', '9.9.8'))

    def test_a_release_signed_by_another_key_is_refused_and_the_old_version_stays(self):
        self.stand_in(); self.signed('9.9.8')
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        self.signed('9.9.9', key=OTHER); self.listing('d2r-metal', '9.9.9', '9.9.8')
        code, out, err = run('engines', 'update', 'd2r-metal')
        self.assertEqual(code, 1)
        self.assertIn('release key', err + out)
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.8')
        self.assertEqual(sorted(self.state('d2r-metal')['versions']), ['9.9.8'])

    def test_a_pinned_engine_refuses_a_newer_upstream_and_installs_nothing(self):
        self.pin('9.9.8'); self.assertEqual(self.install('bowshot')[0], 0)
        self.listing('bowshot', '9.9.9', '9.9.8')
        row = json.loads(run('engines', 'updates', '--json')[1])['engines'][0]
        self.assertFalse(row['updatable'])
        self.assertIn('not verified by AetherNX yet', row['reason'])
        code, out, err = run('engines', 'update', 'bowshot')
        self.assertEqual(code, 1)
        self.assertIn('not verified by AetherNX yet', err)
        self.assertEqual(sorted(self.state('bowshot')['versions']), ['9.9.8'])
        self.assertEqual(run('engines', 'update', '--all')[0], 0)   # one refusal is not a failure of --all

    def test_a_rate_limit_and_an_offline_Mac_are_reasons_not_failures(self):
        self.pin('9.9.8'); self.install('bowshot')
        self.srv.put(f'/api/repos/{es.SOURCES["bowshot"]["repo"]}/releases?per_page=100', b'', how=403)
        code, out, err = run('engines', 'updates', '--json')
        row = json.loads(out)['engines'][0]
        self.assertEqual(code, 0, err)
        self.assertIn('limiting requests', row['upstream_error'])
        self.assertFalse(row['updatable'])
        with mock.patch.object(es, 'API', 'http://127.0.0.1:9/api'):   # nothing listens there
            code, out, err = run('engines', 'updates', '--json', '--refresh')
        row = json.loads(out)['engines'][0]
        self.assertEqual(code, 0, err)
        self.assertIn('could not be asked', row['upstream_error'])

    def test_the_upstream_answer_is_kept_for_a_day_and_refresh_asks_again(self):
        self.pin('9.9.8'); self.install('bowshot'); self.listing('bowshot', '9.9.8')
        run('engines', 'updates', '--json')
        n = len(self.srv.requests)
        self.assertTrue(json.loads(run('engines', 'updates', '--json')[1])['engines'][0]['cached'])
        self.assertEqual(len(self.srv.requests), n)   # no question put to GitHub again
        run('engines', 'updates', '--json', '--refresh')
        self.assertEqual(len(self.srv.requests), n + 1)

    def test_an_update_whose_download_is_cut_short_keeps_the_old_version(self):
        self.pin('9.9.8'); self.install('bowshot')
        name, data = self.pin('9.9.9')
        self.srv.put(f'/{es.SOURCES["bowshot"]["repo"]}/releases/download/v9.9.9/{name}', data, how='cut')
        self.listing('bowshot', '9.9.9', '9.9.8')
        code, out, err = run('engines', 'update', 'bowshot')
        self.assertEqual(code, 1)
        self.assertEqual(self.state('bowshot')['active'], '9.9.8')
        self.assertEqual(sorted(p.name for p in es.engine_root('bowshot').iterdir()), ['9.9.8', 'state.json'])

    def test_a_new_version_that_fails_its_check_is_removed_and_the_old_stays(self):
        self.pin('9.9.8'); self.install('bowshot')
        self.pin('9.9.9', script='exit 1\n'); self.listing('bowshot', '9.9.9', '9.9.8')
        code, out, err = run('engines', 'update', 'bowshot')
        self.assertEqual(code, 1)
        self.assertIn('did not pass its check', err)
        self.assertEqual(self.state('bowshot')['active'], '9.9.8')
        self.assertFalse((es.engine_root('bowshot') / '9.9.9').exists())

    def stopped_update(self, stop, status):
        self.pin('9.9.8'); self.install('bowshot')
        self.pin('9.9.9'); self.listing('bowshot', '9.9.9', '9.9.8')
        with mock.patch.object(es, 'probe_checked', side_effect=[(True, 'the install said it'), stop]):
            code, out, err = run('engines', 'update', 'bowshot')
        self.assertEqual(code, status, out + err)
        self.assertEqual(self.state('bowshot')['active'], '9.9.8')
        self.assertFalse((es.engine_root('bowshot') / '9.9.9').exists())

    def test_an_update_stopped_during_its_check_leaves_the_old_version_active(self): self.stopped_update(ea.Stopped(signal.SIGTERM), 143)

    def test_an_update_interrupted_during_its_check_leaves_the_old_version_active(self): self.stopped_update(KeyboardInterrupt(), 130)

    def test_the_upstreams_are_asked_together(self):
        met = threading.Barrier(3, timeout=20)   # passes only when all three questions are open at once
        with mock.patch.object(self.eu, 'upstream_answer', side_effect=lambda eid: (met.wait(), {'version': '1', 'error': None, 'detail': None, 'at': time.time()})[1]):
            got = self.eu.upstreams(['bowshot', 'nxkit', 'retri'])
        self.assertEqual([got[e]['cached'] for e in ('bowshot', 'nxkit', 'retri')], [False] * 3)
        self.assertTrue(self.eu.upstream('retri')['cached'])   # and each answer was kept

    def test_rollback_returns_to_the_previous_version_and_refuses_one_that_fails_its_check(self):
        self.pin('9.9.8'); self.install('bowshot')
        self.pin('9.9.9'); self.listing('bowshot', '9.9.9', '9.9.8')
        self.assertEqual(run('engines', 'update', 'bowshot')[0], 0)
        self.assertEqual(run('engines', 'rollback', 'bowshot')[0], 0)
        self.assertEqual((self.state('bowshot')['active'], self.state('bowshot')['previous']), ('9.9.8', '9.9.9'))
        self.assertEqual(run('engines', 'rollback', 'bowshot')[0], 0)   # and forward again
        self.assertEqual(self.state('bowshot')['active'], '9.9.9')
        broken = es.engine_root('bowshot') / '9.9.8' / 'Bowshot 9.9.8.app' / 'Contents/Resources/engine/scripts/bowshot_build.sh'
        broken.write_text('exit 1\n')
        code, out, err = run('engines', 'rollback', 'bowshot')
        self.assertEqual(code, 1)
        self.assertIn('did not pass its check', err)
        self.assertEqual(self.state('bowshot')['active'], '9.9.9')

    def test_a_rollback_stopped_during_its_check_leaves_the_active_version_active(self):
        self.pin('9.9.8'); self.install('bowshot')
        self.pin('9.9.9'); self.listing('bowshot', '9.9.9', '9.9.8')
        self.assertEqual(run('engines', 'update', 'bowshot')[0], 0)
        with mock.patch.object(es, 'probe_checked', side_effect=ea.Stopped(signal.SIGTERM)): code, out, err = run('engines', 'rollback', 'bowshot')
        self.assertEqual(code, 143)
        self.assertEqual((self.state('bowshot')['active'], self.state('bowshot')['previous']), ('9.9.9', '9.9.8'))

    def test_rollback_with_no_previous_version_says_so(self):
        self.pin('9.9.8'); self.install('bowshot')
        code, out, err = run('engines', 'rollback', 'bowshot')
        self.assertEqual(code, 1)
        self.assertIn('has no previous version', err)

    def test_an_update_that_needs_a_newer_game_is_held_and_says_why_but_still_installs_on_a_click(self):
        self.stand_in(); self.signed('9.9.8')
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        es.SOURCES['d2r-metal']['game_needs'] = {'2.1.0': '1.0.34.0', '9.9.9': '1.0.35.0', '9.9.8': '1.0.34.0'}   # 9.9.8 needs what the record covers
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')
        row = json.loads(run('engines', 'updates', '--json')[1])['engines'][0]
        self.assertTrue(row['updatable'])
        self.assertEqual(row['key'], 'update')
        self.assertIn('1.0.35.0', row['hold'])   # shown as available, with the reason
        self.assertEqual(row['previous'], None)
        self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 0)   # a click installs it
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.9')

    def test_a_newer_game_requirement_that_is_the_recorded_one_is_not_held(self):
        self.stand_in(); self.signed('9.9.8')
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        es.SOURCES['d2r-metal']['game_needs'] = {'2.1.0': '1.0.34.0', '9.9.9': '1.0.34.0'}
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')
        row = json.loads(run('engines', 'updates', '--json')[1])['engines'][0]
        self.assertTrue(row['updatable'])
        self.assertNotIn('hold', row)

    def test_a_version_not_pinned_installs_by_hand_and_the_check_says_so(self):
        name, data = self.sha_release(version='9.9.8', pin=False)
        self.srv.put(f'/api/repos/{es.SOURCES["bowshot"]["repo"]}/releases/tags/v9.9.8',
                     json.dumps({'tag_name': 'v9.9.8', 'assets': [{'name': name, 'digest': 'sha256:' + sha(data)}]}).encode())
        code, out, err = run('engines', 'install', 'bowshot', '--version', '9.9.8')
        self.assertEqual(code, 0, out + err)
        self.assertIn('not pinned in AetherNX', out + err)

    def test_a_rate_limit_of_429_is_a_reason_too(self):   # GitHub answers a secondary limit with 429 as well as 403
        self.pin('9.9.8'); self.install('bowshot')
        self.srv.put(f'/api/repos/{es.SOURCES["bowshot"]["repo"]}/releases?per_page=100', b'', how=429)
        code, out, err = run('engines', 'updates', '--json', '--refresh')
        row = json.loads(out)['engines'][0]
        self.assertEqual(code, 0, err)
        self.assertIn('limiting requests', row['upstream_error'])

    def test_update_all_leaves_a_held_update_and_the_listing_says_why_while_a_named_update_installs_it(self):
        self.stand_in(); self.signed('9.9.8')
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')   # no game version recorded for 9.9.9: held
        code, out, err = run('engines', 'update', '--all')
        self.assertEqual(code, 0, out + err)
        self.assertIn('no recorded game version', out + err)
        self.assertIn('d2r-metal: ', out)   # a refusal under --all names its engine
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.8')
        listing = run('engines', 'updates')[1]
        self.assertIn('no recorded game version', listing)
        self.assertNotIn('update available', listing)
        self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 0)   # the person's own choice installs it
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.9')

    def test_a_rollback_holds_the_automatic_path_until_the_person_updates_by_hand(self):
        self.stand_in(); self.signed('9.9.8')
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')
        self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 0)
        self.assertEqual(run('engines', 'rollback', 'd2r-metal')[0], 0)
        self.assertEqual(self.state('d2r-metal')['held_back'], '9.9.9')
        row = json.loads(run('engines', 'updates', '--json')[1])['engines'][0]
        self.assertEqual((row['installed'], row['target'], row['updatable']), ('9.9.8', '9.9.9', True))
        self.assertIn('rolled back from 9.9.9', row['hold'])   # shown with its reason; the automatic path leaves it
        code, out, err = run('engines', 'update', '--all')
        self.assertEqual(code, 0, out + err)
        self.assertIn('rolled back from 9.9.9', out + err)
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.8')
        self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 0)   # a named update is the person's click: it moves forward
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.9')
        self.assertIsNone(self.state('d2r-metal')['held_back'])   # the version it came from is installed: the hold ends

    def test_a_reinstall_of_the_version_rolled_back_to_keeps_the_hold(self):
        self.stand_in(); self.signed('9.9.8')
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')
        self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 0)
        self.assertEqual(run('engines', 'rollback', 'd2r-metal')[0], 0)
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)   # an install of an older version: still rolled back
        self.assertEqual(self.state('d2r-metal')['held_back'], '9.9.9')
        self.assertEqual(run('engines', 'update', '--all')[0], 0)
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.8')

    def test_a_hold_ends_only_when_the_version_it_came_from_or_a_newer_one_is_installed(self):
        self.assertEqual(es.hold_after('d2r-metal', '9.9.8', '9.9.9'), '9.9.9')
        self.assertIsNone(es.hold_after('d2r-metal', '9.9.9', '9.9.9'))
        self.assertIsNone(es.hold_after('d2r-metal', '10.0.0', '9.9.9'))
        self.assertIsNone(es.hold_after('d2r-metal', '9.9.8', None))
        self.assertEqual(es.hold_after('nxnative', 'cc2f8af486a3', '173427ead3b0'), '173427ead3b0')   # a commit has no order: only its own ends it
        self.assertIsNone(es.hold_after('nxnative', '173427ead3b0', '173427ead3b0'))

    def test_nxkit_keeps_a_rollback_hold_that_its_own_install_writes_without(self):   # nxkit's state.json is written by engine_adapters, which knows no hold
        root = ea.nxkit_root(); root.mkdir(parents=True)
        ea.write_json(root / 'state.json', {'schema': 1, 'active': '0.18.3', 'previous': '0.18.4', 'versions': {'0.18.3': {}, '0.18.4': {}}})
        self.assertIsNone(es.held_back('nxkit'))
        es.keep_hold('nxkit', '0.18.3', '0.18.4')
        self.assertEqual((es.held_back('nxkit'), es.state('nxkit')['active'], es.state('nxkit')['previous']), ('0.18.4', '0.18.3', '0.18.4'))

    def test_the_newest_release_is_the_highest_number_that_can_be_installed(self):   # GitHub's list is by date
        self.stand_in(); self.signed('9.9.8')
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        self.signed('9.9.9')
        self.listing('d2r-metal', '9.8.1', '9.9.9', '9.9.8')   # a fix of the older line came out last
        s = es.SOURCES['d2r-metal']
        self.assertEqual(es.latest_version(s), '9.9.9')
        path = f'/api/repos/{s["repo"]}/releases?per_page=100'
        rels = [{'tag_name': 'v10.0.0', 'assets': [{'name': 'windows.zip'}]}, *json.loads(self.srv.files[path][0])]   # one without the Mac's files, or still being uploaded
        self.srv.put(path, json.dumps(rels).encode())
        self.assertEqual((es.latest_version(s), es.latest_version(s, installable=False)), ('9.9.9', '10.0.0'))
        self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 0)
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.9')

    def test_an_older_upstream_is_not_called_newer(self):
        self.pin('9.9.8'); self.install('bowshot'); self.listing('bowshot', '9.8.1')   # the pinned release was withdrawn
        self.assertEqual(json.loads(run('engines', 'updates', '--json')[1])['engines'][0]['key'], 'up-to-date')

    def test_a_stop_ends_update_all(self):   # not only the engine it came at: the next one is not downloaded
        self.stand_in(); self.pin('9.9.8'); self.install('bowshot'); self.signed('9.9.8'); self.install('d2r-metal', '--version', '9.9.8')
        asked = []
        with mock.patch.object(self.eu, 'update', side_effect=lambda eid, ev, **kw: (asked.append(eid), (143, None))[1]): code = run('engines', 'update', '--all')[0]
        self.assertEqual((code, asked), (143, ['bowshot']))
        asked.clear()
        with mock.patch.object(self.eu, 'update', side_effect=lambda eid, ev, **kw: (asked.append(eid), (_ for _ in ()).throw(KeyboardInterrupt))[1]): code = run('engines', 'update', '--all')[0]
        self.assertEqual((code, asked), (130, ['bowshot']))

    def test_with_progress_json_every_line_is_an_event(self):
        self.pin('9.9.8'); self.install('bowshot'); self.pin('9.9.9'); self.listing('bowshot', '9.9.9')
        for want, code in (('updates.updated', 0), ('updates.already_current', 0), ('updates.newer_not_verified', 1)):
            with self.subTest(want=want):
                got, out, _ = run('engines', 'update', 'bowshot', '--progress', 'json')
                last = [json.loads(x) for x in out.splitlines()][-1]   # each parses
                self.assertEqual((got, last['ev'], last['msg_i18n']['code'], last['msg'].startswith('[RED] ')), (code, 'say', want, code == 1))
            if want == 'updates.already_current': self.listing('bowshot', '9.9.10')

    def test_an_update_that_fails_its_check_leaves_the_hold_and_the_previous_version(self):
        self.stand_in()
        for v in ('9.9.6', '9.9.7', '9.9.8'): self.signed(v); self.assertEqual(self.install('d2r-metal', '--version', v)[0], 0)
        self.assertEqual(run('engines', 'rollback', 'd2r-metal')[0], 0)
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')
        before = {k: self.state('d2r-metal')[k] for k in ('active', 'previous', 'held_back')}
        self.assertEqual(before, {'active': '9.9.7', 'previous': '9.9.8', 'held_back': '9.9.8'})
        with mock.patch.object(es, 'probe_checked', return_value=(False, 'broken')): self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 1)
        self.assertEqual({k: self.state('d2r-metal')[k] for k in before}, before)   # else the daily look would install it again tomorrow
        self.assertNotIn('9.9.9', self.state('d2r-metal')['versions'])

    def row(self, *extra): return json.loads(run('engines', 'updates', '--json', *extra)[1])['engines'][0]

    def held_after_a_failure(self, engine, version):   # the row says why, --all leaves it without a download, and nothing changed
        row = self.row()
        self.assertEqual((row['target'], row['updatable'], row['hold_i18n']['code']), (version, True, 'updates.failed_hold'))
        with mock.patch.object(ea, 'install_with_events', side_effect=AssertionError('installed again')): code, out, err = run('engines', 'update', '--all')
        self.assertEqual(code, 0, out + err)
        self.assertIn(f'{version} did not pass its check', out + err)
        self.assertEqual(self.state(engine)['active'], '9.9.8')

    def test_a_version_that_fails_its_check_is_not_tried_again_until_a_newer_one(self):
        self.stand_in(); self.signed('9.9.8')
        es.SOURCES['d2r-metal'].pop('game_needs')   # no game version holds it
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')
        with mock.patch.object(es, 'probe_checked', return_value=(False, 'broken')): self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 1)
        self.held_after_a_failure('d2r-metal', '9.9.9')
        self.signed('9.9.10'); self.listing('d2r-metal', '9.9.10', '9.9.9', '9.9.8')
        row = self.row('--refresh')
        self.assertEqual((row['target'], 'hold' in row), ('9.9.10', False))   # another version: tried once by itself
        self.assertEqual(run('engines', 'update', '--all')[0], 0)
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.10')
        self.assertIsNone(self.eu.cached('failed').get('d2r-metal'))

    def test_a_click_tries_a_version_that_failed_again(self):
        self.stand_in(); self.signed('9.9.8')
        es.SOURCES['d2r-metal'].pop('game_needs')   # no game version holds it
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')
        with mock.patch.object(es, 'probe_checked', return_value=(False, 'broken')): self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 1)
        self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 0)
        self.assertEqual(self.state('d2r-metal')['active'], '9.9.9')
        self.assertIsNone(self.eu.cached('failed').get('d2r-metal'))

    def test_only_a_version_whose_files_are_wrong_is_held_not_a_download_that_failed(self):
        self.stand_in(); self.signed('9.9.8')
        es.SOURCES['d2r-metal'].pop('game_needs')   # no game version holds it
        self.assertEqual(self.install('d2r-metal', '--version', '9.9.8')[0], 0)
        self.signed('9.9.9'); self.listing('d2r-metal', '9.9.9', '9.9.8')
        for key in ('download', 'macos', 'git'):
            with mock.patch.object(es, 'fetch', side_effect=es.EngineError(key, 'no')): self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 1)
            self.assertNotIn('hold', self.row(), key)
        with mock.patch.object(es, 'fetch', side_effect=OSError(28, 'No space left on device')): self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 1)
        self.assertNotIn('hold', self.row())
        with mock.patch.object(es, 'verify', side_effect=es.EngineError('signature', 'changed')): self.assertEqual(run('engines', 'update', 'd2r-metal')[0], 1)
        self.held_after_a_failure('d2r-metal', '9.9.9')

    def test_an_uninstall_cut_short_names_no_version_that_is_gone(self):
        self.stand_in()
        for v in ('9.9.7', '9.9.8'): self.signed(v); self.assertEqual(self.install('d2r-metal', '--version', v)[0], 0)
        with mock.patch.object(es.shutil, 'rmtree', side_effect=KeyboardInterrupt), self.assertRaises(KeyboardInterrupt): es.uninstall('d2r-metal', '9.9.8')   # while the files are deleted
        self.assertEqual((es.installed('d2r-metal')[0], list(self.state('d2r-metal')['versions'])), ('9.9.7', ['9.9.7']))
        with mock.patch.object(es.os, 'rename', side_effect=PermissionError(1, 'Operation not permitted')): code, _, err = run('engines', 'uninstall', 'd2r-metal')
        self.assertEqual(code, 1); self.assertIn('nothing was removed', err)   # said, not a traceback
        self.assertEqual(es.installed('d2r-metal')[0], '9.9.7')

    def test_a_removal_of_the_version_rolled_back_to_ends_the_hold(self):
        self.stand_in()
        for v in ('9.9.7', '9.9.8'): self.signed(v); self.assertEqual(self.install('d2r-metal', '--version', v)[0], 0)
        self.assertEqual(run('engines', 'rollback', 'd2r-metal')[0], 0)
        self.assertEqual(run('engines', 'uninstall', 'd2r-metal', '--version', '9.9.7')[0], 0)
        self.assertEqual((self.state('d2r-metal')['active'], self.state('d2r-metal')['held_back']), ('9.9.8', None))   # it runs the version it was rolled back from

    def test_the_folder_and_the_state_change_under_one_lock(self):   # an uninstall between them left state.json naming a version whose folder was gone
        self.pin('9.9.8')
        real = es.swap_in
        def swap(*a):
            with self.assertRaises(BlockingIOError), ea.locked(ea.engines_home() / '.records.lock', wait=False): pass
            real(*a)
        with mock.patch.object(es, 'swap_in', side_effect=swap) as did: self.assertEqual(self.install('bowshot')[0], 0)
        self.assertTrue(did.called)

    def test_an_answer_from_the_future_is_asked_again(self):   # the Mac's clock was set back
        self.pin('9.9.8'); self.install('bowshot'); self.listing('bowshot', '9.9.8')
        ea.write_json(self.eu.cache_file(), {'schema': 1, 'engines': {'bowshot': {'version': '9.9.8', 'error': None, 'detail': None, 'at': time.time() + 10 ** 7}}})
        self.assertFalse(json.loads(run('engines', 'updates', '--json')[1])['engines'][0]['cached'])

    def test_the_version_order_and_the_commit_rule(self):
        self.assertTrue(self.eu.newer('0.10.0', '0.9.0'))
        self.assertTrue(self.eu.newer('1.0.0', '1.0.0-beta'))
        self.assertFalse(self.eu.newer('1.0.0-beta', '1.0.0'))
        self.assertFalse(self.eu.newer('2', 'x'))
        pinned = es.SOURCES['nxnative']['revision']
        up = {'version': pinned, 'error': None}
        hand = 'a' * 40
        with mock.patch.object(self.eu, 'commit_newer', side_effect=lambda eid, want, have: want == hand):   # the install is newer than the pin: kept
            _, key, text = self.eu.plan('nxnative', hand[:12], up, {'revision': hand})
            self.assertEqual(key, 'kept'); self.assertIn('is newer than', text)
        with mock.patch.object(self.eu, 'commit_newer', return_value=False):   # neither is newer: kept, and not called newer
            _, key, text = self.eu.plan('nxnative', hand[:12], up, {'revision': hand})
            self.assertEqual(key, 'kept'); self.assertIn('different lines', text)
        with mock.patch.object(self.eu, 'commit_newer', return_value=True):    # the pin is newer: moved to it
            self.assertEqual(self.eu.plan('nxnative', hand[:12], up, {'revision': hand})[:2], (pinned, 'update'))
        with mock.patch.object(self.eu, 'commit_newer', return_value=None):    # not known: said, not guessed
            self.assertEqual(self.eu.plan('nxnative', hand[:12], up, {'revision': hand})[1], 'unknown')


if __name__ == '__main__':
    unittest.main()
