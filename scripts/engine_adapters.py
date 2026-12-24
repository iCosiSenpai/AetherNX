#!/usr/bin/env python3
"""Engines beside the built-in HorizonNative, for the aethernx tool and AetherNX Studio (docs/engines.md).

  The registry: one record per engine studied for AetherNX on 2026-12-17 (docs/engines.md), with its role, licence, inputs, outputs, platforms, its
    minimum macOS, its requirements and the evidence its claims rest on, never higher than what was recorded. Verdicts: built-in; (a) an adapter drives it; (a), gated,
    a variant offered only for the (title ID, main build ID) pairs it was made for; (b) an install found on this Mac by its paths, shown and never driven or written;
    (c) excluded, with the reason a reader can check at the cited files.
  nxkit (v0lumehi/nxkit, MIT): a release the person downloaded is installed only after its SHA256SUMS verifies against the release key pinned below (Ed25519,
    RFC 8032, in pure Python), both programs and the manifest match it, and the manifest is format 1 for an arm64 Mac this macOS can run; versions 0.9.3 to 0.10.0,
    published under GPL-3.0-only, are refused. A build runs nxb with an argument array (no shell), with nxkit-host from the same verified folder, writes its own app
    `<Game> (nxkit).app` and its own work folder `<title ID>_nxkit`, refuses an output that is an app it did not record as nxkit's (nxb deletes and replaces an app
    of nxnative's layout, which a HorizonNative app has), and turns nxb's events into the stream of docs/frontends.md.
  capabilities: what each installed engine can make of one game, for `aethernx scan --json` (no extraction, no package read beyond a main module's header).

Nothing here downloads, and nothing here runs a program of another engine except the verified nxb a build asks for."""
import base64
import contextlib
import fcntl
import functools
import hashlib
import json
import os
import platform
import plistlib
import re
import secrets
import selectors
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unicodedata
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(Path(__file__).resolve().parent) not in sys.path: sys.path.insert(0, str(Path(__file__).resolve().parent))
from tool_messages import T   # noqa: E402 (this tool's messages by code; it puts dm/tools, with messages.py, on the path)
import messages   # noqa: E402
E = messages.ENGINE   # the engine's codes, for what the build script says the same way (a stop)
GAMES_TABLE = ROOT / 'dm' / 'games' / 'README.md'


class EngineError(Exception):
    """A refusal or a failure, with a stable key a front end can match (signature, hash, manifest-format, macos, license, output, …) and an English message"""
    def __init__(self, key, msg):
        super().__init__(msg)
        self.key = key


# ---- Ed25519 (RFC 8032, section 5.1) ----
# Written for this tool from the RFC's description, so a release can be checked with no package beyond Python. Points are kept in extended coordinates
# (X, Y, Z, T): x = X/Z, y = Y/Z, xy = T/Z, on the curve -x² + y² = 1 + d·x²·y² over the field of 2²⁵⁵ − 19. Not constant time: it checks public data, and signs
# only the throwaway keys of the tests' releases.
_P = 2 ** 255 - 19
_L = 2 ** 252 + 27742317777372353535851937790883648493   # the order of the base point's group
_D = -121665 * pow(121666, _P - 2, _P) % _P
_SQRT_M1 = pow(2, (_P - 1) // 4, _P)
_ZERO = (0, 1, 1, 0)


def _inv(x): return pow(x, _P - 2, _P)


def _add(p, q):   # the RFC's addition formulas, complete on this curve, so they double a point too
    x1, y1, z1, t1 = p
    x2, y2, z2, t2 = q
    a, b = (y1 - x1) * (y2 - x2) % _P, (y1 + x1) * (y2 + x2) % _P
    c, d = 2 * _D * t1 * t2 % _P, 2 * z1 * z2 % _P
    e, f, g, h = b - a, d - c, d + c, b + a
    return e * f % _P, g * h % _P, f * g % _P, e * h % _P


def _times(k, p):   # k·p, by doubling and adding
    out = _ZERO
    while k:
        if k & 1: out = _add(out, p)
        p, k = _add(p, p), k >> 1
    return out


def _same(p, q): return (p[0] * q[2] - q[0] * p[2]) % _P == 0 and (p[1] * q[2] - q[1] * p[2]) % _P == 0


def _x_of(y, sign):   # the x of the point with this y whose low bit is sign, or None (section 5.1.3)
    if y >= _P: return None
    xx = (y * y - 1) * _inv(_D * y * y + 1) % _P
    if xx == 0: return None if sign else 0
    x = pow(xx, (_P + 3) // 8, _P)
    if (x * x - xx) % _P: x = x * _SQRT_M1 % _P
    if (x * x - xx) % _P: return None
    return _P - x if x & 1 != sign else x


def _decode(b):
    if len(b) != 32: return None
    n = int.from_bytes(b, 'little')
    y, x = n & ((1 << 255) - 1), _x_of(n & ((1 << 255) - 1), n >> 255)
    return None if x is None else (x, y, 1, x * y % _P)


def _encode(p):
    z = _inv(p[2])
    x, y = p[0] * z % _P, p[1] * z % _P
    return (y | (x & 1) << 255).to_bytes(32, 'little')


_BY = 4 * _inv(5) % _P
_BX = _x_of(_BY, 0) or 0
_B = (_BX, _BY, 1, _BX * _BY % _P)


def _hint(*parts): return int.from_bytes(hashlib.sha512(b''.join(parts)).digest(), 'little')


def _secret(seed):   # the clamped scalar and the nonce prefix of a 32-byte private key (section 5.1.5)
    if len(seed) != 32: raise ValueError('an Ed25519 private key is 32 bytes')
    h = hashlib.sha512(seed).digest()
    return (int.from_bytes(h[:32], 'little') & ((1 << 254) - 8)) | (1 << 254), h[32:]


def ed25519_public_key(seed):
    return _encode(_times(_secret(seed)[0], _B))


def ed25519_sign(seed, msg):   # section 5.1.6; used by the tests to sign their own fake releases
    a, prefix = _secret(seed)
    public = _encode(_times(a, _B))
    r = _hint(prefix, msg) % _L
    big_r = _encode(_times(r, _B))
    return big_r + ((r + _hint(big_r, public, msg) % _L * a) % _L).to_bytes(32, 'little')


def ed25519_verify(public, msg, sig):
    """Whether sig is a signature of msg by the key public (section 5.1.7): R and A decode to points, S < L, and [8][S]B = [8]R + [8][k]A"""
    if len(public) != 32 or len(sig) != 64: return False
    a, r, s = _decode(bytes(public)), _decode(bytes(sig[:32])), int.from_bytes(sig[32:], 'little')
    if a is None or r is None or s >= _L: return False
    k = _hint(bytes(sig[:32]), bytes(public), msg) % _L
    return _same(_times(8, _times(s, _B)), _times(8, _add(r, _times(k, a))))


# ---- what a release is signed with ----
# The public half of the key that signs each nxkit release's SHA256SUMS: release-signing.pub of v0lumehi/nxkit at 967d685407b608feef14edc98c0c65cebbd7540e
# (tag v0.18.4, 2026-12-15), base64 of the 32 raw bytes. A release signed by any other key is refused: a rotation upstream needs its new key added here.
NXKIT_RELEASE_KEYS = (base64.b64decode('9FKs7HGStVtytRbhJN38vwPyBmXjWs70Mn1hqKrug7M='),)
NXKIT_RELEASES = 'https://github.com/v0lumehi/nxkit/releases'
NXKIT_GPL = ((0, 9, 3), (0, 10, 0))   # releases 0.9.3 to 0.10.0 were published under GPL-3.0-only (nxkit's README.md, Licence; CHANGELOG.md 0.9.3 and 0.10.x)
RELEASE_FILES = ('nxb', 'nxkit-host', 'MANIFEST.json', 'LICENSE', 'THIRD_PARTY.md')   # the macOS ZIP's folder, and nothing else (nxkit's tools/release-package.sh)
PROGRAMS = ('nxb', 'nxkit-host')
SUMMED = ('nxb', 'nxkit-host', 'MANIFEST.json')   # what SHA256SUMS lists inside the ZIP
ZIP_NAME = re.compile(r'nxb-v(.+)-macos-arm64\.zip')
DIR_NAME = re.compile(r'nxb-v(.+)-macos-arm64')
VERSION = re.compile(r'(\d+)\.(\d+)\.(\d+)(?:[-+][0-9A-Za-z][0-9A-Za-z.+-]*)?')
LARGEST = 2 << 30   # bytes: no program of a release comes near; a larger member is no release
EVIDENCE_LEVELS = ('declared', 'compiled', 'launched', 'first frame', 'gameplay')   # lowest to highest


def key_id(key): return hashlib.sha256(key).hexdigest()[:16]


def engines_home():   # what aethernx installs and records for other engines; never another app's folders. AETHERNX_ENGINES names another root (tests, a scratch install)
    if (alt := os.environ.get('AETHERNX_ENGINES')): return Path(alt).expanduser().absolute()
    return Path.home() / 'Library' / 'Application Support' / 'AetherNX' / 'engines'


def nxkit_root(): return engines_home() / 'nxkit'


# ---- this Mac ----

def this_macos():   # (major, minor, patch) of the running macOS, or None elsewhere
    v = platform.mac_ver()[0] if sys.platform == 'darwin' else ''
    return version_tuple(v) if v else None


@functools.lru_cache(maxsize=1)
def apple_silicon():   # hw.optional.arm64 says it also for a Python that runs under Rosetta, which platform.machine() calls x86_64
    if sys.platform != 'darwin': return False
    with contextlib.suppress(OSError, subprocess.SubprocessError):
        r = subprocess.run(['/usr/sbin/sysctl', '-n', 'hw.optional.arm64'], capture_output=True, text=True, timeout=10)
        if r.returncode == 0: return r.stdout.strip() == '1'
    return platform.machine() == 'arm64'


def metal_toolchain():   # Xcode's Metal compiler, which nxb runs for the shaders and the pipeline archive (as ./aethernx doctor's metal-toolchain check)
    try: return subprocess.run(['xcrun', '-sdk', 'macosx', 'metal', '--version'], capture_output=True, timeout=60, stdin=subprocess.DEVNULL).returncode == 0
    except (OSError, subprocess.SubprocessError): return False


def version_tuple(text):   # "26.0" → (26, 0, 0); None for anything else
    m = re.fullmatch(r'(\d+)(?:\.(\d+))?(?:\.(\d+))?', str(text).strip())
    return tuple(int(g or 0) for g in m.groups()) if m else None


def shown(v): return '.'.join(map(str, v[:2] if v[2] == 0 else v))


# ---- the registry ----
# Each record is what the study found at the revision it names: a project's claims are marked as its own ("by": "source project") and were not reproduced here.
# Fields: id, name, role (built-in, generalist engine, variant, port, front end), verdict (built-in, a, a-gated, a-deferred, b, c), source, license, generations,
# inputs (packages: NSP/XCI/NSZ/XCZ in a folder, with prod.keys; nup: a Switch 2 NUP, no keys; dump: base/ and updates/<version>/ folders, no keys; nx: NX18's .nx;
# exefs-romfs: loose exefs/ and romfs/), outputs per generation (mac-app, ipa, …), platforms, macos_min, requirements, evidence ({level, by, note}), then status and
# reason, which engine_records() works out on this Mac.

HORIZONNATIVE = {
    'id': 'horizonnative', 'name': 'HorizonNative', 'role': 'built-in', 'verdict': 'built-in',
    'source': {'url': 'https://github.com/iCosiSenpai/AetherNX', 'revision': None, 'note': "this repository's engine (dm/, scripts/), a fork of seedds/nxnative"},
    'license': 'MIT', 'generations': [1, 2], 'inputs': ['packages', 'nup', 'dump'],
    'outputs': {'1': ['mac-app', 'ipa'], '2': ['mac-app']}, 'platforms': ['macos', 'ios'], 'macos_min': '26.6',
    'requirements': ['Apple silicon', 'macOS 26.6 or later', 'Xcode with the Metal toolchain (./aethernx doctor)', 'prod.keys for game packages; none for a NUP or a dump folder',
                     'the iOS SDK for an IPA (Switch 1 games)'],
    'evidence': {'level': 'gameplay', 'by': 'this repository',
                 'note': 'per game: the routes recorded in dm/games/<title ID>/validated.tsv and the game notes; a profile alone is no evidence, and no engine covers every game'},
    'saves': '~/Library/Application Support/HorizonNative/<title ID>', 'build': ['build', '--engine', 'horizonnative'],
}

NXKIT = {
    'id': 'nxkit', 'name': 'nxkit', 'role': 'generalist engine', 'verdict': 'a',
    'source': {'url': 'https://github.com/v0lumehi/nxkit', 'revision': '967d685407b608feef14edc98c0c65cebbd7540e', 'tag': 'v0.18.4',
               'note': 'its own runtime in Rust (nxb builds, nxkit-host runs the app); its title modules were imported from nxnative\'s profiles'},
    'license': 'MIT', 'license_note': 'releases 0.9.3 to 0.10.0 were published under GPL-3.0-only: aethernx refuses to install them',
    'generations': [1, 2], 'inputs': ['packages', 'nup'], 'outputs': {'1': ['mac-app'], '2': ['mac-app']}, 'platforms': ['macos'], 'macos_min': '26.0',
    'requirements': ['Apple silicon', "macOS at least the release's macos_min (26.0 for 0.18.4)",
                     "Xcode with the Metal toolchain: nxb compiles the shaders and the pipeline archive with Xcode's Metal tools",
                     'prod.keys for Switch 1 packages; a Switch 2 game as a NUP, with no keys',
                     f'a release verified by aethernx: download nxb-v<version>-macos-arm64.zip, SHA256SUMS and SHA256SUMS.sig from {NXKIT_RELEASES} into one folder, then '
                     './aethernx engines install nxkit <folder>'],
    'evidence': {'level': 'compiled', 'by': 'source project',
                 'note': 'signed releases exist; the project records runs of a few titles (Hades, Ocarina of Time at 50-52 fps on an M2 Max, Breath of the Wild as its pilot) '
                         'and says none of its 399 imported title modules has run yet; a game without a title module takes its experimental generic path. Nothing was run '
                         'here: an nxkit build is untested until a run is recorded on this Mac'},
    'saves': '~/Library/Application Support/nxkit/<title ID>/save', 'build': ['build', '--engine', 'nxkit'], 'get': NXKIT_RELEASES,
    'telemetry': 'none found in its README at v0.18.4',
}

NXNATIVE = {
    'id': 'nxnative', 'name': 'nxnative (seedds, command line)', 'role': 'generalist engine', 'verdict': 'a-pinned',
    'source': {'url': 'https://github.com/seedds/nxnative', 'revision': 'd22f8e1bf9d5e437b1434a6a8f8260ec7183f115',
               'note': "HorizonNative's origin; no releases of its command line, so aethernx installs this commit, pinned by its full SHA"},
    'license': 'MIT', 'generations': [1, 2], 'inputs': ['packages', 'nup', 'dump'], 'outputs': {'1': ['mac-app', 'ipa'], '2': ['mac-app', 'ipa']},
    'platforms': ['macos', 'ios'], 'macos_min': '26.6',
    'requirements': ['Apple silicon, macOS 26.6 or later', 'Xcode 27.0 or later (27.2 tested) with the Metal toolchain; the iOS platform for an IPA',
                     "AetherNX's Python environment (./aethernx setup): the same packages its README asks for", 'prod.keys for Switch 1 packages'],
    'evidence': {'level': 'gameplay', 'by': 'source project',
                 'note': "per game: its games table and game notes, and its README's list of 73 Switch 2 games that passed Mac gameplay testing; its own claims, "
                         "imported into scripts/verified_games.tsv"},
    'telemetry': 'its packing writes the prewarm inbox into every app by default: aethernx builds with DM_PREWARM_UPLOAD_URL set and empty, and removes an app that '
                 'still names an upload URL',
    'saves': '~/Library/Application Support/nxnative/<title ID>', 'build': ['build', '--engine', 'nxnative'], 'output_suffix': ' (nxnative)', 'work_suffix': '_nxnative',
}

# The nxnative-family variants: forks that keep build_ipa_from_nsp.py and its events, each pinned to one revision and offered only for the games and builds it was
# made for. Installed means aethernx fetched that revision (engines install <id>), or a checkout at it is linked (./aethernx engines link <id> <checkout>).
VARIANTS = [
    {'id': 'nx18', 'name': 'NX 18', 'role': 'variant', 'verdict': 'a-gated',
     'source': {'url': 'https://github.com/kencalx/NX18', 'revision': '7037a21b7f878054ae5b5ffaaae270fc4e96e777', 'tag': 'X2.0.3'},
     'license': 'MIT', 'generations': [1, 2], 'inputs': ['packages', 'nup', 'nx', 'dump'], 'outputs': {'1': ['mac-app', 'ipa'], '2': ['mac-app', 'ipa']},
     'platforms': ['macos', 'ios'], 'macos_min': '27.2',
     'requirements': ['Apple silicon with Metal 4, macOS 27.2 or later', 'Xcode 27.2 or 27.3, Metal compiler 32023.922 or later',
                      'Homebrew xcodegen and zstd; an arm64 Python 3.12 or later with its packages',
                      'an IPA for an A20 iPhone (iPhone 18 family, iPhone Duo) or, with --device ipad, an M3 or later iPad, on iOS or iPadOS 27.2 or later',
                      'prod.keys for Switch 1 packages'],
     'evidence': {'level': 'gameplay', 'by': 'source project',
                  'note': 'its README at the pin lists 12 Switch 2 games played on a Mac, 5 also on an iPhone 18 Pro Max; its iPad builds are untested'},
     'gates': {'macos_min': '27.2', 'xcode': ['27.2', '27.3'], 'metal_compiler_min': '32023.922', 'ios_min': '27.2', 'ios_chips': ['A20 (iPhone)', 'M3 or later (iPad)']},
     # The 12 Switch 2 titles of its README (README.md:64-79 at the pin). Their main build IDs are the build rows of the linked checkout's own profiles: the research
     # copy holds no profile files, so none is pinned here, and none of these titles is offered before a checkout at the pin is linked
     'allowlist': [{'title_id': t, 'main_build_id': None, 'from': 'the build rows of dm/games/<title ID>/game.tsv in the linked checkout'} for t in (
         '040074A01BF12000', '04007EF01F8AE000', '04003F40232DE000', '040077201BE50000', '0400C3F00006E000', '0400D4201C6EA000', '0400A3A01EE4C000',
         '0400C76024710000', '0400380020056000', '0400E88025B1A000', '0400486024DEC000', '0400245021D2C000')],
     'output_suffix': ' (NX 18)', 'work_suffix': '_nx18'},
    {'id': 'kid-with-sword-remake', 'name': 'Kid with Sword (Ocarina of Time)', 'role': 'variant', 'verdict': 'a-gated',
     'source': {'url': 'https://github.com/cheemu21/kid-with-sword-remake', 'revision': 'ecc592a4c46704ac9fe9ea169ab6620cff9ccdc4', 'tag': 'l10.5'},
     'license': 'MIT', 'generations': [2], 'inputs': ['dump'], 'outputs': {'2': ['mac-app', 'ipa']}, 'platforms': ['macos', 'ios'], 'macos_min': '26.6',
     'requirements': ['Apple silicon, macOS 26.6 or later', 'Xcode 27.2 with its iOS platform, Homebrew, Python 3.12 or later', 'about 100 GB free for the first build',
                      'the iPhone app: iOS 26 or later (its tests: an iPhone 18 Pro)', 'a dump of the base game with update v131072; no keys'],
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'self-reported measurements on an iPhone 18 Pro'},
     'gates': {'macos_min': '26.6', 'xcode': ['27.2'], 'disk_gb': 100, 'ios_min': '26'},
     'allowlist': [{'title_id': '0400486024DEC000', 'main_build_id': 'e0f3ccfaf50065ae4ea01eb5aeb13b1a', 'version': 'v131072 (1.1.1)',
                    'from': "the fork's own profile at the pin (dm/games/0400486024DEC000/game.tsv)"}],
     'output_suffix': ' (Kid with Sword)', 'work_suffix': '_kws'},
    {'id': 'no-lag-kart', 'name': 'No Lag Kart (Mario Kart World)', 'role': 'variant', 'verdict': 'a-gated', 'priority': 'low',
     'source': {'url': 'https://github.com/kingbumi31/no-lag-kart', 'revision': '033cbe594bf8e0553320bc1dc343869921b541d2'},
     'license': 'MIT', 'generations': [2], 'inputs': ['dump'], 'outputs': {'2': ['mac-app']}, 'platforms': ['macos'], 'macos_min': None,
     'requirements': ['Apple silicon', 'exactly Xcode 27.2', 'a dump of the game with update 1.8.0 (v917504); no keys'],
     'evidence': {'level': 'gameplay', 'by': 'source project',
                  'note': 'self-reported on one M2 Pro: 56 to 60 fps with one player, 21 to 30 fps split four ways. To be dropped when HorizonNative matches it after its '
                          'next sync (scripts/bench.py on the same Mac and dump)'},
     'gates': {'xcode': ['27.2']},
     'allowlist': [{'title_id': '0400C3F00006E000', 'main_build_id': 'd00e4f399e411d0613aa8d26b1c02fef', 'version': 'v917504 (1.8.0)',
                    'from': "the fork's README names update v917504; the main build is that version's row in this repository's profile"}],
     'output_suffix': ' (No Lag Kart)', 'work_suffix': '_nlk'},
    {'id': 'hooklink-engine', 'name': "HookLink's engine (dsi-hub/nxnative, Ocarina of Time on iPhone)", 'role': 'variant', 'verdict': 'a-gated',
     'source': {'url': 'https://github.com/dsi-hub/nxnative', 'revision': 'c7b4eac2ed849727c67aa451d5d21195169345f3',
                'note': "the hooklink branch HookLink's app resets to at every open; aethernx pins this commit instead and never runs that updater"},
     'license': 'MIT', 'generations': [2], 'inputs': ['dump', 'nup'], 'outputs': {'2': ['mac-app', 'ipa']}, 'platforms': ['macos', 'ios'], 'macos_min': '26.6',
     'requirements': ['as nxnative', 'its tests: an iPhone 18 Pro Max on iOS 27.2'],
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'Ocarina of Time 1.1.1 on an iPhone 18 Pro Max, 60 fps by default, dips in busy areas (HookLink 6.0; 7.0 ships this commit)'},
     'gates': {'ios_min': '27.2'},
     'allowlist': [{'title_id': '0400486024DEC000', 'main_build_id': 'e0f3ccfaf50065ae4ea01eb5aeb13b1a', 'version': 'v131072 (1.1.1)', 'from': "HookLink's README and this repository's profile"}],
     'output_suffix': ' (HookLink)', 'work_suffix': '_hooklink'},
    {'id': 'nxnative-nobc', 'name': 'nxnative-nobc (A16 iPhones)', 'role': 'variant', 'verdict': 'a-gated',
     'source': {'url': 'https://github.com/mianmuhammadse/nxnative-nobc', 'revision': 'b6b318b0454c546704f600022dbcd11d0a352cb0', 'note': 'branch no-bc: BC textures as ASTC, memory trimmed'},
     'license': 'MIT', 'generations': [1], 'inputs': ['packages', 'dump'], 'outputs': {'1': ['ipa']}, 'platforms': ['ios'], 'macos_min': '26.6',
     'requirements': ['as nxnative', 'an iPhone with an A16 chip (iPhone 14 Pro, iPhone 15) on iOS 26'],
     'evidence': {'level': 'declared', 'by': 'source project', 'note': 'README notes only: Metroid Dread and Breath of the Wild on an iPhone 15'},
     'gates': {'ios_min': '26', 'ios_chips': ['A16'], 'device_gated': True},
     'allowlist': [{'title_id': t, 'main_build_id': None, 'from': 'its README notes; the builds are the rows of its own profiles'} for t in ('010093801237C000', '01007EF00011E000')],
     'output_suffix': ' (A16)', 'work_suffix': '_nobc'},
    {'id': 'tonton-gamebox', 'name': 'TonTon Gamebox (widmonstertony/nxnative, iOS 16.1 to 17)', 'role': 'variant', 'verdict': 'a-pinned',
     'source': {'url': 'https://github.com/widmonstertony/nxnative', 'revision': 'b0a10bdb83a8cca199ee2fc87cfae3f8f9b0a553', 'note': 'a legacy Metal renderer for older iPads and iOS 16.1 to 17'},
     'license': 'MIT', 'generations': [1], 'inputs': ['packages', 'dump'], 'outputs': {'1': ['ipa']}, 'platforms': ['ios'], 'macos_min': '26.6',
     'requirements': ['as nxnative', 'an A10X or M2 iPad, or another device on iOS or iPadOS 16.1 to 17 (DM_IOS_RENDERER=legacy)'],
     'evidence': {'level': 'declared', 'by': 'source project', 'note': 'docs/fork-status.md, experimental'},
     'gates': {'ios_versions': ['16.1', '17'], 'device_gated': True},
     'output_suffix': ' (legacy iOS)', 'work_suffix': '_tonton'},
]
for _v in VARIANTS:
    _v.update(build=['build', '--engine', _v['id']], save_policy={'mode': 'own', 'note': "its apps keep their saves where that engine puts them; AetherNX moves or "
                                                                                       "shares no save between engines unless the player asks, and then only after a verified backup"},
              telemetry='nxnative-family packing: built with DM_PREWARM_UPLOAD_URL set and empty, whether or not this fork packs the prewarm inbox')

# Ports and apps of one or a few games, with releases aethernx downloads and checks (engine_sources.py). Their own windows do the build where no command line
# exists: aethernx installs them and opens them, and follows no progress then.
PORTS = [
    {'id': 'd2r-metal', 'name': 'D2R Metal (PowerBeef/d2r-metal)', 'role': 'port', 'verdict': 'a',
     'source': {'url': 'https://github.com/PowerBeef/d2r-metal', 'revision': 'cf13072ba461870d786a8a15189ba19393d5b379', 'tag': 'v2.1.0'},
     'license': 'MIT', 'generations': [1], 'inputs': ['packages'], 'outputs': {'1': ['mac-app']}, 'platforms': ['macos'], 'macos_min': '27.0',
     'requirements': ['Apple silicon (M1 or later), macOS 27.0 or later', "Diablo II: Resurrected 1.0.34.0 as packages with prod.keys, chosen in its launcher's window"],
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': '60 fps shown (30 drawn, MetalFX frame generation)'},
     'allowlist': [{'title_id': '0100726014352000', 'main_build_id': 'db0507f36b84200ac05f75d76ed5026f', 'version': '1.0.34.0', 'from': 'its README and this repository\'s profile'}],
     'telemetry': 'none found; its launcher checks GitHub for a newer release', 'adapter': 'open'},
    {'id': 'retri', 'name': 'ReTri (peiikai/ReTri, Echoes of Wisdom)', 'role': 'port', 'verdict': 'a',
     'source': {'url': 'https://github.com/peiikai/ReTri', 'revision': '2f2ff54bd4b9d184d1c778e5b3850bf577ff693c', 'tag': 'v0.2.2'},
     'license': 'MIT with a scope note', 'generations': [1], 'inputs': ['packages', 'dump'], 'outputs': {'1': ['mac-app']}, 'platforms': ['macos'], 'macos_min': '15.0',
     'requirements': ['Apple silicon, macOS 15 or later', 'Echoes of Wisdom 1.0.0 to 1.1.0'],
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'beta'},
     'allowlist': [{'title_id': '01008CF01BAAC000', 'main_build_id': None, 'version': '1.0.0 to 1.1.0', 'from': 'its tools/recomplauncher.json'}],
     'telemetry': 'an update check at launch, off with LARECOMP_NO_UPDATE_CHECK=1 in every run', 'adapter': 'recomp'},
    {'id': 'bowshot', 'name': 'Bowshot (xBritik/Bowshot, Ocarina of Time)', 'role': 'port', 'verdict': 'a-gated',
     'source': {'url': 'https://github.com/xBritik/Bowshot', 'revision': '501ae94662119d7207c55ee65c062102377efa78', 'tag': 'v0.3.1'},
     'license': 'MIT', 'generations': [2], 'inputs': ['nup', 'packages', 'dump'], 'outputs': {'2': ['mac-app']}, 'platforms': ['macos'], 'macos_min': '26.6',
     'requirements': ['Apple silicon, 16 GB recommended, macOS 26.6 or later', 'Xcode 27.2 with the Metal toolchain; uv, zstd and glslangValidator (its setup screen installs them)'],
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'M3 Pro 18 GB reports (docs/perf-reports/)'},
     'allowlist': [{'title_id': '0400486024DEC000', 'main_build_id': 'e0f3ccfaf50065ae4ea01eb5aeb13b1a', 'version': 'v131072 (1.1.1)', 'from': 'its game.tsv'}],
     'telemetry': 'no prewarm inbox; its update check is off with DM_UPDATE_CHECK=0 in every run', 'adapter': 'bowshot', 'output_suffix': ' (Bowshot)', 'work_suffix': '_bowshot'},
    {'id': 'nativenavi', 'name': 'NativeNavi (SailorSnoW/nativenavi, Ocarina of Time)', 'role': 'port', 'verdict': 'a-gated',
     'source': {'url': 'https://github.com/SailorSnoW/nativenavi', 'revision': '78b47cebf9d87ea1d074123d62f7c3e9b3b97444', 'tag': 'v0.1.0'},
     'license': 'MIT', 'generations': [2], 'inputs': ['nup'], 'outputs': {'2': ['mac-app']}, 'platforms': ['macos'], 'macos_min': '26.6',
     'requirements': ['Apple silicon, macOS 26.6 or later, Xcode 27.2', 'a NUP of the base game 1.0.0, or with update 1.1.1', 'its own window installs its Python and Rust'],
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': '60 fps, Kakariko about 37 fps, M2 Pro; the only engine recording 1.0.0 (v0)'},
     'allowlist': [{'title_id': '0400486024DEC000', 'main_build_id': 'e0f3ccfaf50065ae4ea01eb5aeb13b1a', 'version': 'v131072 (1.1.1)', 'from': 'its setup.json and game.tsv'},
                   {'title_id': '0400486024DEC000', 'main_build_id': None, 'version': 'v0 (1.0.0), main 33fa6c2c…', 'from': 'its setup.json'}],
     'telemetry': 'none found', 'adapter': 'open'},
    {'id': 'macnativegames', 'name': 'MacNativeGames (MNG Launcher)', 'role': 'port', 'verdict': 'a-gated',
     'source': {'url': 'https://github.com/ly05010419/MacNativeGames', 'revision': '915810b1c247b51ffb321baa6d087eff8e6b1c74', 'tag': 'launcher-v1.3.0'},
     'license': 'MIT (with LGPL ffmpeg and a disputed FXAA licence)', 'generations': [1, 2], 'inputs': ['packages', 'nup'], 'outputs': {'1': ['mac-app'], '2': ['mac-app']},
     'platforms': ['macos'], 'macos_min': '26.0',
     'requirements': ['Apple silicon', 'the exact game versions of each port (games/<id>/assets/expected-v*.json)', 'Mac only: on an iPhone its reports can be turned off only after install'],
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'Tears of the Kingdom 1.4.3 at 84-105 fps on an M4 Mac mini (docs/test-records.md); 33 titles in its README'},
     'allowlist_from': 'verified games: a port exists only for the titles its README lists (scripts/verified_games.tsv)',
     'telemetry': 'usage statistics, build errors and crash reports are on by default: aethernx writes usage-stats-off, build-errors-off and crash-reports-off in '
                  '~/Library/Application Support/MacNativeGames before it first opens the launcher, and again before each opening (each is read at the moment of '
                  'sending, so the first report is stopped too: shared/runtime/mng_active.h, tools/builder_jobs/build_errors.py and error_reports.py at 915810b1)',
     'adapter': 'open'},
    {'id': 'lasrecomp', 'name': "LAS Recomp (Link's Awakening)", 'role': 'port', 'verdict': 'a-deferred',
     'source': {'url': 'https://github.com/peiikai/LASRecomp', 'revision': 'fe4379481085f020b54e30228f308d8fbeb31291', 'tag': 'v0.6.4'},
     'license': 'MIT with a scope note (GPL helpers)', 'generations': [1], 'inputs': ['packages', 'dump'], 'outputs': {'1': ['mac-app']}, 'platforms': ['macos'], 'macos_min': '15.0',
     'requirements': ['Apple silicon (M1 or later), macOS 15 or later', "Link's Awakening 1.0.0, 1.0.1 or 1.1.0"],
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'beta, no fps published'},
     'allowlist': [{'title_id': '01006BB00C6F0000', 'main_build_id': None, 'version': '1.0.0, 1.0.1, 1.1.0', 'from': 'its runtime/game_addresses/versions.h'}],
     'telemetry': 'an update check, off with LARECOMP_NO_UPDATE_CHECK=1 when aethernx opens it', 'adapter': 'open',
     'reason': T('engines.reason_lasrecomp')},
    {'id': 'skywardrecomp', 'name': 'SkywardRecomp (Skyward Sword HD 1.0.0)', 'role': 'port', 'verdict': 'a-deferred',
     'source': {'url': 'https://github.com/Ramasanjaya22/SkywardRecomp', 'revision': 'a1a74a0ef9258ad1fffeb788f18edfbfe6261c1e', 'tag': 'v0.9.1'},
     'license': 'MIT with a scope note', 'generations': [1], 'inputs': ['packages', 'nup', 'dump'], 'outputs': {'1': ['mac-app']}, 'platforms': ['macos'], 'macos_min': '15.0',
     'requirements': ['the 1.0.0 base game (v0), without its update', 'prod.keys for packages; none for a NUP'],
     'evidence': {'level': 'launched', 'by': 'source project', 'note': 'an experimental, unsigned Mac build; its own claims are of Windows'},
     'allowlist': [{'title_id': '01002DA013484000', 'main_build_id': None, 'version': 'v0 (1.0.0)', 'from': 'its recomplauncher.json'}],
     'telemetry': 'an update check, off with LARECOMP_NO_UPDATE_CHECK=1 in every run', 'adapter': 'recomp',
     'reason': T('engines.reason_skywardrecomp')},
    {'id': 'sf2recomp', 'name': 'sf2recomp (Shadow Fight 2)', 'role': 'port', 'verdict': 'a-deferred',
     'source': {'url': 'https://github.com/bipinkrish/sf2recomp', 'revision': '0924cf02663e04c80b7a2df77ba394ca7ced4474', 'tag': 'v0.2.0'},
     'license': 'MIT (with licences/)', 'generations': [1], 'inputs': ['packages'], 'outputs': {'1': ['mac-app']}, 'platforms': ['macos'], 'macos_min': None,
     'requirements': ['a combined base and update NSP with prod.keys'],
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'a macOS build in v0.2.0; v0.3.0 has no assets'},
     'telemetry': 'none seen', 'adapter': 'none',
     'reason': T('engines.reason_sf2recomp')},
]
for _p in PORTS:
    _p.setdefault('build', ['build', '--engine', _p['id']] if _p['adapter'] != 'none' else None)
    _p.setdefault('save_policy', {'mode': 'own', 'note': 'its own saves, where that engine keeps them'})

DEFERRED = [   # a-deferred with no adapter: what it waits on
    {'id': 'napple', 'name': 'Napple (erostalevi/Napple)', 'role': 'generalist engine', 'verdict': 'a-deferred',
     'source': {'url': 'https://github.com/erostalevi/Napple', 'revision': 'f02c55613f3bcde4215ed070d1a7cef2129214b2', 'tag': 'v0.1.41'},
     'license': 'MIT text (GitHub: NOASSERTION)', 'generations': [1], 'build': None,
     'evidence': {'level': 'first frame', 'by': 'source project', 'note': 'Super Mario Odyssey 1.0.0: in game, 3D picture black (compat/matrix.json)'},
     'reason': T('engines.reason_napple')},
]
for _d in DEFERRED: _d['status'] = 'deferred'

AS = '~/Library/Application Support/'
DETECTED = [   # (b): found by the existence of these paths in /Applications, ~/Applications and Application Support; nothing in them is read, run or written
    {'id': 'nxnative-app', 'name': 'NxNative.app (seedds/nxnative gui/)', 'role': 'front end', 'license': 'MIT', 'generations': [1, 2],
     'source': {'url': 'https://github.com/seedds/nxnative', 'revision': '62fa934c328f0552e19dff110b3821f7709513a5'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'DMG releases'}, 'apps': ['NxNative.app'], 'folders': [AS + 'nxnative'],
     'reason': T('engines.reason_nxnative_app')},
    {'id': 's2arm', 'name': 'S2Arm', 'role': 'front end', 'license': 'Apache-2.0 (with MIT, zlib and a GPL bash)', 'generations': [1, 2],
     'source': {'url': 'https://github.com/jhaizhou-ops/S2Arm', 'revision': '154b168b8b0f539c3b6b73920bd64e2dda4042ef'},
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'iPhone runs with a gameplay screenshot each, in docs/名单_真机验证.tsv and docs/兼容实测.tsv; its 95% is a count of builds, not of play'},
     'apps': ['S2Arm.app'], 'folders': [AS + 'S2Arm'],
     'reason': T('engines.reason_s2arm')},
    {'id': 'hermit', 'name': 'Hermit (azmasm/switch2mac)', 'role': 'front end', 'license': 'MIT (with GPL Recompia and nx2_lower)', 'generations': [1, 2],
     'source': {'url': 'https://github.com/azmasm/hermit', 'revision': 'c3f18b5ce7c3c26fdf7d239c41c87161f7b78dc9'},
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'Mario Kart World start to finish; most other rows relay nxnative'},
     'apps': ['Hermit.app'], 'folders': [AS + 'Hermit'],
     'reason': T('engines.reason_hermit')},
    {'id': 'd2r-mobile', 'name': 'D2R Mobile (jhaizhou-ops/d2r-mobile)', 'role': 'port', 'license': 'MIT (with game-derived tables)', 'generations': [1],
     'source': {'url': 'https://github.com/jhaizhou-ops/d2r-mobile', 'revision': '13fe1eddf8377c59b90ee943922cf340d875abcb'},
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'a closed iOS beta; its Mac app not hand-run (docs/MAC.md:7)'},
     'apps': ['D2R Mobile.app'], 'folders': [AS + 'D2R Mobile'],
     'reason': T('engines.reason_d2r_mobile')},
    {'id': 'nx2apple', 'name': 'NX2Apple', 'role': 'front end', 'license': 'MIT', 'generations': [1, 2],
     'source': {'url': 'https://github.com/LNPANDY/NX2Apple', 'revision': 'c2a619b3b56dee88531f14936442a29f1d8e1acd'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'relays its engines\' reports'},
     'apps': ['NX2Apple.app'], 'folders': [AS + 'NX2Apple'], 'reason': T('engines.reason_nx2apple')},
    {'id': 'nx-port-studio', 'name': 'NX Port Studio', 'role': 'front end', 'license': 'MIT', 'generations': [1],
     'source': {'url': 'https://github.com/RobiiAragon/NX-Port-Studio', 'revision': '91565ac207f5604fce1336efda3b84425287c579'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'first-person reports'},
     'apps': ['NX Port Studio.app'], 'folders': [AS + 'NX Port Studio'], 'reason': T('engines.reason_nx_port_studio')},
    {'id': 'lumanx', 'name': 'LumaNX', 'role': 'front end', 'license': 'MIT (with GPL-2.0 zbic)', 'generations': [1, 2],
     'source': {'url': 'https://github.com/Xc1Ym/LumaNX', 'revision': '80790af0f145515a5abb66901f12f7a2b9241bc5'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'synthetic tests'},
     'apps': ['LumaNX.app'], 'folders': [], 'reason': T('engines.reason_lumanx')},
    {'id': 'nx-play', 'name': 'NX Play (varyform/nx-native-wrapper)', 'role': 'front end', 'license': 'MIT', 'generations': [1, 2],
     'source': {'url': 'https://github.com/varyform/nx-native-wrapper', 'revision': 'a0876c650d06e96974e88e9976486717daf2e28b'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'notarized DMG'},
     'apps': ['NX Play.app'], 'folders': [AS + 'NX Play'], 'reason': T('engines.reason_nx_play')},
    {'id': 'cartouche', 'name': 'Cartouche (cartouche-app/Cartouche)', 'role': 'front end', 'license': 'AGPL-3.0', 'generations': [1, 2],
     'source': {'url': 'https://github.com/cartouche-app/Cartouche', 'revision': 'df01320705a42a8beabce81ff7c61874e66ada59'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'signed IPAs and a Builder disk image'},
     'apps': ['Cartouche Builder.app'], 'folders': [], 'reason': T('engines.reason_cartouche')},
    {'id': 'docked', 'name': 'Docked (Tyrus707/Docked)', 'role': 'front end', 'license': 'MIT', 'generations': [1, 2],
     'source': {'url': 'https://github.com/Tyrus707/Docked', 'revision': 'fc1f4a01f4f2ce63695160a26051371a86350170'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'signed releases'},
     'apps': ['Docked.app'], 'folders': [], 'reason': T('engines.reason_docked')},
    {'id': 'nxnative-easy', 'name': 'nxnative Easy (nalancer08/nxnative-easy)', 'role': 'front end', 'license': 'MIT', 'generations': [1, 2],
     'source': {'url': 'https://github.com/nalancer08/nxnative-easy', 'revision': '7d0cb10f7e670389d0bb45d3abc5490c4f7510b2'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'releases with SHA256SUMS'},
     'apps': [], 'folders': [], 'reason': T('engines.reason_nxnative_easy')},
    {'id': 'cartridge', 'name': 'Cartridge (Eriksrevenge1/Cartridge)', 'role': 'front end', 'license': 'MIT', 'generations': [1, 2],
     'source': {'url': 'https://github.com/Eriksrevenge1/Cartridge', 'revision': '8bdad66f4d11deec2c74927d775098d2f29afe6e'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'releases with GitHub digests only'},
     'apps': [], 'folders': [], 'reason': T('engines.reason_cartridge')},
    {'id': 'nxlaunch', 'name': 'nxLaunch and nxCompile (LowRezBandit)', 'role': 'front end', 'license': 'GPL-3.0', 'generations': [1, 2],
     'source': {'url': 'https://github.com/LowRezBandit/nxlaunch', 'revision': 'ef608cc969856975ecb501ff5c8a8a1e07dae21c', 'note': 'nxCompile: LowRezBandit/nxcompile at 1a9511bb'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'ZIP releases, no checksums'},
     'apps': [], 'folders': [], 'reason': T('engines.reason_nxlaunch')},
    {'id': 'ateliernx', 'name': 'AtelierNX (TmzVQS/AtelierNX)', 'role': 'front end', 'license': 'GPL-3.0', 'generations': [1, 2],
     'source': {'url': 'https://github.com/TmzVQS/AtelierNX', 'revision': '3679911f57084e4aa5d6d3e7eb718e936a907bad'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'ZIP releases, no checksums'},
     'apps': [], 'folders': [], 'reason': T('engines.reason_ateliernx')},
    {'id': 'ibuilder', 'name': 'iBuilder (Absenti/iBuilder, builds on the iPhone)', 'role': 'front end', 'license': 'MIT', 'generations': [1],
     'source': {'url': 'https://github.com/Absenti/iBuilder', 'revision': 'aaf8104223eb96726d8009ca4c389209de4fdfad', 'tag': 'v0.2.6'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'an IPA with its .sha256 and a SideStore source'},
     'apps': [], 'folders': [], 'reason': T('engines.reason_ibuilder')},
]
for _d in DETECTED:
    _d.update(verdict='b', build=None)

EXCLUDED = [   # (c): not offered; the reason cites what anyone can read at that revision
    {'id': 'kartnative', 'name': 'kartnative (pahorema)', 'role': 'variant', 'license': 'MIT', 'generations': [2],
     'source': {'url': 'https://github.com/pahorema/kartnative', 'revision': '47f2d1d5c8298a562190dd0493da8a4eb18e4626'},
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'screenshots on an M5 Pro; scenery objects vanish'},
     'reason': T('engines.reason_kartnative')},
    {'id': 'hermit-builds', 'name': 'hermit-builds (azmasm)', 'role': 'variant', 'license': 'MIT (with GPL nx2_lower)', 'generations': [2],
     'source': {'url': 'https://github.com/azmasm/hermit-builds', 'revision': '9f199ebb2023522ac13ce46aecc1ce529a69881f'},
     'evidence': {'level': 'declared', 'by': 'source project', 'note': ''},
     'reason': T('engines.reason_hermit_builds')},
    {'id': 'pokopia-native', 'name': 'pokopia-native (azmasm mirror)', 'role': 'port', 'license': 'MIT (with GPL ampere-lower)', 'generations': [2],
     'source': {'url': 'https://github.com/azmasm/pokopia-native', 'revision': '8cd7095f5d90d1a770d0461c78f0315921a96a91'},
     'evidence': {'level': 'declared', 'by': 'source project', 'note': 'a mirror'},
     'reason': "a mirror of another author's port, synced every 6 hours, with GPL ampere-lower and its own @@{json} event lines"},   # not a message: {json} is its own text
    {'id': 'nxrt', 'name': 'nxrt (fedebuonco)', 'role': 'port', 'license': 'Unlicense', 'generations': [1],
     'source': {'url': 'https://github.com/fedebuonco/nxrt', 'revision': 'c41d913a27c5400984dcfc8ac2c384b32e477849'},
     'evidence': {'level': 'launched', 'by': 'source project', 'note': 'Fire Emblem: Three Houses plays, by its CHANGELOG.md:39-41'},
     'reason': T('engines.reason_nxrt')},
    {'id': 'nathsou-nx', 'name': 'nx (nathsou)', 'role': 'port', 'license': 'none for its own code (its LASRecomp parts are MIT)', 'generations': [1],
     'source': {'url': 'https://github.com/nathsou/nx', 'revision': '46b6729f3535e6fedca09fe024971e26b81d8fe5'},
     'evidence': {'level': 'launched', 'by': 'source project', 'note': 'scripted runs'},
     'reason': T('engines.reason_nathsou_nx')},
    {'id': 'metalnx', 'name': 'MetalNX', 'role': 'front end', 'license': 'MIT text with extra headers', 'generations': [1],
     'source': {'url': 'https://github.com/krushant1122/MetalNX', 'revision': 'b7775620290621196c28ca28e9f6d7ad089d1ec3'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': ''},
     'reason': T('engines.reason_metalnx')},
    {'id': 'nxnative-easy-builder', 'name': 'NXNative Easy Builder', 'role': 'front end', 'license': 'GPL-3.0 (MIT sub-folders)', 'generations': [1, 2],
     'source': {'url': 'https://github.com/royilkom-alt/NXNative-Easy-Builder', 'revision': 'a5dec776fac936ebaaa7f4e01b45d0c561501249'},
     'evidence': {'level': 'declared', 'by': 'source project', 'note': ''},
     'reason': T('engines.reason_nxnative_easy_builder')},
    {'id': 'tvport', 'name': 'TVPort', 'role': 'variant', 'license': 'MIT', 'generations': [1],
     'source': {'url': 'https://github.com/68hctmzzjf-svg/TVPort', 'revision': '0b0c2d657d73119afe402592401d7d8861a8e691'},
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'three games on an Apple TV 4K'},
     'reason': T('engines.reason_tvport')},
    {'id': 'ac-recomp', 'name': 'AC-Recomp', 'role': 'port', 'license': 'MIT with a scope note', 'generations': [1],
     'source': {'url': 'https://github.com/swaymun/AC-Recomp', 'revision': '80c50158e51a9fe1d0ba9d4827bfd9e54c795a2d'},
     'evidence': {'level': 'first frame', 'by': 'source project', 'note': 'Astral Chain 1.0.0 reaches its opening and the File 01 chase at 30 fps'},
     'reason': T('engines.reason_ac_recomp')},
    {'id': 'recompia', 'name': 'Recompia (Dittobyte/Recompia, Pokopia)', 'role': 'port', 'license': 'GPL-3.0', 'generations': [2],
     'source': {'url': 'https://github.com/Dittobyte/Recompia', 'revision': 'af770d16689b3d494a9875d3bcd79b787bd37060'},
     'evidence': {'level': 'launched', 'by': 'source project', 'note': 'Pokopia 3.0.0 and 2.0.1a'},
     'reason': T('engines.reason_recompia')},
    {'id': 'visionos-nxnative', 'name': 'nxnative for visionOS (KateWilkins/nxnative)', 'role': 'variant', 'license': 'MIT', 'generations': [1],
     'source': {'url': 'https://github.com/KateWilkins/nxnative', 'revision': '636665a58a6c897f8e7cbbb0c88ddb46a4c1505f'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'tested in the simulator only'},
     'reason': T('engines.reason_visionos_nxnative')},
    {'id': 'lumysia-nxnative', 'name': 'Lumysia/nxnative', 'role': 'variant', 'license': 'MIT', 'generations': [1, 2],
     'source': {'url': 'https://github.com/Lumysia/nxnative', 'revision': '9e2621ea2f8e6ce62f50f68c6b767be89c65d82a'},
     'evidence': {'level': 'declared', 'by': 'source project', 'note': 'upstream\'s games'},
     'reason': T('engines.reason_lumysia_nxnative')},
    {'id': 'greenkid-mv', 'name': 'GreenKid-MV (adi0900/GreenKid-MV)', 'role': 'port', 'license': 'MIT', 'generations': [2],
     'source': {'url': 'https://github.com/adi0900/GreenKid-MV', 'revision': 'a4b8384b4f77ca4629308e148b8eab2057b9f636'},
     'evidence': {'level': 'launched', 'by': 'source project', 'note': 'Ocarina of Time v131072, a preview'},
     'reason': T('engines.reason_greenkid_mv')},
    {'id': 'totk-mobile', 'name': 'totk-mobile (OJZen/totk-mobile)', 'role': 'port', 'license': 'Apache-2.0', 'generations': [1],
     'source': {'url': 'https://github.com/OJZen/totk-mobile', 'revision': '6d4c1d36c67c71fa303404c475c4c7ba4a7f2823'},
     'evidence': {'level': 'declared', 'by': 'source project', 'note': ''},
     'reason': T('engines.reason_totk_mobile')},
    {'id': 'nx-pocket', 'name': 'nx-pocket (zkkzkk/nx-pocket)', 'role': 'front end', 'license': 'MIT', 'generations': [1],
     'source': {'url': 'https://github.com/zkkzkk/nx-pocket', 'revision': '9c80cb793df2c2032e3f01153585a13150c7925d'},
     'evidence': {'level': 'compiled', 'by': 'source project', 'note': 'an IPA and a Mac ZIP with SHA256SUMS'},
     'reason': T('engines.reason_nx_pocket')},
    {'id': 'ibuhs-ios', 'name': 'iPhone ports on NX 18 (ibuhs)', 'role': 'variant', 'license': 'none for its patches (NX 18 is MIT)', 'generations': [1, 2],
     'source': {'url': 'https://github.com/ibuhs/HogwartsiOS', 'revision': '17e0851cf1a443f58e50e7d4d607bcf51fb8efaa',
                'note': 'one repository for each game, since 2026-12-19; read here: Hogwarts Legacy'},
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'Hogwarts Legacy 1.0.5 on an iPhone Duo, 54.7 fps on average'},
     'reason': T('engines.reason_ibuhs_ios')},
    {'id': 'stonejing-nxnative', 'name': 'nxnative (stonejing, LLVM)', 'role': 'generalist engine', 'license': 'MIT (with GPL-3.0 third_party/eden)', 'generations': [1, 2],
     'source': {'url': 'https://github.com/stonejing/nxnative', 'revision': '7bd21474bc7780960987b5571a723ce0f21b5f4a', 'note': "not a fork of seedds/nxnative, whose name it has"},
     'evidence': {'level': 'gameplay', 'by': 'source project', 'note': 'Captain Toad at 60 fps on a Mac; the rest of its list is of Windows (README.md)'},
     'reason': T('engines.reason_stonejing_nxnative')},
]
for _x in EXCLUDED:
    _x.update(verdict='c', build=None, status='excluded')


# Repositories never suggested, linked or downloaded (plan-context research 2026-12-19, §6: each checked from its metadata, no payload downloaded; nxforge from its workflow, 2026-12-23). A download
# whose URL names one of them is refused (engine_sources.check_url), and no record or verified game links one. Owner/name, compared without letter case.
BLOCKLIST = [
    {'repo': 'wekwaka/tomodachi-life-ios', 'reason': T('engines.blocked_wekwaka_tomodachi_life_ios')},
    {'repo': 'slavich33/nxnative', 'reason': T('engines.blocked_slavich33_nxnative')},
    {'repo': 'Ryriem/acnh-ios-nxnative', 'reason': T('engines.blocked_ryriem_acnh_ios_nxnative')},
    {'repo': 'Vastrilliant/LoR-NX', 'reason': T('engines.blocked_vastrilliant_lor_nx')},
    {'repo': 'DevZer0D4Y/P4G-iOS', 'reason': T('engines.blocked_devzer0d4y_p4g_ios')},
    {'repo': 'littckerQiu/witchspringr-ios', 'reason': T('engines.blocked_littckerqiu_witchspringr_ios')},
    {'repo': 'eyasbzour/nxnative-online', 'reason': T('engines.blocked_eyasbzour_nxnative_online')},
    {'repo': 'user99672223/rl-nxnative-a16', 'reason': T('engines.blocked_user99672223_rl_nxnative_a16')},
    {'repo': 'rennan101us/nxnative_Launcher', 'reason': T('engines.blocked_rennan101us_nxnative_launcher')},
    {'repo': 'optimalabsistem/NusaNX', 'reason': T('engines.blocked_optimalabsistem_nusanx')},
    {'repo': 'nxnative/nxnative', 'reason': T('engines.blocked_nxnative_nxnative')},
    {'repo': 'ao3zhan/s2arm', 'reason': T('engines.blocked_ao3zhan_s2arm')},
    {'repo': '26ashik/nsp-box-switch-recompiler-pc', 'reason': T('engines.blocked_26ashik_nsp_box_switch_recompiler_pc')},
    {'repo': 'YillBrealone/nxnative-pocket-builder', 'reason': T('engines.blocked_yillbrealone_nxnative_pocket_builder')},
    {'repo': 'YillBrealone/nxnative-pocket-builder-v2', 'reason': T('engines.blocked_yillbrealone_nxnative_pocket_builder_v2')},
    {'repo': 'mizukico/nxnative-runner', 'reason': T('engines.blocked_mizukico_nxnative_runner')},
    {'repo': 'akiltermizi-glitch/nxnative-ipa-builder', 'reason': T('engines.blocked_akiltermizi_glitch_nxnative_ipa_builder')},
    {'repo': '2206871401/nxnative-ios-build', 'reason': T('engines.blocked_2206871401_nxnative_ios_build')},
    {'repo': 'Cyclops3420/nxnative-cloud-studio', 'reason': T('engines.blocked_cyclops3420_nxnative_cloud_studio')},
    {'repo': 'debeanz/nxkit', 'reason': T('engines.blocked_debeanz_nxkit')},
    {'repo': 'alfaizusman/nxforge', 'reason': T('engines.blocked_alfaizusman_nxforge')},
    {'repo': 'inacio110/nxnativeintel-intel', 'reason': T('engines.blocked_inacio110_nxnativeintel_intel')},
]
_BLOCKED = {b['repo'].casefold(): b for b in BLOCKLIST}


def blocked(repo):   # the blocklist entry of owner/name (a GitHub URL works too), or None
    m = re.match(r'(?:https?://(?:www\.)?github\.com/)?([^/\s]+/[^/\s#?]+?)(?:\.git)?(?:[/#?].*)?$', str(repo).strip())
    return _BLOCKED.get(m[1].casefold()) if m else None


def refuse_blocked(repo):
    if (b := blocked(repo)): raise EngineError('blocked', f'{b["repo"]} is on AetherNX\'s blocklist and is never downloaded: {b["reason"]}')


def records():   # every record, in the order Studio lists them
    return [HORIZONNATIVE, NXKIT, NXNATIVE, *VARIANTS, *PORTS, *DEFERRED, *DETECTED, *EXCLUDED]


def record(engine_id):
    return next((r for r in records() if r['id'] == engine_id), None)


# ---- installed nxkit ----

def read_json(path, default=None):
    try:
        with open(path, encoding='utf-8') as f: return json.load(f)
    except (OSError, ValueError): return default


def write_json(path, data):   # whole or not at all: a temporary file beside it, renamed over it
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f'.{path.name}.{os.getpid()}.tmp')
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1) + '\n', encoding='utf-8')
    os.replace(tmp, path)


@contextlib.contextmanager
def locked(path, wait=True):
    """An exclusive lock (flock) on the file path, held for the block. wait False: BlockingIOError at once when another process holds it"""
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, 'a') as f:
        fcntl.flock(f, fcntl.LOCK_EX if wait else fcntl.LOCK_EX | fcntl.LOCK_NB)
        try: yield
        finally: fcntl.flock(f, fcntl.LOCK_UN)


def records_lock():   # one read-modify-write of state.json, apps.json or variants.json at a time, whichever process does it (two builds ending together kept one record)
    return locked(engines_home() / '.records.lock')


def nxkit_state():   # nxkit/state.json: {schema, active, previous, versions: {version: {installed, release, macos_min, sha256, key}}}
    st = read_json(nxkit_root() / 'state.json', {})
    if not isinstance(st, dict) or not isinstance(st.get('versions'), dict): st = {}
    return {'schema': 1, 'active': st.get('active'), 'previous': st.get('previous'), 'versions': st.get('versions', {})}


def nxkit_active():   # (version, folder, record) of the active version when its folder holds both programs, else None; nothing is hashed here (verify_installed does)
    st = nxkit_state()
    v = st['active']
    if not isinstance(v, str) or not VERSION.fullmatch(v): return None
    folder = nxkit_root() / v
    if not all((folder / p).is_file() for p in PROGRAMS): return None
    rec = st['versions'].get(v)
    return (v, folder, rec if isinstance(rec, dict) else {})


def nxkit_runs_here(macos_min):   # None when this Mac can run a release asking for macos_min, else why not
    if not apple_silicon(): return T('engines.nxkit_apple_silicon')
    here, need = this_macos(), version_tuple(macos_min or '')
    if need is None: return T('engines.no_macos_min', value=repr(macos_min))
    if here is None: return T('engines.nxkit_macos_only')
    if here < need: return T('engines.release_needs_macos', need=shown(need), here=shown(here))
    return None


# ---- checking a release ----

def sha256_of(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        while chunk := f.read(1 << 20): h.update(chunk)
    return h.hexdigest()


def parse_sums(data):   # SHA256SUMS: "<64 hex digits>  <name>" per line (shasum's form; '*' marks binary mode) → {name: digest}
    out = {}
    for n, line in enumerate(data.decode('utf-8', 'replace').splitlines(), 1):
        if not line.strip(): continue
        m = re.fullmatch(r'([0-9a-fA-F]{64}) [ *](.+)', line.rstrip('\r'))
        if not m: raise EngineError('checksums', f'SHA256SUMS line {n} is not "<SHA-256>  <file>"')
        name, digest = m[2], m[1].lower()
        if out.get(name, digest) != digest: raise EngineError('checksums', f'SHA256SUMS gives {name} two different checksums')
        out[name] = digest
    return out


def read_signature(path):   # SHA256SUMS.sig: the 64-byte signature in base64, on one line
    try: text = path.read_text(encoding='ascii').strip()
    except (OSError, UnicodeDecodeError) as e: raise EngineError('signature', f'{path.name} cannot be read ({e})') from e
    try: sig = base64.b64decode(text, validate=True)
    except ValueError as e: raise EngineError('signature', f'{path.name} is not one line of base64') from e
    if len(sig) != 64: raise EngineError('signature', f'{path.name} holds {len(sig)} bytes; an Ed25519 signature has 64')
    return sig


def check_signature(sums, sig_path, checks):
    sig = read_signature(sig_path)
    key = next((k for k in NXKIT_RELEASE_KEYS if ed25519_verify(k, sums, sig)), None)
    if key is None: raise EngineError('signature', "SHA256SUMS.sig is not a signature of this SHA256SUMS by nxkit's release key: the files were changed, or are not nxkit's")
    checks.append({'key': 'signature', 'ok': True, 'detail': f'SHA256SUMS signed by the nxkit release key {key_id(key)} (Ed25519)'})
    return key


def check_version(version, checks):
    v = VERSION.fullmatch(version or '')
    if not v: raise EngineError('version', f'{version!r} is not a version nxkit releases carry (X.Y.Z)')
    t = tuple(int(g) for g in v.groups())
    if NXKIT_GPL[0] <= t <= NXKIT_GPL[1]:
        raise EngineError('license', f'nxkit {version} is one of the releases 0.9.3 to 0.10.0, published under GPL-3.0-only: AetherNX does not install them. Take a later release')
    checks.append({'key': 'license', 'ok': True, 'detail': f'nxkit {version} is published under the MIT License'})
    return t


def check_files(folder, sums, root, checks):   # the two programs and the manifest, against SHA256SUMS
    digests = {}
    for name in SUMMED:
        want = sums.get(f'{root}/{name}')
        if want is None: raise EngineError('checksums', f'SHA256SUMS lists no {root}/{name}')
        if not (folder / name).is_file() or (folder / name).is_symlink(): raise EngineError('layout', f'the release has no file {name}')
        got = digests[name] = sha256_of(folder / name)
        if got != want: raise EngineError('hash', f'{name} does not match SHA256SUMS (SHA-256 {got[:16]}…, listed {want[:16]}…): it was changed after the release was signed')
    checks.append({'key': 'checksums', 'ok': True, 'detail': f'{", ".join(SUMMED)} match SHA256SUMS'})
    return digests


def check_manifest(folder, version, digests, checks):
    """MANIFEST.json as nxkit's front ends read it: {"format": 1, "version", "platform": "macos", "arch": "arm64", "macos_min", "files": {"nxb", "nxkit-host"}}. format
    changes only with the ZIP's layout (nxkit's README), so a later one is refused rather than guessed at"""
    try: man = json.loads((folder / 'MANIFEST.json').read_text(encoding='utf-8'))
    except (OSError, ValueError) as e: raise EngineError('manifest', f'MANIFEST.json cannot be read ({e})') from e
    if not isinstance(man, dict): raise EngineError('manifest', 'MANIFEST.json is not an object')
    if man.get('format') != 1: raise EngineError('manifest-format', f'MANIFEST.json has format {man.get("format")!r}; aethernx reads format 1 only')
    if man.get('platform') != 'macos': raise EngineError('platform', f'the release is for {man.get("platform")!r}, not macos')
    if man.get('arch') != 'arm64': raise EngineError('arch', f'the release is for {man.get("arch")!r}, not arm64 (Apple silicon)')
    if man.get('version') != version: raise EngineError('version', f'MANIFEST.json says version {man.get("version")!r}, the release folder {version}')
    files = man.get('files')
    if not isinstance(files, dict): files = {}
    for p in PROGRAMS:
        if str(files.get(p, '')).lower() != digests[p]: raise EngineError('manifest-hash', f'MANIFEST.json gives {p} another checksum than the file has')
    if version_tuple(man.get('macos_min', '')) is None: raise EngineError('manifest', f'MANIFEST.json has no readable macos_min ({man.get("macos_min")!r})')
    checks.append({'key': 'manifest', 'ok': True, 'detail': f'format 1, macos, arm64, macos_min {man["macos_min"]}, both programs\' checksums'})
    return man


def check_this_mac(man, checks):
    if not apple_silicon(): raise EngineError('apple-silicon', 'nxkit runs on Apple silicon only, and this Mac is not one')
    checks.append({'key': 'apple-silicon', 'ok': True, 'detail': 'Apple silicon'})
    why = nxkit_runs_here(man['macos_min'])
    if why: raise EngineError('macos', why)
    here = this_macos()
    checks.append({'key': 'macos', 'ok': True, 'detail': f'macOS {shown(here) if here else "?"}, the release needs {man["macos_min"]} or later'})


class Release:
    def __init__(self, folder, sums, sig, archive, unpacked, version):
        self.folder, self.sums, self.sig, self.archive, self.unpacked, self.version = folder, sums, sig, archive, unpacked, version
        self.root = f'nxb-v{version}-macos-arm64'


def find_release(path):
    """A release the person downloaded: nxb-v<version>-macos-arm64.zip with SHA256SUMS and SHA256SUMS.sig beside it; a folder holding the three (or the ZIP's
    folder unpacked in place of the ZIP); or that unpacked folder itself, with the two files beside it"""
    p = Path(path).expanduser().absolute()
    archive = unpacked = None
    if p.is_file():
        if not ZIP_NAME.fullmatch(p.name): raise EngineError('input', f'{p.name} is not an nxkit release for the Mac (nxb-v<version>-macos-arm64.zip)')
        folder, archive = p.parent, p
    elif p.is_dir() and DIR_NAME.fullmatch(p.name) and (p / 'nxb').exists():
        folder, unpacked = p.parent, p
    elif p.is_dir():
        folder = p
        zips = sorted(q for q in p.iterdir() if q.is_file() and ZIP_NAME.fullmatch(q.name))
        dirs = sorted(q for q in p.iterdir() if q.is_dir() and DIR_NAME.fullmatch(q.name))
        if len(zips) > 1: raise EngineError('input', f'{p} holds more than one nxkit release ({", ".join(q.name for q in zips)}): give the ZIP to install')
        if zips: archive = zips[0]
        elif len(dirs) == 1: unpacked = dirs[0]
        else: raise EngineError('input', f'{p} holds no nxkit release for the Mac (nxb-v<version>-macos-arm64.zip) or more than one unpacked')
    else:
        raise EngineError('input', f'no such file or folder: {p}')
    m = ZIP_NAME.fullmatch(archive.name) if archive else DIR_NAME.fullmatch(unpacked.name) if unpacked else None
    if not m: raise EngineError('input', f'no nxkit release in {p}')
    sums, sig = folder / 'SHA256SUMS', folder / 'SHA256SUMS.sig'
    if not sums.is_file(): raise EngineError('checksums', f'SHA256SUMS is not beside the release in {folder}: download it from the same release')
    if not sig.is_file(): raise EngineError('signature', f'SHA256SUMS.sig is not beside the release in {folder}: download it from the same release; an unsigned release is not installed')
    return Release(folder, sums, sig, archive, unpacked, m[1])


def copy_out(src, dst):   # a file of the release into the staging folder, as a new regular file (programs executable)
    with open(src, 'rb') as f, open(dst, 'wb') as g: shutil.copyfileobj(f, g, 1 << 20)
    os.chmod(dst, 0o755 if dst.name in PROGRAMS else 0o644)


def stage_release(rel, dest):
    """The release's files into dest: from the ZIP (its own folder holds exactly the five files: a link, another file or a file of absurd size is no release), or
    from the unpacked folder (only the five files are taken; anything else there is left)"""
    seen = set()
    if rel.archive:
        try:
            with zipfile.ZipFile(rel.archive) as z:
                for info in z.infolist():
                    name = info.filename
                    if name.rstrip('/') == rel.root and info.is_dir(): continue
                    if stat.S_ISLNK(info.external_attr >> 16): raise EngineError('layout', f'the release holds a link, {name}: no nxkit release does')
                    file = name[len(rel.root) + 1:] if name.startswith(rel.root + '/') else None
                    if file not in RELEASE_FILES or info.is_dir(): raise EngineError('layout', f'the release holds {name}, which an nxkit release does not')
                    if info.file_size > LARGEST: raise EngineError('layout', f'{name} is {info.file_size:,} bytes: no nxkit release holds such a file')
                    if file in seen: raise EngineError('layout', f'the release holds {name} twice')
                    seen.add(file)
                    with z.open(info) as f, open(dest / file, 'wb') as g: shutil.copyfileobj(f, g, 1 << 20)
                    os.chmod(dest / file, 0o755 if file in PROGRAMS else 0o644)
        except (zipfile.BadZipFile, OSError) as e: raise EngineError('layout', f'{rel.archive.name} cannot be read as a ZIP ({e})') from e
        missing = [f for f in RELEASE_FILES if f not in seen]
    elif rel.unpacked:
        for f in RELEASE_FILES:
            src = rel.unpacked / f
            if src.is_symlink(): raise EngineError('layout', f'{f} in {rel.unpacked} is a link: no nxkit release has one')
            if src.is_file(): copy_out(src, dest / f)
        missing = [f for f in RELEASE_FILES if not (dest / f).is_file()]
    else:
        missing = list(RELEASE_FILES)
    if missing: raise EngineError('layout', f'the release has no {", ".join(missing)}')


def verify_release(path, dest, checks, step=lambda name: None):
    """Checks a release the person downloaded and leaves its files, as checked, in dest (an empty folder): SHA256SUMS signed by nxkit's key, then the ZIP and both
    programs and the manifest against it, then the manifest. What is installed is what was checked: the copies, not the downloaded files read again"""
    rel = find_release(path)
    step('signature')
    sums = rel.sums.read_bytes()
    if len(sums) > 1 << 20: raise EngineError('checksums', 'SHA256SUMS is larger than any release has')
    key = check_signature(sums, rel.sig, checks)
    listed = parse_sums(sums)
    check_version(rel.version, checks)
    step('checksums')
    if rel.archive:
        want = listed.get(rel.archive.name)
        if want is None: raise EngineError('checksums', f'SHA256SUMS lists no {rel.archive.name}')
        if sha256_of(rel.archive) != want: raise EngineError('hash', f'{rel.archive.name} does not match SHA256SUMS: download it again')
    stage_release(rel, dest)
    digests = check_files(dest, listed, rel.root, checks)
    step('manifest')
    man = check_manifest(dest, rel.version, digests, checks)
    check_this_mac(man, checks)
    shutil.copyfile(rel.sums, dest / 'SHA256SUMS'); shutil.copyfile(rel.sig, dest / 'SHA256SUMS.sig')   # kept, so the installed pair verifies again on its own
    return {'version': rel.version, 'macos_min': man['macos_min'], 'release': rel.archive.name if rel.archive else rel.unpacked.name if rel.unpacked else '',
            'sha256': digests, 'key': key_id(key), 'zip_sha256': listed.get(rel.archive.name) if rel.archive else None}


def verify_installed(version=None, checks=None):
    """The installed pair checked again in place, from its own signed SHA256SUMS: (version, folder, manifest). Raises EngineError when none is installed or it does
    not verify"""
    checks = [] if checks is None else checks
    st = nxkit_state()
    version = version or st['active']
    if not isinstance(version, str) or not VERSION.fullmatch(version):
        raise EngineError('not-installed', T('engines.nxkit_not_installed', url=NXKIT_RELEASES))
    folder = nxkit_root() / version
    if not folder.is_dir(): raise EngineError('not-installed', f'nxkit {version} is recorded but {folder} is gone: install it again')
    sums_path = folder / 'SHA256SUMS'
    if not sums_path.is_file(): raise EngineError('checksums', f'{folder} has no SHA256SUMS: install nxkit again')
    sums = sums_path.read_bytes()
    check_signature(sums, folder / 'SHA256SUMS.sig', checks)
    check_version(version, checks)
    digests = check_files(folder, parse_sums(sums), f'nxb-v{version}-macos-arm64', checks)
    man = check_manifest(folder, version, digests, checks)
    check_this_mac(man, checks)
    return version, folder, man


# ---- events (docs/frontends.md: --progress json) ----

class Events:
    """One JSON object per line on stdout, each with ev and t, as the packing script writes them; without json, lines for a person"""
    def __init__(self, as_json, n=0):
        self.as_json, self.n, self.k, self.name, self.t0, self.open = as_json, n, 0, '', time.time(), False
        self.refusal = None   # the key of the EngineError that ended an install (install_with_events)

    def line(self, obj): print(json.dumps(messages.annotate(obj), ensure_ascii=False), flush=True)   # <field>_i18n beside each Message

    def emit(self, ev, **fields): self.line({'ev': ev, **fields, 't': round(time.time(), 3)})

    def say(self, msg):
        if self.as_json: self.emit('say', msg=msg)
        else: print(msg, flush=True)

    def stage(self, name, step=''):
        self.k += 1; self.name, self.t0, self.open = name, time.time(), True
        if self.as_json: self.emit('stage', k=self.k, n=self.n, name=name, step=step)
        else: print(f'[{self.k}/{self.n}] {name}', flush=True)

    def step(self, step):
        if self.as_json: self.emit('step', k=self.k, name=self.name, step=step)

    def end(self, ok, summary=''):   # once per stage: a failure or a stop after a stage ended does not end it again
        if not self.open: return
        self.open = False
        if self.as_json: self.emit('stage_end', k=self.k, name=self.name, ok=ok, summary=summary, elapsed=round(time.time() - self.t0, 1))
        elif summary: print(f'      {summary}', flush=True)

    def relay(self, e):   # an event of another engine's stream, as it is (its unknown fields kept); a person sees its stages and messages
        if self.as_json: self.line(e)
        elif e.get('ev') == 'stage': print(f'[{e.get("k")}/{e.get("n")}] {e.get("name")}', flush=True)
        elif e.get('ev') == 'say': print(e.get('msg', ''), flush=True)


class Stopped(Exception):
    def __init__(self, signum):
        super().__init__(signum)
        self.signum = signum


STOP_CODES: dict[int, int] = {signal.SIGTERM: 143, signal.SIGINT: 130, signal.SIGHUP: 129}   # the build script's: 128 + the signal
STOP_TEXT: dict[int, str] = {signal.SIGTERM: messages.wrap('[RED] ', E('run.stopped', signal='SIGTERM')), signal.SIGINT: messages.wrap('[RED] ', E('run.interrupted')),
                             signal.SIGHUP: messages.wrap('[RED] ', E('run.stopped', signal='SIGHUP'))}


@contextlib.contextmanager
def stops_deferred():
    """SIGTERM, SIGHUP and SIGINT held back while the block runs, then delivered to the handlers there were before (Stopped or KeyboardInterrupt raised as the
    block ends): for steps that must happen together, such as a version folder renamed in and state.json naming it. The handlers are swapped rather than the
    signals masked, since a mask holds for one thread and Python runs a handler in the main thread whichever thread the signal reached"""
    held = []
    old = {}
    try:
        for s in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT): old[s] = signal.signal(s, lambda signum, frame: held.append(signum))
        yield
    finally:
        for s, h in old.items(): signal.signal(s, h)
        if held: signal.raise_signal(held[0])


@contextlib.contextmanager
def stop_on_signals():   # SIGTERM and SIGHUP raise Stopped while the block runs (SIGINT is Python's KeyboardInterrupt already)
    def stop(signum, frame): raise Stopped(signum)
    old = {s: signal.signal(s, stop) for s in (signal.SIGTERM, signal.SIGHUP)}
    try: yield
    finally:
        for s, h in old.items(): signal.signal(s, h)


# ---- installing nxkit ----

VERSION_LABEL = r'[0-9A-Za-z][0-9A-Za-z._+-]{0,40}'   # a version folder's name: a release's version, or a commit's first 12 digits


def aside_name(label):   # where a reinstall sets the installed copy of a version aside while the checked one is renamed in: named for its process and its version
    return f'.old-{os.getpid()}-{secrets.token_hex(4)}-{label}'


def leftovers(root):
    """Staging, swap and removal folders of an install or uninstall whose process is gone. A copy a reinstall set aside goes back to its version's place when
    nothing is there (the process died between its two renames): it is the only copy of a version state.json names. Any other is deleted"""
    for p in root.glob('.*-*'):
        m = re.fullmatch(r'\.(staging|old|trash)-(\d+)-[0-9a-f]+(?:-(%s))?' % VERSION_LABEL, p.name)
        if not m: continue
        try: os.kill(int(m[2]), 0)
        except ProcessLookupError:
            if m[1] == 'old' and m[3] and not os.path.lexists(root / m[3]):   # the only copy of that version: back in its place, and never deleted
                with contextlib.suppress(OSError): os.rename(p, root / m[3])
                continue
            shutil.rmtree(p, ignore_errors=True)
        except PermissionError: pass


def install_nxkit(source, ev):
    """Verifies the release at source and installs it as ~/Library/Application Support/AetherNX/engines/nxkit/<version>/: staged beside it, then renamed in, so a
    version folder is whole or absent. state.json records it as the active version and the one before it as previous"""
    root = nxkit_root()
    root.mkdir(parents=True, exist_ok=True)
    leftovers(root)
    staging = root / f'.staging-{os.getpid()}-{secrets.token_hex(4)}'
    staging.mkdir()
    try:
        ev.stage(T('engines.stage_verify_nxkit'), step=T('engines.step_signature'))
        checks = []
        info = verify_release(source, staging, checks, step=ev.step)
        ev.end(True, f'nxkit {info["version"]}: ' + '; '.join(c['detail'] for c in checks))
        version = info['version']
        final = root / version
        ev.stage(T('engines.stage_install_nxkit', version=version), step=str(final))
        committed = False
        try:
            with stops_deferred():   # the version folder and state.json change together: a stop waits until both are written
                with records_lock():   # and another aethernx waits: an uninstall between the two would leave state.json naming a version that is gone
                    if final.exists():   # the same version again (or a damaged copy of it): the checked files take its place, the installed copy set aside meanwhile
                        old = root / aside_name(version)
                        try:
                            os.rename(final, old)
                            os.rename(staging, final)
                        except BaseException:   # a failure between the two renames: the installed copy goes back, whole (a hard kill: leftovers puts it back)
                            if not final.exists() and old.exists(): os.rename(old, final)
                            raise
                        shutil.rmtree(old, ignore_errors=True)
                    else:
                        os.rename(staging, final)
                    st = nxkit_state()
                    previous = st['active'] if st['active'] != version else st['previous']
                    st['versions'][version] = {'installed': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'release': info['release'], 'macos_min': info['macos_min'],
                                               'sha256': info['sha256'], 'zip_sha256': info['zip_sha256'], 'key': info['key']}
                    write_json(root / 'state.json', {'schema': 1, 'active': version, 'previous': previous, 'versions': st['versions']})
                committed = True
                ev.end(True, str(final))
        except (Stopped, KeyboardInterrupt):   # it came as both were written: the release is installed, and only what is said of it is left
            if not committed: raise
            ev.end(True, str(final))
        # Copies written here carry no quarantine flag, which macOS gives files a browser downloads and which keeps an ad-hoc signed program from running; nxkit's own
        # instructions remove it with xattr. Said, so the person knows what stands in for Gatekeeper's check: the release key's signature
        with contextlib.suppress(Stopped, KeyboardInterrupt), stops_deferred():   # said whole; a stop that came meanwhile ends nothing left to do
            ev.say(T('engines.nxkit_installed', version=version, folder=final, key=info['key']))
        return 0
    finally:
        shutil.rmtree(staging, ignore_errors=True)


# ---- building with nxkit ----

NXB_EXIT = {n: T(f'engines.nxb_exit_{n}') for n in (1, 2, 3, 4, 6, 130)}
KILL_AFTER = 5.0   # seconds from a stop signal forwarded to nxb's process group to SIGKILL for what is left of it, as the build script does
NXB_DRAIN = 2.0   # seconds a process nxb started may still run, or hold its output, after nxb's own exit; then it is stopped and the build fails
PASSTHROUGH = {   # nxb build options a front end may add (nxkit's crates/nxb-cli/src/help.rs at the pin): name → takes a value; paths are made absolute
    '--aoc': 'path', '--app-name': 'text', '--bundle-id': 'text', '--gpu': 'text', '--pipeline-list': 'path', '--threads': 'text', '--load-limit': 'text',
    '--own-front': 'text', '--resource-patch': 'text', '--update': 'path', '--base-package': 'path', '--allow-damaged': None, '--auto-analyze': None,
}


def nxkit_options(rest, target='mac'):
    """build --engine nxkit's own options (-k stays the build command's); an unknown option or another --target is a usage error (exit 2), since anything passed
    on blindly could reach nxb (--platform switch2 makes no Mac app)"""
    import argparse
    p = argparse.ArgumentParser(prog='aethernx build <game folder> --engine nxkit', allow_abbrev=False)
    p.add_argument('--progress', choices=('plain', 'json'), default='plain', help='json = one JSON event per line (docs/frontends.md)')
    p.add_argument('-o', '--out', help='the app to write (default: <game folder, or its folder in the builds folder>/<Game> (nxkit).app)')
    p.add_argument('--plan', action='store_true', help='print the build as JSON (program, arguments, output, work folder) and run nothing')
    for opt, kind in PASSTHROUGH.items():
        if kind is None: p.add_argument(opt, action='store_true')
        elif opt in ('--aoc', '--resource-patch', '--update'): p.add_argument(opt, action='append', default=[])
        else: p.add_argument(opt)
    if target != 'mac': p.error('nxkit makes Mac apps only: use --target mac')
    return p.parse_args(rest)


def app_file_name(name):   # the game's name as a file name any disk takes ("Zelda: Echoes" → "Zelda - Echoes")
    return re.sub(r'[\x00-\x1f/:\\*?"<>|]', '_', re.sub(r'\s*:\s+', ' - ', name)).strip(' .') or 'game'


def app_kind(app):   # what an existing bundle is, from its layout alone (nothing in it is run)
    macos, res = app / 'Contents' / 'MacOS', app / 'Contents' / 'Resources'
    if (macos / 'nxkit-host').is_file() and (res / 'nxkit').is_dir(): return 'nxkit'
    if (macos / 'dmhost').exists() and (res / 'dm').is_dir(): return 'horizonnative'   # HorizonNative's, and nxnative's: the layout nxb replaces as "an app of nxnative"
    if (macos / 'nxnative').exists(): return 'nxnative'
    return 'other'


def nxkit_apps():   # nxkit/apps.json: the apps aethernx built with nxkit
    data = read_json(nxkit_root() / 'apps.json', {})
    apps = data.get('apps') if isinstance(data, dict) else None
    return [a for a in apps if isinstance(a, dict) and isinstance(a.get('path'), str)] if isinstance(apps, list) else []


def same_path(a, b):
    try: return Path(a).resolve() == Path(b).resolve()
    except OSError: return False


def recorded_app(out):
    return next((a for a in nxkit_apps() if same_path(a['path'], out)), None)


def record_app(out, title_id, version, bundle_id):
    with records_lock():
        apps = [a for a in nxkit_apps() if not same_path(a['path'], out)]
        apps.append({'path': str(out), 'title_id': title_id, 'nxkit_version': version, 'bundle_id': bundle_id, 'built': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())})
        write_json(nxkit_root() / 'apps.json', {'schema': 1, 'apps': apps})


def guard_output(out, title_id=None):
    """nxb -o deletes and replaces an existing app that is nxkit's or of nxnative's layout, and a HorizonNative app has that layout (Contents/MacOS/dmhost and
    Contents/Resources/dm): the player's app would go, and the new one would not find its save. So an existing output must be an nxkit app aethernx recorded, and
    recorded for this game (title_id): two games of one name share a folder of the builds folder, and one must not replace the other's app"""
    if out.suffix != '.app': raise EngineError('output', f'{out}: nxkit writes a Mac app, whose name ends in .app')
    if out.is_symlink(): raise EngineError('output', f'{out} is a link: give the app\'s own path')
    if not out.exists(): return
    kind = app_kind(out)
    rec = recorded_app(out) if kind == 'nxkit' else None
    if rec and title_id and str(rec.get('title_id') or title_id).upper() != title_id.upper():
        raise EngineError('output', f'{out} is the nxkit app of another game, {rec["title_id"]}. Give another output (-o)')
    if rec: return
    what = {'horizonnative': 'a HorizonNative app, which nxb would delete and replace (its save would not follow)',
            'nxnative': 'an app of nxnative, which nxb would delete and replace', 'nxkit': 'an nxkit app that AetherNX did not build',
            'other': 'not an app AetherNX built with nxkit'}[kind]
    raise EngineError('output', f'{out} is there already and is {what}. Give another output (-o), or move that app away first')


def nxkit_plan(game, place, keys, opts, folder):
    """The exact call (NX2Apple's, nxkit's own documentation): NXB_NXKIT_HOST=<folder>/nxkit-host <folder>/nxb build <packages folder> -k <prod.keys> --platform mac
    -o <app> --work-dir <work> --progress json --title-id <title ID>; for a Switch 2 NUP, its folder and --nup <file> in place of -k. Raises EngineError for an input
    nxkit does not read"""
    tid = game['title_id']
    out = Path(opts.out).expanduser().absolute() if opts.out else place / f'{app_file_name(game["name"])} (nxkit).app'
    if not opts.out and (rec := recorded_app(out)) and str(rec.get('title_id') or tid).upper() != tid.upper():   # another game of the same name has that one
        out = place / f'{app_file_name(game["name"])} [{tid}] (nxkit).app'
    keys = Path(keys).expanduser().resolve() if keys else None   # nxb runs in its work folder: a relative path would name another file
    work = place / f'{tid}_nxkit'
    nxb = folder / 'nxb'
    container = game.get('container')
    if game.get('kind') == 'dump' and isinstance(container, dict):   # a NUP: the whole Switch 2 game, no keys
        nup = Path(container['path'])
        argv = [str(nxb), 'build', str(nup.parent), '--nup', str(nup)]
    elif game.get('kind') == 'packages':
        if not keys: raise EngineError('keys', T('engines.keys'))
        argv = [str(nxb), 'build', str(game['folder']), '-k', str(keys)]
    elif game.get('kind') == 'dump':
        raise EngineError('input', T('engines.nxkit_no_dumps'))
    else:
        raise EngineError('input', T('engines.no_game', folder=game.get('folder')))
    argv += ['--platform', 'mac', '-o', str(out), '--work-dir', str(work), '--progress', 'json', '--title-id', tid]
    for opt, kind in PASSTHROUGH.items():
        v = getattr(opts, opt[2:].replace('-', '_'))
        if kind is None:
            if v: argv.append(opt)
            continue
        for x in (v if isinstance(v, list) else [v] if v is not None else []):
            argv += [opt, str(Path(x).expanduser().absolute()) if kind == 'path' else str(x)]
    return {'argv': argv, 'env': {'NXB_NXKIT_HOST': str(folder / 'nxkit-host')}, 'out': out, 'work': work}


def redactor(keys):   # the prod.keys path is never written to an event, the plan or a log aethernx writes
    names = {str(keys), os.path.abspath(Path(keys).expanduser()), str(Path(keys).expanduser().resolve())} if keys else set()
    def redact(text):
        for n in sorted(names, key=len, reverse=True): text = text.replace(n, '<prod.keys>')   # the whole path before a shorter form of it (a relative -k)
        return text
    return redact


def scrub(obj, redact):   # every string in a JSON value, redacted
    if isinstance(obj, str): return redact(obj)
    if isinstance(obj, list): return [scrub(x, redact) for x in obj]
    if isinstance(obj, dict): return {k: scrub(v, redact) for k, v in obj.items()}
    return obj


def translate(raw, redact):
    """One line of nxb's stdout as an event of docs/frontends.md: stage, step, progress and stage_end pass as they are (code, severity and any field AetherNX does not
    know included); a say whose severity is error starts with [RED], as an error does in AetherNX's stream; a line that is no event is a say. The prod.keys path is
    taken out of every string of every event, whatever its field"""
    text = raw.decode('utf-8', 'replace').strip()
    if not text: return None
    try: e = json.loads(text)
    except ValueError: e = None
    if not isinstance(e, dict) or not isinstance(e.get('ev'), str): return {'ev': 'say', 'msg': redact(text), 't': round(time.time(), 3)}
    e = {k: scrub(v, redact) for k, v in e.items()}
    if e['ev'] == 'say':
        msg = str(e.get('msg', ''))
        if e.get('severity') == 'error' and not msg.startswith('[RED] '): msg = '[RED] ' + msg
        e['msg'] = msg
    return e


def log_tail(log, redact, lines=40):
    try: tail = log.read_text(encoding='utf-8', errors='replace').splitlines()[-lines:]
    except OSError: return ''
    return redact('\n'.join(tail))


def nxkit_app_problem(out):   # None for an app as nxkit makes it (docs/nxkit-host.md), else what is wrong
    if not (out / 'Contents' / 'MacOS' / 'nxkit-host').is_file(): return 'it has no Contents/MacOS/nxkit-host'
    try: launcher = json.loads((out / 'Contents' / 'Resources' / 'nxkit' / 'launcher.json').read_text(encoding='utf-8'))
    except (OSError, ValueError) as e: return f'its Contents/Resources/nxkit/launcher.json does not read as JSON ({e})'
    return None if isinstance(launcher, dict) else 'its launcher.json is not an object'


def _proc_group():   # dm/tools/proc_group.py: a tool in a process group of its own, stopped whole (the build script's own supervisor)
    tools = str(ROOT / 'dm' / 'tools')
    if tools not in sys.path: sys.path.append(tools)
    import proc_group
    return proc_group


def run_nxb(plan, redact, ev): return run_engine(plan, redact, ev)


def run_engine(plan, redact, ev, log='nxb.log', what='nxb build', line=None):
    """Runs an engine's program (nxb, or another engine's build: engine_sources.py) in a process group of its own (dm/tools/proc_group.py) and relays its events,
    each stdout line through line (translate by default). SIGTERM, SIGINT and SIGHUP to aethernx are forwarded to that group (SIGHUP as SIGTERM) while its closing
    events are still relayed; KILL_AFTER seconds after the last one, whatever is left of the group is killed, the program itself or a process it started. After
    its own exit, a process of its group still running (or holding its output) NXB_DRAIN seconds later is stopped and listed. stderr goes to <work>/logs/<log>,
    redacted on its way there (log_writer: the keys' path is never written to it).
    Returns (its exit status, the stop signal or None, its last error message, [(pid, name)] of the processes stopped after its exit)"""
    pg = _proc_group()
    translate_line = line or translate
    work, env = plan['work'], {**os.environ, **plan['env']}
    (work / 'logs').mkdir(parents=True, exist_ok=True)
    stops, last_error, g = [], '', None
    deadline = None   # when what is left of the group is killed, once a stop came

    def forward(signum, frame):
        nonlocal deadline
        stops.append(signum); deadline = time.monotonic() + KILL_AFTER
        if g is not None: g._signal(signal.SIGTERM if signum == signal.SIGHUP else signum)

    def relay(raw):
        nonlocal last_error
        e = translate_line(raw, redact)
        if e is None: return
        if e.get('ev') == 'say' and str(e.get('msg', '')).startswith('[RED] '): last_error = e['msg'][6:]
        ev.relay(e)

    old = {s: signal.signal(s, forward) for s in STOP_CODES}
    writer = None
    try:
        with open(work / 'logs' / log, 'ab') as logf:   # the program's own output (stdout holds its events only): the log, never aethernx's stdout
            logf.write(f'\n---- {time.strftime("%Y-%m-%d %H:%M:%S")} {what}, version {plan["version"]}, title {plan["title_id"]}\n'.encode())
        r_err, w_err = os.pipe()
        try: g = pg.Group(plan['argv'], grace=KILL_AFTER, drain=NXB_DRAIN, cwd=plan.get('cwd') or work, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=w_err)
        except BaseException: os.close(r_err); raise
        finally: os.close(w_err)
        writer = log_writer(r_err, work / 'logs' / log, redact)
        with g:   # an unexpected error here stops the whole group
            if stops: g._signal(signal.SIGTERM if stops[-1] == signal.SIGHUP else stops[-1])   # a stop that came while it started
            assert g.p.stdout is not None
            fd, buf, ended, held = g.p.stdout.fileno(), b'', None, False
            sel = selectors.DefaultSelector()
            sel.register(fd, selectors.EVENT_READ)
            try:
                while True:
                    if sel.select(0.1):
                        data = os.read(fd, 1 << 16)
                        if not data: break
                        *lines, buf = (buf + data).split(b'\n')
                        for raw in lines: relay(raw)
                    now = time.monotonic()
                    if deadline is not None and now >= deadline: break   # stopped, and its time is up
                    if ended is None and g.p.poll() is not None: ended = now
                    if deadline is None and ended is not None and now - ended >= NXB_DRAIN: held = True; break   # nxb has ended; a process it left holds its output
            finally:
                sel.close()
            if buf.strip(): relay(buf)
            if stops:
                g.grace = max(0.0, (deadline or 0) - time.monotonic())
                g.stop(signal.SIGTERM if stops[-1] == signal.SIGHUP else stops[-1])   # the rest of the group, then SIGKILL: the leader may be gone already
            else:
                g.drain = max(0.0, NXB_DRAIN - (time.monotonic() - ended)) if ended is not None else NXB_DRAIN
                g.finish()
                if held and not g.stragglers: g.stragglers.append((None, 'a process outside its group holding its output'))
            code = g.p.returncode
    finally:
        for s, h in old.items(): signal.signal(s, h)
        if writer is not None: writer.join(NXB_DRAIN)   # its last lines in the log before a caller reads its tail
    return code, (stops[-1] if stops else None), last_error, ([] if stops else list(g.stragglers))


def log_writer(fd, path, redact):
    """A thread appending what fd gives (an engine's stderr) to its log a line at a time, the keys' path taken out of each: an engine that prints it (Bowshot
    reads BOWSHOT_KEYS) never puts it on the disk. It reads until every writer has closed the pipe, apart from the build's loop, whose end it does not change"""
    def clean(raw): return redact(raw.decode('utf-8', 'surrogateescape')).encode('utf-8', 'surrogateescape')
    def run():
        buf = b''
        with os.fdopen(fd, 'rb', buffering=0) as f, open(path, 'ab') as out:
            while chunk := f.read(1 << 16):
                *lines, buf = (buf + chunk).split(b'\n')
                if len(buf) > 1 << 20: lines.append(buf); buf = b''   # a progress bar redrawn with \r and no newline: written in pieces
                if lines: out.write(b''.join(clean(x) + b'\n' for x in lines)); out.flush()
            if buf: out.write(clean(buf))
    t = threading.Thread(target=run, name='engine-log', daemon=True)
    t.start()
    return t


def inode(path):   # (device, inode) of what is at path, links not followed; None when nothing is
    try: st = os.lstat(path)
    except OSError: return None
    return st.st_dev, st.st_ino


def build_lock(out):
    """One nxkit build of an app at a time: a second one would share its work folder and its <out>.partial. BlockingIOError when another holds it"""
    key = unicodedata.normalize('NFC', str(out.parent.resolve() / out.name)).casefold()
    return locked(engines_home() / 'locks' / f'nxkit-{hashlib.sha256(key.encode()).hexdigest()[:16]}.lock', wait=False)


def build_nxkit(game, place, keys, opts, ev):
    """aethernx build --engine nxkit: verifies the installed pair, checks the output and this Mac, runs nxb, checks the app it made and records it as an nxkit app.
    Exit codes: 0 built; nxb's own for its failures (1, 2, 3, 4, 6; 130 when nxb was interrupted by another); 143, 130, 129 when aethernx was stopped by SIGTERM,
    SIGINT, SIGHUP (as the build script; nxb itself ends with 130); 1 for a refusal before nxb starts, whose last say starts with [RED], and for a build after which
    a process nxb started still ran (its app may be incomplete)"""
    redact = redactor(keys)
    version, folder, _ = verify_installed()
    plan = nxkit_plan(game, place, keys, opts, folder)
    plan.update(version=version, title_id=game['title_id'])
    out, work = plan['out'], plan['work']
    if opts.plan:
        guard_output(out, game['title_id'])
        print(json.dumps({'schema': 1, 'engine': 'nxkit', 'nxkit_version': version, 'title_id': game['title_id'], 'argv': [redact(a) for a in plan['argv']],
                          'env': plan['env'], 'out': str(out), 'work_dir': str(work)}, ensure_ascii=False, indent=1))
        return 0
    out.parent.mkdir(parents=True, exist_ok=True)
    held = contextlib.ExitStack()
    try: held.enter_context(build_lock(out))
    except BlockingIOError: raise EngineError('busy', T('engines.busy', app=out)) from None
    with held: return _build_locked(game, opts, ev, redact, version, plan)


def _build_locked(game, opts, ev, redact, version, plan):
    out, work = plan['out'], plan['work']
    guard_output(out, game['title_id'])
    if not metal_toolchain(): raise EngineError('metal-toolchain', T('engines.metal_toolchain'))
    partial = out.with_name(out.name + '.partial')   # nxb stages the app there and renames it over out at the end
    before = inode(partial)   # one this nxb did not make (a stopped run's, or anything else of that name) is left as it is
    ev.say(f'nxkit {version}: building {game["name"]} [{game["title_id"]}] into {out}')
    try: code, stop, last_error, stragglers = run_nxb(plan, redact, ev)
    except OSError as e: raise EngineError('run', T('engines.nxb_did_not_start', reason=e.strerror or e)) from e
    if (now := inode(partial)) is not None and now != before:   # what a stopped or failed nxb left of the app it was writing
        if partial.is_dir() and not partial.is_symlink(): shutil.rmtree(partial, ignore_errors=True)
        else:
            with contextlib.suppress(OSError): partial.unlink()
    if stop is not None:
        ev.say(STOP_TEXT[stop]); return STOP_CODES[stop]
    pg = _proc_group()
    if code != 0:
        status = code if code > 0 else 128 - code   # ended by signal n: 128 + n
        if (tail := log_tail(work / 'logs' / 'nxb.log', redact)): ev.say(f'---- last lines of {work / "logs" / "nxb.log"} ----\n{tail}')
        if stragglers: ev.say(f'[RED] nxkit: {pg.describe(stragglers)} still ran {NXB_DRAIN:g} s after nxb ended and was stopped')
        reason = NXB_EXIT.get(status) or T('engines.nxb_exit_other', status=str(status))
        ev.say(messages.wrap('[RED] ', T('engines.nxb_failed_with', reason=reason, status=str(status), error=last_error) if last_error
                             else T('engines.nxb_failed', reason=reason, status=str(status))))
        return status
    if (why := nxkit_app_problem(out)):
        ev.say(messages.wrap('[RED] ', T('engines.not_an_app', app=out, reason=why))); return 1
    info = read_plist(out / 'Contents' / 'Info.plist')
    bundle_id = info.get('CFBundleIdentifier') if isinstance(info.get('CFBundleIdentifier'), str) else None
    record_app(out, game['title_id'], version, bundle_id)   # its own app, whole or not: the next build may replace it
    if stragglers:
        ev.say(f'[RED] nxkit: nxb ended, but {pg.describe(stragglers)} still ran {NXB_DRAIN:g} s later and was stopped: {out.name} may be incomplete. Build it again')
        return 1
    launcher = read_json(out / 'Contents' / 'Resources' / 'nxkit' / 'launcher.json', {})
    icon = None
    if isinstance(info.get('CFBundleIconFile'), str) and info['CFBundleIconFile']:
        p = out / 'Contents' / 'Resources' / info['CFBundleIconFile']
        p = p if p.suffix else p.with_suffix('.icns')
        icon = str(p) if p.is_file() else None
    ev.emit('game', title_id=game['title_id'], name=game['name'], version=info.get('CFBundleShortVersionString') or game.get('display_version'), bundle_id=bundle_id,
            out=str(out), icon=icon, engine='nxkit', nxkit_version=version, nxkit_build=launcher.get('build') if isinstance(launcher, dict) else None)
    ev.say(T('engines.built', app=out.name, version=version))
    return 0


def read_plist(path):
    try:
        with open(path, 'rb') as f: d = plistlib.load(f)
    except (OSError, ValueError, plistlib.InvalidFileException): return {}
    return d if isinstance(d, dict) else {}


# ---- variants: a checkout at the pinned revision ----

def checkout_head(folder):
    """The commit a git checkout has checked out, read from its files (HEAD, the loose ref, packed-refs; a worktree's gitdir and commondir): no git command runs in a
    folder AetherNX did not make, since a repository's own configuration can make one run programs. None when it cannot be told"""
    folder = Path(folder)
    dot = folder / '.git'
    try:
        if dot.is_file():
            text = dot.read_text(encoding='utf-8').strip()
            if not text.startswith('gitdir:'): return None
            gitdir = (folder / text[7:].strip()).resolve()
        elif dot.is_dir(): gitdir = dot
        else: return None
        head = (gitdir / 'HEAD').read_text(encoding='utf-8').strip()
        if re.fullmatch(r'[0-9a-f]{40}', head): return head
        m = re.fullmatch(r'ref: (refs/[^\s]+)', head)
        if not m or '..' in m[1]: return None
        common = gitdir
        if (gitdir / 'commondir').is_file(): common = (gitdir / (gitdir / 'commondir').read_text(encoding='utf-8').strip()).resolve()
        for d in dict.fromkeys([gitdir, common]):
            if (d / m[1]).is_file():
                v = (d / m[1]).read_text(encoding='utf-8').strip()
                return v if re.fullmatch(r'[0-9a-f]{40}', v) else None
        packed = common / 'packed-refs'
        if packed.is_file():
            for line in packed.read_text(encoding='utf-8').splitlines():
                parts = line.split()
                if len(parts) == 2 and parts[1] == m[1] and re.fullmatch(r'[0-9a-f]{40}', parts[0]): return parts[0]
    except (OSError, UnicodeDecodeError): return None
    return None


def variants_config():   # variants.json: {"schema": 1, "variants": {id: {"checkout": path}}}
    data = read_json(engines_home() / 'variants.json', {})
    v = data.get('variants') if isinstance(data, dict) else None
    return {k: x for k, x in v.items() if isinstance(x, dict) and isinstance(x.get('checkout'), str)} if isinstance(v, dict) else {}


def variant_status(rec):
    """(status, reason, checkout or None): the copy aethernx installed at the pin (engines install), else a checkout the person linked (engines link)"""
    import engine_sources as es
    if (got := es.installed(rec['id'])) and got[2].get('revision') == rec['source']['revision']: return 'installed', None, got[1] / got[2]['payload']
    linked = variants_config().get(rec['id'])
    pin = rec['source']['revision']
    if not linked:
        return 'not installed', T('engines.install_variant', engine=rec['id'], url=rec['source']['url'], tag=rec['source'].get('tag') or pin[:12], revision=pin), None
    co = Path(linked['checkout'])
    if not co.is_dir(): return 'not installed', T('engines.linked_missing', folder=co), None
    head = checkout_head(co)
    if head != pin: return 'wrong revision', T('engines.wrong_revision', folder=co, head=head or T('engines.unreadable_revision'), revision=pin,
                                               tag=rec['source'].get('tag') or pin), None
    return 'installed', None, co


def variant_allowlist(rec, checkout):
    """[(title ID, main build ID)] the variant is offered for. A pair the record leaves open (NX 18's) comes from the linked checkout's own profile: every build row
    with a main of that title's game.tsv"""
    out = []
    for a in rec['allowlist']:
        if a.get('main_build_id'): out.append((a['title_id'], a['main_build_id'])); continue
        if checkout is None: continue
        with contextlib.suppress(OSError, UnicodeDecodeError):
            for line in (Path(checkout) / 'dm' / 'games' / a['title_id'] / 'game.tsv').read_text(encoding='utf-8').splitlines():
                cells = line.split('\t')
                if cells[0].strip() != 'build': continue
                out += [(a['title_id'], c.split('=', 1)[1].strip().lower()) for c in cells[3:] if c.strip().startswith('main=')]
    return out


def link_variant(engine_id, checkout, remove=False):
    rec = next((v for v in VARIANTS if v['id'] == engine_id), None)
    if rec is None: raise EngineError('input', f'{engine_id} is no variant aethernx knows ({", ".join(v["id"] for v in VARIANTS)})')
    if remove:
        with records_lock():
            variants = linked_variants()
            variants.pop(engine_id, None)
            write_json(engines_home() / 'variants.json', {'schema': 1, 'variants': variants})
        return f'{rec["name"]}: no checkout linked'
    co = Path(checkout).expanduser().absolute()
    if not co.is_dir(): raise EngineError('input', f'no such folder: {co}')
    head, pin = checkout_head(co), rec['source']['revision']
    if head != pin: raise EngineError('revision', f'{co} is at {head or "a revision aethernx cannot read"}, not the pinned {pin} ({rec["source"].get("tag") or "no tag"}): check it out first')
    with records_lock():
        variants = linked_variants()
        variants[engine_id] = {'checkout': str(co), 'revision': pin, 'linked': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())}
        write_json(engines_home() / 'variants.json', {'schema': 1, 'variants': variants})
    return f'{rec["name"]}: {co} at {pin} is linked'


def linked_variants():   # variants.json's variants as written, for a read-modify-write
    cfg = read_json(engines_home() / 'variants.json', {})
    variants = cfg.get('variants') if isinstance(cfg, dict) else None
    return variants if isinstance(variants, dict) else {}


# ---- the records with their state on this Mac ----

def detected_paths(rec):
    """The paths of an external install that exist: its app in /Applications or ~/Applications, its Application Support folders. Existence only: nothing is read"""
    places = [Path('/Applications'), Path.home() / 'Applications']
    found = [str(d / a) for a in rec.get('apps', []) for d in places if (d / a).exists()]
    found += [str(Path(f).expanduser()) for f in rec.get('folders', []) if Path(f).expanduser().exists()]
    return found


def runs_here(rec):   # None when this Mac meets the record's macos_min (and is Apple silicon), else why not
    if not apple_silicon(): return T('engines.apple_silicon')
    need, here = version_tuple(rec.get('macos_min') or ''), this_macos()
    if need and here and here < need: return T('engines.needs_macos', need=shown(need), here=shown(here))
    return None


@functools.lru_cache(maxsize=4)
def _table_names(path, mtime):   # {title ID: name} of the profile index's games table (the name is the first cell's text)
    out = {}
    with contextlib.suppress(OSError):
        for line in Path(path).read_text(encoding='utf-8').splitlines():
            if not line.startswith('| ['): continue
            m = re.search(r'`([0-9A-Fa-f]{16})`', line)
            n = re.match(r'\| \[([^\]]+)\]', line)
            if m and n: out[m[1].upper()] = n[1]
    return out


def title_name(title_id, fallback=''):
    """The game's name: the profile index's, else its Switch 1 title's (a Switch 2 edition, 04…, shares the name of 01…), else the source's own name,
    else the title ID. A source that writes "?" for a name gives its title ID."""
    try: names = _table_names(str(GAMES_TABLE), GAMES_TABLE.stat().st_mtime_ns)
    except OSError: names = {}
    tid = title_id.upper()
    for key in (tid, '01' + tid[2:]):
        if names.get(key): return names[key]
    return fallback if fallback not in ('', '?') else tid


def _verified_rows():   # every record of scripts/verified_games.tsv as the recommendation reads it, the built-in engine's inherited ones included
    import verified_games
    return verified_games.with_inherited(verified_games.read())


def engine_games(rec, rows):
    """The games an engine's verifications cover, from scripts/verified_games.tsv (rows: _verified_rows()), each with its checks (one per record: version, platforms,
    level, date, by, inherited_from; the full record is `verified_games.py list --json`) and what they add up to: level and date of its best check, and by whom.
    A gated variant or port (`allowlist`, `allowlist_from`) also lists its own titles that have no record yet, with offered true: the adapter offers the engine for
    them and nothing is verified. offered is true for every title of an engine with no allowlist too. Sorted: the offered titles first, then by name."""
    mine = [r for r in rows if r['engine'] == rec['id']]
    offered_ids = {a['title_id'].upper() for a in rec.get('allowlist') or []}
    restricted = bool(rec.get('allowlist') or rec.get('allowlist_from'))
    by_title = {}
    for r in mine: by_title.setdefault(r['title_id'].upper(), []).append(r)
    if rec.get('allowlist'):
        for tid in offered_ids: by_title.setdefault(tid, [])
    out = []
    for tid, rs in by_title.items():
        offered = (not restricted) or (tid in offered_ids) or bool(rec.get('allowlist_from'))
        verifications = sorted(({'version': r['version'], 'platforms': PLATFORM_LIST.get(r['platform'], []), 'level': r['level'], 'date': r['date'],
                                 'by': r['by'], 'inherited_from': r['inherited_from']} for r in rs),
                               key=lambda v: (v['date'], LEVEL_ORDER.get(v['level'], -1)), reverse=True)
        best = max(verifications, key=lambda v: (LEVEL_ORDER.get(v['level'], -1), v['date']), default=None)
        out.append({'title_id': tid, 'name': title_name(tid, rs[0]['name'] if rs else ''), 'offered': offered,
                    'versions': sorted({v['version'] for v in verifications if v['version']}),
                    'platforms': sorted({p for v in verifications for p in v['platforms']}, key=lambda p: PLATFORM_ORDER[p]),
                    'level': best['level'] if best else None, 'date': max((v['date'] for v in verifications), default='') or None,
                    'by': best['by'] if best else None, 'checks': verifications})
    out.sort(key=lambda g: (not g['offered'], g['name'].casefold(), g['title_id']))
    return out


PLATFORM_LIST = {'mac': ['mac'], 'ios': ['ios'], 'mac+ios': ['mac', 'ios'], '': []}   # a record's platform column, as a list
PLATFORM_ORDER = {'mac': 0, 'ios': 1}
LEVEL_ORDER = {'declared': 0, 'compiled': 1, 'launched': 2, 'first frame': 3, 'gameplay': 4}   # lowest to highest, as verified_games.LEVELS


def engine_records():
    """Every record with status and reason on this Mac: built-in; installed, not installed or unsupported here (an engine aethernx downloads, nxkit included);
    wrong revision (a linked variant); deferred; detected or not detected (b); excluded (c). Engines aethernx downloads also carry download (where from and how
    it is checked) and installed (active, previous, versions, folder)"""
    import engine_sources as es
    out = []
    rows = _verified_rows()
    for rec in records():
        r = json.loads(json.dumps(rec))   # a copy: the records stay as written
        if isinstance(rec.get('reason'), messages.Message): r['reason'] = rec['reason']   # with its code (JSON keeps only the English)
        s = es.SOURCES.get(r['id'])
        if s:
            r['get'] = f'{es.repo_url(s)}/releases' if s['kind'] == 'release' else f'{es.repo_url(s)}/tree/{s["revision"]}'
            r['download'] = {'repo': s['repo'], 'kind': s['kind'], 'verify': s['verify'], 'version': s.get('default') or s['revision'],
                             'command': ['engines', 'install', r['id']], 'telemetry': s.get('telemetry', {}), 'size': s.get('size')}
            r.setdefault('adapter', s['adapter'])
        if r['id'] == 'horizonnative':
            r['source']['revision'] = checkout_head(ROOT)   # this checkout's commit, when it is one
            r.update(status='built-in', reason=None)
        elif r['id'] == 'nxkit':
            st, act = nxkit_state(), nxkit_active()
            r['installed'] = {'active': st['active'] if act else None, 'previous': st['previous'], 'versions': sorted(st['versions']), 'folder': str(nxkit_root())}
            if act:
                r['macos_min'] = act[2].get('macos_min') or r['macos_min']
                why = nxkit_runs_here(r['macos_min'])
                r.update(status='unsupported here' if why else 'installed', reason=why)
            else:
                r.update(status='not installed', reason=T('engines.install_nxkit', version=es.SOURCES['nxkit']['default'], url=NXKIT_RELEASES))
        elif r['role'] == 'variant' and r['verdict'] in ('a-gated', 'a-pinned'):
            status, why, co = variant_status(r)
            st = es.state(r['id'])
            r['installed'] = {'active': st['active'], 'previous': st['previous'], 'versions': sorted(st['versions']), 'folder': str(es.engine_root(r['id']))}
            if status == 'installed' and (here := runs_here(r)) and 'macos' in r.get('platforms', []): status, why = 'unsupported here', here
            r.update(status=status, reason=why, checkout=str(co) if co else None)
            if r.get('allowlist') is not None: r['allowlist_resolved'] = [{'title_id': t, 'main_build_id': b} for t, b in variant_allowlist(r, co)]
        elif s:
            st, got = es.state(r['id']), es.installed(r['id'])
            r['installed'] = {'active': st['active'] if got else None, 'previous': st['previous'], 'versions': sorted(st['versions']), 'folder': str(es.engine_root(r['id']))}
            why = runs_here(r) if got else None
            r.update(status='unsupported here' if why else 'installed' if got else 'not installed',
                     reason=why or (None if got else T('engines.install_download', engine=r['id'], url=es.repo_url(s), how=VERIFY_TEXT[s['verify']])) or r.get('reason'))
            if r['verdict'] == 'a-deferred' and r.get('reason') is None: r['reason'] = T('engines.deferred')
        elif r['verdict'] == 'b':
            found = detected_paths(r)
            r.update(status='detected' if found else 'not detected', found=found)
        r['games'] = engine_games(rec, rows)
        r['games_count'] = len(r['games'])
        r['games_offered'] = sum(1 for g in r['games'] if g['offered'])
        out.append(r)
    return out


VERIFY_TEXT = {k: T(f'engines.verify_{k.replace("-", "_")}') for k in ('nxkit', 'ed25519-manifest', 'sparkle', 'sha256', 'digest', 'git')}


# ---- per-game capabilities (scan) ----

@functools.lru_cache(maxsize=4)
def _table_generations(path, mtime):   # {title ID: 1 or 2} from the games table of the profile index; a row marked (Switch 2) or (Ounce) is a Switch 2 game
    out = {}
    with contextlib.suppress(OSError):
        for line in Path(path).read_text(encoding='utf-8').splitlines():
            if not line.startswith('| ['): continue
            m = re.search(r'`([0-9A-Fa-f]{16})`', line)
            if m: out[m[1].upper()] = 2 if '(Switch 2)' in line or '(Ounce)' in line else 1
    return out


def generation_of(title_id, has_profile):   # (1 or 2, 'profile' or 'title-id'): the profile index when it has the game, else Switch 2's title ID prefix 04
    if has_profile:
        try: table = _table_generations(str(GAMES_TABLE), GAMES_TABLE.stat().st_mtime_ns)
        except OSError: table = {}
        if title_id.upper() in table: return table[title_id.upper()], 'profile'
    return (2 if title_id.upper().startswith('04') else 1), 'title-id'


def nso_build_id(path):   # the first 16 bytes of an NSO's module ID (its header at 0x40), as cheat files and profiles name a build: 32 hex digits
    try:
        with open(path, 'rb') as f:
            head = f.read(0x50)
    except OSError: return None
    return head[0x40:0x50].hex() if len(head) == 0x50 and head[:4] == b'NSO0' else None


def is_installed(engine_id):   # whether a build with this engine can start on this Mac now, as far as its files go (HorizonNative always)
    if engine_id == 'horizonnative': return True
    if engine_id == 'nxkit': return nxkit_active() is not None
    rec = record(engine_id)
    if rec and rec.get('role') == 'variant': return variant_status(rec)[0] == 'installed'
    import engine_sources as es
    return engine_id in es.SOURCES and es.installed(engine_id) is not None


def offer(engine_id, platform, title_id, gen, kind=None, nup=False, build=None, device=None):
    """(offered, reason, installed): whether aethernx can make this game for platform ('mac' or 'ios') with that engine on this Mac, installed or not: an engine
    with an adapter, that makes this output of a game of this generation, reads this kind of input, is made for this title and main build (gated engines), and
    whose macOS this Mac meets. Shown and excluded projects, and projects with no record, are never offered"""
    rec = record(engine_id)
    if rec is None: return False, T('engines.not_driven'), False
    v = rec['verdict']
    if v == 'b': return False, T('engines.shown', engine=rec['name'], reason=rec.get('reason') or ''), False
    if v == 'c': return False, T('engines.excluded', engine=rec['name'], reason=rec.get('reason') or ''), False
    if engine_id == 'horizonnative':
        if platform == 'ios' and gen == 2: return False, T('engines.switch2_mac_only'), True
        return True, None, True
    inst = is_installed(engine_id)
    if not rec.get('build'): return False, T('engines.named', engine=rec['name'], reason=rec.get('reason') or T('engines.no_adapter')), inst
    out = 'mac-app' if platform == 'mac' else 'ipa'
    if out not in rec.get('outputs', {}).get(str(gen), []):
        return False, T('engines.no_mac_app' if platform == 'mac' else 'engines.no_ios_app', engine=rec['name'], generation=str(gen)), inst
    if kind:
        k = 'nup' if kind == 'dump' and nup else kind
        if k in ('packages', 'nup', 'dump') and k not in rec.get('inputs', []):
            return False, T({'nup': 'engines.no_nup', 'dump': 'engines.no_dump'}.get(k, 'engines.no_packages'), engine=rec['name']), inst
    gates = rec.get('gates') or {}
    if gates.get('device_gated') and not device:
        return False, T('engines.devices_only', engine=rec['name'], devices=', '.join(gates.get('ios_chips') or []) or 'iOS ' + ' to '.join(gates.get('ios_versions') or [])), inst
    if rec.get('allowlist_from'):   # one port per game: only the titles its own list names
        import verified_games as vg
        ported = {r['title_id'] for r in vg.rows() if r['engine'] == engine_id}
        if title_id.upper() not in ported: return False, T('engines.ports_only', engine=rec['name'], count=len(ported)), inst
    allow = rec.get('allowlist')
    if allow:
        mine = [a for a in allow if a['title_id'].upper() == title_id.upper()]
        if not mine: return False, T('engines.titles_only', engine=rec['name'], titles=sorted({a['title_id'] for a in allow})), inst
        builds = [a['main_build_id'] for a in mine if a.get('main_build_id')]
        if build and builds and len(builds) == len(mine) and build.lower() not in builds:
            return False, T('engines.builds_only', engine=rec['name'], builds=builds, build=build.lower()), inst
    if (why := runs_here(rec)): return False, T('engines.named', engine=rec['name'], reason=why), inst
    return True, None, inst


def recommend_for(title_id, platform='mac', gen=None, number='', display='', build='', kind=None, nup=False, device=None):
    """verified_games.recommend with this Mac's catalog: the engine, why, its record, the candidates; plus whether it is installed, the command that installs it,
    and whether aethernx follows its build (an engine whose own window builds is opened instead)"""
    import verified_games as vg
    gen = gen or generation_of(title_id, True)[0]
    r = vg.recommend(title_id, platform, number, display, build, offer=lambda e: offer(e, platform, title_id, gen, kind, nup, build, device),
                     names=lambda e: (record(e) or {}).get('name', e))
    e = r['engine']
    rec = record(e) if e else None
    r.update(schema=1, title_id=title_id.upper(), platform=platform, version_number=vg.number_of(number) or None, display_version=display or None, main_build=build or None,
             name=rec['name'] if rec else None, installed=is_installed(e) if e else False,
             install=None if not e or is_installed(e) else ['engines', 'install', e],
             build=rec.get('build') if rec else None, follows_build=bool(rec) and rec.get('adapter', 'nxkit' if e == 'nxkit' else 'built-in') != 'open')
    return r


def candidates_of(cands):
    """The candidates of a recommendation for the scan: each engine's best record (the list is ranked best first), with what a front end shows of it"""
    out, seen = [], set()
    for c in cands:
        if c['engine'] in seen: continue
        seen.add(c['engine'])
        out.append({k: c.get(k) or (False if k in ('offered', 'installed') else None)
                    for k in ('engine', 'name', 'offered', 'reason', 'installed', 'match', 'version', 'level', 'fps', 'date', 'by', 'inherited_from')})
    return out


def capabilities(title_id, kind, has_profile, nup=False, main_build=None, version=None, display_version=None):
    """{generation, generation_source, engines: {id: {mac, ios, reason}}, recommended: {mac, ios}} for one game of the scan: every installed engine, and the
    engine recommended for each platform (recommend_for) with why. main_build: a callable giving (main build ID, where it was read), called only when an
    installed variant names this title or the verified games name its builds"""
    if not title_id:
        why = T('engines.archived')
        return {'generation': None, 'generation_source': None, 'engines': {'horizonnative': {'mac': False, 'ios': False, 'reason': why}}, 'recommended': {'mac': None, 'ios': None}}
    gen, source = generation_of(title_id, has_profile)
    engines = {}
    if gen == 2: engines['horizonnative'] = {'mac': True, 'ios': False, 'reason': T('engines.switch2_mac_only')}
    else: engines['horizonnative'] = {'mac': True, 'ios': True, 'reason': None}
    if (act := nxkit_active()):
        why = nxkit_runs_here(act[2].get('macos_min') or NXKIT['macos_min'])
        if why: mac = False
        elif kind == 'dump' and nup: mac = True
        elif kind == 'dump': mac, why = False, T('engines.nxkit_no_dumps')
        elif gen == 2: mac, why = False, T('engines.nxkit_switch2_nup')
        else: mac = True
        apps = [a['path'] for a in nxkit_apps() if a.get('title_id') == title_id and Path(a['path']).is_dir()]
        engines['nxkit'] = {'mac': mac, 'ios': False, 'reason': why if not mac else None, 'apps': apps}
    found = None
    def build_of():
        nonlocal found
        if found is None: found = main_build() if main_build else (None, None)
        return found
    for rec in VARIANTS:
        status, _, co = variant_status(rec)
        if status != 'installed': continue
        allow = rec.get('allowlist')
        outs = rec['outputs'].get(str(gen), [])
        if not allow:
            engines[rec['id']] = {'mac': False, 'ios': False, 'reason': offer(rec['id'], 'ios', title_id, gen, kind, nup)[1]}
            continue
        if not any(a['title_id'] == title_id for a in allow):
            engines[rec['id']] = {'mac': False, 'ios': False, 'reason': T('engines.titles_only', engine=rec['name'], titles=sorted({a['title_id'] for a in allow}))}
            continue
        build, where = build_of()
        pairs = [b for t, b in variant_allowlist(rec, co) if t == title_id]
        gate = rec['gates'].get('macos_min')
        if not pairs: cap = (False, False, T('engines.no_build_named', engine=rec['name']))
        elif not build: cap = (False, False, T('engines.build_unknown', engine=rec['name'], builds=pairs))
        elif build not in pairs: cap = (False, False, T('engines.folder_build', engine=rec['name'], builds=pairs, build=build, where=where))
        elif gate and (this_macos() or (0, 0, 0)) < (version_tuple(gate) or (0, 0, 0)): cap = (False, False, T('engines.variant_needs_macos', engine=rec['name'], version=gate))
        else: cap = ('mac-app' in outs, 'ipa' in outs and not (rec.get('gates') or {}).get('device_gated'), T('engines.made_for_build', where=where))
        engines[rec['id']] = {'mac': cap[0], 'ios': cap[1], 'reason': cap[2]}
    import engine_sources as es
    for rec in [NXNATIVE, *PORTS]:
        if not is_installed(rec['id']): continue
        mac, why_m, _ = offer(rec['id'], 'mac', title_id, gen, kind, nup, None)
        ios, why_i, _ = offer(rec['id'], 'ios', title_id, gen, kind, nup, None)
        apps = [a['path'] for a in es.apps_of(rec['id']) if a.get('title_id') == title_id and Path(a['path']).exists()]
        engines[rec['id']] = {'mac': mac, 'ios': ios, 'reason': None if mac or ios else (why_m or why_i), 'apps': apps}
    recommended = {}
    import verified_games as vg
    named = any(r['title_id'] == title_id.upper() and r['main_build'] for r in vg.rows())
    build = build_of()[0] if named else None
    for where in ('mac', 'ios'):
        r = recommend_for(title_id, where, gen, str(version) if version is not None else '', display_version or '', build or '', kind, nup)
        rec = r['record'] or {}
        recommended[where] = None if r['engine'] is None else {'engine': r['engine'], 'name': r['name'], 'installed': r['installed'], 'why': r['why'],
                                                                   'level': rec.get('level'), 'date': rec.get('date'), 'source': rec.get('source'), 'install': r['install'],
                                                                   'inherited_from': rec.get('inherited_from') or None,
                                                                   # what a front end shows beside why: the record's version, measured rate and author, how it
                                                                   # matched this folder, and the other engines' best records (one per engine, best first)
                                                                   'version': rec.get('version') or None, 'fps': rec.get('fps') or None, 'by': rec.get('by') or None,
                                                                   'match': r.get('match'), 'candidates': candidates_of(r['candidates'])}
    return {'generation': gen, 'generation_source': source, 'engines': engines, 'recommended': recommended}


def main_build_of(title_id, mains, version):
    """(main build ID, source) of a game folder: from the header of the first main module of mains that exists ('nso'), else the profile's build row of the folder's
    newest version ('profile'), else (None, None). mains: a dump's newest exefs/main first, then an extraction's ExeFS/main of that version"""
    for p in mains:
        if (b := nso_build_id(p)): return b, 'nso'
    try:
        if str(ROOT / 'dm' / 'games') not in sys.path: sys.path.append(str(ROOT / 'dm' / 'games'))
        import game as profiles
        prof = profiles.by_title(int(title_id, 16))
        row = prof.builds().get(f'v{version}') if prof else None
        if row and row.get('main'): return row['main'].lower(), 'profile'
    except (ImportError, OSError, ValueError, KeyError): pass
    return None, None


# ---- the command line: aethernx engines … ----

def add_parser(sub):
    import argparse
    import engine_sources as es
    p = sub.add_parser('engines', help='the engines AetherNX can build with: the built-in HorizonNative, the engines it downloads, and other tools found on this Mac',
                       allow_abbrev=False, description='Run with no command to list them (docs/engines.md).')
    p.add_argument('--json', action='store_true', help='as JSON: {"schema": 1, "engines": [...], "blocklist": [...]}')
    es_ = p.add_subparsers(dest='engines_cmd', metavar='<engines command>')
    li = es_.add_parser('list', help='the engines and their status on this Mac, as engines with no command', allow_abbrev=False)
    li.add_argument('--json', action='store_true', default=argparse.SUPPRESS)
    gets = sorted(es.SOURCES)
    v = es_.add_parser('verify', help='check an installed engine again in place, or an nxkit release you downloaded before installing it', allow_abbrev=False)
    v.add_argument('engine', choices=gets)
    v.add_argument('source', nargs='?', help='nxkit only: a downloaded release (its ZIP, or the folder with it and SHA256SUMS and SHA256SUMS.sig); default: the installed version')
    v.add_argument('--json', action='store_true', default=argparse.SUPPRESS)   # SUPPRESS: `engines --json verify …` keeps the option given before the command
    i = es_.add_parser('install', help="download an engine from its official repository, verify it and install it (or install an nxkit release you downloaded)",
                       allow_abbrev=False)
    i.add_argument('engine', choices=gets)
    i.add_argument('source', nargs='?', help=f'nxkit only: nxb-v<version>-macos-arm64.zip with SHA256SUMS and SHA256SUMS.sig beside it, or their folder ({NXKIT_RELEASES}); '
                                             'nothing is downloaded then')
    i.add_argument('--version', help="the release to install (default: the one the catalog pins and checked; latest: the newest release); a git engine: its pinned "
                                     "commit, or a full commit SHA")
    i.add_argument('--progress', choices=('plain', 'json'), default='plain', help='json = one JSON event per line (docs/frontends.md)')
    u = es_.add_parser('uninstall', help='remove an installed engine (one version, or all); the apps built with it and their saves stay', allow_abbrev=False)
    u.add_argument('engine', choices=gets)
    u.add_argument('--version', help='the version to remove (default: every installed version)')
    u.add_argument('--json', action='store_true', default=argparse.SUPPRESS)
    r = es_.add_parser('recommend', help='the engine with the best verification of a game version, and why (scripts/verified_games.tsv)', allow_abbrev=False)
    r.add_argument('title_id')
    r.add_argument('--version', help="the game's version: its number (65536 or v65536) or its display version (1.0.1); default: none, any record of the title")
    r.add_argument('--build', help="the main module's build ID, when known (it decides before the version)")
    r.add_argument('--platform', choices=('mac', 'ios'), default='mac')
    r.add_argument('--input', choices=('packages', 'nup', 'dump'), help='what the game is: an engine that does not read it is not offered')
    r.add_argument('--device', help='the iPhone or iPad the build is for (device-gated variants are offered only with it)')
    r.add_argument('--json', action='store_true', default=argparse.SUPPRESS)
    b = es_.add_parser('blocklist', help='the repositories AetherNX never suggests, links or downloads, with the reason', allow_abbrev=False)
    b.add_argument('--json', action='store_true', default=argparse.SUPPRESS)
    k = es_.add_parser('link', help="link a checkout of a variant at its pinned revision (or --remove it)", allow_abbrev=False)
    k.add_argument('engine', choices=[x['id'] for x in VARIANTS])
    k.add_argument('checkout', nargs='?')
    k.add_argument('--remove', action='store_true')
    up = es_.add_parser('updates', help='for each installed engine: its version, the catalogued one, the newest upstream, and whether AetherNX may install the newer one '
                                        'by itself (docs/engines.md, Updates)', allow_abbrev=False)
    up.add_argument('--json', action='store_true', default=argparse.SUPPRESS, help='as JSON: {"schema": 1, "engines": [...]}')
    up.add_argument('--refresh', action='store_true', help='ask upstream again instead of the answer of the last 24 hours (a failed check: the last hour)')
    ud = es_.add_parser('update', help='install the newer version of an engine (or of every installed one, --all) that AetherNX may install: the version it '
                                       'replaces stays until the new one passes its check', allow_abbrev=False)
    ud.add_argument('engine', nargs='?', choices=gets)
    ud.add_argument('--all', action='store_true', help='every installed engine')
    ud.add_argument('--progress', choices=('plain', 'json'), default='plain', help='json = one JSON event per line (docs/frontends.md)')
    rb = es_.add_parser('rollback', help='make the version before the active one active again, when its check passes', allow_abbrev=False)
    rb.add_argument('engine', choices=gets)
    return p


def cmd_engines(args):
    """aethernx engines [list] [--json] | verify <engine> [<nxkit release>] [--json] | install <engine> [<nxkit release>] [--version V] [--progress json] |
    uninstall <engine> [--version V] [--json] | recommend <title ID> [--version V] [--build B] [--platform mac|ios] [--json] | blocklist [--json] |
    link <variant> <checkout> [--remove] | updates [--json] [--refresh] | update <engine> | update --all [--progress json] | rollback <engine>.
    Exit codes: 0 done; 1 refused or failed (the reason in a say starting with [RED] with --progress json, and on stderr as aethernx: …); 2 bad arguments;
    143, 130, 129 when an install is stopped by SIGTERM, SIGINT, SIGHUP (nothing installed then)"""
    cmd = args.engines_cmd
    if cmd in ('updates', 'update', 'rollback'):
        import engine_updates
        return {'updates': engine_updates.cmd_updates, 'update': engine_updates.cmd_update, 'rollback': engine_updates.cmd_rollback}[cmd](args)
    if cmd in (None, 'list'):
        recs = engine_records()
        if args.json: print(json.dumps(messages.annotate({'schema': 1, 'engines': recs, 'blocklist': BLOCKLIST}), ensure_ascii=False, indent=1)); return 0
        for r in recs:
            print(f'{r["name"]} [{r["id"]}]: {r["status"]}' + (f': {r["reason"]}' if r.get('reason') and r['status'] not in ('built-in', 'installed') else ''))
        return 0
    if cmd == 'blocklist':
        if args.json: print(json.dumps({'schema': 1, 'blocklist': BLOCKLIST}, ensure_ascii=False, indent=1)); return 0
        for b in BLOCKLIST: print(f'{b["repo"]}: {b["reason"]}')
        return 0
    if cmd == 'recommend': return cmd_recommend(args)
    if cmd == 'uninstall': return cmd_uninstall(args)
    if cmd == 'verify':
        try:
            with stop_on_signals(): return cmd_verify(args)   # a stop cleans up the copies being checked
        except (Stopped, KeyboardInterrupt) as e: return STOP_CODES[e.signum if isinstance(e, Stopped) else signal.SIGINT]
    if cmd == 'link':
        if not args.remove and not args.checkout: print('aethernx: name the checkout to link, or give --remove', file=sys.stderr); return 2
        try: print(link_variant(args.engine, args.checkout, remove=args.remove)); return 0
        except EngineError as e: print(f'aethernx: {e}', file=sys.stderr); return 1
    if args.source and args.engine != 'nxkit': print(f'aethernx: {args.engine} is downloaded from its repository: give no source', file=sys.stderr); return 2
    if args.source and args.version: print('aethernx: a downloaded release names its own version: give no --version', file=sys.stderr); return 2
    ev = Events(args.progress == 'json', n=2 if args.source else 3)
    return install_with_events(args.engine, ev, source=args.source, version=args.version)


def install_with_events(engine_id, ev, source=None, version=None):
    """engines install (and build --engine auto's install): the stages of docs/frontends.md, a refusal as a say starting with [RED] and on stderr, exit 0, 1 or
    the stop's code. Nothing is installed unless every check passed"""
    import engine_sources as es
    try:
        with stop_on_signals():
            if source: return install_nxkit(source, ev)
            return es.install(engine_id, version, ev)
    except (EngineError, OSError) as e:
        why = (e.args[0] if isinstance(e.args[0], str) else str(e)) if isinstance(e, EngineError) else E('run.install_stopped', reason=e.strerror or e)
        ev.refusal = e.key if isinstance(e, EngineError) else None
        if ev.k: ev.end(False, why)
        if ev.as_json: ev.say(messages.wrap('[RED] ', why))
        print(f'aethernx: {why}', file=sys.stderr)
        return 1
    except (Stopped, KeyboardInterrupt) as e:   # the staging folder is gone already (the installs' finally)
        signum = e.signum if isinstance(e, Stopped) else signal.SIGINT
        if ev.k: ev.end(False, E('run.stopped_word'))
        if ev.as_json: ev.say(STOP_TEXT[signum])
        return STOP_CODES[signum]


def cmd_uninstall(args):
    import engine_sources as es
    try: removed = es.uninstall(args.engine, args.version)
    except EngineError as e:
        if args.json: print(json.dumps({'schema': 1, 'engine': args.engine, 'ok': False, 'removed': [], 'error': {'key': e.key, 'detail': str(e)}}, ensure_ascii=False, indent=1))
        print(f'aethernx: {e}', file=sys.stderr); return 1
    if args.json: print(json.dumps({'schema': 1, 'engine': args.engine, 'ok': True, 'removed': removed}, ensure_ascii=False, indent=1))
    else: print(f'{args.engine}: removed {", ".join(removed)}; the apps built with it and their saves stay')
    return 0


def cmd_recommend(args):
    tid = args.title_id.upper()
    if not re.fullmatch(r'[0-9A-F]{16}', tid): print('aethernx: a title ID is 16 hex digits', file=sys.stderr); return 2
    v = args.version or ''
    number, display = (v.lstrip('v'), '') if re.fullmatch(r'v?\d+', v) else ('', v)
    build = (args.build or '').lower()
    if build and not re.fullmatch(r'[0-9a-f]{8,32}', build): print('aethernx: a main build ID is 8 to 32 hex digits', file=sys.stderr); return 2
    r = recommend_for(tid, args.platform, None, number, display, build, args.input, False, args.device)
    if args.json: print(json.dumps(messages.annotate(r), ensure_ascii=False, indent=1)); return 0   # why_i18n and each candidate's reason_i18n
    print(r['why'] if r['engine'] else f'no engine: {r["why"]}')
    if r['install']: print(f'not installed: ./aethernx {" ".join(r["install"])}')
    for c in r['candidates']:
        print(f'  {c["name"]}: {c["level"]}, {c["date"]}, {c["version"] or "no version named"}' + ('' if c['offered'] else f' (not offered: {c["reason"]})'))
    return 0


def cmd_verify(args):
    """{"schema": 1, "engine", "ok", "version", "folder" (the installed one; null for a release checked before installing), "source", "checks": [{key, ok,
    detail}]}: the checks in order up to the first that fails; for nxkit then a toolchain check that a build needs and a verification does not. Exit 0 when ok"""
    checks, version, folder, err = [], None, None, None
    try:
        if args.engine != 'nxkit':
            import engine_sources as es
            if args.source: raise EngineError('input', f'{args.engine} is checked in place once installed: give no source')
            version, folder, _ = es.verify_installed(args.engine, checks)
        elif args.source:
            with tempfile.TemporaryDirectory(prefix='aethernx-nxkit-') as tmp: version = verify_release(args.source, Path(tmp), checks)['version']
        else:
            version, folder, _ = verify_installed(checks=checks)
    except EngineError as e:
        err = e
        checks.append({'key': e.key, 'ok': False, 'detail': str(e)})
    if args.engine == 'nxkit':
        tool = metal_toolchain()
        checks.append({'key': 'metal-toolchain', 'ok': tool, 'required': False,
                       'detail': "Xcode's Metal toolchain, which a build needs" if tool else "Xcode's Metal toolchain is missing, which a build needs: xcodebuild -downloadComponent MetalToolchain"})
    ok = err is None
    if args.json:
        print(json.dumps({'schema': 1, 'engine': args.engine, 'ok': ok, 'version': version, 'folder': str(folder) if folder else None,
                          'source': str(Path(args.source).expanduser().absolute()) if args.source else None, 'checks': checks}, ensure_ascii=False, indent=1))
    else:
        for c in checks: print(f'{"ok " if c["ok"] else "NO "} {c["key"]}: {c["detail"]}')
        print(f'{args.engine} {version}: verified' if ok else f'{args.engine}: not verified ({err})')
    return 0 if ok else 1
