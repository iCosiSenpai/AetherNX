"""The engine adapters of the aethernx tool (scripts/engine_adapters.py, docs/engines.md) on synthetic folders: no game files, keys, network or real engine.
Ed25519 against RFC 8032's test vectors. nxkit releases made here, with fake nxb and nxkit-host programs written by the test and SHA256SUMS signed by a test key that
only these tests trust: a good release installs (staged, then renamed in) and verifies again in place; a changed byte in either program or the ZIP, a manifest of
format 2, another arch, a macos_min above this macOS, a version from 0.9.3 to 0.10.0 (GPL), a bad or missing signature and a ZIP with more in it are each refused
with their own reason. build --engine nxkit: the exact argument array for game packages (-k, --title-id) and for a NUP (--nup, no -k), NXB_NXKIT_HOST in the
verified folder, the prod.keys path in no event, plan or log; an output that is a HorizonNative app, or an nxkit app not recorded, is refused before nxb starts; the
stream passes stage, step, progress and stage_end with their unknown fields, turns a say of severity error into [RED], keeps unknown events and adds a game event;
exit codes 1, 2, 3, 4, 6, 130 and others come back with their meaning; a SIGTERM, SIGINT or SIGHUP is forwarded to nxb's process group (SIGKILL for what is left
of it), the exit is 143, 130 or 129 and no <out>.partial survives; the app is checked and recorded. The scan's capabilities: generation from the profile index or
the title ID, HorizonNative's Switch 2 games Mac only, nxkit Mac only and never from a dump folder, a variant only for its allowlisted title and main build. The
registry: every record complete, evidence levels from the five, detected installs found by their paths with nothing written."""
import base64
import contextlib
import hashlib
import importlib
import io
import json
import os
import plistlib
import shutil
import signal
import struct
import subprocess
import sys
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
ea = importlib.import_module('engine_adapters')

TEST_SEED = hashlib.sha256(b'aethernx engine adapter tests: a key no release is signed with').digest()
TEST_KEY = ea.ed25519_public_key(TEST_SEED)
OTHER_SEED = hashlib.sha256(b'a key the tests do not trust').digest()
SHEBANG = sys.executable if ' ' not in sys.executable else '/usr/bin/env python3'
TID = '0100ABCD12340000'

FAKE_NXB = '''#!%s
# A stand-in for nxkit's nxb, written by test_engine_adapters.py: FAKE_NXB picks what it does, FAKE_NXB_LOG gets its arguments, FAKE_NXB_READY its process ID
import json, os, plistlib, shutil, signal, sys, time
from pathlib import Path
args = sys.argv[1:]
if os.environ.get('FAKE_NXB_LOG'): Path(os.environ['FAKE_NXB_LOG']).write_text(json.dumps({'argv': sys.argv, 'host': os.environ.get('NXB_NXKIT_HOST'), 'cwd': os.getcwd()}))
mode = os.environ.get('FAKE_NXB', 'ok')
if mode.startswith('straggler-'):   # a process of its group left running, which ignores SIGTERM: holding the output (stop) or not (exit, after a good build)
    import subprocess
    c = subprocess.Popen(['/bin/sh', '-c', "trap '' TERM INT HUP; exec sleep 60"], stdout=None if mode == 'straggler-stop' else subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    Path(os.environ['FAKE_NXB_CHILD']).write_text(str(c.pid))
    mode = 'trap' if mode == 'straggler-stop' else 'ok'
out = Path(args[args.index('-o') + 1])
partial = out.with_name(out.name + '.partial')
keys = args[args.index('-k') + 1] if '-k' in args else ''
def ev(**e):
    e['t'] = round(time.time(), 3)
    print(json.dumps(e), flush=True)
print('nxb: reading the packages', file=sys.stderr, flush=True)
if mode == 'args':
    ev(ev='say', msg='nxb: error: unknown option --bogus', code='NXB1007', severity='error'); sys.exit(2)
ev(ev='stage', k=1, n=2, name='extract', step='', code='NXB1001', severity='info')
if mode == 'ok':
    ev(ev='progress', k=1, name='extract', step='', done=None, total=None, unit='', est=False, note='', frac=None, eta=None, elapsed=0.0, code='NXB1003', severity='debug')
    ev(ev='stage_end', k=1, name='extract', ok=True, summary='3 files', elapsed=0.1, code='NXB1002', severity='info')
    ev(ev='stage', k=2, n=3, name='shaders', step='', code='NXB1001', severity='info')
    ev(ev='step', k=2, name='shaders', step='translating', code='NXB1004', severity='info')
    ev(ev='say', msg='nxb: error: one shader did not translate', code='NXB1007', severity='error')
    ev(ev='say', msg='[RED] already marked', code='NXB1007', severity='error')
    ev(ev='say', msg='read keys from ' + keys, code='NXB1006', severity='info')
    ev(ev='hint', what='an event AetherNX does not know', code='NXB2001', severity='info')
    print('not an event at all', flush=True)
    ev(ev='stage_end', k=2, name='shaders', ok=True, summary='done', elapsed=0.1, extra_field=1, code='NXB1002', severity='info')
    (partial / 'Contents/MacOS').mkdir(parents=True)
    shutil.copyfile(os.environ['NXB_NXKIT_HOST'], partial / 'Contents/MacOS/nxkit-host')
    (partial / 'Contents/Resources/nxkit').mkdir(parents=True)
    tid = args[args.index('--title-id') + 1]
    (partial / 'Contents/Resources/nxkit/launcher.json').write_text(json.dumps({'schema': 1, 'game': tid, 'settings': [], 'build': {'profile': 'title', 'engine': 'test',
        'graphics': 'nvn', 'nxkit_version': '0.0.0-test', 'evidence': []}}))
    with open(partial / 'Contents/Info.plist', 'wb') as f: plistlib.dump({'CFBundleIdentifier': 'org.nxkit.test.' + tid.lower(), 'CFBundleShortVersionString': '1.2.3'}, f)
    if out.exists(): shutil.rmtree(out)
    os.rename(partial, out)
    sys.exit(0)
if mode == 'noapp': sys.exit(0)
if mode.startswith('fail:'):
    partial.mkdir(parents=True, exist_ok=True)
    ev(ev='stage_end', k=1, name='extract', ok=False, summary='failed', elapsed=0.1, code='NXB1002', severity='error')
    ev(ev='say', msg='nxb: error: the build could not go on', code='NXB1007', severity='error')
    sys.exit(int(mode[5:]))
partial.mkdir(parents=True, exist_ok=True)
def stop(signum, frame):
    ev(ev='stage_end', k=1, name='extract', ok=False, summary='interrupted', elapsed=0.1, code='NXB1002', severity='error')
    sys.exit(130)
if mode == 'trap':
    signal.signal(signal.SIGTERM, stop); signal.signal(signal.SIGINT, stop)
elif mode == 'ignore-int':
    signal.signal(signal.SIGINT, signal.SIG_IGN)
elif mode == 'ignore-all':
    signal.signal(signal.SIGINT, signal.SIG_IGN); signal.signal(signal.SIGTERM, signal.SIG_IGN)
Path(os.environ['FAKE_NXB_READY']).write_text(str(os.getpid()))
parent, end = os.getppid(), time.monotonic() + 120   # a stand-in ends with the test that started it: when that is killed, launchd becomes its parent
while os.getppid() == parent and time.monotonic() < end: time.sleep(0.05)
sys.exit(1)
''' % SHEBANG
FAKE_HOST = '#!/bin/sh\n# A stand-in for nxkit-host, written by test_engine_adapters.py\nexit 0\n'


def sha(b): return hashlib.sha256(b).hexdigest()


def running(pid):   # whether pid is a live process (a zombie is not)
    stat = subprocess.run(['ps', '-o', 'stat=', '-p', str(pid)], capture_output=True, text=True).stdout.strip()
    return bool(stat) and not stat.startswith('Z')


def kill_if_running(pid):
    with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(pid, signal.SIGKILL)


def kill_group(pid):   # a stand-in started in a group of its own (its leader is pid): the group and whatever it started, whatever a test left of them
    with contextlib.suppress(ProcessLookupError, PermissionError): os.killpg(pid, signal.SIGKILL)
    kill_if_running(pid)


def make_release(where, version='0.0.0-test', manifest=None, form='zip', tamper=None, seed=TEST_SEED, extra=None, link=False, sign=True):
    """A release folder as nxkit publishes one: nxb-v<version>-macos-arm64.zip (or that folder unpacked, form='dir'), SHA256SUMS listing the ZIP and the files in it,
    SHA256SUMS.sig. manifest: fields that replace the true ones; tamper: a file name whose first byte changes after SHA256SUMS is written; extra: one more file in the
    ZIP; link: a link in the ZIP"""
    where.mkdir(parents=True, exist_ok=True)
    root = f'nxb-v{version}-macos-arm64'
    files = {'nxb': FAKE_NXB.encode(), 'nxkit-host': FAKE_HOST.encode(), 'LICENSE': b'MIT License (test)\n', 'THIRD_PARTY.md': b'# Third party (test)\n'}
    man = {'format': 1, 'version': version, 'platform': 'macos', 'arch': 'arm64', 'macos_min': '26.0', 'files': {'nxb': sha(files['nxb']), 'nxkit-host': sha(files['nxkit-host'])}}
    man.update(manifest or {})
    files['MANIFEST.json'] = json.dumps(man, indent=2).encode()
    sums = ''.join(f'{sha(files[n])}  {root}/{n}\n' for n in ('nxb', 'nxkit-host', 'MANIFEST.json'))
    if tamper in files: files[tamper] = bytes([files[tamper][0] ^ 1]) + files[tamper][1:]
    if form == 'zip':
        z = where / f'{root}.zip'
        def write(zf):
            for n, data in files.items():
                info = zipfile.ZipInfo(f'{root}/{n}'); info.external_attr = (0o100755 if n in ('nxb', 'nxkit-host') else 0o100644) << 16
                zf.writestr(info, data)
            if extra: zf.writestr(f'{root}/{extra}', b'more')
            if link:
                info = zipfile.ZipInfo(f'{root}/link'); info.external_attr = 0o120777 << 16
                zf.writestr(info, b'nxb')
        with zipfile.ZipFile(z, 'w') as zf: write(zf)
        sums = f'{sha(z.read_bytes())}  {root}.zip\n' + sums
        if tamper == 'zip': z.write_bytes(z.read_bytes()[:-1] + bytes([z.read_bytes()[-1] ^ 1]))
    else:
        d = where / root
        d.mkdir()
        for n, data in files.items(): (d / n).write_bytes(data); os.chmod(d / n, 0o755 if n in ('nxb', 'nxkit-host') else 0o644)
    (where / 'SHA256SUMS').write_text(sums)
    if sign: (where / 'SHA256SUMS.sig').write_text(base64.b64encode(ea.ed25519_sign(seed, sums.encode())).decode() + '\n')
    return where


def nsp(path):   # a PFS0 header with no entries: the scan takes the title ID from the [title ID] in the name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b'PFS0' + struct.pack('<II', 0, 0) + os.urandom(68))


def npdm(tid):   # main.npdm with only its ACI0 program ID (as test_nsp_dump.py makes it)
    d = bytearray(0x100)
    d[:4] = b'META'
    struct.pack_into('<II', d, 0x70, 0x80, 0x20)
    d[0x80:0x84] = b'ACI0'
    struct.pack_into('<Q', d, 0x90, tid)
    return bytes(d)


def dump_version(folder, tid, build_id):   # base/ or updates/<version>/ of a dump: exefs/main (an NSO header naming its build), exefs/main.npdm, romfs/
    (folder / 'exefs').mkdir(parents=True); (folder / 'romfs').mkdir()
    (folder / 'exefs/main').write_bytes(b'NSO0' + bytes(0x3C) + bytes.fromhex(build_id) + bytes(16) + bytes(0x90))
    (folder / 'exefs/main.npdm').write_bytes(npdm(int(tid, 16)))
    (folder / 'romfs/data.bin').write_bytes(b'x')


def run(*argv):   # (exit code, stdout, stderr) of the tool, in this process
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err): code = cli.main([str(a) for a in argv])
    return code, out.getvalue(), err.getvalue()


def events(text): return [json.loads(line) for line in text.splitlines() if line.strip()]


class Base(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.home = self.root / 'home'; self.home.mkdir()
        env = {k: v for k, v in os.environ.items() if k not in ('AETHERNX_BUILDS', 'AETHERNX_KEYS', 'AETHERNX_LIBRARY', 'FAKE_NXB', 'FAKE_NXB_LOG', 'FAKE_NXB_READY')}
        env['HOME'] = str(self.home)
        for p in (mock.patch.dict(os.environ, env, clear=True), mock.patch.object(ea, 'NXKIT_RELEASE_KEYS', (TEST_KEY,)),
                  mock.patch.object(ea, 'apple_silicon', return_value=True), mock.patch.object(ea, 'this_macos', return_value=(27, 2, 1)),
                  mock.patch.object(ea, 'metal_toolchain', return_value=True)):
            p.start(); self.addCleanup(p.stop)

    def install(self, version='0.0.0-test', **kw):
        code, out, err = run('engines', 'install', 'nxkit', make_release(self.root / f'dl-{version}', version, **kw), '--progress', 'json')
        self.assertEqual(code, 0, out + err)
        return ea.nxkit_root() / version

    def refused(self, release):   # the key of the refusal of a release, checked before installing (engines verify nxkit <release> --json)
        code, out, _ = run('engines', 'verify', 'nxkit', release, '--json')
        d = json.loads(out)
        self.assertEqual((code, d['ok']), (1, False))
        return next(c['key'] for c in d['checks'] if not c['ok'])


class Ed25519(unittest.TestCase):
    # RFC 8032, section 7.1: TEST 1, 2, 3 and TEST SHA(abc) (secret key, public key, message, signature)
    VECTORS = [
        ('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60', 'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a', '',
         'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b'),
        ('4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb', '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c', '72',
         '92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00'),
        ('c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7', 'fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025', 'af82',
         '6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a'),
        ('833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42', 'ec172b93ad5e563bf4932c70e1245034c35467ef2efd4d64ebf819683467e2bf',
         'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f',
         'dc2a4459e7369633a52b1bf277839a00201009a3efbf3ecb69bea2186c26b58909351fc9ac90b3ecfdfbc7c66431e0303dca179c138ac17ad9bef1177331a704'),
    ]

    def test_rfc_8032_vectors(self):
        for sk, pk, msg, sig in ([bytes.fromhex(x) for x in v] for v in self.VECTORS):
            self.assertEqual(ea.ed25519_public_key(sk), pk)
            self.assertEqual(ea.ed25519_sign(sk, msg), sig)
            self.assertTrue(ea.ed25519_verify(pk, msg, sig))

    def test_what_does_not_verify(self):
        sk, pk, msg, sig = (bytes.fromhex(x) for x in self.VECTORS[2])
        self.assertFalse(ea.ed25519_verify(pk, msg + b'\0', sig))   # another message
        for i in (0, 31, 32, 63):   # a changed byte of R or of S
            bad = bytearray(sig); bad[i] ^= 0x40
            self.assertFalse(ea.ed25519_verify(pk, msg, bytes(bad)))
        s = int.from_bytes(sig[32:], 'little') + ea._L   # the same S plus the group order: not canonical, refused (section 5.1.7)
        self.assertFalse(ea.ed25519_verify(pk, msg, sig[:32] + s.to_bytes(32, 'little')))
        self.assertFalse(ea.ed25519_verify((2 ** 255 - 1).to_bytes(32, 'little'), msg, sig))   # a key whose y is not below p
        self.assertFalse(ea.ed25519_verify(pk[:31], msg, sig)); self.assertFalse(ea.ed25519_verify(pk, msg, sig[:63]))
        self.assertFalse(ea.ed25519_verify(ea.ed25519_public_key(OTHER_SEED), msg, sig))

    def test_the_pinned_release_key_is_a_point(self):   # release-signing.pub of v0lumehi/nxkit at 967d6854
        self.assertEqual([len(k) for k in ea.NXKIT_RELEASE_KEYS], [32])
        self.assertIsNotNone(ea._decode(ea.NXKIT_RELEASE_KEYS[0]))


class Verification(Base):   # §2.7 case 1
    def test_a_good_release_installs_and_verifies_again(self):
        folder = self.install()
        self.assertEqual(sorted(p.name for p in folder.iterdir()), sorted([*ea.RELEASE_FILES, 'SHA256SUMS', 'SHA256SUMS.sig']))
        self.assertTrue(os.access(folder / 'nxb', os.X_OK) and os.access(folder / 'nxkit-host', os.X_OK))
        self.assertEqual([p.name for p in ea.nxkit_root().iterdir() if p.name.startswith('.')], [])   # no staging folder left
        st = json.loads((ea.nxkit_root() / 'state.json').read_text())
        self.assertEqual((st['active'], st['previous'], st['versions']['0.0.0-test']['key']), ('0.0.0-test', None, ea.key_id(TEST_KEY)))
        code, out, _ = run('engines', 'verify', 'nxkit', '--json')
        d = json.loads(out)
        self.assertEqual((code, d['schema'], d['ok'], d['version'], d['folder']), (0, 1, True, '0.0.0-test', str(folder)))
        self.assertEqual([c['key'] for c in d['checks']], ['signature', 'license', 'checksums', 'manifest', 'apple-silicon', 'macos', 'metal-toolchain'])
        rec = next(r for r in json.loads(run('engines', '--json')[1])['engines'] if r['id'] == 'nxkit')
        self.assertEqual((rec['status'], rec['installed']['active']), ('installed', '0.0.0-test'))

    def test_install_events_and_a_second_version(self):
        code, out, _ = run('engines', 'install', 'nxkit', make_release(self.root / 'dl', '1.0.0'), '--progress', 'json')
        evs = events(out)
        self.assertEqual(code, 0)
        self.assertEqual([(e['ev'], e.get('k'), e.get('n')) for e in evs if e['ev'] in ('stage', 'stage_end')],
                         [('stage', 1, 2), ('stage_end', 1, None), ('stage', 2, 2), ('stage_end', 2, None)])
        self.assertEqual([e['step'] for e in evs if e['ev'] == 'step'], ['signature', 'checksums', 'manifest'])
        self.assertIn('quarantine', evs[-1]['msg'])
        self.install('1.1.0', form='dir')   # the unpacked folder works as the ZIP does
        st = ea.nxkit_state()
        self.assertEqual((st['active'], st['previous'], sorted(st['versions'])), ('1.1.0', '1.0.0', ['1.0.0', '1.1.0']))
        self.install('1.1.0')   # the same version again: replaced whole
        self.assertEqual(ea.nxkit_state()['previous'], '1.0.0')

    def test_each_refusal_has_its_reason(self):
        cases = {
            'hash': [dict(form='dir', tamper='nxb'), dict(form='dir', tamper='nxkit-host'), dict(tamper='zip')],
            'manifest-format': [dict(manifest={'format': 2})],
            'arch': [dict(manifest={'arch': 'x86_64'})],
            'platform': [dict(manifest={'platform': 'linux'})],
            'macos': [dict(manifest={'macos_min': '28.0'})],
            'manifest-hash': [dict(manifest={'files': {'nxb': '0' * 64, 'nxkit-host': '0' * 64}})],
            'signature': [dict(seed=OTHER_SEED), dict(sign=False)],
            'layout': [dict(extra='README'), dict(link=True)],
        }
        n = 0
        for key, variants in cases.items():
            for kw in variants:
                n += 1
                with self.subTest(key=key, **{k: str(v) for k, v in kw.items()}):
                    self.assertEqual(self.refused(make_release(self.root / f'r{n}', **kw)), key)
        for version in ('0.9.3', '0.9.9', '0.10.0'):   # GPL-3.0-only
            self.assertEqual(self.refused(make_release(self.root / f'gpl-{version}', version)), 'license')
        for version in ('0.9.2', '0.10.1'):
            code, out, _ = run('engines', 'verify', 'nxkit', make_release(self.root / f'mit-{version}', version), '--json')
            self.assertEqual((code, json.loads(out)['ok']), (0, True))
        sig = self.root / 'r1' / 'SHA256SUMS.sig'
        sig.write_text('not base64 at all!')
        self.assertEqual(self.refused(self.root / 'r1'), 'signature')
        with mock.patch.object(ea, 'apple_silicon', return_value=False):
            self.assertEqual(self.refused(make_release(self.root / 'intel')), 'apple-silicon')

    def test_a_refused_install_changes_nothing(self):
        code, out, err = run('engines', 'install', 'nxkit', make_release(self.root / 'bad', tamper='zip'), '--progress', 'json')
        self.assertEqual(code, 1)
        self.assertTrue(events(out)[-1]['msg'].startswith('[RED] ') and 'SHA256SUMS' in events(out)[-1]['msg'])
        self.assertIn('aethernx: ', err)
        self.assertEqual(list(ea.nxkit_root().iterdir()), [])
        self.assertEqual(ea.nxkit_state()['active'], None)

    def test_an_installed_pair_changed_afterwards_does_not_verify(self):
        folder = self.install()
        (folder / 'nxkit-host').write_text(FAKE_HOST + '# changed\n')
        code, out, _ = run('engines', 'verify', 'nxkit', '--json')
        d = json.loads(out)
        self.assertEqual((code, d['ok'], [c['key'] for c in d['checks'] if not c['ok']]), (1, False, ['hash']))


class Build(Base):
    def setUp(self):
        super().setUp()
        self.nxkit = self.install()
        self.game = self.root / 'lib' / 'Starfall'
        nsp(self.game / f'Starfall [{TID}][v0].nsp')
        self.keys = self.root / 'SECRETKEYSPATH' / 'prod.keys'
        self.keys.parent.mkdir(); self.keys.write_text('not real keys\n')
        self.argv_log = self.root / 'nxb-args.json'
        self.ready = self.root / 'nxb-ready'
        os.environ.update(FAKE_NXB_LOG=str(self.argv_log), FAKE_NXB_READY=str(self.ready))
        self.out = self.game / 'Starfall (nxkit).app'

    def build(self, *extra, mode='ok'):
        os.environ['FAKE_NXB'] = mode
        return run('build', self.game, '--engine', 'nxkit', '-k', self.keys, '--progress', 'json', *extra)

    def test_the_argument_array(self):   # §2.7 case 2
        code, out, err = self.build()
        self.assertEqual(code, 0, out + err)
        rec = json.loads(self.argv_log.read_text())
        work = self.game / f'{TID}_nxkit'
        self.assertEqual(rec['argv'][1:], ['build', str(self.game), '-k', str(self.keys), '--platform', 'mac', '-o', str(self.out), '--work-dir', str(work),
                                           '--progress', 'json', '--title-id', TID])
        self.assertEqual((Path(rec['argv'][0]), rec['host'], rec['cwd']), (self.nxkit / 'nxb', str(self.nxkit / 'nxkit-host'), str(work)))
        for text in (out, err, (work / 'logs' / 'nxb.log').read_text()):   # the keys' path is in no event and no log aethernx writes
            self.assertNotIn('SECRETKEYSPATH', text)
        self.assertIn('read keys from <prod.keys>', out)
        code, out, _ = self.build('--plan', '--aoc', 'dlc.nsp', '--threads', '4', '--allow-damaged')
        plan = json.loads(out)
        self.assertEqual(code, 0)
        self.assertEqual(plan['argv'][3:5], ['-k', '<prod.keys>'])
        self.assertEqual(plan['argv'][-5:], ['--aoc', str(Path('dlc.nsp').absolute()), '--threads', '4', '--allow-damaged'])
        self.assertEqual(plan['env'], {'NXB_NXKIT_HOST': str(self.nxkit / 'nxkit-host')})

    def test_a_nup_has_no_keys_and_a_dump_folder_is_refused(self):
        opts = ea.nxkit_options([])
        nup = self.root / 'lib' / 'Kart' / 'Kart.nup'
        game = {'kind': 'dump', 'title_id': '0400C3F00006E000', 'name': 'Mario Kart World', 'folder': str(nup.parent), 'container': {'path': str(nup)}}
        plan = ea.nxkit_plan(game, nup.parent, self.keys, opts, self.nxkit)
        self.assertEqual(plan['argv'][1:], ['build', str(nup.parent), '--nup', str(nup), '--platform', 'mac', '-o', str(nup.parent / 'Mario Kart World (nxkit).app'),
                                            '--work-dir', str(nup.parent / '0400C3F00006E000_nxkit'), '--progress', 'json', '--title-id', '0400C3F00006E000'])
        with self.assertRaises(ea.EngineError) as e:
            ea.nxkit_plan(dict(game, container=None), nup.parent, None, opts, self.nxkit)
        self.assertEqual(e.exception.key, 'input')
        with self.assertRaises(ea.EngineError) as e:
            ea.nxkit_plan({'kind': 'packages', 'title_id': TID, 'name': 'Starfall', 'folder': str(self.game)}, self.game, None, opts, self.nxkit)
        self.assertEqual(e.exception.key, 'keys')

    def test_the_builds_folder_holds_the_app_and_work_folder(self):
        os.environ['AETHERNX_BUILDS'] = str(self.root / 'Builds')
        code, out, _ = self.build('--plan')
        plan = json.loads(out)
        self.assertEqual((code, plan['out'], plan['work_dir']), (0, str(self.root / 'Builds/Starfall/Starfall (nxkit).app'), str(self.root / f'Builds/Starfall/{TID}_nxkit')))

    def test_an_output_that_is_not_a_recorded_nxkit_app_is_refused(self):   # §2.7 case 3
        hn = self.game / 'Starfall.app'
        (hn / 'Contents/MacOS').mkdir(parents=True); (hn / 'Contents/MacOS/dmhost').write_text('host'); (hn / 'Contents/Resources/dm').mkdir(parents=True)
        code, out, _ = self.build('-o', hn)
        self.assertEqual(code, 1)
        self.assertIn('HorizonNative app', events(out)[-1]['msg'])
        self.assertFalse(self.argv_log.exists())   # nxb never started
        self.assertTrue((hn / 'Contents/MacOS/dmhost').is_file())
        (self.out / 'Contents/MacOS').mkdir(parents=True); (self.out / 'Contents/MacOS/nxkit-host').write_text('x'); (self.out / 'Contents/Resources/nxkit').mkdir(parents=True)
        code, out, _ = self.build()
        self.assertEqual(code, 1)
        self.assertIn('nxkit app that AetherNX did not build', events(out)[-1]['msg'])
        shutil.rmtree(self.out)
        self.assertEqual(self.build()[0], 0)
        self.assertEqual(self.build()[0], 0)   # its own app, recorded: built again over it
        self.assertEqual(ea.app_kind(self.out), 'nxkit')

    def test_the_stream(self):   # §2.7 case 4 and case 7
        code, out, err = self.build()
        self.assertEqual(code, 0, err)
        evs = events(out)
        self.assertTrue(all('ev' in e and 't' in e for e in evs))
        stage = next(e for e in evs if e['ev'] == 'stage')
        self.assertEqual((stage['code'], stage['severity'], list(stage)[-1]), ('NXB1001', 'info', 't'))   # passed as nxb wrote it
        self.assertEqual([e['n'] for e in evs if e['ev'] == 'stage'], [2, 3])   # n grows
        prog = next(e for e in evs if e['ev'] == 'progress')
        self.assertEqual((prog['frac'], prog['eta']), (None, None))
        says = [e['msg'] for e in evs if e['ev'] == 'say']
        self.assertIn('[RED] nxb: error: one shader did not translate', says)
        self.assertIn('[RED] already marked', says)
        self.assertIn('not an event at all', says)
        self.assertEqual(next(e for e in evs if e['ev'] == 'hint')['what'], 'an event AetherNX does not know')
        self.assertEqual(next(e for e in evs if e['ev'] == 'stage_end' and e['k'] == 2)['extra_field'], 1)
        self.assertNotIn('reading the packages', out)   # nxb's stderr goes to the log
        self.assertIn('nxb: reading the packages', (self.game / f'{TID}_nxkit/logs/nxb.log').read_text())
        game = next(e for e in evs if e['ev'] == 'game')
        self.assertEqual({k: game[k] for k in ('title_id', 'name', 'version', 'bundle_id', 'out', 'icon', 'engine', 'nxkit_version')},
                         {'title_id': TID, 'name': 'Starfall', 'version': '1.2.3', 'bundle_id': f'org.nxkit.test.{TID.lower()}', 'out': str(self.out), 'icon': None,
                          'engine': 'nxkit', 'nxkit_version': '0.0.0-test'})
        self.assertEqual(game['nxkit_build']['profile'], 'title')
        self.assertFalse(says[-1].startswith('[RED]'))
        self.assertEqual([(a['path'], a['title_id'], a['nxkit_version']) for a in ea.nxkit_apps()], [(str(self.out), TID, '0.0.0-test')])
        games, _ = scan(self.root / 'lib')
        self.assertEqual(games['Starfall']['capabilities']['engines']['nxkit'], {'mac': True, 'ios': False, 'reason': None, 'apps': [str(self.out)]})

    def test_exit_codes(self):   # §2.7 case 5
        for status, words in ((1, 'the build stopped on an error'), (2, 'did not accept its arguments'), (3, 'damaged'), (4, 'does not support'), (6, 'lacks a key'),
                              (130, 'interrupted'), (9, 'nxb stopped with exit code 9')):
            with self.subTest(status=status):
                code, out, _ = self.build(mode=f'fail:{status}')
                last = events(out)[-1]['msg']
                self.assertEqual(code, status)
                self.assertTrue(last.startswith('[RED] nxkit: ') and words in last and f'(exit {status})' in last and 'the build could not go on' in last, last)
                self.assertTrue(any(e['msg'].startswith('---- last lines of ') for e in events(out) if e['ev'] == 'say'))
                self.assertFalse(self.out.with_name(self.out.name + '.partial').exists())
        code, out, _ = self.build(mode='args')   # an argument error: only a say, then exit 2
        self.assertEqual(code, 2)
        self.assertIn('unknown option --bogus', events(out)[-1]['msg'])
        code, out, _ = self.build(mode='noapp')   # exit 0 without an app: no success
        self.assertEqual(code, 1)
        self.assertIn('nxkit-host', events(out)[-1]['msg'])
        self.assertEqual(ea.nxkit_apps(), [])

    def cancel(self, mode, *signals, kill_after=ea.KILL_AFTER):   # §2.7 case 6: signals sent to this process once the fake nxb waits; (exit code, events, nxb's pid)
        alive = []
        def send():
            for _ in range(200):
                if self.ready.is_file() and self.ready.read_text(): break
                time.sleep(0.05)
            pid = int(self.ready.read_text())
            for s in signals:
                os.kill(os.getpid(), s); time.sleep(0.6)
                with contextlib.suppress(ProcessLookupError): os.kill(pid, 0); alive.append(s)
        guard = {s: signal.signal(s, lambda *a: None) for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)}   # a signal the adapter misses must not end the tests
        self.addCleanup(lambda: [signal.signal(s, h) for s, h in guard.items()])
        t = threading.Thread(target=send); t.start()
        with mock.patch.object(ea, 'KILL_AFTER', kill_after): code, out, _ = self.build(mode=mode)
        t.join()
        pid = int(self.ready.read_text())
        self.addCleanup(kill_group, pid)   # a check below that fails must not leave nxb (its group leader) running
        with self.assertRaises(ProcessLookupError): os.kill(pid, 0)   # nxb is gone, and reaped
        self.assertFalse(self.out.with_name(self.out.name + '.partial').exists())
        self.assertFalse(self.out.exists())
        self.ready.unlink()
        return code, events(out), alive

    def test_cancel(self):
        for s, status, text in ((signal.SIGTERM, 143, '[RED] stopped (SIGTERM)'), (signal.SIGINT, 130, '[RED] interrupted'), (signal.SIGHUP, 129, '[RED] stopped (SIGHUP)')):
            with self.subTest(signal=s):
                code, evs, _ = self.cancel('trap', s)
                self.assertEqual((code, evs[-1]['msg']), (status, text))
                self.assertTrue(any(e['ev'] == 'stage_end' and e['ok'] is False for e in evs))   # nxb's own close of the stage, passed on
        code, evs, alive = self.cancel('ignore-int', signal.SIGINT, signal.SIGTERM)   # Studio's order: SIGINT, then SIGTERM; this nxb ignores SIGINT
        self.assertEqual((code, evs[-1]['msg'], alive), (143, '[RED] stopped (SIGTERM)', [signal.SIGINT]))
        code, evs, _ = self.cancel('ignore-all', signal.SIGTERM, kill_after=0.3)   # one that ignores both: killed with its group
        self.assertEqual((code, evs[-1]['msg']), (143, '[RED] stopped (SIGTERM)'))

    def test_a_pair_changed_after_install_is_not_run(self):
        (self.nxkit / 'nxb').write_text(FAKE_NXB + '# changed\n')
        code, out, err = self.build()
        self.assertEqual(code, 1)
        self.assertTrue(events(out)[-1]['msg'].startswith('[RED] nxb does not match SHA256SUMS'))
        self.assertFalse(self.argv_log.exists())

    def test_nxkit_not_installed(self):
        shutil.rmtree(ea.nxkit_root())
        code, out, err = self.build()
        self.assertEqual(code, 1)
        self.assertIn('nxkit is not installed', events(out)[-1]['msg'])


def scan(*folders):
    code, out, err = run('scan', '--json', *folders)
    if code: raise AssertionError(f'scan exited {code}: {err}')
    d = json.loads(out)
    return {g['name']: g for g in d['games']}, d['errors']


class Capabilities(Base):   # gap G6: the scan's capabilities, additive to scan version 1
    def setUp(self):
        super().setUp()
        self.lib = self.root / 'lib'
        nsp(self.lib / 'Kart/Kart [0400C3F00006E000][v0].nsp')
        nsp(self.lib / 'TotK/TotK [0100F2C0115B6000][v0].nsp')
        nsp(self.lib / 'NewTwo/NewTwo [0400000000AA0000][v0].nsp')
        nsp(self.lib / 'NewOne/NewOne [0100000000110000][v0].nsp')
        (self.lib / 'Packed Game.zip').write_bytes(b'PK\x05\x06' + bytes(18))

    def test_generation_and_the_built_in_engine(self):
        games, errors = scan(self.lib)
        self.assertEqual(errors, [])
        caps = {n: g['capabilities'] for n, g in games.items()}
        self.assertEqual({n: (c['generation'], c['generation_source']) for n, c in caps.items()},
                         {'Mario Kart World': (2, 'profile'), 'The Legend of Zelda: Tears of the Kingdom': (1, 'profile'), 'NewTwo': (2, 'title-id'),
                          'NewOne': (1, 'title-id'), 'Packed Game': (None, None)})
        self.assertEqual(caps['Mario Kart World']['engines'], {'horizonnative': {'mac': True, 'ios': False, 'reason': 'AetherNX builds a Switch 2 game as a Mac app only',
                                                                  'reason_i18n': {'code': 'engines.switch2_mac_only', 'args': {}}}})   # the reason's code too
        self.assertEqual(caps['NewOne']['engines'], {'horizonnative': {'mac': True, 'ios': True, 'reason': None}})
        self.assertFalse(caps['Packed Game']['engines']['horizonnative']['mac'])

    def test_nxkit_once_installed(self):
        self.install()
        nxk = {n: g['capabilities']['engines']['nxkit'] for n, g in scan(self.lib)[0].items() if g['kind'] != 'archives'}
        self.assertEqual(nxk['NewOne'], {'mac': True, 'ios': False, 'reason': None, 'apps': []})
        self.assertEqual((nxk['Mario Kart World']['mac'], nxk['Mario Kart World']['reason']), (False, 'nxkit takes a Switch 2 game as a NUP'))
        self.assertEqual(ea.capabilities('0400C3F00006E000', 'dump', True, nup=True)['engines']['nxkit']['mac'], True)
        self.assertIn('dump folders', ea.capabilities('0400C3F00006E000', 'dump', True)['engines']['nxkit']['reason'])
        with mock.patch.object(ea, 'this_macos', return_value=(25, 0, 0)):
            self.assertIn('needs macOS 26.0 or later; this Mac has 25.0', ea.capabilities(TID, 'packages', False)['engines']['nxkit']['reason'])

    def link(self, engine_id, revision, how='loose'):   # a checkout with only the files that say its commit: no git runs
        co = self.root / f'co-{engine_id}-{how}-{revision[:8]}'
        git = co / '.git'
        git.mkdir(parents=True)
        if how == 'detached': (git / 'HEAD').write_text(revision + '\n')
        elif how == 'packed':
            (git / 'HEAD').write_text('ref: refs/heads/main\n'); (git / 'packed-refs').write_text(f'# pack-refs with: peeled\n{revision} refs/heads/main\n')
        else:
            (git / 'HEAD').write_text('ref: refs/heads/main\n'); (git / 'refs/heads').mkdir(parents=True); (git / 'refs/heads/main').write_text(revision + '\n')
        return co, run('engines', 'link', engine_id, co)

    def test_a_variant_only_for_its_title_and_build(self):
        pin = ea.record('no-lag-kart')['source']['revision']
        co, (code, _, err) = self.link('no-lag-kart', 'f' * 40)
        self.assertEqual(code, 1); self.assertIn('not the pinned', err)
        self.assertNotIn('no-lag-kart', scan(self.lib)[0]['Mario Kart World']['capabilities']['engines'])   # not installed: no entry
        for how in ('loose', 'packed', 'detached'):
            co, (code, _, err) = self.link('no-lag-kart', pin, how)
            self.assertEqual(code, 0, err)
        rec = next(r for r in json.loads(run('engines', '--json')[1])['engines'] if r['id'] == 'no-lag-kart')
        self.assertEqual((rec['status'], rec['checkout'], rec['allowlist_resolved']),
                         ('installed', str(co), [{'title_id': '0400C3F00006E000', 'main_build_id': 'd00e4f399e411d0613aa8d26b1c02fef'}]))
        dumps = self.root / 'dumps'
        dump_version(dumps / 'Kart 1.8.0/base', '0400C3F00006E000', '9e244438c3d8ef1c703a6a85ef99c4f0')
        dump_version(dumps / 'Kart 1.8.0/updates/917504', '0400C3F00006E000', 'd00e4f399e411d0613aa8d26b1c02fef')
        dump_version(dumps / 'Kart 1.0.0/base', '0400C3F00006E000', '9e244438c3d8ef1c703a6a85ef99c4f0')
        caps = {Path(g['folder']).name: g['capabilities']['engines'] for g in json.loads(run('scan', '--json', dumps)[1])['games']}
        self.assertEqual(caps['Kart 1.8.0']['no-lag-kart']['mac'], True)
        self.assertEqual(caps['Kart 1.8.0']['no-lag-kart']['ios'], False)
        self.assertIn('(nso)', caps['Kart 1.8.0']['no-lag-kart']['reason'])
        self.assertFalse(caps['Kart 1.0.0']['no-lag-kart']['mac'])   # the right title, the wrong build: the 1.0.0 dump is not offered the 1.8.0 fork
        self.assertIn('this folder holds 9e244438c3d8ef1c703a6a85ef99c4f0 (nso)', caps['Kart 1.0.0']['no-lag-kart']['reason'])
        games = scan(self.lib)[0]
        self.assertEqual(games['The Legend of Zelda: Tears of the Kingdom']['capabilities']['engines']['no-lag-kart'],
                         {'mac': False, 'ios': False, 'reason': 'No Lag Kart (Mario Kart World) is made for 0400C3F00006E000 only',
                      'reason_i18n': {'code': 'engines.titles_only', 'args': {'engine': 'No Lag Kart (Mario Kart World)', 'titles': ['0400C3F00006E000']}}})
        self.assertIn('this folder holds 9e244438c3d8ef1c703a6a85ef99c4f0 (profile)', games['Mario Kart World']['capabilities']['engines']['no-lag-kart']['reason'])   # v0: its profile row
        nsp(self.root / 'odd/Kart/Kart [0400C3F00006E000][v0].nsp'); nsp(self.root / 'odd/Kart/Kart [0400C3F00006E800][v65536].nsp')   # a version the profile has no row of
        cap = scan(self.root / 'odd')[0]['Mario Kart World']['capabilities']['engines']['no-lag-kart']
        self.assertEqual(cap['mac'], False); self.assertIn('cannot be told before a build', cap['reason'])
        code, out, err = run('build', dumps / 'Kart 1.8.0', '--engine', 'no-lag-kart', '--plan')   # a linked checkout builds, as an installed one does
        self.assertEqual(code, 0, err)
        self.assertEqual((json.loads(out)['version'], json.loads(out)['argv'][1]), (pin[:12], str(co / 'scripts/build_ipa_from_nsp.py')))
        self.assertEqual(run('engines', 'link', 'no-lag-kart', '--remove')[0], 0)
        self.assertEqual(next(r for r in ea.engine_records() if r['id'] == 'no-lag-kart')['status'], 'not installed')

    def test_nx18_takes_its_builds_from_the_linked_checkout(self):
        rec = ea.record('nx18')
        co, (code, _, err) = self.link('nx18', rec['source']['revision'])
        self.assertEqual(code, 0, err)
        prof = co / 'dm/games/0400C3F00006E000'
        prof.mkdir(parents=True)
        (prof / 'game.tsv').write_text('title_id\t0400C3F00006E000\nbuild\tv917504\t1.8.0\tmain=D00E4F399E411D0613AA8D26B1C02FEF\tsdk=00\n')
        self.assertEqual(ea.variant_allowlist(rec, co), [('0400C3F00006E000', 'd00e4f399e411d0613aa8d26b1c02fef')])
        self.assertEqual(ea.variant_allowlist(rec, None), [])
        dumps = self.root / 'dumps'
        dump_version(dumps / 'Kart/updates/917504', '0400C3F00006E000', 'd00e4f399e411d0613aa8d26b1c02fef')
        cap = json.loads(run('scan', '--json', dumps)[1])['games'][0]['capabilities']['engines']['nx18']
        self.assertEqual((cap['mac'], cap['ios']), (True, True))
        dump_version(dumps / 'Old/base', '0400C3F00006E000', '9e244438c3d8ef1c703a6a85ef99c4f0')   # another build of the title: the scan does not offer it, and build refuses it
        code, _, err = run('build', dumps / 'Old', '--engine', 'nx18', '--plan')
        self.assertEqual(code, 1); self.assertIn('made for main build d00e4f399e411d0613aa8d26b1c02fef only', err)
        with mock.patch.object(ea, 'this_macos', return_value=(27, 1, 0)):   # NX 18 needs macOS 27.2
            cap = json.loads(run('scan', '--json', dumps)[1])['games'][0]['capabilities']['engines']['nx18']
        self.assertEqual((cap['mac'], cap['reason']), (False, 'NX 18 needs macOS 27.2 or later'))

    def test_a_worktree_checkout(self):   # .git is a file naming the worktree's gitdir, whose commondir holds the refs
        pin = ea.record('kid-with-sword-remake')['source']['revision']
        main = self.root / 'main.git'
        (main / 'worktrees/kws').mkdir(parents=True); (main / 'refs/heads').mkdir(parents=True)
        (main / 'worktrees/kws/HEAD').write_text('ref: refs/heads/l\n'); (main / 'worktrees/kws/commondir').write_text('../..\n')
        (main / 'refs/heads/l').write_text(pin + '\n')
        co = self.root / 'kws'; co.mkdir()
        (co / '.git').write_text(f'gitdir: {main / "worktrees/kws"}\n')
        self.assertEqual(ea.checkout_head(co), pin)
        (co / '.git').write_text('gitdir: ../nowhere\n')
        self.assertIsNone(ea.checkout_head(co))


class Registry(Base):
    FIELDS = ('id', 'name', 'role', 'verdict', 'license', 'generations', 'source', 'evidence', 'status', 'build')

    def test_every_record_is_complete_and_honest(self):
        code, out, _ = run('engines', '--json')
        d = json.loads(out)
        self.assertEqual((code, d['schema']), (0, 1))
        ids = [r['id'] for r in d['engines']]
        self.assertEqual(len(ids), len(set(ids)))
        for r in d['engines']:
            with self.subTest(engine=r['id']):
                self.assertEqual([f for f in self.FIELDS if f not in r], [])
                self.assertIn(r['evidence']['level'], ea.EVIDENCE_LEVELS)
                self.assertIn(r['evidence']['by'], ('this repository', 'source project'))
                self.assertIn(r['role'], ('built-in', 'generalist engine', 'variant', 'port', 'front end'))
                self.assertIn(r['verdict'], ('built-in', 'a', 'a-pinned', 'a-gated', 'a-deferred', 'b', 'c'))
                if r['verdict'] != 'built-in': self.assertRegex(r['source']['revision'], r'^[0-9a-f]{40}$')
                if r['verdict'] in ('a-deferred', 'b', 'c') or r['status'] not in ('built-in', 'installed', 'detected'): self.assertTrue(r['reason'])
                if r['verdict'] in ('a', 'a-gated', 'built-in'):
                    for f in ('inputs', 'outputs', 'platforms', 'macos_min', 'requirements'): self.assertIn(f, r)
                if r['role'] == 'variant' and r['verdict'] == 'a-gated':
                    self.assertTrue(r['allowlist'] and r['gates'] and r['output_suffix'] and r['work_suffix'] and r['save_policy'])
                    self.assertTrue(all(a['main_build_id'] is None or len(a['main_build_id']) == 32 for a in r['allowlist']))
        by = {r['id']: r for r in d['engines']}
        self.assertEqual((by['horizonnative']['outputs'], by['nxkit']['platforms'], by['nxkit']['status']), ({'1': ['mac-app', 'ipa'], '2': ['mac-app']}, ['macos'], 'not installed'))
        self.assertEqual({by[v]['status'] for v in ('nx18', 'kid-with-sword-remake', 'no-lag-kart', 'nxnative', 'd2r-metal', 'macnativegames')}, {'not installed'})
        self.assertEqual((by['napple']['status'], by['napple']['build']), ('deferred', None))
        self.assertEqual({r['status'] for r in d['engines'] if r['verdict'] == 'c'}, {'excluded'})
        es = importlib.import_module('engine_sources')
        self.assertEqual([r['build'] for r in d['engines'] if r['build']], [['build', '--engine', 'horizonnative'],
                         *[['build', '--engine', r['id']] for r in d['engines'] if r['id'] in es.SOURCES and es.SOURCES[r['id']]['adapter'] != 'none']])
        for r in d['engines']:   # every engine aethernx downloads says where from, how it is checked and what it switches off
            if r['id'] in es.SOURCES:
                self.assertEqual((r['download']['repo'], r['download']['verify']), (es.SOURCES[r['id']]['repo'], es.SOURCES[r['id']]['verify']))
                self.assertTrue(r['get'].startswith('https://github.com/') and r['telemetry'] and isinstance(r['download']['telemetry']['env'], dict))
                # how large the catalogued version's download is, so a front end can say so before it starts
                self.assertTrue(isinstance(r['download']['size'], int) and 1 << 20 < r['download']['size'] < es.LARGEST, r['id'])
        self.assertEqual(d['blocklist'], ea.BLOCKLIST)
        self.assertTrue(all(not ea.blocked(r['source']['url']) for r in d['engines']))

    def test_a_detected_install_is_found_and_left_alone(self):
        app = self.home / 'Applications/S2Arm.app/Contents'
        app.mkdir(parents=True); (app / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'example.s2arm'}))
        support = self.home / 'Library/Application Support/S2Arm'
        support.mkdir(parents=True); (support / 'control.json').write_text('{"token": "x"}')
        before = {p: p.stat().st_mtime_ns for p in self.home.rglob('*')}
        with mock.patch.object(ea.Path, 'exists', autospec=True, side_effect=lambda p: not str(p).startswith('/Applications/') and os.path.exists(p)):
            recs = {r['id']: r for r in ea.engine_records()}
        self.assertEqual((recs['s2arm']['status'], recs['s2arm']['found']), ('detected', [str(self.home / 'Applications/S2Arm.app'), str(support)]))
        self.assertEqual({p: p.stat().st_mtime_ns for p in self.home.rglob('*')}, before)   # nothing read into, nothing written
        self.assertEqual(recs['s2arm']['build'], None)


    def test_games_name_every_game_an_engine_covers(self):   # owner's request 2026-12-22b: which game, by name, with what checks; additive to schema 1
        by = {r['id']: r for r in json.loads(run('engines', '--json')[1])['engines']}
        self.assertEqual((by['nx18']['games_count'], by['nx18']['games_offered']), (12, 12))
        ok = by['kid-with-sword-remake']['games']
        self.assertEqual([(g['title_id'], g['name'], g['offered'], g['level'], g['versions']) for g in ok],
                         [('0400486024DEC000', 'The Legend of Zelda: Ocarina of Time', True, 'gameplay', ['1.1.1'])])
        self.assertEqual(by['macnativegames']['games'][0]['offered'], True)   # a port: the titles its README lists
        for r in by.values():
            self.assertEqual(r['games_count'], len(r['games']))
            for g in r['games']:
                with self.subTest(engine=r['id'], title=g['title_id']):
                    self.assertRegex(g['title_id'], r'^[0-9A-F]{16}$')
                    self.assertTrue(g['name'] and g['name'] != '?')
                    self.assertIn(g['level'], (None, *ea.LEVEL_ORDER))
                    self.assertTrue(all(c['level'] in ea.LEVEL_ORDER and c['date'] for c in g['checks']))
                    self.assertTrue(all(p in ('mac', 'ios') for p in g['platforms']))
        self.assertEqual(by['nxnative']['games_count'], by['nxnative']['games_offered'])   # nothing restricts a generalist engine
        self.assertIsInstance(by['nx18']['games'][0]['checks'], list)


class Arguments(Base):
    def test_argument_errors(self):
        game = self.root / 'lib/Starfall'; nsp(game / f'Starfall [{TID}][v0].nsp')
        for argv in (['build', game, '--engine', 'nxkit', '--target', 'ios'], ['build', game, '--engine', 'nxkit', '--platform', 'switch2'],
                     ['build', game, '--engine', 'other'], ['engines', 'install'], ['engines', 'install', 'other'], ['engines', 'verify', 'other'],
                     ['engines', 'bogus'], ['engines', 'link', 'nxkit', 'x'], ['engines', '--unknown'], ['engines', 'recommend'],
                     ['engines', 'recommend', TID, '--platform', 'tv'], ['engines', 'uninstall', 'horizonnative']):
            with self.subTest(argv=argv), self.assertRaises(SystemExit) as e: run(*argv)
            self.assertEqual(e.exception.code, 2)
        self.assertEqual(run('engines', 'list')[1], run('engines')[1])   # list is what no command does
        asked = [json.loads(run('engines', *argv)[1]) for argv in (['list', '--json'], ['--json', 'list'], ['--json'])]
        self.assertTrue(asked[0] == asked[1] == asked[2] and asked[0]['engines'])
        self.assertIn('blocklist', json.loads(run('engines', '--json', 'blocklist')[1]))   # --json before a command counts for it too
        self.assertEqual(run('engines', 'link', 'nx18')[0], 2)   # neither a checkout nor --remove
        self.assertEqual(run('engines', 'install', 'bowshot', self.root)[0], 2)   # only nxkit installs from a release the person downloaded
        self.assertEqual(run('engines', 'install', 'nxkit', self.root, '--version', '1.0.0')[0], 2)   # a downloaded release names its own version
        self.assertEqual(run('engines', 'recommend', 'XYZ')[0], 2)
        code, out, err = run('engines', 'install', 'nxkit', self.root / 'missing', '--progress', 'json')
        self.assertEqual((code, events(out)[-1]['msg'].startswith('[RED] no such file or folder')), (1, True))
        code, out, err = run('build', self.root / 'nowhere', '--engine', 'nxkit', '--progress', 'json')   # a refusal before nxb is an event too
        self.assertEqual((code, events(out)[-1]['msg'].startswith('[RED] no such folder')), (1, True))



PATCHED_MAIN = """
import sys
sys.path.insert(0, %r)
from unittest import mock
import test_engine_adapters as t
with mock.patch.object(t.ea, 'NXKIT_RELEASE_KEYS', (t.TEST_KEY,)), mock.patch.object(t.ea, 'apple_silicon', return_value=True), \\
        mock.patch.object(t.ea, 'this_macos', return_value=(27, 2, 1)), mock.patch.object(t.ea, 'metal_toolchain', return_value=True):
    sys.exit(t.cli.main(sys.argv[1:]))
""" % str(Path(__file__).resolve().parent)


class BuildSafety(Base):   # audit 2026-12-17, findings 4, 5, 16, 17, 20
    build, cancel = Build.build, Build.cancel

    def setUp(self):   # as Build's
        super().setUp()
        self.nxkit = self.install()
        self.game = self.root / 'lib' / 'Starfall'
        nsp(self.game / f'Starfall [{TID}][v0].nsp')
        self.keys = self.root / 'SECRETKEYSPATH' / 'prod.keys'
        self.keys.parent.mkdir(); self.keys.write_text('not real keys\n')
        self.argv_log, self.ready, self.child = self.root / 'nxb-args.json', self.root / 'nxb-ready', self.root / 'nxb-child'
        os.environ.update(FAKE_NXB_LOG=str(self.argv_log), FAKE_NXB_READY=str(self.ready), FAKE_NXB_CHILD=str(self.child))
        self.out = self.game / 'Starfall (nxkit).app'

    def child_pid(self):
        pid = int(self.child.read_text()); self.addCleanup(kill_if_running, pid)
        return pid

    def test_what_nxb_leaves_running_is_stopped(self):
        with mock.patch.object(ea, 'NXB_DRAIN', 0.5, create=True):
            code, evs, _ = self.cancel('straggler-stop', signal.SIGTERM, kill_after=0.5)   # one that ignores SIGTERM and holds the output
            self.assertEqual((code, evs[-1]['msg']), (143, '[RED] stopped (SIGTERM)'))
            self.assertFalse(running(self.child_pid()))
            with mock.patch.object(ea, 'KILL_AFTER', 0.5):
                code, out, _ = self.build(mode='straggler-exit')   # nxb ends well and leaves one running
        self.assertFalse(running(self.child_pid()))
        last = events(out)[-1]['msg']
        self.assertEqual(code, 1, out)
        self.assertTrue(last.startswith('[RED] ') and 'still ran' in last, last)
        self.assertFalse(any(e['ev'] == 'game' for e in events(out)))
        self.assertTrue(ea.recorded_app(self.out))   # its own app: the next build may replace it

    def test_a_relative_keys_path_reaches_nxb_whole(self):
        cwd = os.getcwd(); os.chdir(self.keys.parent); self.addCleanup(os.chdir, cwd)
        os.environ['FAKE_NXB'] = 'ok'
        code, out, err = t_run('build', self.game, '--engine', 'nxkit', '-k', 'prod.keys', '--progress', 'json')
        self.assertEqual(code, 0, out + err)
        argv = json.loads(self.argv_log.read_text())['argv']
        self.assertEqual(argv[argv.index('-k') + 1], str(self.keys))   # nxb runs in its work folder: a relative path would name another file
        self.assertNotIn('SECRETKEYSPATH', out)

    def test_the_keys_path_is_in_no_field_of_any_event(self):
        redact = ea.redactor(self.keys)
        for line in ({'ev': 'stage', 'k': 1, 'n': 2, 'name': 'keys', 'step': f'reading {self.keys}'},
                     {'ev': 'stage_end', 'k': 1, 'name': 'keys', 'ok': False, 'summary': f'cannot read {self.keys}'},
                     {'ev': 'say', 'msg': 'x', 'detail': str(self.keys)},
                     {'ev': 'error', 'where': {'files': [str(self.keys)]}}):
            with self.subTest(ev=line['ev']):
                e = ea.translate(json.dumps(line).encode(), redact)
                self.assertNotIn('SECRETKEYSPATH', json.dumps(e)); self.assertIn('<prod.keys>', json.dumps(e))

    def test_an_app_partial_this_build_did_not_make_is_left(self):
        partial = self.out.with_name(self.out.name + '.partial')
        (partial / 'Contents').mkdir(parents=True); (partial / 'Contents/not-this-builds').write_text('x')
        code, _, _ = self.build(mode='args')   # nxb refuses its arguments and touches nothing
        self.assertEqual(code, 2)
        self.assertTrue((partial / 'Contents/not-this-builds').is_file())

    def test_a_second_build_of_the_same_app_is_refused_while_one_runs(self):
        first = subprocess.Popen([sys.executable, '-c', PATCHED_MAIN, 'build', str(self.game), '--engine', 'nxkit', '-k', str(self.keys), '--progress', 'json'],
                                 env={**os.environ, 'FAKE_NXB': 'trap'}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(lambda: first.poll() is None and first.kill())
        for _ in range(400):
            if self.ready.is_file() and self.ready.read_text(): break
            time.sleep(0.05)
        self.assertTrue(self.ready.is_file())
        partial = self.out.with_name(self.out.name + '.partial')
        code, out, _ = self.build(mode='fail:1')   # a second build of the same game while the first one writes its app
        self.assertEqual(code, 1)
        self.assertIn('another nxkit build', events(out)[-1]['msg'])
        self.assertTrue(partial.is_dir())   # the first one's app in progress is still there
        first.send_signal(signal.SIGTERM)
        self.assertEqual(first.wait(timeout=30), 143)

    def test_homonyms_get_their_own_apps(self):
        os.environ['AETHERNX_BUILDS'] = str(self.root / 'Builds')
        a, b = self.root / 'LibA' / 'Zelda', self.root / 'LibB' / 'Zelda'
        nsp(a / 'Zelda [0100000000AA0000][v0].nsp'); nsp(b / 'Zelda [0100000000BB0000][v0].nsp')
        os.environ['FAKE_NXB'] = 'ok'
        code, out, err = t_run('build', a, '--engine', 'nxkit', '-k', self.keys, '--progress', 'json')
        self.assertEqual(code, 0, out + err)
        first = next(e for e in events(out) if e['ev'] == 'game')['out']
        plan = json.loads(t_run('build', b, '--engine', 'nxkit', '-k', self.keys, '--plan')[1])
        self.assertNotEqual(plan['out'], first)
        code, out, _ = t_run('build', b, '--engine', 'nxkit', '-k', self.keys, '-o', first, '--progress', 'json')   # over the other game's app
        self.assertEqual(code, 1)
        self.assertIn('0100000000AA0000', events(out)[-1]['msg'])
        self.assertEqual(ea.recorded_app(Path(first))['title_id'], '0100000000AA0000')


t_run = run


class InstallSafety(Base):   # audit 2026-12-17, findings 18, 19, 21
    def test_a_stop_between_the_renames_of_a_reinstall_keeps_the_installed_copy(self):
        folder = self.install('1.0.0')
        rename = os.rename
        def stopped_after_the_first(a, b):
            rename(a, b)
            if Path(b).name.startswith('.old-'): raise ea.Stopped(signal.SIGTERM)   # a SIGTERM right after the installed copy was moved aside
        with mock.patch.object(ea.os, 'rename', stopped_after_the_first):
            code, _, _ = run('engines', 'install', 'nxkit', make_release(self.root / 'again', '1.0.0'), '--progress', 'json')
        self.assertEqual(code, 143)
        self.assertTrue((folder / 'nxb').is_file())
        self.assertEqual([p.name for p in ea.nxkit_root().iterdir() if p.name.startswith('.')], [])
        self.assertEqual(run('engines', 'verify', 'nxkit')[0], 0)

    def test_records_written_at_once_are_all_kept(self):
        script = ('import sys; from pathlib import Path; sys.path.insert(0, %r); import engine_adapters as ea\n'
                  'for i in range(100): ea.record_app(Path(f"/Games/{sys.argv[1]}{i} (nxkit).app"), sys.argv[1], "1.0.0", None)\n') % str(REPO / 'scripts')
        procs = [subprocess.Popen([sys.executable, '-c', script, tag]) for tag in ('A', 'B')]
        self.assertEqual([p.wait(timeout=120) for p in procs], [0, 0])
        apps = ea.nxkit_apps()
        self.assertEqual((len(apps), sum(a['title_id'] == 'A' for a in apps)), (200, 100))

    def test_a_stopped_verify_leaves_no_copy(self):
        guard = {s: signal.signal(s, lambda *a: None) for s in (signal.SIGTERM, signal.SIGHUP)}   # a SIGTERM the command does not handle fails the test, not the run
        self.addCleanup(lambda: [signal.signal(s, h) for s, h in guard.items()])
        tmp = self.root / 'tmp'; tmp.mkdir()
        stage = ea.stage_release
        def staged_then_stopped(rel, dest):
            stage(rel, dest); os.kill(os.getpid(), signal.SIGTERM)
        with mock.patch.object(tempfile, 'tempdir', str(tmp)), mock.patch.object(ea, 'stage_release', staged_then_stopped):
            code, _, _ = run('engines', 'verify', 'nxkit', make_release(self.root / 'dl', '1.0.0'), '--json')
        self.assertEqual(code, 143)
        self.assertEqual(list(tmp.iterdir()), [])

if __name__ == '__main__':
    unittest.main()
