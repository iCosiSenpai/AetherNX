#!/usr/bin/env python3
"""The compatibility card of a game: `aethernx compatibility`, and `compatibility` of each game of `scan --json` (docs/frontends.md, What is known of a game).

  For the version in the folder, on the Mac and on iPhone and iPad: whether someone recorded it running and how far it went, with which engine and engine version, on which
  device (nothing in its place when the record does not say), when, who recorded it (this repository, or the engine's own project), the problems recorded, and the source.
  Records of other versions are there as such, never counted for this one. A profile, a build that nobody started or a promise is not a verification: the state is then
  not_tried. here: what this Mac has: the game's Mac apps with what they were made with, and how the last run ended.
  The records are scripts/verified_games.tsv's (verified_games.py), matched as the recommendation matches them; what the game's note leaves open comes with it, in English."""
import datetime
import functools
import plistlib
import re
import subprocess
import sys
from pathlib import Path

if str(Path(__file__).resolve().parent) not in sys.path: sys.path.insert(0, str(Path(__file__).resolve().parent))
import diagnosis   # noqa: E402
import engine_adapters as ea   # noqa: E402
import verified_games as vg   # noqa: E402
from tool_messages import T   # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
NOTE_URL = 'https://github.com/iCosiSenpai/AetherNX/blob/main/dm/games/{tid}/README.md'
MATCH = {3: 'main build', 2: 'version', 1: 'title', 0: 'other version'}   # how a record matched the folder (verified_games.version_match)
TRIED = ('launched', 'first frame', 'gameplay')   # the levels of a record of a run; compiled and declared are of none
PROBLEMS = {   # a record's own words for a problem → its code; anything else is shown as the source wrote it
    '3D picture black': 'card.problem_black', 'ground and characters missing': 'card.problem_world', 'not played through': 'card.problem_unfinished',
    'scenery objects vanish': 'card.problem_objects',
}
OPEN_SECTIONS = re.compile(r'^## (?:Open|What is open|What is still open)\s*\n(.*?)(?=^## |\Z)', re.M | re.S)
NOTES, NOTE_LENGTH = 4, 240   # how many of a note's open points a card holds, and the longest it takes
# A point written for the engine's developers (a file, a switch, an address, a shader) tells a player nothing
TECHNICAL = re.compile(r'\b[\w/-]+\.(?:md|tsv|py|c|h|m|sh|swift|json)\b|\bDM_[A-Z]|0x[0-9a-fA-F]|\+#|\b(?:SDK|NVN|SPIR-V|profile|upstream|translator|shaders?|prewarm|chain|PSO|IPA|AGENTS|host|heap|bindless|texture type|'
                       r'pipelines?|smoke test|unit tests?|build ID|spctl|ad-hoc|Metal|OpenGL|nvn\w+|gl[A-Z]\w+)\b|\[RED\]')


def problem_of(text):   # a record's problem as a message, or as its source wrote it; None when it has none
    if not text: return None
    known = next((code for words, code in PROBLEMS.items() if text.startswith(words)), None)
    return T(known) if known else text


@functools.lru_cache(maxsize=None)
def validated(tid):   # {date: 'Mac17,3, macOS 27.2.1'} of the runs this repository recorded for a title (dm/games/<title ID>/validated.tsv, scripts/regress.py)
    out = {}
    try: text = (ROOT / 'dm' / 'games' / tid / 'validated.tsv').read_text(encoding='utf-8')
    except OSError: return out
    for line in text.splitlines():
        if line.startswith('#') or '\t' not in line: continue
        f = dict(x.split('=', 1) for x in line.split('\t', 1)[1].split() if '=' in x)
        if f.get('machine'): out[f.get('date', '')] = f['machine'] + (f', macOS {f["macos"]}' if f.get('macos') else '')
    return out


def device_of(r, platform):
    """The device a record names, of that platform (one of both can name only its iPhone); for this repository's own, the Mac its source file (validated.tsv) names, when
    the file names only one; None when nothing says"""
    mobile = [d for d in re.split(r';\s*|, (?=iPhone|iPad)', r['device']) if d and re.match(r'iPhone|iPad|iOS', d)]
    named = ', '.join(mobile) if platform == 'ios' else '' if mobile else r['device']
    if named: return named
    if platform != 'mac': return None
    if r['by'] == 'this repository' and r['source'].endswith('/validated.tsv'):
        macs = {m.split(',')[0] + ',' + m.split(',')[1]: m for m in validated(r['title_id']).values() if m.count(',') >= 1}
        if len(macs) == 1: return next(iter(macs))
    return None


@functools.lru_cache(maxsize=None)
def open_points(tid):
    """What the game's note leaves open, as plain English sentences: the points of its Open section, without Markdown; the long ones and those for the engine's developers left out"""
    try: text = (ROOT / 'dm' / 'games' / tid / 'README.md').read_text(encoding='utf-8')
    except OSError: return ()
    out = []
    for section in OPEN_SECTIONS.findall(text):
        for point in re.findall(r'^[-*] (.*(?:\n(?![-*#]|\s*$).*)*)', section, re.M):
            p = re.sub(r'\[([^\]]+)\]\([^)]*\)', r'\1', re.sub(r'\s+', ' ', point))
            p = re.sub(r'\*\*|(?<!\w)\*|\*(?!\w)|`', '', p).strip()
            if p and len(p) <= NOTE_LENGTH and not TECHNICAL.search(p): out.append(p)
    return tuple(out[:NOTES])


def record_of(r, match, platform, offer):
    offered, reason, installed = offer(r['engine'])
    shared = r['engine'] in vg.INHERITS and vg.profile_covers(r)   # HorizonNative builds from the profile this record verified
    return {'engine': r['engine'], 'name': (ea.record(r['engine']) or {}).get('name', r['engine']), 'engine_version': r['engine_version'] or None,
            'version': r['version'] or ('v' + r['version_number'] if r['version_number'] else None), 'version_number': r['version_number'] or None, 'main_build': r['main_build'] or None,
            'match': MATCH[match], 'platforms': ea.PLATFORM_LIST.get(r['platform'], []), 'device': device_of(r, platform), 'date': r['date'], 'level': r['level'], 'fps': r['fps'] or None,
            'problem': problem_of(r['errors']), 'words': r['result'], 'by': 'repository' if r['by'] == 'this repository' else 'project', 'source': r['source'],
            'shared': shared, 'offered': offered, 'reason': reason, 'installed': installed}


def order(rec, platform):   # the recommendation's order: the match, the level, a measured rate, a record that names the platform, the date
    return ([k for k, v in MATCH.items() if v == rec['match']][0], vg.RANK[rec['level']], bool(rec['fps']), platform in rec['platforms'], rec['by'] == 'repository', rec['date'])


def match_of(r, number, display, build):
    """How a record matches the player's version, for the card. With the player's version unknown, a record that names one is of another version as far as anyone can say:
    verified_games counts it as the title's, and the card would then say that the record names none"""
    match = vg.version_match(r, number, display, build)
    return 0 if match == 1 and (r['version'] or r['version_number'] or r['main_build']) else match


def nearest(recs, version):
    """Among records of other versions, the one that went furthest, then the one whose version is nearest to version (the newest, when version is not known), then in the order given"""
    if not vg.dotted(version): return max(recs, key=lambda r: (vg.RANK[r['level']], vg.dotted(r['version'] or '') or ()), default=None)
    def far(r):
        a, b = vg.dotted(version), vg.dotted(r['version'])
        if not a or not b: return 0
        n = max(len(a), len(b))
        return abs(sum((x - y) * 1000 ** (n - i) for i, (x, y) in enumerate(zip(a + (0,) * (n - len(a)), b + (0,) * (n - len(b))))))
    return min(recs, key=lambda r: (-vg.RANK[r['level']], far(r)), default=None)


def platform_card(tid, platform, gen, number, display, build, kind, nup, covered):
    """What is known on one platform: {state, level, headline, detail, engine, records}. state: verified (a record of a run of this version, by an engine that can make it
    here or whose profile HorizonNative shares), other_version, elsewhere (only with engines AetherNX cannot use for it), not_tried, not_possible"""
    offer = functools.lru_cache(maxsize=None)(lambda e: ea.offer(e, platform, tid, gen, kind, nup, build or None))
    recs = [record_of(r, match_of(r, number, display, build), platform, offer) for r in vg.rows() if r['title_id'] == tid and vg.platform_match(r, platform)]
    recs.sort(key=lambda r: order(r, platform), reverse=True)
    builtin = offer('horizonnative')
    usable = [r for r in recs if r['offered'] or r['shared'] and builtin[0]]
    ran = [r for r in recs if r['level'] in TRIED]
    mine = next((r for r in ran if r['match'] != 'other version' and r in usable), None)
    other = nearest([r for r in ran if r['match'] == 'other version' and r in usable], display)
    alien = next((r for r in ran if r not in usable), None)

    def by(r): return T('card.by_repository') if r['by'] == 'repository' else T('card.by_shared' if r['shared'] and not r['offered'] else 'card.by_project', engine=ea_short(r['name']))
    out = {'state': 'not_tried', 'level': None, 'engine': None, 'headline': T('card.not_tried'), 'detail': None, 'records': recs}
    if mine:
        code = 'card.no_version' if mine['match'] == 'title' else 'card.no_platform' if not mine['platforms'] and mine['level'] == 'gameplay' else {'gameplay': 'card.played', 'first frame': 'card.first_frame', 'launched': 'card.launched'}[mine['level']]
        return {**out, 'state': 'verified', 'level': mine['level'], 'engine': mine['engine'], 'headline': T(code), 'detail': by(mine)}
    if not builtin[0] and not any(offer(r['engine'])[0] for r in recs) and platform == 'ios' and not alien:
        return {**out, 'state': 'not_possible', 'headline': T('card.not_possible'), 'detail': builtin[1]}
    if other:
        yours = display or (f'v{number}' if number and number != '0' else T('card.version_none') if number == '0' else '')
        head = T('card.other_version', verified=other['version'], yours=yours) if yours else T('card.other_version_unknown', verified=other['version'])
        return {**out, 'state': 'other_version', 'level': other['level'], 'engine': other['engine'], 'headline': head, 'detail': by(other)}
    if alien: return {**out, 'state': 'elsewhere', 'level': alien['level'], 'engine': alien['engine'], 'headline': T('card.elsewhere', engine=ea_short(alien['name'])), 'detail': alien['reason']}
    built = next((r for r in usable if r['match'] != 'other version'), None)   # compiled or declared, never run
    if built: detail = T('card.only_built' if built['level'] == 'compiled' else 'card.only_declared', engine=ea_short(built['name']))
    elif not builtin[0]: detail = builtin[1]
    else: detail = T('card.has_profile' if covered == 'version' else 'card.other_profile' if covered else 'card.provisional')
    return {**out, 'detail': detail}


def ea_short(name): return name.split(' (')[0] or name   # an engine's name without what the catalog adds in parentheses


def coverage(tid, number, display, build):
    """How this repository's profile covers the game: 'version' when it names its main build or version (or names none), 'title' when it is for other versions, None
    without a profile"""
    if not vg.has_profile(tid): return None
    rows = vg.profile_builds(tid)
    if not rows: return 'version'
    if build and any(m for _, _, m in rows): return 'version' if any(m and m.startswith(build[:8]) for _, _, m in rows) else 'title'
    return 'version' if any(n == number or (display and d == display) for n, d, _ in rows) else 'title'


# ---- what this Mac has ----

@functools.lru_cache(maxsize=1)
def this_mac():   # {model, chip, macos}: the device of what the player says of the game on this Mac
    def get(cmd):
        try: r = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        except (OSError, subprocess.SubprocessError): return None
        return r.stdout.strip() or None if r.returncode == 0 else None
    return {'model': get(['sysctl', '-n', 'hw.model']), 'chip': get(['sysctl', '-n', 'machdep.cpu.brand_string']), 'macos': get(['sw_vers', '-productVersion'])}


def app_facts(path, engine):
    """What a built Mac app says of itself: the engine that made it, the game's version, when it was made, the engine's commit and shader chain"""
    plist = Path(path) / 'Contents' / 'Info.plist'
    try:
        with open(plist, 'rb') as f: info = plistlib.load(f)
        made = datetime.datetime.fromtimestamp(plist.stat().st_mtime, datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    except (OSError, ValueError, plistlib.InvalidFileException): return None
    def text(k): return str(info[k]) if isinstance(info.get(k), str) and info[k] else None
    return {'path': str(path), 'engine': engine, 'version': text('CFBundleShortVersionString'), 'made': made, 'commit': text('DMCommit'), 'chain': text('DMChain')}


def here(tid, mac_apps, engines, logs=None):
    other = {a: e for e, s in (engines or {}).items() if e != 'horizonnative' for a in s.get('apps') or []}
    apps = [*[(a, other.get(a, 'horizonnative')) for a in mac_apps], *[(a, e) for a, e in other.items() if a not in mac_apps]]
    return {'mac': this_mac(), 'apps': [f for a, e in apps if (f := app_facts(a, e))], 'last_run': diagnosis.last_run(tid, logs)}


def card(tid, kind=None, nup=False, version=None, display=None, build=None, has_profile=None, mac_apps=(), engines=None, logs=None):
    """The card of a title at a version: version is the update's number, display its display version, build the main module's build ID, each when known"""
    tid = tid.upper()
    number, build = vg.number_of(str(version)) if version is not None else '', (build or '').lower()
    rows = vg.profile_builds(tid)
    if number and not display: display = next((d for n, d, _ in rows if n == number), None)
    if display and not number: number = next((n for n, d, _ in rows if d == display), '')
    gen = ea.generation_of(tid, vg.has_profile(tid) if has_profile is None else has_profile)[0]
    covered = coverage(tid, number, display or '', build)
    out = {'schema': 1, 'title_id': tid, 'version': display or None, 'version_number': number or None, 'main_build': build or None,
           'profile': 'registered' if covered == 'version' else 'other_version' if covered else 'none'}
    for platform in ('mac', 'ios'): out[platform] = platform_card(tid, platform, gen, number, display or '', build, kind, nup, covered)
    points = open_points(tid)
    out.update(notes=list(points), note_source=NOTE_URL.format(tid=tid) if points else None, here=here(tid, mac_apps, engines, logs))
    return out


def names_builds(tid): return any(r['title_id'] == tid.upper() and r['main_build'] for r in vg.rows())   # whether the main build is worth reading for this title


def add_parser(sub):
    p = sub.add_parser('compatibility', help="what is known of a game: who recorded it running, with which version, engine and device, and its known problems", allow_abbrev=False)
    p.add_argument('target', help="the game's folder, or its title ID")
    p.add_argument('--version', help="with a title ID: the game's version, its number (65536 or v65536) or its display version (1.0.1)")
    p.add_argument('-k', '--keys', help='your prod.keys, to name the packages that tell nothing by themselves (default: $AETHERNX_KEYS, else ~/.switch/prod.keys)')
    p.add_argument('--json', action='store_true')
    return p


def plain(c, name=None):   # the card for a terminal
    out = [f'{name or ea.title_name(c["title_id"], c["title_id"])} [{c["title_id"]}]' + (f', {c["version"]}' if c['version'] else '')]
    for platform, title in (('mac', 'Mac'), ('ios', 'iPhone and iPad')):
        p = c[platform]
        out += ['', f'{title}: {p["headline"]}'] + ([f'  {p["detail"]}'] if p['detail'] else [])
        for r in p['records']:
            what = r['level'] + (f' at {r["fps"]} fps' if r['fps'] else '')
            out.append(f'  - {ea_short(r["name"])} {r["engine_version"] or ""}'.rstrip() + f': {what}, {r["version"] or "version not stated"}, {r["device"] or "device not stated"}, {r["date"]}'
                       + (f'. {r["problem"]}' if r['problem'] else ''))
            out.append(f'    {r["source"]}')
    if c['notes']: out += ['', "Open in the game's note:", *(f'  - {n}' for n in c['notes'])]
    run = c['here']['last_run']
    if run: out += ['', f'Last run on this Mac: {run["ended"]}, ' + {'quit': 'ended normally', 'crash': 'ended with an error (./aethernx diagnose says why)', 'cut': 'was cut off'}[run['outcome']]]
    return '\n'.join(out)
