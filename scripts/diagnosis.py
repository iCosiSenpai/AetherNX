#!/usr/bin/env python3
"""Why a build, an install or a run of a game failed, in plain words, and what to do about it: `aethernx diagnose` (docs/frontends.md, Why it failed).

  scripts/diagnosis_rules.tsv   the rules, as data: the evidence each needs, how certain it is, its remedies. evaluate() is the only reader and is pure: evidence in,
                                findings out, no file, clock or process.
  The evidence of a job (a build, an install, an engine's download…) is what a front end saw of it (--job FILE: the exit status, the failure's message with its code, the
  last lines), or, for a build started in a terminal, the record the build script leaves in its logs folder (outcome.json). The evidence of a run is the Mac app's log:
  how the launcher says the host ended (dm/mac/launcher.c), the [RED] lines, and whether mods or cheats were on.
  Nothing is sent anywhere, and nothing here names the person: the home folder is ~, a disk's name, a device's, a team's are left out (clean()), lines that look like
  keys are dropped, as scripts/bug_report.py does. A cause no rule knows is said to be unknown, with the last lines that mean something."""
import argparse
import csv
import datetime
import fnmatch
import functools
import json
import os
import pwd
import re
import subprocess
import sys
from pathlib import Path

if str(Path(__file__).resolve().parent) not in sys.path: sys.path.insert(0, str(Path(__file__).resolve().parent))
import bug_report   # noqa: E402 (its redaction, and the stamps an app carries)
from tool_messages import T, messages   # noqa: E402 (messages: dm/tools, which tool_messages puts on the path)

ROOT = Path(__file__).resolve().parents[1]
RULES = ROOT / 'scripts' / 'diagnosis_rules.tsv'
COLUMNS = ('rule', 'what', 'codes', 'exit', 'pattern', 'facts', 'certainty', 'says', 'clean', 'do')
JOBS = ('build', 'install', 'engine', 'unpack', 'move', 'gather', 'setup', 'aethernx', 'other')   # what a job was
FACTS = ('mods_on', 'cheats_on', 'engine_updated')
# A remedy's text is diagnose.do_<remedy>; its action is what a front end's button does (docs/frontends.md lists them), None when only the person can do it
REMEDIES = {
    'keys': 'keys', 'keys_new': 'keys', 'base': 'add_files', 'update': 'add_files', 'one_game': 'library', 'unpack': 'unpack', 'find_files': 'show_files', 'good_copy': 'show_files',
    'free_space': 'disk_space', 'other_builds_folder': 'builds_folder', 'connect_disk': 'retry', 'privacy': 'privacy', 'requirements': 'requirements', 'xcode': 'xcode',
    'wait': 'retry', 'quit_game': 'retry', 'language': 'prepare', 'options': 'build_options', 'close_apps': None, 'retry': 'retry', 'update_macos': 'software_update',
    'check_network': 'retry', 'wait_github': 'retry', 'other_engine': 'choose_engine', 'install_engine': 'engines', 'rollback': 'rollback_engine', 'device': 'devices',
    'choose_device': 'devices', 'apple_account': 'xcode', 'agreement': 'apple_agreement', 'app_limit': None, 'device_space': None, 'unlock_device': 'retry', 'update_device': None, 'prepare_again': 'prepare',
    'prepare_newer': 'prepare', 'resolution': 'play_options', 'play_again': 'play', 'mods_off': 'mods', 'cheats_off': 'mods', 'mod_folder': 'mods', 'quit_copy': None,
    'saves': 'saves', 'report': 'report',
}
GUIDES = {   # a page of the documentation that says more, by the action of the first remedy
    'keys': 'docs/playing.md', 'requirements': 'docs/development.md', 'xcode': 'docs/development.md', 'choose_engine': 'docs/engines.md', 'engines': 'docs/engines.md',
    'rollback_engine': 'docs/engines.md', 'play_options': 'docs/settings.md', 'mods': 'docs/playing.md', 'devices': 'docs/companion.md',
}
GUIDE_URL = 'https://github.com/iCosiSenpai/AetherNX/blob/main/'
LOG_FOLDERS = ('HorizonNative',)   # ~/Library/Logs/<folder>/<title ID>.log: the Mac apps whose launcher writes the ending this module reads
CRASH_SIGNALS = (4, 5, 6, 7, 8, 10, 11, 14)   # SIGILL, SIGTRAP, SIGABRT, SIGEMT, SIGFPE, SIGBUS, SIGSEGV, and SIGALRM of a crash dump that took too long
ASKED_SIGNALS = (1, 2, 15)   # SIGHUP, SIGINT, SIGTERM: someone asked the game to stop
LINES, LINE_LENGTH = 8, 300   # how many of the last lines are shown, and how much of each
WHOLE_LOG, LOG_HEAD, LOG_TAIL = 8 << 20, 1 << 20, 4 << 20   # a log up to the first size is read whole, a longer one its start and its end


# ---- the rules ----

@functools.lru_cache(maxsize=4)
def load_rules(path=RULES):
    """The rows of the rules file, in order: codes, exits, facts and remedies as tuples, the pattern compiled"""
    text = [x for x in Path(path).read_text(encoding='utf-8').splitlines() if x and not x.startswith('#')]
    out = []
    for r in csv.DictReader(text, delimiter='\t', quoting=csv.QUOTE_NONE):
        split = {k: () if r[k] == '-' else tuple(re.split(r'[ ,]', r[k])) for k in ('what', 'codes', 'exit', 'facts', 'do')}
        out.append({**r, **split, 'pattern': None if r['pattern'] == '-' else re.compile(r['pattern'])})
    return tuple(out)


def check_rules(rules=None):
    """[problems] with the rules: unknown fields' values, a row with no evidence at all, a remedy or a text that is not there"""
    from tool_messages import TEXTS
    problems = []
    for n, r in enumerate(rules or load_rules(), 1):
        where = f'row {n} ({r["rule"]})'
        if not r['what'] or not set(r['what']) <= {'run', 'job', *JOBS}: problems.append(f'{where}: what {r["what"]}')
        if not (r['codes'] or r['exit'] or r['pattern'] or r['facts']): problems.append(f'{where}: no evidence')
        if any(not re.fullmatch(r'\d{1,3}|sig\d{1,2}|crash|cut|froze', x) for x in r['exit']): problems.append(f'{where}: exit {r["exit"]}')
        if not set(r['facts']) <= set(FACTS): problems.append(f'{where}: facts {r["facts"]}')
        if r['certainty'] not in ('certain', 'likely'): problems.append(f'{where}: certainty {r["certainty"]}')
        if r['clean'] not in ('-', 'yes', 'only'): problems.append(f'{where}: clean {r["clean"]}')
        if r['says'] not in ('own', 'said'): problems.append(f'{where}: says {r["says"]}')
        if r['says'] == 'own' and f'diagnose.cause_{r["rule"]}' not in TEXTS: problems.append(f'{where}: no text diagnose.cause_{r["rule"]}')
        if r['says'] == 'said' and not r['codes']: problems.append(f'{where}: the tool\'s own message needs its code')
        for d in r['do']:
            if d not in REMEDIES or f'diagnose.do_{d}' not in TEXTS: problems.append(f'{where}: remedy {d}')
    return problems


def codes_of(message):
    """Every code of a wire message ({code, args}), the messages in its arguments included, the outer one first"""
    if not isinstance(message, dict) or not isinstance(message.get('code'), str): return []
    args = message.get('args')
    return [message['code'], *(c for v in (args.values() if isinstance(args, dict) else ()) for c in codes_of(v))]


def ending(evidence):
    """The names a rule's exit column can use for how the process ended"""
    out = set()
    if evidence.get('status') is not None: out.add(str(evidence['status']))
    if evidence.get('signal') is not None: out.add(f'sig{evidence["signal"]}')
    if evidence.get('outcome') in ('crash', 'cut', 'froze'): out.add(evidence['outcome'])
    return out


def holds(rule, evidence):
    what = evidence['what']
    if what not in rule['what'] and not ('job' in rule['what'] and what != 'run'): return False
    if evidence.get('outcome') == 'quit' and rule['clean'] == '-': return False
    if rule['codes'] and not any(fnmatch.fnmatchcase(c, want) for c in evidence.get('codes', ()) for want in rule['codes']): return False
    if rule['exit'] and not set(rule['exit']) & ending(evidence): return False
    if rule['pattern'] and not any(rule['pattern'].search(line) for line in evidence.get('lines', ())): return False
    return set(rule['facts']) <= set(evidence.get('facts', ()))


def evaluate(evidence, rules=None):
    """The rules that hold for the evidence, each cause once: [{rule, certainty, says, do, aside}], a certain cause before a likely one, else in the file's order.
    evidence: what ('run' or one of JOBS), outcome ('failed', 'crash', 'cut', 'quit'), status, signal, codes, lines, facts. aside: something else that went wrong
    beside a crash (a mod's folder that was not there), last and never the cause of it"""
    out, seen = [], set()
    for r in load_rules() if rules is None else rules:
        if r['rule'] in seen or not holds(r, evidence): continue
        seen.add(r['rule'])
        out.append({**{k: r[k] for k in ('rule', 'certainty', 'says', 'do')}, 'aside': r['clean'] == 'only' and evidence.get('outcome') != 'quit'})
    return sorted(out, key=lambda f: (f['aside'], f['certainty'] != 'certain'))


# ---- what may be shown and copied ----

DEVICE_ARGS = ('device', 'devices')   # arguments that name a person's device; `name` too, in an install's messages
TEAM_ARGS = ('team', 'teams')
VOLUME = re.compile(r'/Volumes/[^/\n"\']+')


def full_name():   # the account's full name, when it is one that can be told from other words (two words or more)
    try: name = pwd.getpwuid(os.getuid()).pw_gecos.split(',')[0].strip()
    except (KeyError, OSError): return ''
    return name if ' ' in name else ''


def names_in(wire):
    """What a message's arguments call the person's devices and teams: these words are taken out of the lines around it too"""
    out = set()
    if not isinstance(wire, dict) or not isinstance(wire.get('args'), dict): return out
    for k, v in wire['args'].items():
        if isinstance(v, dict): out |= names_in(v)
        elif k in (*DEVICE_ARGS, *TEAM_ARGS) or (k == 'name' and str(wire.get('code', '')).startswith('install.')): out |= {str(x) for x in (v if isinstance(v, list) else [v]) if str(x).strip()}
    return out


@functools.lru_cache(maxsize=1)
def naming_lines():
    """The tool's own sentences that name a device or a team, as patterns: a job's lines are plain text, so "installing on Someone's iPhone (…), signed by team …" is told
    by its words. Only a sentence with words enough before the name, or any line would be one"""
    out = []
    for code, text in T.texts.items():
        if not isinstance(text, str) or not code.startswith(('install.', 'companion.')): continue
        first = messages.FIELD.search(text)
        if not first or first.start() < 8 or not {*DEVICE_ARGS, *TEAM_ARGS} & messages.fields(text): continue
        parts = messages.FIELD.split(text)   # words, field, words, field, …: a field's name keeps its group, numbered, since a sentence may use one twice
        out.append((re.compile(''.join(re.escape(x) if i % 2 == 0 else f'(?P<{x}_{i}>.+?)' for i, x in enumerate(parts)) + r'\s*$'),
                    [f'{x}_{i}' for i, x in enumerate(parts) if i % 2 and x in (*DEVICE_ARGS, *TEAM_ARGS)]))
    return out


def names_told(lines):   # the devices and teams the tool's own lines name
    return {m[f].strip() for line in lines for rx, wanted in naming_lines() if (m := rx.search(line)) for f in wanted if m[f].strip()}


def clean(text, home=None, person=None, names=()):
    """text without what names the person or their things: names (a message's device or team), bug_report's redaction (the home folder, keys, certificates, teams, device
    identifiers, e-mail addresses), the names of external disks, and the account's full name"""
    text = str(text)
    for n in sorted(names, key=len, reverse=True): text = text.replace(n, '…')
    text = bug_report.redact(text, home or str(Path.home()))[0]
    text = VOLUME.sub('/Volumes/<disk>', text)
    person = full_name() if person is None else person
    return re.sub(re.escape(person), '<name>', text, flags=re.I) if person else text


def clean_message(text, wire, home=None, person=None):
    """The tool's own message as a Message with nothing personal in it: a device is "iPhone or iPad", a team "…", and every other string is cleaned; the English text
    is written again from the catalog. A message with no known code: its cleaned English"""
    def value(name, v, code):
        if name in DEVICE_ARGS or (name == 'name' and code.startswith('install.')): return T('diagnose.device')
        if name in TEAM_ARGS: return '…'
        if isinstance(v, dict): return build(v) or '…'
        if isinstance(v, list): return [clean(x, home, person) for x in v]
        return clean(v, home, person) if isinstance(v, str) else v

    def build(w):
        code = w.get('code') if isinstance(w, dict) else None
        catalog = T if code in T else messages.ENGINE if code in messages.ENGINE else None
        if catalog is None: return None
        try: return catalog(code, **{k: value(k, v, code) for k, v in (w.get('args') or {}).items()})
        except (TypeError, KeyError, AttributeError): return None   # arguments of another version of the message

    return build(wire) or clean(re.sub(r'^\[RED\] ', '', str(text or '')), home, person, names_in(wire))


MEANS = re.compile(r'\[RED\]|\bFATAL\b|CRASH sig=|^dyld\[|\b[Ee]rror\b|\b(failed|denied|refused|not found|No such|cannot|could not|unable to)\b|Traceback|^[\w.]*(Error|Exception):|the host (exited|stopped)')
NOISE = re.compile(r'^\s*(File "|\^+\s*$|~+\^)|^x\d+=0x|^\[dm\] (\*x\d+|bt|x\d+ 0x)|warning:')


def telling_lines(lines, home=None, person=None, names=()):
    """The last lines that mean something: those that speak of an error, else the last ones; each once, shortened, with nothing personal in them"""
    kept = [x.strip() for x in lines if x.strip() and not NOISE.search(x)]
    said, seen = [], set()
    for line in reversed([x for x in kept if MEANS.search(x)] or kept[-LINES:]):
        shape = re.sub(r'0x[0-9a-fA-F]+|\d+', '#', line)
        if shape in seen: continue
        seen.add(shape); said.append(line)
        if len(said) == LINES: break
    out = []
    for line in reversed(said):
        text = clean(line, home, person, names).strip()
        if text and not text.startswith('[bug_report:'): out.append(text if len(text) <= LINE_LENGTH else text[:LINE_LENGTH - 1] + '…')
    return out


# ---- the evidence of a run: the Mac app's log ----

START = re.compile(r'^launcher: (.*) \(([0-9A-Fa-f]{16})\), host (.*)$', re.M)
END_EXIT, END_SIGNAL = re.compile(r'^launcher: the host exited with (\d+)', re.M), re.compile(r'^launcher: the host stopped on signal (\d+)', re.M)
MODS = re.compile(r'^\[dm\] mods: (\d+) ExeFS patch(?:es)? baked in, (\d+) RomFS overlays?, \d+ add-on content overlays?, (\d+) code plugins?, (\d+) cheats? on', re.M)
FROZE = re.compile(r'\[RED\] freeze: no frame presented')


def read_log(path):   # the text of a log (a very long one: its start, where the mods are listed, and its end), or None
    try:
        with open(path, 'rb') as f:
            size = os.fstat(f.fileno()).st_size
            if size <= WHOLE_LOG: return f.read().decode('utf-8', 'replace')
            head = f.read(LOG_HEAD); f.seek(size - LOG_TAIL)
            return head.decode('utf-8', 'replace') + '\n' + f.read().decode('utf-8', 'replace')
    except OSError: return None


def ended(text):
    """(outcome, exit status, signal) of a run from its log: 'quit' (also when it was asked to stop, or closed before the game started), 'crash', or 'cut' when the log
    stops with the game running: a force quit, a Mac that went off"""
    if (m := END_SIGNAL.search(text)):
        sig = int(m[1])
        return ('quit' if sig in ASKED_SIGNALS else 'cut' if sig == 9 else 'crash'), None, sig
    if (m := END_EXIT.search(text)):
        code = int(m[1])
        if code in (0, *(128 + s for s in ASKED_SIGNALS)): return 'quit', code, None
        return ('cut' if code == 137 else 'crash'), code, code - 128 if code - 128 in CRASH_SIGNALS else None
    if re.search(r'^\[RED\] (launcher: cannot|This app|The game data inside)', text, re.M): return 'crash', 1, None   # the launcher gave up before the game
    return ('cut' if re.search(r'^\[dm\] ', text, re.M) else 'quit'), None, None   # no line of the host: the settings window was closed


def host_running(text):   # whether the app this log is of runs now (its host, or its launcher still sending the save to the cloud): its log has no end yet
    m = START.match(text)
    if not m or END_EXIT.search(text) or END_SIGNAL.search(text): return False
    try: out = subprocess.run(['ps', '-axo', 'command='], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError): return False
    return any(line.startswith(os.path.dirname(m[3]) + '/') for line in out.splitlines())


def run_log(title_id, logs=None):   # the newest log of a game's Mac app, or None
    base = Path(logs) if logs else Path.home() / 'Library' / 'Logs'
    found = [p for d in LOG_FOLDERS if (p := base / d / f'{title_id.upper()}.log').is_file()]
    return max(found, key=lambda p: p.stat().st_mtime, default=None)


def iso(seconds): return datetime.datetime.fromtimestamp(seconds, datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def last_run(title_id, logs=None):
    """The last run of a game's Mac app as {outcome, exit, signal, ended}, from the end of its log only: what the compatibility card says of this Mac; None with no log, or
    while it runs"""
    path = run_log(title_id, logs)
    if path is None: return None
    try:
        with open(path, 'rb') as f:
            size = os.fstat(f.fileno()).st_size
            head = f.read(4096); f.seek(max(0, size - (64 << 10)))
            text = head.decode('utf-8', 'replace') + '\n' + f.read().decode('utf-8', 'replace')
            when = os.fstat(f.fileno()).st_mtime
    except OSError: return None
    outcome, status, sig = ended(text)
    if outcome == 'cut' and host_running(text): return None
    return {'outcome': outcome, 'exit': status, 'signal': sig, 'ended': iso(when)}


def run_evidence(title_id, logs=None):
    """The evidence of a game's last run on this Mac, or None (no log, or the game is open)"""
    path = run_log(title_id, logs)
    if path is None: return None
    text = read_log(path)
    if text is None or host_running(text): return None
    outcome, status, sig = ended(text)
    if outcome == 'cut' and FROZE.search(text): outcome = 'froze'
    facts = set()
    if (m := next(iter(reversed(list(MODS.finditer(text)))), None)):
        if int(m[1]) or int(m[2]) or int(m[3]): facts.add('mods_on')
        if int(m[4]): facts.add('cheats_on')
    elif re.search(r'^launcher: \d+ mod\(s\) on: ', text, re.M): facts.add('mods_on')   # it ended before the host's own list
    lines = text.splitlines()
    return {'what': 'run', 'outcome': outcome, 'status': status, 'signal': sig, 'codes': [], 'lines': lines, 'facts': sorted(facts), 'drew': any(x.startswith('[dm] ') for x in lines), 'ended': iso(path.stat().st_mtime), 'log': path}


# ---- the evidence of a job ----

def job_evidence(job):
    """The evidence of a job from what a front end saw of it: {what, status, failure: {msg, msg_i18n}, lines, engine, started}; raises ValueError when it is not that"""
    if not isinstance(job, dict): raise ValueError('not a JSON object')
    given = job.get('failure')
    failure = given if isinstance(given, dict) else {}
    lines = [str(x) for x in job.get('lines') or [] if isinstance(x, str)]
    said = failure.get('msg')
    text = said if isinstance(said, str) else ''
    status = job.get('status') if isinstance(job.get('status'), int) else None
    ended_well = status == 0 or status is not None and status - 128 in ASKED_SIGNALS   # done, or stopped by the person
    return {'what': job.get('what') if job.get('what') in JOBS else 'other', 'outcome': 'quit' if ended_well else 'failed', 'status': status,
            'signal': status - 128 if status and 128 < status < 160 else None, 'codes': codes_of(failure.get('msg_i18n')), 'lines': [*lines, *text.splitlines()],
            'facts': [], 'said': text, 'said_i18n': failure.get('msg_i18n'), 'engine': job.get('engine') if isinstance(job.get('engine'), str) else None,
            'ended': job.get('ended') if isinstance(job.get('ended'), str) else None}


def tool_log(evidence, work=None):
    """The last lines of the log the failure names (`full output: …/logs/x.log`), added to the evidence: a tool's exit code says little, its log says why. Only a .log
    file in the game's own build folder is read"""
    names = [w for w in re.findall(r'(/[^\n]*?\.log)\b', evidence.get('said') or '')]
    for name in names[:1]:
        p = Path(name)
        if work is None or not str(p.resolve()).startswith(str(Path(work).resolve()) + os.sep): continue
        text = bug_report.read_text(p) if p.is_file() else None
        if text: evidence['lines'] = [*text.splitlines()[-400:], *evidence['lines']]
    return evidence


def last_build(work):
    """The evidence of the last build in a build folder, from the record the build script leaves (logs/outcome.json), or None"""
    try:
        rec = json.loads((Path(work) / 'logs' / 'outcome.json').read_text(encoding='utf-8'))
        return job_evidence({'what': 'build', 'status': rec['exit'], 'failure': {'msg': rec.get('msg'), 'msg_i18n': rec.get('msg_i18n')}, 'ended': rec.get('ended')})
    except (OSError, ValueError, KeyError, TypeError): return None


def engine_facts(evidence, last_good=None):
    """engine_updated when the job's engine was brought to another version after the game's last good build with it, and the version before is still installed: a rollback
    can bring it back. last_good: when that build was made (seconds), None when there is none"""
    if not evidence.get('engine') or last_good is None: return evidence
    import engine_sources as es
    if evidence['engine'] not in es.SOURCES: return evidence
    st = es.state(evidence['engine'])
    active = (st.get('versions') or {}).get(st.get('active')) or {}
    try: installed = datetime.datetime.fromisoformat(str(active.get('installed')).replace('Z', '+00:00')).timestamp()
    except ValueError: return evidence
    if st.get('previous') and st['previous'] in (st.get('versions') or {}) and installed > last_good:
        evidence['facts'] = [*evidence['facts'], 'engine_updated']
    return evidence


# ---- the answer ----

def what_happened(evidence):
    if evidence['what'] != 'run': return T(f'diagnose.what_{evidence["what"]}')
    if evidence['outcome'] == 'quit': return T('diagnose.what_run_quit')
    if evidence['outcome'] in ('cut', 'froze'): return T('diagnose.what_run_froze' if evidence['outcome'] == 'froze' else 'diagnose.what_run_cut')
    return T('diagnose.what_run_crash' if evidence.get('drew') else 'diagnose.what_run_boot')


def remedy(name, evidence):
    out = {'remedy': name, 'action': REMEDIES[name], 'text': T(f'diagnose.do_{name}')}
    if REMEDIES[name] in ('rollback_engine', 'engines') and evidence.get('engine'): out['engine'] = evidence['engine']
    return out


def answer(evidence, title_id=None, app_is_older=False, rules=None, home=None, person=None):
    """The answer of `diagnose` for one evidence: state ('fine' when nothing went wrong), what happened, the cause with its certainty ('unknown' when no rule holds), the
    remedies in order, the other causes that hold, and the last lines that mean something"""
    findings = evaluate(evidence, rules)
    out = {'schema': 1, 'title_id': title_id, 'about': evidence['what'], 'ended': evidence.get('ended'), 'exit': evidence.get('status'), 'signal': evidence.get('signal')}
    if evidence['outcome'] == 'quit' and not findings:
        return {**out, 'state': 'fine', 'what': T('diagnose.fine'), 'rule': None, 'certainty': None, 'cause': None, 'said': None, 'remedies': [], 'others': [], 'lines': [], 'guide': None}
    said = clean_message(evidence.get('said'), evidence.get('said_i18n'), home, person) if evidence.get('said') else None
    def cause(f): return said if f['says'] == 'said' and said else T(f'diagnose.cause_{f["rule"]}')
    first = findings[0] if findings and not findings[0]['aside'] else None
    do = list(first['do']) if first else (['retry'] if evidence['what'] != 'run' else [])
    if evidence['what'] == 'run' and app_is_older and 'prepare_again' not in do and evidence['outcome'] != 'quit': do.append('prepare_newer')
    if (first is None or first['certainty'] != 'certain') and 'report' not in do and title_id: do.append('report')
    remedies = [remedy(d, evidence) for d in do]
    guide = next((GUIDES[r['action']] for r in remedies[:1] if r['action'] in GUIDES), None)
    return {**out, 'state': 'problem', 'what': what_happened(evidence), 'rule': first['rule'] if first else None, 'certainty': first['certainty'] if first else 'unknown',
            'cause': cause(first) if first else T('diagnose.unknown'), 'said': None if first and first['says'] == 'said' else said, 'remedies': remedies,
            'others': [{'rule': f['rule'], 'certainty': f['certainty'], 'cause': cause(f)} for f in findings if f is not first and f['says'] == 'own'][:3],
            'lines': telling_lines(evidence.get('lines', ()), home, person, names_in(evidence.get('said_i18n')) | (names_told(evidence.get('lines', ())) if evidence['what'] != 'run' else set())), 'guide': GUIDE_URL + guide if guide else None}


def nothing(title_id): return {'schema': 1, 'title_id': title_id, 'about': None, 'ended': None, 'exit': None, 'signal': None, 'state': 'nothing', 'what': T('diagnose.nothing'), 'rule': None,
                               'certainty': None, 'cause': None, 'said': None, 'remedies': [], 'others': [], 'lines': [], 'guide': None}


def app_is_older(apps):   # whether the game's Mac app of the built-in engine carries another shader chain than this checkout: made with an earlier (or later) engine
    chain = bug_report.chain_version()
    return bool(chain) and any(a.get('engine') == 'horizonnative' and a.get('chain') and a['chain'] != chain for a in apps)


def add_parser(sub):
    p = sub.add_parser('diagnose', help='why the last build or run of a game failed, in plain words, and what to do', allow_abbrev=False,
                       description='Reads this Mac only: the Mac app\'s log, the build\'s record, or what a front end saw of a job. Nothing is sent (docs/frontends.md).')
    p.add_argument('target', nargs='?', help="the game's folder or its title ID (with --job: optional)")
    p.add_argument('--run', action='store_true', help='only the last run of its Mac app')
    p.add_argument('--build', action='store_true', help='only its last build')
    p.add_argument('--job', metavar='FILE', help='what a front end saw of a job that failed, as JSON (docs/frontends.md); - reads standard input')
    p.add_argument('-k', '--keys', help=argparse.SUPPRESS)
    p.add_argument('--json', action='store_true')
    return p


def plain(a):   # the answer for a terminal
    out = [a['what']]
    if a['state'] == 'problem':
        label = {'certain': 'Cause: ', 'likely': 'Most likely: '}.get(a['certainty'], '')
        out.append(label + a['cause'])
        if a['said']: out.append(f'The tool said: {a["said"]}')
        if a['remedies']: out += ['', 'What to do:', *(f'  {i}. {r["text"]}' for i, r in enumerate(a['remedies'], 1))]
        if a['others']: out += ['', 'Also worth a look:', *(f'  - {o["cause"]}' for o in a['others'])]
        if a['lines'] and a['certainty'] != 'certain': out += ['', 'The last lines that say something:', *(f'  {x}' for x in a['lines'])]
        if a['guide']: out += ['', a['guide']]
    return '\n'.join(out)


if __name__ == '__main__':
    found = check_rules()
    for x in found: print(x)
    print(f'{RULES.relative_to(ROOT)}: {len(load_rules())} rows, ' + (f'{len(found)} problems' if found else 'the rules hold together'))
    sys.exit(1 if found else 0)
