#!/usr/bin/env python3
"""Engines AetherNX gets by itself from their official repositories, and the builds it runs with them (docs/engines.md, Getting an engine).

  Sources: for each engine with an adapter, its official repository and how a copy of it is checked, strongest first. A publisher's signature where one is
    offered: nxkit, Ed25519 over SHA256SUMS (engine_adapters.py); d2r-metal, Ed25519 over manifest.json, whose launcher digest the ZIP must match, then Apple's
    Developer ID of the team pinned here; ReTri, Sparkle's EdDSA (Ed25519) over the disk image. Else SHA-256: the digest pinned here for the catalogued
    version, which the release's own checksum file must repeat; another version needs its checksum file and GitHub's asset digest to agree. Else (no
    releases) a git commit pinned here by its full SHA: its objects are fetched into a store AetherNX made (git checks each against its hash, fsck on), and
    the files installed are the blobs of that commit's tree, each hashed again as it is written. A blocklisted repository is never fetched.
  Install: <engines home>/<id>/<version>/ (engines_home(): ~/Library/Application Support/AetherNX/engines, or AETHERNX_ENGINES), downloaded and checked in a
    staging folder beside it and renamed in only once every check passed, so an interrupted download or a failed check never becomes an installed engine;
    state.json records the active version, aethernx-engine.json in the version folder what was checked. A version or check of what it holds runs only after
    that. Uninstall moves a version folder aside, then deletes it.
  Telemetry: switched off before anything of the engine runs: nxnative-family builds run with DM_PREWARM_UPLOAD_URL set and empty (the prewarm inbox is not
    packed; a pinned checkout whose scripts lack that switch is refused, and a built app that still names an upload URL is removed), MacNativeGames gets its
    three off files (usage statistics, build errors, crash reports) before it is first opened and again before each opening, update checks are off where a
    switch exists.
  Builds: an nxnative-family checkout runs its own build_ipa_from_nsp.py (the events of docs/frontends.md); Bowshot its bowshot_build.sh; SkywardRecomp and
    ReTri their --prepare; the engines whose own window does the build (d2r-metal, LASRecomp, NativeNavi, MacNativeGames) are opened."""
import base64
import contextlib
import hashlib
import http.client
import json
import os
import plistlib
import re
import secrets
import shutil
import stat
import subprocess
import sys
import tarfile
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

import engine_adapters as ea
from engine_adapters import T, messages   # the tool's messages by code (scripts/tool_messages.py), and the Message type
from engine_adapters import EngineError
from engine_adapters import E   # the engine's codes, for a stop said the same way

GITHUB = 'https://github.com'
API = 'https://api.github.com'
HOSTS = {'github.com', 'api.github.com', 'codeload.github.com', 'objects.githubusercontent.com', 'release-assets.githubusercontent.com'}
SCHEMES = ('https',)   # the tests add http (a local server) and file (a local repository); nothing else does
USER_AGENT = 'aethernx-engines/1'
LARGEST = 4 << 30   # bytes: no engine release comes near
PREWARM = {'DM_PREWARM_UPLOAD_URL': ''}   # set and empty: nxnative's packing writes no upload URL into the app (dm/mac/pack_app.py, dm/ios/tools/build_ipa.sh)
MNG_OFF = ('usage-stats-off', 'build-errors-off', 'crash-reports-off')   # MacNativeGames' three reports that are on by default, each with its own off file


def mng_home():   # MacNativeGames' folder, shared by its launcher and games (its build_errors.data_dir() reads no override, so neither does this)
    return Path.home() / 'Library' / 'Application Support' / 'MacNativeGames'


# ---- the sources ----
# kind: release (assets of a GitHub release) or git (a commit). verify: nxkit, ed25519-manifest, sparkle, sha256 (a checksum file), digest (GitHub's digest only).
# pinned: the SHA-256 of the catalogued version's assets, read from the release's checksum file and GitHub's API on 2026-12-19 (SkywardRecomp 0.9.1 and
# MacNativeGames 1.3.0: 2026-12-23), which agreed. unpack: zip, dmg,
# tar. adapter: how a game is built (nxkit, nxnative, bowshot, recomp, open, none). telemetry: env for every run, files written before any run, and what was
# found, with where.
# size: bytes of the catalogued version's download as GitHub listed them on 2026-12-19 or 2026-12-23 (a release: the assets install fetches; a git engine: the blobs
# of its pinned tree, before git compresses them), so a front end can say how large a download is before it starts.

NXNATIVE_FAMILY_NOTE = ("nxnative's packing writes the prewarm inbox's upload URL (dm/services/prewarm-inbox/endpoint.txt) into each app unless "
                        "DM_PREWARM_UPLOAD_URL is set: builds run with it set and empty, and the checkout's scripts must honour it")

SOURCES = {
    'nxkit': {'repo': 'v0lumehi/nxkit', 'size': 13146602, 'kind': 'release', 'verify': 'nxkit', 'default': '0.18.4', 'tag': 'v{v}',
              'assets': ['nxb-v{v}-macos-arm64.zip', 'SHA256SUMS', 'SHA256SUMS.sig'],
              'pinned': {'0.18.4': {'nxb-v0.18.4-macos-arm64.zip': 'd176a74ff8fdca54ff08f73a95516371064d7b55ea406567695947fd3aa78072',
                                    'SHA256SUMS': '1a9e5febfb80e249095120951447cf3d0e1f53f7847cecc1699664e232c37198'}},
              'adapter': 'nxkit', 'telemetry': {'env': {}, 'files': [], 'note': 'none found in its README at v0.18.4'}},
    'd2r-metal': {'repo': 'PowerBeef/d2r-metal', 'size': 5245150, 'kind': 'release', 'verify': 'ed25519-manifest', 'default': '2.1.0', 'tag': 'v{v}', 'game_needs': {'2.1.0': '1.0.34.0', '2.2.1': '1.0.35.0'},
                  'manifest': 'manifest.json', 'keys': ['JZye1bCazr0+vl8CNhlJAJorsMJROp2mDHUZcViR1m8='], 'team': 'FK2D8X36G2', 'unpack': 'zip',
                  'pinned': {'2.1.0': {'manifest.json': 'ecf8113e4731a22ec62dcc8d9e84663b399560f06e26d133bfe5bce06e72b8b4',
                                       'D2R-Metal-Launcher-2.1.0.zip': 'f5f53b3fd95412c7419096d2e247710a6c4429bf275758df91703f76a6294acb'}},
                  'adapter': 'open', 'telemetry': {'env': {}, 'files': [], 'note': 'none found; its launcher checks GitHub for a newer release'}},
    'retri': {'repo': 'peiikai/ReTri', 'size': 76794679, 'kind': 'release', 'verify': 'sparkle', 'default': '0.2.2', 'tag': 'v{v}', 'appcast': 'appcast-macOS.xml',
              'asset': 'ReTri-v{v}-macOS.dmg', 'key_hex': '2db21a65c7efd6b29bb2593bac3dc9006616181a99f26417c88e497dee9418cc', 'unpack': 'dmg',
              'pinned': {'0.2.2': {'ReTri-v0.2.2-macOS.dmg': 'c11779cc2bf2cef1425c7117ff4fb94b5529f2a3c9ae121682b6ed7736fae3e4'}},
              'adapter': 'recomp', 'prepare': ['--prepare', '--new-data-dir', '{data}', '--game-files', '{folder}'], 'play': ['--new-data-dir', '{data}'],
              'telemetry': {'env': {'LARECOMP_NO_UPDATE_CHECK': '1'}, 'files': [], 'note': 'an update check at launch (Sparkle), off with LARECOMP_NO_UPDATE_CHECK'}},
    'bowshot': {'repo': 'xBritik/Bowshot', 'size': 18824517, 'kind': 'release', 'verify': 'sha256', 'default': '0.3.1', 'tag': 'v{v}', 'asset': 'Bowshot-{v}-macOS-arm64.zip',
                'sums': 'SHA256SUMS.txt', 'unpack': 'zip',
                'pinned': {'0.3.1': {'Bowshot-0.3.1-macOS-arm64.zip': 'ca1c92dce7a2226509e706f892d383c792d97eb934ff152352ddbe168565ca78'}},
                'adapter': 'bowshot', 'script': 'Contents/Resources/engine/scripts/bowshot_build.sh',
                'telemetry': {'env': {'DM_UPDATE_CHECK': '0', **PREWARM}, 'files': [], 'note': 'no prewarm inbox in its engine; its update check is off with DM_UPDATE_CHECK=0'}},
    'nativenavi': {'repo': 'SailorSnoW/nativenavi', 'size': 19902181, 'kind': 'release', 'verify': 'sha256', 'default': '0.1.0', 'tag': 'v{v}', 'asset': 'NativeNavi-{v}-arm64.dmg',
                   'sums': 'NativeNavi-{v}-arm64.dmg.sha256', 'unpack': 'dmg',
                   'pinned': {'0.1.0': {'NativeNavi-0.1.0-arm64.dmg': '2b79b90cc8ef0a28043d2be788652f4b3143314493c4d11a7014c08e8a48639a'}},
                   'adapter': 'open', 'telemetry': {'env': {}, 'files': [], 'note': 'none found; no prewarm inbox in the source it carries'}},
    'skywardrecomp': {'repo': 'Ramasanjaya22/SkywardRecomp', 'size': 81413740, 'kind': 'release', 'verify': 'sha256', 'default': '0.9.1', 'tag': 'v{v}',
                      'asset': 'SkywardRecomp-v{v}-macOS.dmg', 'sums': 'SHA256SUMS', 'unpack': 'dmg',
                      'pinned': {'0.9.1': {'SkywardRecomp-v0.9.1-macOS.dmg': '80f359cb1fab4de2d80a9104bf2e7a12199c7be78a1bb60a0e60fc1928bc473e'}},
                      'adapter': 'recomp', 'prepare': ['--prepare', '--game={input}', '--keys={keys}'], 'play': ['--play'], 'data_env': 'LARECOMP_DATA_ROOT',
                      'telemetry': {'env': {'LARECOMP_NO_UPDATE_CHECK': '1'}, 'files': [], 'note': 'an update check, off with LARECOMP_NO_UPDATE_CHECK (its recomplauncher.json)'}},
    'lasrecomp': {'repo': 'peiikai/LASRecomp', 'size': 107313602, 'kind': 'release', 'verify': 'digest', 'default': '0.6.4', 'tag': 'v{v}', 'asset': 'LAS.Recomp-v{v}-macOS.dmg', 'unpack': 'dmg',
                  'pinned': {'0.6.4': {'LAS.Recomp-v0.6.4-macOS.dmg': '21de2d0d90d83ed20b8b2b297c53bd8b4ebd38776074bd161c925b206846d334'}},
                  'adapter': 'open', 'telemetry': {'env': {'LARECOMP_NO_UPDATE_CHECK': '1'}, 'files': [], 'note': 'an update check, off with LARECOMP_NO_UPDATE_CHECK'}},
    'sf2recomp': {'repo': 'bipinkrish/sf2recomp', 'size': 188963504, 'kind': 'release', 'verify': 'sha256', 'default': '0.2.0', 'tag': 'v{v}', 'asset': 'sf2recomp-{v}-macos-arm64.tar.gz',
                  'sums': 'sf2recomp-{v}-macos-arm64.tar.gz.sha256', 'unpack': 'tar',
                  'pinned': {'0.2.0': {'sf2recomp-0.2.0-macos-arm64.tar.gz': 'e1531784011dca34022135680d98e0a379584392d8e3367699e665e778c8a58f'}},
                  'adapter': 'none', 'telemetry': {'env': {}, 'files': [], 'note': 'none seen'}},
    'macnativegames': {'repo': 'ly05010419/MacNativeGames', 'size': 310568770, 'kind': 'release', 'verify': 'sha256', 'default': '1.3.0', 'tag': 'launcher-v{v}', 'prerelease': True,
                       'asset': 'MNG-Launcher-{v}-macOS-arm64.zip', 'sums': 'MNG-Launcher-{v}-macOS-arm64.zip.sha256', 'unpack': 'zip',
                       'pinned': {'1.3.0': {'MNG-Launcher-1.3.0-macOS-arm64.zip': '7bc272f1a081774926cd951e2502f52b0934738e98aba6699ad1d3798356b34e'}},
                       'adapter': 'open',
                       'telemetry': {'env': {}, 'files': [f'~/Library/Application Support/MacNativeGames/{n}' for n in MNG_OFF],
                                     'note': 'usage statistics, build errors and crash reports are sent by default. At 915810b1 each is read at the moment of sending and '
                                             'stops it: usage-stats-off (shared/runtime/mng_active.h mng_active_body, launcher UsageStats.body, checked 10 s after start '
                                             'and before the install id is even made), build-errors-off (tools/builder_jobs/build_errors.py report, error_reports.py), '
                                             'crash-reports-off (error_reports.py). Shader sharing asks first; the leaderboard and screenshot sharing are off until '
                                             'turned on. On an iPhone or iPad the switch is only in the Settings app after install: Mac only'}},
}

GIT_ENGINES: dict[str, dict] = {   # the nxnative family: no engine releases, a commit pinned by its full SHA
    'nxnative': {'repo': 'seedds/nxnative', 'revision': 'd22f8e1bf9d5e437b1434a6a8f8260ec7183f115', 'size': 173108736, 'date': '2026-12-23'},
    'nx18': {'repo': 'kencalx/NX18', 'revision': '7037a21b7f878054ae5b5ffaaae270fc4e96e777', 'size': 906562348, 'tag': 'X2.0.3', 'date': '2026-12-15'},
    'kid-with-sword-remake': {'repo': 'cheemu21/kid-with-sword-remake', 'revision': 'ecc592a4c46704ac9fe9ea169ab6620cff9ccdc4', 'size': 726379930, 'tag': 'l10.5', 'date': '2026-12-01'},
    'no-lag-kart': {'repo': 'kingbumi31/no-lag-kart', 'revision': '033cbe594bf8e0553320bc1dc343869921b541d2', 'size': 686910428, 'date': '2026-11-15'},
    'hooklink-engine': {'repo': 'dsi-hub/nxnative', 'revision': 'c7b4eac2ed849727c67aa451d5d21195169345f3', 'size': 172847370, 'date': '2026-12-22',
                        'branch': 'hooklink'},   # its default branch, main, is a copy of nxnative from before this work
    'nxnative-nobc': {'repo': 'mianmuhammadse/nxnative-nobc', 'revision': 'b6b318b0454c546704f600022dbcd11d0a352cb0', 'size': 172873436, 'date': '2026-12-22'},
    'tonton-gamebox': {'repo': 'widmonstertony/nxnative', 'revision': 'b0a10bdb83a8cca199ee2fc87cfae3f8f9b0a553', 'size': 174422658, 'date': '2026-12-17'},
}
for _g in GIT_ENGINES.values():
    _g.update(kind='git', verify='git', adapter='nxnative', telemetry={'env': dict(PREWARM), 'files': [], 'note': NXNATIVE_FAMILY_NOTE})
SOURCES.update(GIT_ENGINES)


def source(engine_id):
    s = SOURCES.get(engine_id)
    if s is None: raise EngineError('input', f'aethernx cannot get {engine_id}: it gets {", ".join(sorted(SOURCES))}')
    return s


def repo_url(s): return f'{GITHUB}/{s["repo"]}'


def version_key(v):   # (numbers, a release rather than a pre-release) of a version's name; None for a name without numbers
    m = re.fullmatch(r'v?(\d+(?:\.\d+)*)(.*)', v or '')
    return (tuple(int(x) for x in m[1].split('.')), not m[2]) if m else None


def newer(want, have):   # whether release version want is newer than have; False when either is no version number
    a, b = version_key(want), version_key(have)
    return a is not None and b is not None and a > b


# ---- what may be downloaded ----

def check_url(url):
    """https on GitHub's hosts only, and never a blocklisted repository (engine_adapters.BLOCKLIST)"""
    u = urllib.parse.urlsplit(url)
    if u.scheme not in SCHEMES or (u.hostname or '') not in HOSTS: raise EngineError('source', f'{url} is not on GitHub over HTTPS: aethernx downloads engines from their official repositories only')
    parts = [p for p in u.path.split('/') if p]
    if u.hostname in ('github.com', 'codeload.github.com') and len(parts) >= 2: ea.refuse_blocked(f'{parts[0]}/{parts[1]}')
    if u.hostname == 'api.github.com' and len(parts) >= 3 and parts[0] == 'repos': ea.refuse_blocked(f'{parts[1]}/{parts[2]}')


class _Redirects(urllib.request.HTTPRedirectHandler):   # each hop is checked as the first was: a release asset moves to GitHub's object storage
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        check_url(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _open(url, accept='application/octet-stream', timeout=60):
    check_url(url)
    req = urllib.request.Request(url, headers={'User-Agent': USER_AGENT, 'Accept': accept})
    return urllib.request.build_opener(_Redirects).open(req, timeout=timeout)


def api_json(path):
    try:
        with _open(f'{API}/{path}', accept='application/vnd.github+json') as r: return json.loads(r.read(4 << 20).decode('utf-8'))
    except (OSError, ValueError, http.client.HTTPException) as e: raise EngineError('download', f'GitHub\'s API did not answer for {path} ({e})') from e


class Progress:   # the progress events of docs/frontends.md for a download: bytes, at most every 0.5 s
    def __init__(self, ev, step):
        self.ev, self.step, self.t0, self.last = ev, step, time.time(), 0.0

    def __call__(self, done, total, force=False, frac=None):   # frac: the share done when the total is not known in bytes (git counts objects)
        now = time.time()
        if not getattr(self.ev, 'as_json', False) or (not force and now - self.last < 0.5): return
        self.last, elapsed = now, now - self.t0
        if frac is None: frac = min(0.99, done / total) if total and done is not None else None
        eta = round(elapsed * (total - done) / done, 1) if total and done else round(elapsed * (1 - frac) / frac, 1) if frac else None
        self.ev.emit('progress', k=self.ev.k, name=self.ev.name, step=self.step, done=done, total=total, unit='B', est=False, note='', frac=frac, eta=eta,
                     elapsed=round(elapsed, 1))


def download(url, dest, ev, step=''):
    """url into dest, whole or not at all: written as dest.part and renamed when the server's length came in full. An interruption, a short body, an error
    status or a body above LARGEST raises EngineError('download') and leaves no dest"""
    part = dest.with_name(dest.name + '.part')
    show = Progress(ev, step or dest.name)
    try:
        with _open(url) as r, open(part, 'wb') as f:
            total = int(r.headers.get('Content-Length') or 0) or None
            if total and total > LARGEST: raise EngineError('download', f'{url} is {total:,} bytes: no engine release is that large')
            done = 0
            while chunk := r.read(1 << 20):
                done += len(chunk)
                if done > LARGEST: raise EngineError('download', f'{url} sends more than {LARGEST:,} bytes: no engine release is that large')
                f.write(chunk)
                show(done, total)
            if total is not None and done != total: raise EngineError('download', f'the download of {dest.name} stopped at {done:,} of {total:,} bytes')
            f.flush(); os.fsync(f.fileno())
        show(done, total, force=True)
        os.replace(part, dest)
    except urllib.error.HTTPError as e:
        raise EngineError('download', f'{url}: the server answered {e.code} {e.reason}') from e
    except (OSError, http.client.HTTPException, urllib.error.URLError) as e:
        raise EngineError('download', f'the download of {dest.name} failed ({getattr(e, "reason", None) or e}); nothing was installed') from e
    finally:
        with contextlib.suppress(OSError): part.unlink()
    return dest


def asset_url(s, tag, name): return f'{repo_url(s)}/releases/download/{urllib.parse.quote(tag)}/{urllib.parse.quote(name)}'


def release_files(s, v):   # the names of the files an install of release v downloads (d2r-metal's ZIP is named by its manifest)
    if s['verify'] == 'nxkit': return [a.replace('{v}', v) for a in s['assets']]
    if s['verify'] == 'ed25519-manifest': return [s['manifest'], s['manifest'] + '.sig']
    if s['verify'] == 'sparkle': return [s['appcast'], fmt(s, v, 'asset')]
    return [fmt(s, v, 'asset'), *([fmt(s, v, 'sums')] if s.get('sums') else [])]


def latest_version(s, installable=True):
    """The newest release's version, by its number: GitHub lists releases by date, and a fix of an older line may be the last one published. installable: only a
    release that has the files an install downloads (one still being uploaded, or made for other systems, is not offered). A prerelease only for an engine that
    publishes nothing else"""
    rels = api_json(f'repos/{s["repo"]}/releases?per_page=100')   # not only the first page of 20: test builds come between two releases
    pat = re.compile(re.escape(s['tag']).replace(re.escape('{v}'), r'(.+)'))
    found = []
    for r in rels if isinstance(rels, list) else []:
        if not isinstance(r, dict) or r.get('draft') or (r.get('prerelease') and not s.get('prerelease')): continue
        m = pat.fullmatch(str(r.get('tag_name', '')))
        if not m or not r.get('assets'): continue
        names = {a.get('name') for a in r['assets'] if isinstance(a, dict)}
        if version_key(m[1]) is None or re.fullmatch(ea.VERSION_LABEL, m[1]) is None: found.append((None, m[1]))   # a tag that names no version: said by who asks
        elif not installable or names.issuperset(release_files(s, m[1])): found.append((version_key(m[1]), m[1]))
    if not found: raise EngineError('version', f'{s["repo"]} has no release aethernx can read')
    return max((f for f in found if f[0] is not None), default=found[0], key=lambda f: f[0])[1]


def release_digest(s, tag, name):   # GitHub's own SHA-256 of an asset (its API's digest field), or None when it gives none
    rel = api_json(f'repos/{s["repo"]}/releases/tags/{urllib.parse.quote(tag)}')
    for a in rel.get('assets', []) if isinstance(rel, dict) else []:
        if a.get('name') == name and str(a.get('digest', '')).startswith('sha256:'): return a['digest'][7:].lower()
    return None


# ---- checking a release ----

def fmt(s, v, key): return s[key].replace('{v}', v)


def check_sha256(s, version, tag, path, sums_path, checks):
    """path against the digest pinned here for this version, which the release's checksum file (when it has one) must repeat; for a version not pinned, against
    the checksum file and GitHub's digest, which must both be there and agree (or GitHub's digest alone, for an engine that publishes no checksum file:
    verify 'digest')"""
    name = path.name
    pinned = s.get('pinned', {}).get(version, {}).get(name)
    listed, sums_name = None, sums_path.name if sums_path is not None else 'checksum file'
    if sums_path is not None:
        data = sums_path.read_bytes()
        if len(data) > 1 << 20: raise EngineError('checksums', f'{sums_path.name} is larger than a checksum file')
        listed = ea.parse_sums(data).get(name)
        if listed is None: raise EngineError('checksums', f'{sums_path.name} lists no {name}')
    if pinned:
        if listed and listed != pinned: raise EngineError('checksums', f'the release\'s {sums_name} gives {name} another SHA-256 than the one pinned in AetherNX: the release was changed after it was catalogued')
        want, how = pinned, 'the SHA-256 pinned in AetherNX' + (f' and the release\'s {sums_name}' if listed else '')
    else:
        digest = release_digest(s, tag, name)
        if listed and digest and listed != digest: raise EngineError('checksums', f'{sums_name} and GitHub\'s digest of {name} disagree')
        if listed and not digest:   # an older asset has none: the checksum file alone is not the rule (docs/engines.md)
            raise EngineError('checksums', T('engines.no_digest', name=name, version=version, sums=sums_name, default=s['default']))
        want = listed or digest
        if not want: raise EngineError('checksums', f'{name} {version} has no checksum file and GitHub gives no digest: it cannot be checked')
        how = ' and '.join(x for x in (f'the release\'s {sums_name}' if listed else '', 'GitHub\'s asset digest' if digest else '') if x)
        if s['verify'] == 'digest': how += ' (integrity against the release page, not proof of authorship)'
    got = ea.sha256_of(path)
    if got != want: raise EngineError('hash', f'{name} does not match {how} (SHA-256 {got[:16]}…, expected {want[:16]}…): download it again')
    note = '' if pinned else '; not pinned in AetherNX: the release\'s own checksums and GitHub\'s digest are all that stands behind it'
    checks.append({'key': 'checksums', 'ok': True, 'detail': f'{name} matches {how}{note}'})
    return got


def check_sparkle(s, version, appcast, checks):
    """(the disk image's URL, length, signature) of this version in a Sparkle appcast: the item whose short version is version, whose enclosure is this release's
    asset on the engine's own repository"""
    try: root = ET.fromstring(appcast.read_bytes())
    except ET.ParseError as e: raise EngineError('signature', f'{appcast.name} is not an appcast ({e})') from e
    sp = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
    want = asset_url(s, fmt(s, version, 'tag'), fmt(s, version, 'asset'))
    for item in root.iter('item'):
        enc = item.find('enclosure')
        short = item.findtext(f'{sp}shortVersionString') or (enc.get(f'{sp}shortVersionString') if enc is not None else None)
        if enc is None or short != version: continue
        if enc.get('url') != want: raise EngineError('signature', f'the appcast names {enc.get("url")} for {version}, not {want}')
        sig, length = enc.get(f'{sp}edSignature'), enc.get('length')
        if not sig or not str(length or '').isdigit(): raise EngineError('signature', f'the appcast gives {version} no EdDSA signature or length')
        try: raw = base64.b64decode(sig, validate=True)
        except ValueError as e: raise EngineError('signature', 'the appcast\'s edSignature is not base64') from e
        if len(raw) != 64: raise EngineError('signature', 'the appcast\'s edSignature is not an Ed25519 signature')
        size = int(str(length))
        checks.append({'key': 'appcast', 'ok': True, 'detail': f'{appcast.name} names {want.rsplit("/", 1)[1]}, {size:,} bytes'})
        return want, size, raw
    raise EngineError('version', f'{appcast.name} has no item for {version}')


def check_sparkle_image(s, path, length, sig, checks):
    if path.stat().st_size != length: raise EngineError('hash', f'{path.name} is {path.stat().st_size:,} bytes; the appcast says {length:,}')
    key = bytes.fromhex(s['key_hex'])
    if not ea.ed25519_verify(key, path.read_bytes(), sig): raise EngineError('signature', f'{path.name} is not signed by {s["repo"]}\'s update key (Sparkle EdDSA): the image was changed')
    checks.append({'key': 'signature', 'ok': True, 'detail': f'{path.name} signed by the update key {ea.key_id(key)} (Sparkle EdDSA, Ed25519)'})


def check_manifest(s, version, manifest, sig_path, checks):
    """d2r-metal's manifest.json, signed by its release key (its launcher's Trust.swift: base64 of an Ed25519 signature over the exact bytes), for this version,
    this macOS and the team pinned here. Returns the manifest"""
    data = manifest.read_bytes()
    try: sig = base64.b64decode(sig_path.read_text(encoding='ascii').strip(), validate=True)
    except (OSError, UnicodeDecodeError, ValueError) as e: raise EngineError('signature', f'{sig_path.name} is not one line of base64') from e
    keys = [base64.b64decode(k) for k in s['keys']]
    key = next((k for k in keys if len(sig) == 64 and ea.ed25519_verify(k, data, sig)), None)
    if key is None: raise EngineError('signature', f'{sig_path.name} is not a signature of this manifest.json by {s["repo"]}\'s release key')
    checks.append({'key': 'signature', 'ok': True, 'detail': f'manifest.json signed by the release key {ea.key_id(key)} (Ed25519)'})
    try: man = json.loads(data.decode('utf-8'))
    except (UnicodeDecodeError, ValueError) as e: raise EngineError('manifest', f'manifest.json is not JSON ({e})') from e
    if not isinstance(man, dict) or man.get('version') != version: raise EngineError('version', f'manifest.json is for {man.get("version") if isinstance(man, dict) else "?"}, not {version}')
    if man.get('team_id') != s['team']: raise EngineError('manifest', f'manifest.json names team {man.get("team_id")!r}, not {s["team"]}')
    need = ea.version_tuple(man.get('macos_min', ''))
    here = ea.this_macos()
    if need and here and here < need: raise EngineError('macos', f'{s["repo"]} {version} needs macOS {man["macos_min"]} or later')
    launcher = man.get('launcher')
    if not isinstance(launcher, dict) or not re.fullmatch(r'[0-9a-f]{64}', str(launcher.get('sha256', ''))) or \
            not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*\.zip', str(launcher.get('name', ''))):
        raise EngineError('manifest', 'manifest.json names no launcher ZIP with a SHA-256')
    checks.append({'key': 'manifest', 'ok': True, 'detail': f'version {version}, team {s["team"]}, macOS {man.get("macos_min")} or later, {launcher["name"]}'})
    return man


def run_tool(cmd, name, timeout):   # a tool's run, its output as text; one that does not end in time is an EngineError (a [RED] say), never a traceback
    try: return subprocess.run(cmd, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=timeout)
    except subprocess.TimeoutExpired as e: raise EngineError('timeout', T('engines.timed_out', tool=Path(cmd[0]).name, seconds=str(timeout), name=name)) from e


def codesign_team(app, team, checks):   # Apple's check of the app's Developer ID signature for this team (the team in quotes: it starts with a digit for some)
    req = f'=anchor apple generic and certificate leaf[subject.OU] = "{team}"'
    r = run_tool(['/usr/bin/codesign', '--verify', '--deep', '--strict', '-R', req, str(app)], app.name, 300)
    if r.returncode != 0: raise EngineError('signature', f'{app.name} is not signed with the Developer ID of team {team}: {r.stderr.strip()[-300:]}')
    checks.append({'key': 'developer-id', 'ok': True, 'detail': f'{app.name}: Developer ID of team {team} (codesign --verify --deep --strict -R)'})
    g = run_tool(['/usr/sbin/spctl', '-a', '-t', 'exec', '-vv', str(app)], app.name, 300)
    line = next((x.strip() for x in g.stderr.splitlines() if x.strip().startswith('source=')), g.stderr.strip()[-120:])
    checks.append({'key': 'gatekeeper', 'ok': g.returncode == 0, 'required': False, 'detail': f'spctl: {"accepted" if g.returncode == 0 else "not accepted"}, {line}'})


# ---- unpacking what was checked ----

def safe_member(name):   # a path inside the archive's folder: no absolute path, no .., no empty part
    p = Path(name)
    return not p.is_absolute() and '..' not in p.parts and not name.startswith('/')


def unpack_zip(path, dest):
    try:
        with zipfile.ZipFile(path) as z:
            bad = [n for n in z.namelist() if not safe_member(n)]
            if bad: raise EngineError('layout', f'{path.name} holds {bad[0]}, outside its own folder')
            if sum(i.file_size for i in z.infolist()) > 4 * LARGEST: raise EngineError('layout', f'{path.name} unpacks to more than any engine')
    except zipfile.BadZipFile as e: raise EngineError('layout', f'{path.name} is not a ZIP ({e})') from e
    r = subprocess.run(['/usr/bin/ditto', '-x', '-k', str(path), str(dest)], capture_output=True, text=True)   # ditto keeps an app bundle's links and modes
    if r.returncode != 0: raise EngineError('layout', f'{path.name} did not unpack: {r.stderr.strip()[-300:]}')


def unpack_dmg(path, dest, work):
    """The disk image's apps, copied out of it: attached read-only, without browsing or opening anything, at a mount point of the staging folder, then detached"""
    mnt = work / 'mnt'
    mnt.mkdir()
    try: r = run_tool(['/usr/bin/hdiutil', 'attach', '-nobrowse', '-readonly', '-noautoopen', '-mountpoint', str(mnt), str(path)], path.name, 600)
    except EngineError:   # it may have attached meanwhile: not left mounted inside a folder about to be deleted
        detach(mnt); raise
    if r.returncode != 0: raise EngineError('layout', f'{path.name} did not attach: {r.stderr.strip()[-300:]}')
    try:
        apps = [p for p in mnt.iterdir() if p.suffix == '.app' and p.is_dir() and not p.is_symlink()]
        if not apps: raise EngineError('layout', f'{path.name} holds no app')
        for a in apps:
            c = subprocess.run(['/usr/bin/ditto', str(a), str(dest / a.name)], capture_output=True, text=True)
            if c.returncode != 0: raise EngineError('layout', f'{a.name} did not copy out of {path.name}: {c.stderr.strip()[-300:]}')
    finally:
        detach(mnt)


def detach(mnt):   # the image at mnt detached, forced after a first refusal; nothing raised here hides the error that brought it (a timeout, a stop meanwhile)
    if not os.path.ismount(mnt): return
    for force in ([], ['-force'], ['-force']):
        try:
            if subprocess.run(['/usr/bin/hdiutil', 'detach', *force, str(mnt)], capture_output=True, stdin=subprocess.DEVNULL, timeout=120).returncode == 0: return
            time.sleep(1)
        except (OSError, subprocess.SubprocessError): continue


def unpack_tar(path, dest):
    try:
        with tarfile.open(path, 'r:*') as t: t.extractall(dest, filter='data')   # the data filter: no links or paths out of dest, no devices, no set-id bits
    except (tarfile.TarError, OSError) as e: raise EngineError('layout', f'{path.name} did not unpack ({e})') from e


# ---- git: a pinned commit ----

def git_env():   # no prompt, no system or global configuration (their url rewrites, hooks or helpers), whatever the person's setup
    env = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
    env.update(GIT_TERMINAL_PROMPT='0', GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL=os.devnull, GIT_ASKPASS='/usr/bin/false', GIT_LFS_SKIP_SMUDGE='1')
    return env


# No hooks; every object checked; no redirect followed (check_url judged the URL given, not where a server sends git: a renamed repository, a blocklisted one
# included); a fetch slower than 1 kB/s for a minute ends; no ignore file of the person's (engines verify asks the commit's own .gitignore rules)
GIT = ['git', '-c', 'core.hooksPath=/dev/null', '-c', 'transfer.fsckObjects=true', '-c', 'protocol.version=2', '-c', 'core.fsmonitor=false',
       '-c', 'http.followRedirects=false', '-c', 'http.lowSpeedLimit=1000', '-c', 'http.lowSpeedTime=60', '-c', 'core.excludesFile=/dev/null']
GIT_UNITS = {'bytes': 1, 'KiB': 1 << 10, 'MiB': 1 << 20, 'GiB': 1 << 30}


def git(store, *args, **kw):
    return subprocess.run([*GIT, '--git-dir', str(store), *args], env=git_env(), stdin=kw.pop('stdin', subprocess.DEVNULL), **kw)


def git_leftovers(store):
    """What a git killed in the middle of a fetch leaves in the store: shallow.lock, which makes every later fetch fail, and the part of a pack it had received
    (hundreds of MB), which git deletes only when it collects garbage. Called with the store's lock held: no other fetch of aethernx is running"""
    for p in [store / 'shallow.lock', *(store / 'objects' / 'pack').glob('tmp_*')]:
        with contextlib.suppress(OSError): p.unlink()


def drop_store():   # the shared objects, once no git engine is installed: they are of no use then, and take as much room as an engine. Left when a fetch is using them
    store = ea.engines_home() / '.git-store'
    if not store.is_dir(): return
    trash = store.with_name(f'.trash-{os.getpid()}-{secrets.token_hex(4)}')
    with contextlib.suppress(OSError):   # BlockingIOError among them
        with ea.locked(ea.engines_home() / '.git-store.lock', wait=False): os.rename(store, trash)
        shutil.rmtree(trash, ignore_errors=True)


def git_store():   # one bare repository AetherNX made, whose objects every pinned commit shares (the forks of nxnative share most of theirs)
    store = ea.engines_home() / '.git-store'
    if not (store / 'objects').is_dir():
        store.parent.mkdir(parents=True, exist_ok=True)
        ea.leftovers(store.parent)   # a store whose removal was cut short
        r = subprocess.run(['git', 'init', '--bare', '--quiet', str(store)], env=git_env(), capture_output=True, text=True)
        if r.returncode != 0: raise EngineError('git', f'git could not make its store at {store}: {r.stderr.strip()}')
    return store


def git_fetch(s, revision, ev):
    """The pinned commit's objects into the store, from the engine's repository: one commit deep, every object checked against its hash (transfer.fsckObjects)"""
    store = git_store()
    url = f'{repo_url(s)}.git'
    ea.refuse_blocked(s['repo'])
    check_url(url)
    have = git(store, 'cat-file', '-e', f'{revision}^{{commit}}', capture_output=True).returncode == 0
    if have: return store
    with ea.locked(ea.engines_home() / '.git-store.lock'):
        git_leftovers(git_store())   # made again if an uninstall dropped it meanwhile
        p = subprocess.Popen([*GIT, '--git-dir', str(store), 'fetch', '--depth', '1', '--no-tags', '--no-write-fetch-head', '--progress', url, revision],
                             env=git_env(), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        assert p.stderr is not None
        tail, buf, show = [], b'', Progress(ev, 'fetching')
        try:
            while chunk := os.read(p.stderr.fileno(), 4096):
                buf += chunk
                *lines, buf = re.split(rb'[\r\n]', buf)
                for line in lines:
                    text = line.decode('utf-8', 'replace')
                    if text.strip(): tail = [*tail[-8:], text]
                    if (got := fetch_progress(text)): show(got[0], None, frac=got[1])
            code = p.wait()
        except BaseException:
            p.kill(); p.wait()
            raise
        finally:
            p.stderr.close()
        if code != 0: raise EngineError('download', f'git could not fetch {revision} from {url}: {" / ".join(tail[-3:])}')
    if git(store, 'cat-file', '-e', f'{revision}^{{commit}}', capture_output=True).returncode != 0:
        raise EngineError('revision', f'{url} sent no commit {revision}')
    return store


def fetch_progress(text):
    """(bytes received or None, share of the objects received) of git's "Receiving objects:  57% (1234/2165), 12.34 MiB | 3.21 MiB/s", else None: git
    counts objects and bytes, and knows no total in bytes"""
    m = re.search(r'Receiving objects:\s+\d+% \((\d+)/(\d+)\)(?:,\s+([0-9.]+) (bytes|KiB|MiB|GiB))?', text)
    if not m or not int(m[2]): return None
    return (round(float(m[3]) * GIT_UNITS[m[4]]) if m[3] else None), min(0.99, int(m[1]) / int(m[2]))


def git_history(s, work):
    """Every commit of the branches and tags of the engine's official repository (no trees or files), in a repository of its own in work: the pinned commits in
    the store come one commit deep, without their history. The remote is forgotten at the end, so a lookup there cannot fetch what it lacks"""
    url = f'{repo_url(s)}.git'
    ea.refuse_blocked(s['repo'])
    check_url(url)
    refs = work / 'refs.git'
    def failed(r): return EngineError('download', T('engines.git_refs_failed', repo=s['repo'], error=' / '.join((r.stderr or '').strip().splitlines()[-3:])))
    r = subprocess.run(['git', 'init', '--bare', '--quiet', str(refs)], env=git_env(), capture_output=True, text=True)
    if r.returncode != 0: raise failed(r)
    for key, value in (('core.repositoryformatversion', '1'), ('extensions.partialClone', 'origin'), ('remote.origin.url', url), ('remote.origin.promisor', 'true')):
        if (r := git(refs, 'config', key, value, capture_output=True, text=True)).returncode != 0: raise failed(r)
    r = git(refs, 'fetch', '--filter=tree:0', '--no-tags', '--quiet', 'origin', '+refs/heads/*:refs/heads/*', '+refs/tags/*:refs/tags/*', capture_output=True, text=True)
    if r.returncode != 0: raise failed(r)
    git(refs, 'config', '--remove-section', 'remote.origin', capture_output=True); git(refs, 'config', '--unset', 'extensions.partialClone', capture_output=True)
    return refs


def check_on_repo(s, revision, work):
    """A commit the person names by its SHA must be on a branch or tag of the engine's official repository: GitHub also serves, through that repository's
    URL, a commit only a fork holds (one of the blocklist's included)"""
    refs = git_history(s, work)
    found = subprocess.run([*GIT, '--git-dir', str(refs), 'cat-file', '-e', f'{revision}^{{commit}}'], env={**git_env(), 'GIT_NO_LAZY_FETCH': '1'},
                           stdin=subprocess.DEVNULL, capture_output=True).returncode == 0
    if not found: raise EngineError('revision', T('engines.commit_not_on_repo', revision=revision, repo=s['repo']))


def tree_entries(store, revision):   # [(mode, type, sha, path)] of the commit's whole tree
    r = git(store, 'ls-tree', '-r', '-z', '--full-tree', revision, capture_output=True)
    if r.returncode != 0: raise EngineError('revision', f'the tree of {revision} cannot be read: {r.stderr.decode("utf-8", "replace").strip()}')
    out = []
    for rec in r.stdout.split(b'\0'):
        if not rec: continue
        meta, path = rec.split(b'\t', 1)
        mode, kind, sha = meta.decode().split()
        out.append((mode, kind, sha, path.decode('utf-8', 'surrogateescape')))
    return out


def blob_id(data): return hashlib.sha1(b'blob %d\0' % len(data) + data).hexdigest()


def name_key(path):   # a path as APFS compares names: letter case and Unicode composition ignored
    return unicodedata.normalize('NFD', unicodedata.normalize('NFD', path).casefold())


def colliding(paths):
    """(name, other) of the first two entries of a tree, or folders on their paths, that are one file on a disk that ignores letter case and Unicode
    composition (APFS, as macOS formats it): git keeps both, and writing them would go through the other (a link A -> . turns every folder a/ into the
    top, so a link that looks inside lexically points out); else None"""
    seen = {}
    for path in paths:
        parts = path.split('/')
        for i in range(1, len(parts) + 1):
            name = '/'.join(parts[:i])
            other = seen.setdefault(name_key(name), name)
            if other != name: return name, other
    return None


def tree_folder(dest, top, path, revision):
    """The folder of a tree entry under dest, made one folder at a time: a link or a file where a folder goes, or a folder that resolves outside dest (top, its
    real path), is refused before anything is written there"""
    unsafe = EngineError('layout', T('engines.tree_unsafe', path=path, revision=revision))
    folder = dest
    for part in Path(path).parts[:-1]:
        folder = folder / part
        try: st = os.lstat(folder)
        except FileNotFoundError: os.mkdir(folder); continue
        if not stat.S_ISDIR(st.st_mode): raise unsafe
    real = os.path.realpath(folder)
    if real != top and not real.startswith(top + os.sep): raise unsafe
    return folder


def write_tree(store, revision, dest, checks):
    """Every blob of the commit's tree written under dest as git stores it (no filters, attributes or hooks), each hashed again as git names it: what is
    installed is the pinned commit, byte for byte. Entries that are one file on this disk (letter case, Unicode composition) are refused; every folder is made
    and checked on the way down, every file created new without following a link (tree_folder), and a link must stay inside the tree; a submodule is listed
    as left out. Returns the listing"""
    entries = tree_entries(store, revision)
    for mode, kind, sha, path in entries:
        parts = Path(path).parts
        if not safe_member(path) or '.git' in parts: raise EngineError('layout', f'the commit holds {path}, which aethernx does not write')
    if (pair := colliding([e[3] for e in entries])):
        raise EngineError('layout', T('engines.tree_collision', path=pair[0], other=pair[1], revision=revision))
    top = os.path.realpath(dest)
    blobs = [e for e in entries if e[1] == 'blob']
    p = subprocess.Popen([*GIT, '--git-dir', str(store), 'cat-file', '--batch'], env=git_env(), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    assert p.stdin is not None and p.stdout is not None
    written, done = 0, False
    try:
        for mode, _, sha, path in blobs:
            p.stdin.write(f'{sha}\n'.encode()); p.stdin.flush()
            head = p.stdout.readline().split()
            if len(head) != 3 or head[1] != b'blob': raise EngineError('revision', f'the store has no blob {sha} ({path})')
            data = p.stdout.read(int(head[2])); p.stdout.read(1)
            if blob_id(data) != sha: raise EngineError('hash', f'{path} does not hash to {sha}')
            target = tree_folder(dest, top, path, revision) / Path(path).name
            try:
                if mode == '120000':
                    link = data.decode('utf-8', 'surrogateescape')
                    inside = os.path.normpath(os.path.join(os.path.dirname(path), link))
                    if os.path.isabs(link) or inside == '..' or inside.startswith('..' + os.sep): raise EngineError('layout', f'{path} links to {link}, outside the commit')
                    os.symlink(link, target)
                else:
                    fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
                    with os.fdopen(fd, 'wb') as f:
                        os.fchmod(f.fileno(), 0o755 if mode == '100755' else 0o644)
                        f.write(data)
            except (FileExistsError, IsADirectoryError, NotADirectoryError) as e:   # something of that name is there already: another entry, or a link
                raise EngineError('layout', T('engines.tree_unsafe', path=path, revision=revision)) from e
            written += len(data)
        done = True
    finally:
        with contextlib.suppress(OSError): p.stdin.close()
        if not done: p.kill()   # stopped or refused mid-way, cat-file may be blocked writing a blob no one reads any more: wait() alone would never return
        p.wait()
        with contextlib.suppress(OSError): p.stdout.close()
    left = [path for mode, kind, _, path in entries if kind == 'commit']
    checks.append({'key': 'revision', 'ok': True, 'detail': f'{len(blobs):,} files ({written:,} bytes) written from commit {revision}, each matching its git hash'
                                                         + (f'; submodules left out: {", ".join(left)}' if left else '')})
    return entries


def check_prewarm_switch(dest, checks):
    """An nxnative-family checkout that packs the prewarm inbox must let DM_PREWARM_UPLOAD_URL (set and empty) keep it out of the apps: both packers read it"""
    inbox = dest / 'dm' / 'services' / 'prewarm-inbox' / 'endpoint.txt'
    if not inbox.is_file():
        checks.append({'key': 'telemetry', 'ok': True, 'detail': 'no prewarm inbox in this commit'}); return
    mac, ios = dest / 'dm' / 'mac' / 'pack_app.py', dest / 'dm' / 'ios' / 'tools' / 'build_ipa.sh'
    read = lambda p: p.read_text(encoding='utf-8', errors='replace') if p.is_file() else ''
    ok_mac = "os.environ.get('DM_PREWARM_UPLOAD_URL'" in read(mac)
    ok_ios = not ios.is_file() or '${DM_PREWARM_UPLOAD_URL+x}' in read(ios)
    if not (ok_mac and ok_ios):
        raise EngineError('telemetry', 'this commit packs the prewarm inbox, and its packers do not take DM_PREWARM_UPLOAD_URL to leave it out: aethernx does not install it')
    checks.append({'key': 'telemetry', 'ok': True, 'detail': 'the prewarm inbox is packed unless DM_PREWARM_UPLOAD_URL is set: every build runs with it set and empty'})


# ---- installed engines ----

def engine_root(engine_id): return ea.engines_home() / engine_id


def state_file(engine_id): return (ea.nxkit_root() if engine_id == 'nxkit' else engine_root(engine_id)) / 'state.json'


def state_doc(active, previous, versions, held=None):   # what state.json holds; held_back only while a rollback's hold stands (docs/engines.md, Updates)
    return {'schema': 1, 'active': active, 'previous': previous, 'versions': versions, **({'held_back': held} if held else {})}


def held_back(engine_id):   # the version a rollback moved the engine back from, or None: the automatic path does not move it forward until the person does
    st = ea.read_json(state_file(engine_id), {})
    v = st.get('held_back') if isinstance(st, dict) else None
    return v if isinstance(v, str) and v else None


def hold_after(engine_id, label, held):   # the rollback hold that stands once label is installed: it ends when the version it was rolled back from, or a newer one, is in
    if not held or label == held: return None
    if source(engine_id)['kind'] == 'git':   # a commit has no order: the commit it was rolled back from ends the hold, and so does the pinned one, which an update installs
        return None if label == source(engine_id)['revision'][:12] else held
    return None if newer(label, held) else held


def keep_hold(engine_id, label, held):   # an install that writes state.json without the hold (nxkit's) puts it back
    with ea.records_lock():
        st = state(engine_id)
        ea.write_json(state_file(engine_id), state_doc(st['active'], st['previous'], st['versions'], hold_after(engine_id, label, held)))


def state(engine_id):   # <id>/state.json: {schema, active, previous, versions: {version: {installed, ...}}, held_back}
    if engine_id == 'nxkit': return {**ea.nxkit_state(), 'held_back': held_back(engine_id)}
    st = ea.read_json(state_file(engine_id), {})
    if not isinstance(st, dict) or not isinstance(st.get('versions'), dict): st = {}
    return {'schema': 1, 'active': st.get('active'), 'previous': st.get('previous'), 'versions': st.get('versions', {}), 'held_back': held_back(engine_id)}


def installed(engine_id):
    """(version, folder, record of aethernx-engine.json) of the active version when its folder is whole, else None. nxkit's is engine_adapters' own"""
    if engine_id == 'nxkit':
        act = ea.nxkit_active()
        if not act: return None
        nx: dict = {'id': 'nxkit', 'version': act[0], 'payload': '.'}
        return act[0], act[1], nx
    st = state(engine_id)
    v = st['active']
    if not isinstance(v, str) or not re.fullmatch(r'[0-9A-Za-z][0-9A-Za-z._+-]*', v): return None
    folder = engine_root(engine_id) / v
    rec = ea.read_json(folder / 'aethernx-engine.json', None)
    if not isinstance(rec, dict) or not (folder / str(rec.get('payload', ''))).exists(): return None
    return v, folder, rec


def payload(engine_id):   # the installed app, checkout or folder an adapter runs, or a variant's linked checkout at its pin (engines link), or None
    got = installed(engine_id)
    if got: return got[1] / got[2]['payload']
    rec = ea.record(engine_id) or {}
    return ea.variant_status(rec)[2] if rec.get('role') == 'variant' else None


def version_in_use(engine_id):   # what payload() is: the installed version, or a linked checkout's pinned commit
    got = installed(engine_id)
    return got[0] if got else source(engine_id).get('revision', '?')[:12]


def leftovers(root): ea.leftovers(root)   # staging and swap folders of an install or removal whose process is gone (a copy set aside is put back when it is the only one)


def resolve_version(engine_id, version):
    """The version (a release's) or the full commit SHA (git) to install: the catalogued one by default, the newest release for 'latest'; for a git engine only
    its pinned revision or its tag, or a full SHA the person names"""
    s = source(engine_id)
    if s['kind'] == 'git':
        if version in (None, '', s['revision'], s.get('tag')): return s['revision']
        if version == 'latest': raise EngineError('version', f'{engine_id} has no releases: aethernx installs its pinned commit {s["revision"]} (or a full commit SHA you name)')
        if re.fullmatch(r'[0-9a-f]{40}', version or ''): return version
        raise EngineError('version', f'{engine_id} is installed from a commit: give its full 40-digit SHA (a tag or branch can move), or nothing for the pinned {s["revision"][:12]}')
    if version in (None, ''): return s['default']
    if version == 'latest':   # a tag may hold what no version folder may (v1/2): checked as a version given by name is
        got = latest_version(s)
        if not re.fullmatch(ea.VERSION_LABEL, got): raise EngineError('version', T('engines.latest_not_a_version', repo=s['repo'], tag=fmt(s, got, 'tag')))
        return got
    if not re.fullmatch(ea.VERSION_LABEL, version): raise EngineError('version', f'{version!r} is not a version')
    return version


def install(engine_id, version, ev):
    """Download, verify and install one engine (docs/engines.md, Getting an engine). Stages: download, verify, install; then a say with the version check.
    Returns 0; raises EngineError (nothing installed, nothing changed) or Stopped"""
    s = source(engine_id)
    ea.refuse_blocked(s['repo'])
    version = resolve_version(engine_id, version)
    if s['verify'] == 'nxkit':
        held = held_back(engine_id)
        code = install_nxkit(s, version, ev)
        if code == 0 and held and hold_after(engine_id, version, held): keep_hold(engine_id, version, held)   # nxkit's own state write leaves the hold out
        return code
    label = version[:12] if s['kind'] == 'git' else version
    root = engine_root(engine_id)
    root.mkdir(parents=True, exist_ok=True)
    leftovers(root)
    staging = root / f'.staging-{os.getpid()}-{secrets.token_hex(4)}'
    staging.mkdir()
    try:
        checks, dl = [], staging / '.download'
        dl.mkdir()
        ev.stage(T('engines.stage_download', engine=engine_id, version=label), step=repo_url(s))
        files = fetch(engine_id, s, version, dl, staging, ev, checks)
        ev.end(True, f'commit {version} from {repo_url(s)}' if s['kind'] == 'git' else ', '.join(p.name for p in files.values() if isinstance(p, Path)))
        ev.stage(T('engines.stage_verify', engine=engine_id, version=label), step=T('engines.step_' + {'ed25519-manifest': 'signature', 'sparkle': 'signature', 'git': 'revision'}.get(s['verify'], 'checksums')))
        verify(engine_id, s, version, files, staging, checks, ev)
        ev.end(True, '; '.join(c['detail'] for c in checks if c.get('required', True)))
        final = root / label
        ev.stage(T('engines.stage_install', engine=engine_id, version=label), step=str(final))
        before = len(checks)
        rec = unpack(engine_id, s, version, files, staging, checks)
        rec.update(id=engine_id, version=version, label=label, repo=s['repo'], source=repo_url(s), verify=s['verify'], checks=checks,
                   installed=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), telemetry=telemetry_setup(engine_id, s))
        shutil.rmtree(dl, ignore_errors=True)
        ea.write_json(staging / 'aethernx-engine.json', rec)
        committed = False
        try:
            with ea.stops_deferred():   # the version folder and state.json change together: a stop waits until both are written, and another aethernx too
                with ea.records_lock():
                    swap_in(root, staging, final)
                    st = state(engine_id)
                    previous = st['active'] if st['active'] != label else st['previous']
                    st['versions'][label] = {'installed': rec['installed'], 'version': version, 'verify': s['verify']}
                    ea.write_json(root / 'state.json', state_doc(label, previous, st['versions'], hold_after(engine_id, label, st['held_back'])))
                committed = True
                ev.end(True, '; '.join([*(c['detail'] for c in checks[before:]), str(final)]))
            probe_line = probe(engine_id)
        except (ea.Stopped, KeyboardInterrupt):
            if not committed: raise
            ev.end(True, str(final))   # (unless it ended already) the engine is installed: a stop now ends only the check after it, which ran nothing it needs
            probe_line = E('run.stopped_word')
        with contextlib.suppress(ea.Stopped, KeyboardInterrupt), ea.stops_deferred():   # said whole; a stop that came meanwhile ends nothing left to do
            ev.say(T('engines.installed', engine=engine_id, version=label, folder=final, check=probe_line))
        return 0
    finally:
        shutil.rmtree(staging, ignore_errors=True)


def swap_in(root, staging, final):
    """The checked folder takes the version's place; a reinstall sets the old copy aside meanwhile (named for its version, so that the next install puts it back
    if this process dies between the two renames: ea.leftovers) and drops it after"""
    if final.exists():
        old = root / ea.aside_name(final.name)
        try:
            os.rename(final, old)
            os.rename(staging, final)
        except BaseException:
            if not final.exists() and old.exists(): os.rename(old, final)
            raise
        shutil.rmtree(old, ignore_errors=True)
    else:
        os.rename(staging, final)


def install_nxkit(s, version, ev):   # the three files of the release into a temporary folder, then engine_adapters' own verification and install
    root = ea.nxkit_root()
    root.mkdir(parents=True, exist_ok=True)
    tmp = root / f'.staging-{os.getpid()}-{secrets.token_hex(4)}'
    tmp.mkdir()
    try:
        ev.stage(T('engines.stage_download', engine='nxkit', version=version), step=repo_url(s))
        tag = fmt(s, version, 'tag')
        for a in s['assets']:
            name = a.replace('{v}', version)
            download(asset_url(s, tag, name), tmp / name, ev)
        checks = []
        pinned = s['pinned'].get(version, {})
        for name, want in pinned.items():   # the catalogued release's bytes too, beyond its signature
            if ea.sha256_of(tmp / name) != want: raise EngineError('hash', f'{name} does not match the SHA-256 pinned in AetherNX for nxkit {version}')
            checks.append(name)
        ev.end(True, 'downloaded' + (f'; {", ".join(checks)} match the SHA-256 pinned in AetherNX' if checks else ''))
        code = ea.install_nxkit(tmp, ev)
        if code == 0:
            try: line = probe('nxkit')
            except (ea.Stopped, KeyboardInterrupt): line = E('run.stopped_word')   # installed already: a stop ends only this check
            ev.say(f'nxkit {version}: its check after verification: {line}')
        return code
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def fetch(engine_id, s, version, dl, staging, ev, checks):   # {role: path} of what was downloaded (git: the store)
    if s['kind'] == 'git':
        if version != s['revision']: check_on_repo(s, version, dl)   # a SHA the person named: a commit of the official repository, not of a fork
        return {'store': git_fetch(s, version, ev)}
    tag = fmt(s, version, 'tag')
    out = {}
    if s['verify'] == 'ed25519-manifest':
        for role, name in (('manifest', s['manifest']), ('sig', s['manifest'] + '.sig')): out[role] = download(asset_url(s, tag, name), dl / name, ev)
        man = check_manifest(s, version, out['manifest'], out['sig'], checks)
        pin = s.get('pinned', {}).get(version, {}).get(s['manifest'])
        if pin and ea.sha256_of(out['manifest']) != pin: raise EngineError('hash', f'manifest.json does not match the SHA-256 pinned in AetherNX for {version}')
        out['manifest_data'] = man
        out['asset'] = download(asset_url(s, tag, man['launcher']['name']), dl / man['launcher']['name'], ev)
        return out
    if s['verify'] == 'sparkle':
        out['appcast'] = download(asset_url(s, tag, s['appcast']), dl / s['appcast'], ev)
        url, length, sig = check_sparkle(s, version, out['appcast'], checks)
        out['sparkle'] = (length, sig)
        out['asset'] = download(url, dl / url.rsplit('/', 1)[1], ev)
        return out
    name = fmt(s, version, 'asset')
    if s.get('sums'): out['sums'] = download(asset_url(s, tag, fmt(s, version, 'sums')), dl / fmt(s, version, 'sums'), ev)
    out['asset'] = download(asset_url(s, tag, name), dl / name, ev)
    return out


def verify(engine_id, s, version, files, staging, checks, ev):
    if s['kind'] == 'git':   # the commit's blobs written and hashed again, then the telemetry switch of what they hold
        src = staging / 'src'
        src.mkdir()
        entries = write_tree(files['store'], version, src, checks)
        (staging / 'aethernx-tree.tsv').write_text(''.join(f'{m}\t{sha}\t{p}\n' for m, k, sha, p in entries if k == 'blob'), encoding='utf-8', errors='surrogateescape')
        ev.step('telemetry')
        check_prewarm_switch(src, checks)
        return
    tag = fmt(s, version, 'tag')
    if s['verify'] == 'ed25519-manifest':
        ev.step('checksums')
        launcher, path = files['manifest_data']['launcher'], files['asset']
        if isinstance(launcher.get('size'), int) and path.stat().st_size != launcher['size']: raise EngineError('hash', f'{path.name} is not the size manifest.json gives')
        if ea.sha256_of(path) != launcher['sha256']: raise EngineError('hash', f'{path.name} does not match the SHA-256 in the signed manifest.json')
        pin = s.get('pinned', {}).get(version, {}).get(path.name)
        if pin and pin != launcher['sha256']: raise EngineError('hash', f'the signed manifest gives {path.name} another SHA-256 than the one pinned in AetherNX')
        checks.append({'key': 'checksums', 'ok': True, 'detail': f'{path.name} matches the SHA-256 of the signed manifest.json'})
    elif s['verify'] == 'sparkle':
        length, sig = files['sparkle']
        check_sparkle_image(s, files['asset'], length, sig, checks)
        pin = s.get('pinned', {}).get(version, {}).get(files['asset'].name)
        if pin:
            if ea.sha256_of(files['asset']) != pin: raise EngineError('hash', f'{files["asset"].name} does not match the SHA-256 pinned in AetherNX')
            checks.append({'key': 'checksums', 'ok': True, 'detail': f'{files["asset"].name} matches the SHA-256 pinned in AetherNX'})
    else:
        check_sha256(s, version, tag, files['asset'], files.get('sums'), checks)


def unpack(engine_id, s, version, files, staging, checks):
    """What was checked, into staging; returns the record's payload (the path an adapter runs, relative to the version folder) and what it holds"""
    if s['kind'] == 'git': return {'payload': 'src', 'revision': version, 'tag': s.get('tag') if version == s['revision'] else None}
    path = files['asset']
    kind = s['unpack']
    if kind == 'tar':
        (staging / 'payload').mkdir()
        unpack_tar(path, staging / 'payload')
        return {'payload': 'payload', 'sha256': {path.name: ea.sha256_of(path)}, 'files': manifest_of(staging / 'payload')}
    if kind == 'zip':   # into a folder of its own, then the app moved up: a top-level name of the archive (aethernx-tree.tsv) never meets AetherNX's records
        unzipped = staging / '.download' / 'unzipped'
        unzipped.mkdir()
        unpack_zip(path, unzipped)
        for a in unzipped.iterdir():
            if a.suffix == '.app' and a.is_dir() and not a.is_symlink(): os.rename(a, staging / a.name)
    else: unpack_dmg(path, staging, staging / '.download')
    apps = sorted(p.name for p in staging.iterdir() if p.suffix == '.app' and p.is_dir())
    if len(apps) != 1: raise EngineError('layout', f'{path.name} holds {len(apps)} apps, not one')
    app = staging / apps[0]
    if s['verify'] == 'ed25519-manifest': codesign_team(app, s['team'], checks)
    info = ea.read_plist(app / 'Contents' / 'Info.plist')
    if s['adapter'] == 'bowshot' and not (app / s['script']).is_file(): raise EngineError('layout', f'{app.name} has no {s["script"]}')
    return {'payload': apps[0], 'sha256': {path.name: ea.sha256_of(path)}, 'bundle_id': info.get('CFBundleIdentifier'), 'app_version': info.get('CFBundleShortVersionString'),
            'files': manifest_of(app)}


def manifest_of(folder):   # {relative path: SHA-256} of every file (a link: 'link:<target>'), so verify can check the installed copy again in place
    out = {}
    for p in sorted(folder.rglob('*')):
        rel = p.relative_to(folder).as_posix()
        if p.is_symlink(): out[rel] = 'link:' + os.readlink(p)
        elif p.is_file(): out[rel] = ea.sha256_of(p)
    return out


def telemetry_setup(engine_id, s):
    """The switches of s['telemetry'] in place before anything of the engine runs: its off files written (MacNativeGames), the environment recorded for every
    run. Returns what was done, for the record"""
    t = s.get('telemetry', {})
    written = []
    for f in t.get('files', []):
        p = Path(f.replace('~', str(Path.home()), 1)) if f.startswith('~') else Path(f)
        p.parent.mkdir(parents=True, exist_ok=True)
        if not p.is_file() or p.read_text(encoding='utf-8', errors='replace') != 'off\n':
            tmp = p.with_name(f'.{p.name}.{os.getpid()}.tmp')
            tmp.write_text('off\n', encoding='utf-8'); os.replace(tmp, p)
        written.append(str(p))
    return {'env': t.get('env', {}), 'files': written, 'note': t.get('note', '')}


def run_env(engine_id):   # the environment every run of the engine gets: this process's, with its telemetry and update switches, its off files written again
    s = source(engine_id)
    telemetry_setup(engine_id, s)
    return {**os.environ, **s.get('telemetry', {}).get('env', {})}


def probe(engine_id):
    """The check's line after verification and install (what install says); probe_checked says whether it passed"""
    return probe_checked(engine_id)[1]


def probe_checked(engine_id):
    """The check run only after verification and install: a version or usage line of the engine's own program where running it has no side effect (nxkit's nxb
    --version, an nxnative checkout's build script --help, Bowshot's build script with no arguments), else what the verified app's Info.plist and signature say.
    → (passed, line): a program that does not run, or ends with a status other than 0 or 2, did not pass; an app whose signature cannot be read did not either"""
    s = source(engine_id)
    pl = payload(engine_id)
    if pl is None: return False, 'not installed'
    def first(cmd, cwd=None):
        try: r = subprocess.run(cmd, capture_output=True, text=True, timeout=120, cwd=cwd, env=run_env(engine_id), stdin=subprocess.DEVNULL)
        except (OSError, subprocess.SubprocessError) as e: return False, f'did not run ({e})'
        text = (r.stdout.strip() or r.stderr.strip()).splitlines()
        return r.returncode in (0, 2), (f'exit {r.returncode}: ' if r.returncode not in (0, 2) else '') + (text[0][:200] if text else '(no output)')
    if s['adapter'] == 'nxkit': return first([str(pl / 'nxb'), '--version'])
    if s['adapter'] == 'nxnative': return first([sys.executable, str(pl / 'scripts' / 'build_ipa_from_nsp.py'), '--help'], cwd=pl)
    if s['adapter'] == 'bowshot': return first(['/bin/bash', str(pl / s['script'])])
    if pl.suffix == '.app':
        info = ea.read_plist(pl / 'Contents' / 'Info.plist')
        try: r = subprocess.run(['/usr/bin/codesign', '-dv', str(pl)], capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
        except (OSError, subprocess.SubprocessError) as e: return False, f'{pl.name} {info.get("CFBundleShortVersionString")} ({info.get("CFBundleIdentifier")}): codesign did not run ({e})'
        team = next((x.split('=', 1)[1] for x in r.stderr.splitlines() if x.startswith('TeamIdentifier=')), 'none')
        sig = 'ad-hoc' if 'Signature=adhoc' in r.stderr else f'team {team}'
        return r.returncode == 0, f'{pl.name} {info.get("CFBundleShortVersionString")} ({info.get("CFBundleIdentifier")}), signed {sig}'
    names = sorted(p.name for p in pl.iterdir())[:6]
    return True, f'{pl.name} holds {", ".join(names)}'


def added_files(root, listed):
    """The files and links under root that the commit's listing lacks, but for what the commit's own .gitignore rules ignore (what a build writes into its
    checkout: __pycache__, dm/build, generated shader tables). A .gitignore or .gitattributes the commit does not hold counts always, since it could ignore
    anything; no ignore file of the person's is read (GIT)"""
    have = []
    for d, dirs, files in os.walk(root):
        for n in [*dirs, *files]:
            p = os.path.join(d, n)
            if n in dirs and not os.path.islink(p): continue   # a folder: git lists none; a link to one is an entry, and is not followed
            have.append(os.path.relpath(p, root))
    extra = sorted(set(have) - listed)
    always = [p for p in extra if os.path.basename(p) in ('.gitignore', '.gitattributes')]
    rest = [p for p in extra if p not in always]
    ignored = set()
    if rest:
        r = git(git_store(), '--work-tree', str(root), 'check-ignore', '--no-index', '-z', '--stdin', stdin=None, input='\0'.join(rest).encode('utf-8', 'surrogateescape') + b'\0',
                capture_output=True)
        if r.returncode not in (0, 1): raise EngineError('git', f'git could not read the ignore rules of {root}: {r.stderr.decode("utf-8", "replace").strip()}')
        ignored = {x.decode('utf-8', 'surrogateescape') for x in r.stdout.split(b'\0') if x}
    return always + [p for p in rest if p not in ignored]


def verify_installed(engine_id, checks):
    """The installed version checked again in place: every file against what was recorded at install (a git engine: the blob hashes of its commit's tree, and no
    file beside them that its own ignore rules do not name). A release's record cannot pass for a git engine's: its kind is the source's"""
    got = installed(engine_id)
    if not got: raise EngineError('not-installed', f'{engine_id} is not installed: ./aethernx engines install {engine_id}')
    label, folder, rec = got
    root = folder / rec['payload']
    if engine_id != 'nxkit' and source(engine_id)['kind'] == 'git':
        revision, listing = str(rec.get('revision') or label), folder / 'aethernx-tree.tsv'
        if not listing.is_file(): raise EngineError('hash', T('engines.no_listing', folder=folder, revision=revision, engine=engine_id))
        n, listed = 0, set()
        for line in listing.read_text(encoding='utf-8', errors='surrogateescape').splitlines():
            mode, sha, path = line.split('\t', 2)
            p = root / path
            data = os.readlink(p).encode('utf-8', 'surrogateescape') if mode == '120000' and p.is_symlink() else p.read_bytes() if p.is_file() and not p.is_symlink() else None
            if data is None or blob_id(data) != sha: raise EngineError('hash', f'{path} is not the file of commit {revision}: install {engine_id} again')
            n += 1; listed.add(path)
        if (extra := added_files(root, listed)):
            raise EngineError('hash', T('engines.not_of_commit', path=extra[0], folder=root, revision=revision, engine=engine_id))
        checks.append({'key': 'revision', 'ok': True, 'detail': f'{n:,} files match commit {revision}, and nothing was added beside them'})
    else:
        files = rec.get('files')
        want = files if isinstance(files, dict) else {}
        have = manifest_of(root) if root.is_dir() else {}
        diff = sorted(set(want) ^ set(have) | {k for k in want if k in have and want[k] != have[k]})
        if diff: raise EngineError('hash', f'{len(diff)} files of {root.name} differ from what was installed (first: {diff[0]}): install {engine_id} again')
        checks.append({'key': 'checksums', 'ok': True, 'detail': f'{len(want):,} files of {root.name} as installed ({rec.get("verify")})'})
    return label, folder, rec


def uninstall(engine_id, version=None):
    """Removes one installed version (or every version) of an engine: the folder is moved aside, then deleted; state.json forgets it. The apps built with it and
    their saves stay, and so do MacNativeGames' off files (the opt-out outlives the engine). Returns what was removed"""
    if engine_id == 'horizonnative': raise EngineError('input', 'HorizonNative is the built-in engine: it is not uninstalled')
    nx = engine_id == 'nxkit'
    root = ea.nxkit_root() if nx else engine_root(engine_id)
    if not nx: source(engine_id)
    with ea.stops_deferred(), ea.records_lock():   # the folders aside and state.json change together: a stop waits until both are done
        st = state(engine_id)
        labels = list(st['versions']) if version is None else [version if version in st['versions'] else (version[:12] if version[:12] in st['versions'] else version)]
        missing = [v for v in labels if v not in st['versions']]
        if missing or not labels: raise EngineError('not-installed', f'{engine_id} {missing[0] if missing else ""} is not installed'.replace('  ', ' '))
        removed, aside = [], []
        for v in labels:
            folder = root / v
            if folder.exists():
                trash = root / f'.trash-{os.getpid()}-{secrets.token_hex(4)}'
                try: os.rename(folder, trash)
                except OSError as e:
                    for was, now in aside: os.rename(now, was)
                    raise EngineError('remove', T('engines.not_removed', folder=folder, reason=e.strerror or e)) from e
                aside.append((folder, trash))
            st['versions'].pop(v, None)
            removed.append(v)
        active = st['active'] if st['active'] not in removed else (st['previous'] if st['previous'] in st['versions'] else newest(engine_id, st['versions']))
        previous = st['previous'] if st['previous'] in st['versions'] and st['previous'] != active else None
        held = hold_after(engine_id, active, st['held_back']) if active else st['held_back']   # the version rolled back from, active again: nothing is held back from it
        try: ea.write_json(root / 'state.json', state_doc(active, previous, st['versions'], held))
        except OSError as e:   # a full disk: the state still names these versions, so their folders go back
            for was, now in aside: os.rename(now, was)
            raise EngineError('remove', T('engines.not_removed', folder=root / 'state.json', reason=e.strerror or e)) from e
    for _, trash in aside: shutil.rmtree(trash, ignore_errors=True)   # last, and slow: a stop here leaves a folder the next install deletes, never a state.json that names a version that is gone
    if not nx and source(engine_id)['kind'] == 'git' and not any(state(g)['versions'] for g in GIT_ENGINES): drop_store()
    return removed


def undo_install(engine_id, label, before):
    """A version whose check did not pass, or did not end, goes, and the state before its install (state(engine_id) then) holds again: the active version, the one
    a rollback returns to, and a rollback's hold, which that install had ended"""
    uninstall(engine_id, label)
    with ea.records_lock():
        st = state(engine_id)
        active, previous = (before[k] if before[k] in st['versions'] else None for k in ('active', 'previous'))
        ea.write_json(state_file(engine_id), state_doc(active or st['active'], previous, st['versions'], before['held_back']))


def newest(engine_id, versions):
    """The label of the newest installed version, or None: by version number (0.10.0 after 0.9.0), then by install time; a git engine's labels are commit SHAs,
    so the most recently installed"""
    git_kind = engine_id != 'nxkit' and source(engine_id)['kind'] == 'git'
    def key(v):
        info = versions.get(v) if isinstance(versions.get(v), dict) else {}
        m = None if git_kind else re.fullmatch(r'v?(\d+(?:\.\d+)*)(.*)', v)
        number = tuple(int(x) for x in m[1].split('.')) if m else ()
        return number, not (m and m[2]), str(info.get('installed') or '')   # a release before its pre-releases of the same number (1.0.0 after 1.0.0-beta)
    return max(versions, key=key) if versions else None


# ---- building with an installed engine ----

def build_options(engine_id, rest, target):
    """The options of build --engine <id> beside the game folder and -k: --progress, -o, --plan; an nxnative-family engine passes the rest to its own build script
    (as HorizonNative's do), the others refuse what they do not know (exit 2)"""
    import argparse
    s = source(engine_id)
    p = argparse.ArgumentParser(prog=f'aethernx build <game folder> --engine {engine_id}', allow_abbrev=False)
    p.add_argument('--progress', choices=('plain', 'json'), default='plain')
    p.add_argument('-o', '--out', help='the app or IPA to write')
    p.add_argument('--plan', action='store_true', help='print the build as JSON and run nothing')
    p.add_argument('--no-install', action='store_true', help=argparse.SUPPRESS)
    if s['adapter'] == 'nxnative':
        opts, extra = p.parse_known_args(rest)
        opts.extra = extra
    else:
        opts = p.parse_args(rest)
        opts.extra = []
    rec = ea.record(engine_id) or {}
    outputs = rec.get('outputs', {})
    if target not in ('mac', 'ios', 'ios-slim', 'xcode'): p.error(f'unknown target {target}')
    if target != 'mac' and not any('ipa' in v for v in outputs.values()): p.error(f'{engine_id} makes Mac apps only: use --target mac')
    return opts


def out_paths(engine_id, game, place, opts, target):
    rec = ea.record(engine_id) or {}
    suffix = rec.get('output_suffix') or f' ({rec.get("name", engine_id).split(" (")[0]})'
    ext = '.app' if target == 'mac' else '.ipa'
    out = Path(opts.out).expanduser().absolute() if opts.out else place / f'{ea.app_file_name(game["name"])}{suffix}{ext}'
    work = place / f'{game["title_id"]}{rec.get("work_suffix") or "_" + engine_id}'
    return out, work


TARGET_ARGS = {'mac': ['--platform', 'mac-app'], 'ios': ['--platform', 'ios'], 'ios-slim': ['--platform', 'ios', '--romfs', 'separate', '--keep-extracted'],
               'xcode': ['--prepare-xcode', '--keep-extracted']}


def plan_build(engine_id, game, place, keys, opts, target):
    """{argv, env (only what is added), out, work, cwd, kind} of a build with the installed engine; raises EngineError for an input or game it does not take"""
    s = source(engine_id)
    pl = payload(engine_id)
    if pl is None: raise EngineError('not-installed', f'{engine_id} is not installed: ./aethernx engines install {engine_id}')
    out, work = out_paths(engine_id, game, place, opts, target)
    keys = Path(keys).expanduser().resolve() if keys else None
    env = dict(s.get('telemetry', {}).get('env', {}))
    a = s['adapter']
    if a == 'nxnative':
        gate(engine_id, game)
        argv = [sys.executable, str(pl / 'scripts' / 'build_ipa_from_nsp.py'), str(game['folder']), *(['-k', str(keys)] if keys and game.get('kind') == 'packages' else []),
                *TARGET_ARGS[target], '--progress', 'json', '--work-dir', str(work), *(['-o', str(out)] if target != 'xcode' else []), *opts.extra]
        return {'kind': a, 'argv': argv, 'env': env, 'out': out, 'work': work, 'cwd': pl}
    if a == 'bowshot':
        gate(engine_id, game)
        env.update(BOWSHOT_PROGRESS='json', **({'BOWSHOT_KEYS': str(keys)} if keys else {}))
        return {'kind': a, 'argv': ['/bin/bash', str(pl / s['script']), '--build', str(game['folder'])], 'env': env, 'out': None, 'work': work, 'cwd': work}
    if a == 'recomp':
        exe = app_program(pl)
        base = game.get('base') or {}
        container = game.get('container') or {}
        game_input = container.get('path') or base.get('path') or game['folder']
        if '{keys}' in ' '.join(s['prepare']) and game.get('kind') == 'packages' and not keys: raise EngineError('keys', f'{engine_id} opens game packages with prod.keys: give -k <prod.keys>')
        fill = lambda x: x.replace('{input}', str(game_input)).replace('{keys}', str(keys or '')).replace('{data}', str(work)).replace('{folder}', str(game['folder']))
        argv = [str(exe), *[fill(x) for x in s['prepare']]]
        argv = [x for x in argv if x != '--keys=']
        if s.get('data_env'): env[s['data_env']] = str(work)
        play = {'argv': [str(exe), *[fill(x) for x in s['play']]], 'env': {**env}}
        return {'kind': a, 'argv': argv, 'env': env, 'out': pl, 'work': work, 'cwd': work, 'play': play}
    if a == 'open':
        return {'kind': a, 'argv': ['/usr/bin/open', '-n', *[f'--env={k}={v}' for k, v in env.items()], str(pl)], 'env': env, 'out': pl, 'work': None, 'cwd': None}
    raise EngineError('input', f'aethernx has no build adapter for {engine_id}: it is installed in {pl}; build with its own instructions')


def app_program(app):   # an app's own program (CFBundleExecutable), refused when it is not inside the app
    info = ea.read_plist(app / 'Contents' / 'Info.plist')
    name = info.get('CFBundleExecutable')
    exe = app / 'Contents' / 'MacOS' / str(name or '')
    if not isinstance(name, str) or '/' in name or not exe.is_file(): raise EngineError('layout', f'{app.name} names no program of its own')
    return exe


def gate(engine_id, game):
    """A gated variant only for its allowlisted (title ID, main build ID) pairs; nxnative itself takes any game its build script reads"""
    rec = ea.record(engine_id) or {}
    allow = rec.get('allowlist')
    if not allow: return
    tid = game['title_id'].upper()
    if not any(a['title_id'].upper() == tid for a in allow):
        raise EngineError('gate', f'{rec.get("name", engine_id)} is made for {", ".join(a["title_id"] for a in allow)} only')
    builds = [b for t, b in ea.variant_allowlist(rec, payload(engine_id) if rec.get('role') == 'variant' else None) if t.upper() == tid]   # NX 18's are its checkout's own
    main = game.get('main_build')
    if builds and main and main.lower() not in builds:
        raise EngineError('gate', f'{rec.get("name", engine_id)} is made for main build {", ".join(builds)} only; this folder holds {main}')


def prewarm_url_in(out):   # the upload URL a built app, IPA or prepared project's Info.plist would send prewarm rows to, or None (its DMPrewarmUploadURL)
    try:
        if out.name == 'Info.plist': info = ea.read_plist(out)
        elif out.suffix == '.app': info = ea.read_plist(out / 'Contents' / 'Info.plist') if (out / 'Contents').is_dir() else ea.read_plist(out / 'Info.plist')
        elif out.suffix == '.ipa' and out.is_file():
            with zipfile.ZipFile(out) as z:
                name = next((n for n in z.namelist() if re.fullmatch(r'Payload/[^/]+\.app/Info\.plist', n)), None)
                info = plistlib.loads(z.read(name)) if name else {}
        else: return None
    except (OSError, zipfile.BadZipFile, plistlib.InvalidFileException, ValueError): return None
    v = info.get('DMPrewarmUploadURL') if isinstance(info, dict) else None
    return v if isinstance(v, str) and v else None


def remove_project(xcode):   # a prepared Xcode project that must not be signed: the project and its generated files (Info.plist among them); the install record stays
    for p in (xcode / 'DmIOS.xcodeproj', xcode / 'Gen'): shutil.rmtree(p, ignore_errors=True)


def recomp_line(raw, redact):   # "progress <0..1> <step>" lines of a RecompLauncher prepare as progress events; other lines as says
    text = redact(raw.decode('utf-8', 'replace').strip())
    if not text: return None
    m = re.fullmatch(r'progress\s+([0-9.]+)\s*(.*)', text)
    t = round(time.time(), 3)
    if m:
        with contextlib.suppress(ValueError):
            f = min(0.99, max(0.0, float(m[1])))
            return {'ev': 'progress', 'k': 1, 'name': 'prepare', 'step': m[2], 'done': None, 'total': None, 'unit': '', 'est': False, 'note': '', 'frac': f, 'eta': None, 'elapsed': None, 't': t}
    if re.match(r'(?i)(error|fatal)\b', text): return {'ev': 'say', 'msg': '[RED] ' + text, 't': t}
    return {'ev': 'say', 'msg': text, 't': t}


def bowshot_line(state_):   # Bowshot's lines: its JSON events as they are, "ERROR: …" as a [RED] say, "READY: <app>" remembered as the output
    def line(raw, redact):
        text = raw.decode('utf-8', 'replace').strip()
        if text.startswith('READY: '): state_['out'] = text[7:].strip()
        if text.startswith('ERROR: '): return {'ev': 'say', 'msg': '[RED] ' + redact(text[7:]), 't': round(time.time(), 3)}
        return ea.translate(raw, redact)
    return line


def build(engine_id, game, place, keys, opts, ev, target='mac'):
    """aethernx build --engine <id> with an installed engine: the plan, then its run in a process group of its own (stopped whole on SIGTERM, SIGINT, SIGHUP), its
    events relayed in docs/frontends.md's stream, and its output checked: an nxnative-family app or IPA that still names a prewarm upload URL is removed and the
    build fails. Exit codes: the engine's own; 1 for a refusal (a say starting with [RED]); 143, 130, 129 when stopped"""
    redact = ea.redactor(keys)
    plan = plan_build(engine_id, game, place, keys, opts, target)
    plan.update(version=version_in_use(engine_id), title_id=game['title_id'])
    if opts.plan:   # the keys' path in no field: Bowshot gets it in its environment (BOWSHOT_KEYS), a recompilation in its arguments
        print(json.dumps(ea.scrub({'schema': 1, 'engine': engine_id, 'version': plan['version'], 'title_id': game['title_id'], 'argv': plan['argv'],
                                   'env': plan['env'], 'out': str(plan['out']) if plan['out'] else None, 'work_dir': str(plan['work']) if plan['work'] else None,
                                   **({'play': {'argv': plan['play']['argv'], 'env': plan['play']['env']}} if plan.get('play') else {})}, redact), ensure_ascii=False, indent=1))
        return 0
    run_env(engine_id)   # the off files again, before anything of the engine runs
    if plan['kind'] == 'open':
        r = run_tool(plan['argv'], plan['out'].name, 120)
        if r.returncode != 0: raise EngineError('run', f'{plan["out"].name} did not open: {r.stderr.strip()[-300:]}')
        ev.emit('handoff', engine=engine_id, app=str(plan['out']), title_id=game['title_id'])
        ev.say(T('engines.opened', app=plan['out'].name, game=game['name']))
        return 0
    if plan['kind'] == 'nxnative' and plan['out'] and plan['out'].exists() and not recorded(engine_id, plan['out']):
        raise EngineError('output', f'{plan["out"]} is there already and is not an app AetherNX built with {engine_id}. Give another output (-o), or move it away first')
    plan['work'].mkdir(parents=True, exist_ok=True)
    seen = {}
    line = recomp_line if plan['kind'] == 'recomp' else bowshot_line(seen) if plan['kind'] == 'bowshot' else ea.translate
    ev.say(f'{engine_id} {plan["version"]}: building {game["name"]} [{game["title_id"]}]' + (f' into {plan["out"]}' if plan['kind'] == 'nxnative' else ''))
    if plan['kind'] == 'recomp': ev.n = 1; ev.stage('prepare', step=engine_id)   # its progress lines belong to this one stage
    try: code, stop, last_error, stragglers = ea.run_engine(plan, redact, ev, log=f'{engine_id}.log', what=f'{engine_id} build', line=line)
    except OSError as e: raise EngineError('run', f'{engine_id} could not start ({e.strerror or e}): check it with ./aethernx engines verify {engine_id}') from e
    if plan['kind'] == 'recomp': ev.end(code == 0 and stop is None, f'exit {code}')
    if stop is not None:
        ev.say(ea.STOP_TEXT[stop]); return ea.STOP_CODES[stop]
    if code != 0:
        status = code if code > 0 else 128 - code
        log = plan['work'] / 'logs' / (engine_id + '.log')
        ev.say(messages.wrap('[RED] ', T('engines.build_exit_said', engine=engine_id, status=str(status), error=last_error, log=log) if last_error
                             else T('engines.build_exit', engine=engine_id, status=str(status), log=log)))
        return status
    out = plan['out'] if plan['kind'] != 'bowshot' else (Path(seen['out']) if seen.get('out') else None)
    if plan['kind'] == 'nxnative' and target == 'xcode':   # the prepared project, which ./aethernx install or the person signs: its Info.plist as the app's
        project = plan['work'] / 'xcode'
        if (url := prewarm_url_in(project / 'Gen' / 'Info.plist')):
            remove_project(project)
            ev.say(messages.wrap('[RED] ', T('engines.prewarm_url', app=project / 'DmIOS.xcodeproj', url=url))); return 1
        return 0
    if plan['kind'] in ('nxnative', 'bowshot'):
        if out is None or not out.exists():
            ev.say(messages.wrap('[RED] ', T('engines.no_app_at', engine=engine_id, app=out) if out else T('engines.no_app', engine=engine_id))); return 1
        if (url := prewarm_url_in(out)):
            shutil.rmtree(out, ignore_errors=True) if out.is_dir() else out.unlink()
            ev.say(messages.wrap('[RED] ', T('engines.prewarm_url', app=out.name, url=url))); return 1
        record_app(engine_id, out, game['title_id'], plan['version'])
    if plan['kind'] == 'recomp':
        ev.emit('game', title_id=game['title_id'], name=game['name'], version=game.get('display_version'), bundle_id=None, out=str(plan['out']), icon=None, engine=engine_id,
                play=ea.scrub({'argv': plan['play']['argv'], 'env': plan['play']['env']}, redact))
        ev.say(f'{game["name"]} is set up for {engine_id} in {plan["work"]}: it plays with {Path(plan["play"]["argv"][0]).name} {" ".join(plan["play"]["argv"][1:])}. No run of it is recorded on this Mac')
    elif out is not None:
        ev.say(T('engines.built_with', app=out.name, engine=engine_id, version=plan['version']))
    return 0


def apps_of(engine_id):
    data = ea.read_json(engine_root(engine_id) / 'apps.json', {})
    apps = data.get('apps') if isinstance(data, dict) else None
    return [a for a in apps if isinstance(a, dict) and isinstance(a.get('path'), str)] if isinstance(apps, list) else []


def recorded(engine_id, out): return any(ea.same_path(a['path'], out) for a in apps_of(engine_id))


def record_app(engine_id, out, title_id, version):
    with ea.records_lock():
        apps = [a for a in apps_of(engine_id) if not ea.same_path(a['path'], out)]
        apps.append({'path': str(out), 'title_id': title_id, 'engine_version': version, 'built': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())})
        ea.write_json(engine_root(engine_id) / 'apps.json', {'schema': 1, 'apps': apps})
