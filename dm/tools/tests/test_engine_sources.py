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
import subprocess
import sys
import tempfile
import threading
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


class Server:   # a local HTTP server: path -> (bytes, how) with how 'ok', 'cut' (half the body, then the connection closes) or 404 for a path it lacks
    def __init__(self):
        self.files, self.requests = {}, []
        files, requests = self.files, self.requests

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a): pass

            def do_GET(self):
                requests.append(self.path)
                data, how = files.get(self.path, (None, None))
                if data is None: self.send_error(404); return
                self.send_response(200)
                self.send_header('Content-Length', str(len(data)))
                self.end_headers()
                self.wfile.write(data[:len(data) // 2] if how == 'cut' else data)
                if how == 'cut': self.wfile.flush(); self.close_connection = True

        self.httpd = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
        self.base = f'http://127.0.0.1:{self.httpd.server_address[1]}'
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def put(self, path, data, how='ok'): self.files[path] = (data, how)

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
        env = {k: v for k, v in os.environ.items() if not k.startswith(('AETHERNX_', 'FAKE_'))}
        env.update(HOME=str(self.home), AETHERNX_ENGINES=str(self.root / 'engines'))
        for p in (mock.patch.dict(os.environ, env, clear=True), mock.patch.object(es, 'GITHUB', self.srv.base), mock.patch.object(es, 'API', self.srv.base + '/api'),
                  mock.patch.object(es, 'SCHEMES', ('https', 'http')), mock.patch.object(es, 'HOSTS', es.HOSTS | {'127.0.0.1'}),
                  mock.patch.object(ea, 'apple_silicon', return_value=True), mock.patch.object(ea, 'this_macos', return_value=(27, 2, 1)),
                  mock.patch.dict(es.SOURCES, {k: dict(v) for k, v in es.SOURCES.items()})):
            p.start(); self.addCleanup(p.stop)

    def release(self, engine, version, files):   # files: {asset name: bytes} served at the engine's release URL
        tag = es.fmt(es.SOURCES[engine], version, 'tag')
        for name, data in files.items(): self.srv.put(f'/{es.SOURCES[engine]["repo"]}/releases/download/{tag}/{name}', data)

    def sha_release(self, engine='bowshot', version='9.9.9', tamper=False, pin=True, sums_digest=None):
        """A release of a SHA-256 checked engine: its ZIP (an app holding the Bowshot build script) and checksum file, and its digest pinned in the source"""
        s = es.SOURCES[engine]
        src = self.root / f'src-{engine}-{version}'; src.mkdir()
        app = make_app(src, 'Bowshot ' + version)
        (app / 'Contents/Resources/engine/scripts').mkdir(parents=True)
        (app / 'Contents/Resources/engine/scripts/bowshot_build.sh').write_text('echo "Usage: bowshot_build.sh --build <game-folder>"\nexit 2\n')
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
        if link: os.symlink(link, work / 'scripts/link')
        env = {**os.environ, **GIT_ENV}
        for cmd in (['git', 'init', '-q'], ['git', 'add', '-A'], ['git', 'commit', '-q', '-m', 'test']): subprocess.run(cmd, cwd=work, env=env, check=True)
        sha_ = subprocess.run(['git', 'rev-parse', 'HEAD'], cwd=work, env=env, capture_output=True, text=True, check=True).stdout.strip()
        bare = self.remotes / f'{repo}.git'
        bare.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['git', 'clone', '-q', '--bare', str(work), str(bare)], env=env, check=True)
        subprocess.run(['git', 'config', 'uploadpack.allowAnySHA1InWant', 'true'], cwd=bare, env=env, check=True)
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


if __name__ == '__main__':
    unittest.main()
