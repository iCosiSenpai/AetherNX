#!/usr/bin/env python3
"""Updates of the engines aethernx downloaded (docs/engines.md, Updates): what is newer upstream than what is installed, whether aethernx may install it by itself,
and the update, which keeps the version it replaces until the new one is verified and passes its check. The command line is `engines updates`, `engines update`
and `engines rollback` (scripts/engine_adapters.py).

An update only moves forward. A newer release installs by itself only when its publisher's signature is pinned here: nxkit's Ed25519 release key, d2r-metal's
manifest key and team, ReTri's Sparkle key (SIGNED). An engine checked only by a pinned SHA-256 or a pinned commit moves only to what the catalogue pins
(scripts/engine_sources.py); a newer one upstream is reported as not verified yet, and is never installed by itself. A commit that is newer than the pin
(installed by hand) is kept: which of two commits is the later one is read from the official repository's history, once for each pair. The upstream answer is
cached in the engines home (updates.json): a found version for 24 hours, a failed check for an hour, so an offline Mac or a GitHub rate limit does not repeat the
question at every look. A version that did not pass its checks is kept there too: nothing tries it again by itself, until the update is to another version."""
import concurrent.futures
import json
import re
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import engine_adapters as ea
import engine_sources as es
from engine_adapters import T, EngineError

SIGNED = ('nxkit', 'ed25519-manifest', 'sparkle')   # the verify kinds whose publisher signature AetherNX pins
HOURS_ANSWER, HOURS_FAILED = 24, 1
PARTS = ('engines', 'orders', 'failed')   # of updates.json
REFUSED = ('signature', 'hash', 'checksums', 'manifest', 'manifest-hash', 'manifest-format', 'layout', 'telemetry')   # what is wrong with the version itself, unlike a download, the disk or this Mac's macOS
RATE_LIMIT = re.compile(r'\b(403|429)\b')   # GitHub's API answers a rate limit with 403 or 429


def cache_file(): return ea.engines_home() / 'updates.json'


def cached(part):   # one part of updates.json: 'engines' (each engine's upstream answer), 'orders' (which of two commits is the later) or 'failed' (the version of each engine that did not pass)
    data = ea.read_json(cache_file(), {})
    d = data.get(part) if isinstance(data, dict) else None
    return d if isinstance(d, dict) else {}


def keep(part, new):   # new entries of one part, the others kept, one aethernx at a time
    with ea.records_lock(): ea.write_json(cache_file(), {'schema': 1, **{k: cached(k) for k in PARTS}, part: {**cached(part), **new}})


def fresh(entry, hours):   # whether an entry is younger than hours; one from the future (the Mac's clock was set back) is not
    at = entry.get('at')
    return isinstance(at, (int, float)) and 0 <= time.time() - at < hours * 3600


def label_of(engine_id, version):   # a version folder's name: a release's version, or a commit's first 12 digits
    return version[:12] if es.source(engine_id)['kind'] == 'git' else version


def git_head(s):   # the newest commit of the engine's branch, or HEAD (git ls-remote: nothing is cloned, no ignore rules read, no prompt)
    url, ref = es.repo_url(s), f'refs/heads/{s["branch"]}' if s.get('branch') else 'HEAD'
    es.check_url(url)
    try: r = subprocess.run([*es.GIT, 'ls-remote', url, ref], env=es.git_env(), capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError) as e: raise EngineError('download', f'git ls-remote did not run ({e})') from e
    if r.returncode != 0 or not re.match(r'[0-9a-f]{40}\s', r.stdout): raise EngineError('download', f'git ls-remote {url}: {r.stderr.strip() or f"no {ref}"}')
    return r.stdout.split()[0]


def upstream_answer(engine_id):   # {version, error, detail, at}: the newest version (a release's, or a git engine's HEAD commit), or why it is not known
    s = es.source(engine_id)
    now = time.time()
    try: version = git_head(s) if s['kind'] == 'git' else es.latest_version(s, installable=s['verify'] in SIGNED)   # a pinned engine's is only told, never installed
    except EngineError as e:
        detail = str(e)
        return {'version': None, 'error': 'rate_limited' if RATE_LIMIT.search(detail) else 'unreachable', 'detail': detail, 'at': now}
    return {'version': version, 'error': None, 'detail': None, 'at': now}


def upstream_error(up):   # the reason the upstream is not known, as a message (a code and its arguments for a front end), or None
    if not up.get('error'): return None
    return T('updates.rate_limited') if up['error'] == 'rate_limited' else T('updates.unreachable', detail=up.get('detail') or '')


def upstreams(engine_ids, refresh=False):
    """{engine: its upstream_answer}: from the cache while it is fresh (unless refresh), else asked at the same time, so that one slow project does not hold
    the others back; the new answers are stored"""
    entries, out = cached('engines'), {}
    for eid in engine_ids:
        old = entries.get(eid)
        if refresh or not isinstance(old, dict): continue
        if fresh(old, HOURS_FAILED if old.get('error') else HOURS_ANSWER): out[eid] = {**old, 'cached': True}
    ask = [eid for eid in engine_ids if eid not in out]
    if ask:
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool: answers = dict(zip(ask, pool.map(upstream_answer, ask), strict=True))
        keep('engines', answers)
        out.update({eid: {**a, 'cached': False} for eid, a in answers.items()})
    return out


def upstream(engine_id, refresh=False): return upstreams([engine_id], refresh)[engine_id]


version_key, newer = es.version_key, es.newer   # (engine_sources: the version order an install and a rollback share)


def commit_newer(engine_id, want, have):
    """Whether commit want is a descendant of commit have in the official repository's history; None when it cannot be told (offline, or a commit its branches and
    tags no longer hold). The engines' store cannot tell: a commit is fetched there without its parents. An order never changes, so it is asked once for each pair"""
    key = f'{engine_id} {have}..{want}'
    known = cached('orders').get(key)
    if isinstance(known, dict) and (known.get('newer') is not None or fresh(known, HOURS_FAILED)): return known.get('newer')
    answers: dict[str, bool | None] = {key: None}
    with tempfile.TemporaryDirectory(prefix='aethernx-history-') as tmp:
        try: refs = es.git_history(es.source(engine_id), Path(tmp))
        except (EngineError, OSError): refs = None
        if refs is not None:
            for a, b in ((want, have), (have, want)):   # both ways at once: plan asks the second when the first is no
                r = es.git(refs, 'merge-base', '--is-ancestor', b, a, capture_output=True, text=True)
                answers[f'{engine_id} {b}..{a}'] = {0: True, 1: False}.get(r.returncode)
    keep('orders', {k: {'newer': v, 'at': time.time()} for k, v in answers.items()})
    return answers[key]


def plan(engine_id, installed, up, rec=None):
    """(target, key, text) for an installed engine: the version (or commit) an update installs now, else None with the key and the reason it does not.
    key: 'update' (target is what install takes), 'up-to-date', 'kept' (the installed version is newer than the one AetherNX would install), 'not-verified'
    (a newer version exists upstream, not verified by AetherNX yet), 'unknown' (it cannot be told: text says why)"""
    s = es.source(engine_id)
    newest, error = up.get('version'), upstream_error(up)
    if s['kind'] == 'git':
        pinned = s['revision']
        if installed != pinned[:12]:
            have = (rec or {}).get('revision') or installed
            later = commit_newer(engine_id, pinned, have)
            if later: return pinned, 'update', None   # a commit named by hand, older than the pin: to the pinned one
            if later is None: return None, 'unknown', T('updates.cannot_compare', other=pinned[:12], installed=installed)
            ahead = commit_newer(engine_id, have, pinned)   # neither is older than the other: another line of work, kept as it is
            return None, 'kept', T('updates.kept' if ahead else 'updates.diverged', installed=installed, other=pinned[:12])
        if newest is None: return None, 'unknown', error
        if newest != pinned: return None, 'not-verified', T('updates.newer_not_verified', version=newest[:12])
        return None, 'up-to-date', T('updates.up_to_date')
    if s['verify'] in SIGNED:
        if newest is None: return None, 'unknown', error
        if version_key(newest) is None: return None, 'unknown', T('updates.bad_version', version=newest)
        if installed == newest: return None, 'up-to-date', T('updates.up_to_date')
        if newer(newest, installed): return newest, 'update', None   # its publisher's signature is checked on install, against the pinned key
        return None, 'kept', T('updates.kept', installed=installed, other=newest)
    pinned = s['default']
    if installed != pinned:
        if newer(pinned, installed): return pinned, 'update', None
        return None, 'kept', T('updates.kept', installed=installed, other=pinned)
    if newest is None: return None, 'unknown', error
    if version_key(newest) is None or newer(newest, pinned): return None, 'not-verified', T('updates.newer_not_verified', version=newest)
    return None, 'up-to-date', T('updates.up_to_date')


def game_hold(engine_id, target):   # why an update to target is not installed by itself, or None: the game version it needs must be one the verified record covers
    needs = es.SOURCES[engine_id].get('game_needs')
    if not needs: return None
    verified, need = needs.get(es.SOURCES[engine_id]['default']), needs.get(target)
    verified_key, need_key = version_key(verified or ''), version_key(need or '')
    if verified is None or need is None or verified_key is None or need_key is None:
        return T('updates.game_hold_unknown', version=target)   # not recorded: AetherNX cannot tell what the game must be
    if need_key > verified_key: return T('updates.game_hold', version=target, need=need, verified=verified)
    return None


def note_failed(engine_id, label):   # label did not pass (its files, or the check after its install); None: the version installed now did
    if label or cached('failed').get(engine_id): keep('failed', {engine_id: {'version': label, 'at': time.time()} if label else None})


def failed_hold(engine_id, target):   # why an update to target is not tried again by itself, or None: it is the version that did not pass
    last = cached('failed').get(engine_id)
    label = label_of(engine_id, target)
    return T('updates.failed_hold', version=label) if isinstance(last, dict) and last.get('version') == label else None


def hold_of(engine_id, target):
    """Why the automatic path does not install target, or None: a rollback put the engine back on purpose, target did not pass its checks, or the game it needs
    is not the verified one"""
    if es.held_back(engine_id): return T('updates.rolled_back_hold', version=shown(engine_id, es.held_back(engine_id)))
    return failed_hold(engine_id, target) or game_hold(engine_id, target)


def status(engine_id, up=None):   # one installed engine's row (up: its upstream's answer, else asked here); None when it is not installed
    s = es.source(engine_id)
    got = es.installed(engine_id)
    if got is None: return None
    label = got[0]
    up = up or upstream(engine_id)
    target, key, text = plan(engine_id, label, up, got[2])
    updatable = target is not None and label_of(engine_id, target) != label
    previous = es.state(engine_id).get('previous')
    row = {'id': engine_id, 'installed': label, 'catalogued': s['revision'] if s['kind'] == 'git' else s['default'], 'upstream': up.get('version'),
           'checked_at': up.get('at'), 'cached': up['cached'], 'updatable': updatable, 'target': target if updatable else None, 'verify': s['verify'],
           'key': key, 'reason': None if updatable else text, 'previous': previous if previous and (es.engine_root(engine_id) / previous).is_dir() else None}
    if updatable:
        hold = hold_of(engine_id, target)
        if hold: row['hold'] = hold   # shown as available with this reason; the automatic path and `update --all` leave it to a click
    if up.get('error'): row['upstream_error'] = upstream_error(up)
    return row


def update(engine_id, ev, refresh=True, held_ok=True):
    """Installs the version plan() names, then runs its check. A failed check removes that version again, so the one it replaces stays active; an install that
    fails leaves the installed version as it was (install's own rule). A version that did not pass is held from then on (failed_hold). A refusal (EngineError 'update') says why. A held update (hold_of) is installed only
    when held_ok: the person's own `update <engine>` says so, while `update --all` passes held_ok=False and reports it. → (exit code, what was said)"""
    got = es.installed(engine_id)
    if got is None: raise EngineError('not-installed', T('updates.engine_not_installed', engine=engine_id))
    label, before = got[0], es.state(engine_id)
    target, key, text = plan(engine_id, label, upstream(engine_id, refresh), got[2])
    if target is None:
        if key == 'up-to-date': return 0, T('updates.already_current', engine=engine_id, version=label)
        if key == 'kept': return 0, T('updates.kept_said', engine=engine_id, reason=text)
        raise EngineError('update', text)
    new = label_of(engine_id, target)
    if new == label: return 0, T('updates.already_current', engine=engine_id, version=label)
    if not held_ok and (hold := hold_of(engine_id, target)): raise EngineError('update', hold)
    code = ea.install_with_events(engine_id, ev, version=target)
    if code != 0:
        if ev.refusal in REFUSED: note_failed(engine_id, new)
        return code, None
    try:
        with ea.stop_on_signals(): passed, line = es.probe_checked(engine_id)
    except (ea.Stopped, KeyboardInterrupt) as e:   # stopped before the check ended: a version that was not checked does not stay active
        with ea.stops_deferred(): es.undo_install(engine_id, new, before)
        signum = e.signum if isinstance(e, ea.Stopped) else signal.SIGINT
        ev.say(ea.STOP_TEXT[signum])
        return ea.STOP_CODES[signum], None
    if not passed:
        es.undo_install(engine_id, new, before)   # the active version is the one it replaced again
        note_failed(engine_id, new)
        raise EngineError('check', T('updates.check_failed', engine=engine_id, version=new, previous=label, check=line))
    note_failed(engine_id, None)
    return 0, T('updates.updated', engine=engine_id, old=label, new=new)


def rollback(engine_id):
    """Makes the previous version active again: the version before the active one, which stays installed until a newer one is installed and removed by
    `engines uninstall`. Its files must be whole and its check must pass, else nothing changes. → the version now active"""
    root = ea.nxkit_root() if engine_id == 'nxkit' else es.engine_root(engine_id)
    with ea.records_lock():
        st = es.state(engine_id)
        prev, active = st['previous'], st['active']
        if not isinstance(prev, str) or prev not in st['versions'] or prev == active: raise EngineError('not-installed', T('updates.no_previous', engine=engine_id))
        if not version_whole(engine_id, root / prev): raise EngineError('not-installed', T('updates.previous_gone', engine=engine_id, version=prev))
        ea.write_json(root / 'state.json', es.state_doc(prev, active, st['versions'], held=active))   # the automatic path does not move it forward again (hold_of)
    def undo():   # with the versions there are now: another engine command may have installed or removed one meanwhile
        with ea.records_lock(): ea.write_json(root / 'state.json', es.state_doc(active, prev, es.state(engine_id)['versions'], held=st['held_back']))
    try:
        with ea.stop_on_signals(): passed, line = es.probe_checked(engine_id)
    except (ea.Stopped, KeyboardInterrupt):   # stopped before the check ended: the version that was active stays so
        with ea.stops_deferred(): undo()
        raise
    if not passed:
        undo()
        raise EngineError('check', T('updates.rollback_check_failed', engine=engine_id, version=prev, check=line))
    return prev


def version_whole(engine_id, folder):   # the version folder holds what its record names (nxkit: both programs; else the record and its payload)
    if engine_id == 'nxkit': return all((folder / p).is_file() for p in ea.PROGRAMS)
    rec = ea.read_json(folder / 'aethernx-engine.json', None)
    return isinstance(rec, dict) and (folder / str(rec.get('payload', ''))).exists()


# ---- the command line ----

def shown(engine_id, version): return version[:12] if version and es.source(engine_id)['kind'] == 'git' else (version or '?')


def cmd_updates(args):
    """{"schema": 1, "engines": [status rows]} for the installed engines: installed, catalogued and upstream versions, whether an update may install by itself,
    and the reason it may not; a text line each"""
    installed = [eid for eid in sorted(es.SOURCES) if es.installed(eid) is not None]
    ups = upstreams(installed, args.refresh)
    rows = [r for r in (status(eid, ups[eid]) for eid in installed) if r]
    if args.json:
        print(json.dumps(ea.messages.annotate({'schema': 1, 'engines': rows}), ensure_ascii=False, indent=1)); return 0
    if not rows: print(T('updates.none_installed')); return 0
    for r in rows:
        state = r.get('hold') or (T('updates.update_available') if r['updatable'] else r['reason'])   # a held update says why it waits
        print(f'{r["id"]}: installed {shown(r["id"], r["installed"])}, catalogued {shown(r["id"], r["catalogued"])}, '
              f'upstream {shown(r["id"], r["upstream"])}: {state}')
    return 0


def cmd_update(args):
    if args.all: targets = [eid for eid in sorted(es.SOURCES) if es.installed(eid) is not None]
    elif args.engine: targets = [args.engine]
    else: print('aethernx: name an engine to update, or give --all', file=sys.stderr); return 2
    if not targets: print(T('updates.none_installed')); return 0
    code = 0
    for eid in targets:
        ev = ea.Events(args.progress == 'json', n=3)
        try:
            c, line = update(eid, ev, refresh=True, held_ok=not args.all)   # --all installs what nothing holds; a named engine is the person's own choice
            if line: ev.say(line)
            if c in ea.STOP_CODES.values(): return c   # a stop ends the command, not only the engine it came at: the next one is not downloaded
            if c and not code: code = c
        except EngineError as e:
            why = e.args[0]
            if args.all and e.key == 'update': ev.say(ea.messages.wrap(f'{eid}: ', why))   # a refusal of one engine is not a failure of the others, and says which
            else:
                if ev.as_json: ev.say(ea.messages.wrap('[RED] ', why))
                print(f'aethernx: {e}', file=sys.stderr); code = 1
        except KeyboardInterrupt:   # while upstream is asked: an install says its own stop
            if ev.as_json: ev.say(ea.STOP_TEXT[signal.SIGINT])
            return ea.STOP_CODES[signal.SIGINT]
    return code


def cmd_rollback(args):
    try: version = rollback(args.engine)
    except EngineError as e: print(f'aethernx: {e}', file=sys.stderr); return 1
    except (ea.Stopped, KeyboardInterrupt) as e:
        signum = e.signum if isinstance(e, ea.Stopped) else signal.SIGINT
        print(f'aethernx: {ea.STOP_TEXT[signum]}', file=sys.stderr); return ea.STOP_CODES[signum]
    print(T('updates.rolled_back', engine=args.engine, version=shown(args.engine, version)))
    return 0
